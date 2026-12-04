import Foundation

/// The parts of `AVAudioPlayer` a chime uses.
public protocol ChimeAudioPlayer: AnyObject {
    var volume: Float { get set }
    var currentTime: TimeInterval { get set }
    var duration: TimeInterval { get }
    var isPlaying: Bool { get }
    @discardableResult func prepareToPlay() -> Bool
    @discardableResult func play() -> Bool
    func stop()
}

/// Audio resources and device facts behind the chime player. `AVFoundationChimeBackend` is the real one.
public protocol ChimeAudioBackend: Sendable {
    func audioData(forResource name: String, withExtension fileExtension: String) -> Data?
    func makePlayer(data: Data) -> (any ChimeAudioPlayer)?
    func outputIsBluetooth() -> Bool
}

/// Plays chimes with a per-call volume, one prepared player per chime, warming and priming the output so the first
/// sound is not lost. Different chimes overlap; re-triggering one restarts it. There is no global mute in the play
/// path: any gating belongs to the call site. All state is confined to `queue`.
public final class ChimePlayer: @unchecked Sendable {
    public static let shared = ChimePlayer()

    /// A primed player is stopped this long after its silent start, if it is still silent.
    public static let primeStopDelay = 0.06
    public static let defaultMicrophoneCueTimeout = 0.25

    /// Cleanup runs this long after a play starts.
    public static func cleanupDelay(duration: TimeInterval) -> TimeInterval {
        max(0.5, duration + 0.25)
    }

    private struct PendingMicrophoneCue {
        var chime: Chime
        var volume: Float
        var identifier: Int
        var requestedAt: TimeInterval
    }

    private let backend: any ChimeAudioBackend
    private let clock: any SoundClock
    private let queue: any SoundTaskQueue
    private let isOutputDeviceAlreadyRendering: @Sendable () -> Bool
    private let log: SoundLog

    private var audioDataByChime: [Chime: Data] = [:]
    private var preparedPlayers: [Chime: any ChimeAudioPlayer] = [:]
    private var activePlayers: [Chime: any ChimeAudioPlayer] = [:]
    private var primedChimes: Set<Chime> = []
    private var generations: [Chime: Int] = [:]
    private var warmupPlayer: (any ChimeAudioPlayer)?
    private var lastWarmupStartedAt: TimeInterval?
    private var hasStartedLaunchPreparation = false
    private var pendingMicrophoneCue: PendingMicrophoneCue?
    private var pendingMicrophoneCueSerial = 0

    public init(
        backend: any ChimeAudioBackend = AVFoundationChimeBackend(),
        clock: any SoundClock = HostSoundClock(),
        queue: any SoundTaskQueue = DispatchSoundTaskQueue(label: "com.devfamz.helpii.chime-playback"),
        isOutputDeviceAlreadyRendering: @escaping @Sendable () -> Bool = { false },
        log: @escaping SoundLog = SoundLogging.system
    ) {
        self.backend = backend
        self.clock = clock
        self.queue = queue
        self.isOutputDeviceAlreadyRendering = isOutputDeviceAlreadyRendering
        self.log = log
    }

    // MARK: Entry points

    public func play(_ trigger: ChimeTrigger) {
        play(trigger.chime, volume: trigger.volume, entry: trigger.entry)
    }

    public func play(_ chime: Chime, volume: Float, entry: ChimeEntryPoint) {
        switch entry {
        case .a: playThroughA(chime, volume: volume)
        case .b: playThroughB(chime, volume: volume)
        case .c: requestMicrophoneStartCue(chime, volume: volume)
        }
    }

    public func playThroughA(_ chime: Chime, volume: Float) {
        let alreadyRendering = isOutputDeviceAlreadyRendering()
        queue.async { [self] in
            enterA(chime, volume: volume, alreadyRendering: alreadyRendering)
        }
    }

    public func playThroughB(_ chime: Chime, volume: Float) {
        let alreadyRendering = isOutputDeviceAlreadyRendering()
        queue.async { [self] in
            let generation = bumpGeneration(chime)
            let needsWarmUp = !primedChimes.contains(chime)
            guard let delay = leadIn(needsWarmUp: needsWarmUp, alreadyRendering: alreadyRendering) else {
                startPlaying(chime, volume: volume)
                return
            }
            warmOutput(alreadyRendering: alreadyRendering)
            activePlayers[chime]?.stop()
            activePlayers[chime] = nil
            prime(chime)
            playLater(chime, volume: volume, delay: delay, generation: generation)
        }
    }

    /// Entry C: holds the cue until `microphoneDidStartRunning()` or `timeout`, then plays through A. A newer request
    /// replaces an older one.
    public func requestMicrophoneStartCue(_ chime: Chime, volume: Float, timeout: TimeInterval = defaultMicrophoneCueTimeout) {
        queue.async { [self] in
            pendingMicrophoneCueSerial += 1
            let identifier = pendingMicrophoneCueSerial
            pendingMicrophoneCue = PendingMicrophoneCue(chime: chime, volume: volume, identifier: identifier, requestedAt: clock.now)
            queue.asyncAfter(timeout) { [self] in
                flushMicrophoneCue(identifier: identifier, reason: "mic not running yet")
            }
        }
    }

    public func microphoneDidStartRunning() {
        queue.async { [self] in
            flushMicrophoneCue(identifier: nil, reason: "mic running")
        }
    }

    /// Entry D: wakes the output if a play now would need a lead-in, and primes one chime, before a likely play.
    public func prepare(_ chime: Chime?) {
        let alreadyRendering = isOutputDeviceAlreadyRendering()
        queue.async { [self] in
            if leadIn(needsWarmUp: false, alreadyRendering: alreadyRendering) != nil {
                warmOutput(alreadyRendering: alreadyRendering)
            }
            if let chime { prime(chime) }
        }
    }

    /// Once only: wake the output, then load and prime every chime.
    public func prepareAtLaunch() {
        let alreadyRendering = isOutputDeviceAlreadyRendering()
        queue.async { [self] in
            guard !hasStartedLaunchPreparation else { return }
            hasStartedLaunchPreparation = true
            warmOutput(alreadyRendering: alreadyRendering)
            for chime in Chime.allCases where audioData(for: chime) != nil {
                prime(chime)
            }
        }
    }

    /// Cancels a pending play of one chime and silences it.
    public func stop(_ chime: Chime) {
        queue.async { [self] in
            bumpGeneration(chime)
            activePlayers[chime]?.stop()
            activePlayers[chime] = nil
            preparedPlayers[chime]?.stop()
            preparedPlayers[chime]?.currentTime = 0
        }
    }

    /// Drops all players and warmth.
    public func reset() {
        queue.async { [self] in
            activePlayers.values.forEach { $0.stop() }
            preparedPlayers.values.forEach { $0.stop() }
            activePlayers.removeAll()
            preparedPlayers.removeAll()
            primedChimes.removeAll()
            Chime.allCases.forEach { bumpGeneration($0) }
            warmupPlayer?.stop()
            warmupPlayer = nil
            lastWarmupStartedAt = nil
        }
    }

    // MARK: Inspection, from the queue's executor

    var activeChimes: Set<Chime> { Set(activePlayers.keys) }
    var hasWarmupPlayer: Bool { warmupPlayer != nil }

    // MARK: Internals, on the queue

    private func enterA(_ chime: Chime, volume: Float, alreadyRendering: Bool) {
        let generation = bumpGeneration(chime)
        guard let delay = leadIn(needsWarmUp: false, alreadyRendering: alreadyRendering) else {
            prime(chime)
            startPlaying(chime, volume: volume)
            return
        }
        warmOutput(alreadyRendering: alreadyRendering)
        prime(chime)
        playLater(chime, volume: volume, delay: delay, generation: generation)
    }

    private func flushMicrophoneCue(identifier: Int?, reason: String) {
        guard let cue = pendingMicrophoneCue, identifier == nil || identifier == cue.identifier else { return }
        pendingMicrophoneCue = nil
        log("mic start cue \(cue.chime.resourceName) after \(Int((clock.now - cue.requestedAt) * 1000))ms (\(reason))")
        enterA(cue.chime, volume: cue.volume, alreadyRendering: isOutputDeviceAlreadyRendering())
    }

    @discardableResult
    private func bumpGeneration(_ chime: Chime) -> Int {
        let next = (generations[chime] ?? 0) + 1
        generations[chime] = next
        return next
    }

    private func leadIn(needsWarmUp: Bool, alreadyRendering: Bool) -> TimeInterval? {
        ChimeLeadIn.delay(
            alreadyRendering: alreadyRendering,
            base: ChimeLeadIn.base(outputIsBluetooth: backend.outputIsBluetooth()),
            warmupAge: lastWarmupStartedAt.map { clock.now - $0 },
            needsWarmUp: needsWarmUp
        )
    }

    private func playLater(_ chime: Chime, volume: Float, delay: TimeInterval, generation: Int) {
        queue.asyncAfter(delay) { [self] in
            if generations[chime] == generation {
                startPlaying(chime, volume: volume)
            }
        }
    }

    private func startPlaying(_ chime: Chime, volume: Float) {
        guard let player = preparedPlayer(for: chime) else { return }
        player.stop()
        player.currentTime = 0
        player.volume = volume
        player.prepareToPlay()
        activePlayers[chime]?.stop()
        activePlayers[chime] = player
        guard player.play() else {
            activePlayers[chime] = nil
            log("chime failed to play: \(chime.resourceName)")
            return
        }
        primedChimes.insert(chime)
        queue.asyncAfter(Self.cleanupDelay(duration: player.duration)) { [weak self, weak player] in
            guard let self, let player else { return }
            if activePlayers[chime] === player, !player.isPlaying {
                activePlayers[chime] = nil
            }
        }
    }

    /// The stop after priming keeps its hands off a player that has since gone real: it acts only while the player is
    /// still at volume 0, so a play right after priming survives.
    private func prime(_ chime: Chime) {
        guard !primedChimes.contains(chime), let player = preparedPlayer(for: chime) else { return }
        player.stop()
        player.currentTime = 0
        player.volume = 0
        player.prepareToPlay()
        guard player.play() else { return }
        primedChimes.insert(chime)
        queue.asyncAfter(Self.primeStopDelay) { [weak player] in
            guard let player, player.isPlaying, player.volume == 0 else { return }
            player.stop()
            player.currentTime = 0
        }
    }

    private func warmOutput(alreadyRendering: Bool) {
        guard !alreadyRendering else { return }
        if let lastWarmupStartedAt,
           clock.now - lastWarmupStartedAt < ChimeLeadIn.base(outputIsBluetooth: backend.outputIsBluetooth()),
           warmupPlayer?.isPlaying == true {
            return
        }
        guard let player = backend.makePlayer(data: ChimeSilence.warmupWAV) else { return }
        player.volume = 0
        player.prepareToPlay()
        warmupPlayer?.stop()
        warmupPlayer = player
        lastWarmupStartedAt = clock.now
        guard player.play() else {
            warmupPlayer = nil
            lastWarmupStartedAt = nil
            return
        }
        queue.asyncAfter(Self.cleanupDelay(duration: player.duration)) { [weak self, weak player] in
            guard let self, let player else { return }
            if warmupPlayer === player, !player.isPlaying {
                warmupPlayer = nil
            }
        }
    }

    private func preparedPlayer(for chime: Chime) -> (any ChimeAudioPlayer)? {
        if let player = preparedPlayers[chime] { return player }
        guard let data = audioData(for: chime), let player = backend.makePlayer(data: data) else { return nil }
        player.prepareToPlay()
        preparedPlayers[chime] = player
        return player
    }

    private func audioData(for chime: Chime) -> Data? {
        if let data = audioDataByChime[chime] { return data }
        if let data = backend.audioData(forResource: chime.resourceName, withExtension: Chime.resourceExtension) {
            audioDataByChime[chime] = data
            return data
        }
        guard let fallback = chime.missingFileFallback else {
            log("\(chime.fileName) not found in bundle")
            return nil
        }
        log("\(chime.fileName) not in bundle yet; playing \(fallback.resourceName)")
        return audioData(for: fallback)
    }
}
