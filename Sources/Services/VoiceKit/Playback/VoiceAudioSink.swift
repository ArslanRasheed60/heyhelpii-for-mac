import Foundation

/// The `RealtimeAudioPlaybackSink` slots: counts, prepare, enqueue, drain, tail, stop.
@MainActor
public protocol VoiceAudioSink: AnyObject {
    var outstandingBufferCount: Int { get }
    var totalScheduledFrames: Int64 { get }
    var totalPlayedFrames: Int64 { get }
    var isEngineRunning: Bool { get }
    func prepare()
    func enqueue(pcm16 data: Data)
    /// Called once when nothing is outstanding: now if that is already so.
    func setDrain(_ callback: (@MainActor () -> Void)?)
    /// Called when everything scheduled so far has played, or on the next main-actor task if it already has.
    func addTail(_ callback: @escaping @MainActor () -> Void)
    func stop()
    /// The local playback rate.. `VoicePlaybackEngine` plays it; a sink with no rate ignores it.
    func setPlaybackRate(_ rate: Double)
}

extension VoiceAudioSink {
    public func setPlaybackRate(_ rate: Double) {}
}

/// The player's bookkeeping, separate from any audio object.
public struct PlaybackLedger<Callback> {
    public struct Token: Sendable, Equatable {
        public var generation: Int
        public var frames: Int
    }

    public private(set) var outstanding = 0
    public private(set) var totalScheduled: Int64 = 0
    public private(set) var totalPlayed: Int64 = 0
    public private(set) var scheduledSerial = 0
    public private(set) var playedSerial = 0
    public private(set) var generation = 0

    private var drain: Callback?
    private var tails: [(target: Int, callback: Callback)] = []

    public init() {}

    public var pendingTailCount: Int { tails.count }
    public var hasDrain: Bool { drain != nil }

    public mutating func schedule(frames: Int) -> Token {
        outstanding += 1
        scheduledSerial += 1
        totalScheduled += Int64(frames)
        return Token(generation: generation, frames: frames)
    }

    /// A buffer has played. Returns what to call, due tails first and then the drain. A completion from before a stop
    /// returns nothing.
    public mutating func complete(_ token: Token) -> [Callback] {
        guard token.generation == generation else { return [] }
        outstanding = max(0, outstanding - 1)
        totalPlayed += Int64(token.frames)
        playedSerial += 1
        var due: [Callback] = []
        tails.removeAll { tail in
            guard tail.target <= playedSerial else { return false }
            due.append(tail.callback)
            return true
        }
        if outstanding == 0, let drain {
            due.append(drain)
            self.drain = nil
        }
        return due
    }

    /// Returns the callback when it is already due, for the caller to run on the next main-actor task.
    public mutating func addTail(_ callback: Callback) -> Callback? {
        guard playedSerial < scheduledSerial else { return callback }
        tails.append((target: scheduledSerial, callback: callback))
        return nil
    }

    /// Returns the callback when nothing is outstanding, for the caller to run now.
    public mutating func setDrain(_ callback: Callback?) -> Callback? {
        guard let callback else {
            drain = nil
            return nil
        }
        guard outstanding > 0 else {
            drain = nil
            return callback
        }
        drain = callback
        return nil
    }

    /// Clears the drain and tails and bumps the generation, so late completions of stopped buffers do not count. The totals
    /// stay monotonic, which is why the truncation arithmetic floors at zero.
    public mutating func stop() {
        drain = nil
        tails = []
        outstanding = 0
        playedSerial = scheduledSerial
        generation += 1
    }
}

public enum PlaybackEngineStartOutcome: Sendable, Equatable {
    case running
    /// Started, but the output never rendered an I/O cycle within the deadline.
    case runningWithoutIOCycle
    case startFailed(String)
}

/// What `VoicePlaybackEngine` needs from the system. `AVPlaybackBackend` is the real one.
@MainActor
public protocol VoicePlaybackBackend: AnyObject {
    var isRunning: Bool { get }
    var onConfigurationChange: (@Sendable () -> Void)? { get set }
    func start(completion: @escaping @MainActor (PlaybackEngineStartOutcome) -> Void)
    /// `completion` runs at `dataPlayedBack`, on any thread.
    func schedule(samples: [Float], completion: @escaping @Sendable () -> Void)
    func stopPlayer()
    func setRate(_ rate: Double, bypassed: Bool)
    /// A new graph on the current output, then `start`. What was scheduled before is gone.
    func rebuild(completion: @escaping @MainActor (PlaybackEngineStartOutcome) -> Void)
}

extension VoicePlaybackBackend {
    public func rebuild(completion: @escaping @MainActor (PlaybackEngineStartOutcome) -> Void) {
        stopPlayer()
        start(completion: completion)
    }
}

/// Port of `RealtimePlayer`'s logic: counts, tails, drain, generation-checked stop, rate, cold-start count and route
/// recovery, over an injected backend.
@MainActor
public final class VoicePlaybackEngine: VoiceAudioSink {
    public static let routeRetryDelays: [TimeInterval] = [0.5, 1.0, 2.0]
    public static let failedRecoveryMessage = "audio output engine could not recover after the route change"

    private let backend: any VoicePlaybackBackend
    private let scheduler: any VoiceScheduler
    private let telemetry: VoiceTelemetry
    private let hop: VoiceMainHop
    private var ledger = PlaybackLedger<@MainActor () -> Void>()
    private var isStarting = false
    private var routeRecoveryGeneration = 0
    private var routeRetry: (any VoiceCancellable)?

    /// A line that stops advancing is rebuilt and replayed, then given up on, so the mouth always ends.
    public static let stallPollSeconds: TimeInterval = 0.5
    public static let stallGraceSeconds: TimeInterval = 1.5
    public static let stallRebuildLimit = 2
    private var unplayed: [(token: PlaybackLedger<@MainActor () -> Void>.Token, samples: [Float])] = []
    private var scheduleEpoch = 0
    private var stallWatch: (any VoiceCancellable)?
    private var stalledFor: TimeInterval = 0
    private var lastSeenPlayed: Int64 = 0
    private var stallRebuilds = 0

    public private(set) var playbackRate = 1.0
    public private(set) var consecutiveColdStartFailureCount = 0
    public var onOutputEngineIrrecoverable: ((String) -> Void)?

    public init(
        backend: any VoicePlaybackBackend,
        scheduler: any VoiceScheduler,
        telemetry: VoiceTelemetry = .system,
        hop: @escaping VoiceMainHop = voiceMainQueueHop
    ) {
        self.backend = backend
        self.scheduler = scheduler
        self.telemetry = telemetry
        self.hop = hop
        backend.onConfigurationChange = { [weak self] in
            hop { [weak self] in self?.configurationChanged() }
        }
    }

    public var outstandingBufferCount: Int { ledger.outstanding }
    public var totalScheduledFrames: Int64 { ledger.totalScheduled }
    public var totalPlayedFrames: Int64 { ledger.totalPlayed }
    public var isEngineRunning: Bool { backend.isRunning }

    public func prepare() {
        guard !backend.isRunning, !isStarting else { return }
        isStarting = true
        backend.start { [weak self] outcome in
            guard let self else { return }
            self.isStarting = false
            switch outcome {
            case .running, .runningWithoutIOCycle:
                self.consecutiveColdStartFailureCount = 0
            case .startFailed(let reason):
                self.consecutiveColdStartFailureCount += 1
                self.telemetry.log("cold_start: output engine failed to start: \(reason)")
            }
        }
    }

    public func enqueue(pcm16 data: Data) {
        guard !data.isEmpty else { return }
        prepare()
        let samples = VoiceAudioMath.floatSamples(pcm16: data)
        let token = ledger.schedule(frames: samples.count)
        unplayed.append((token, samples))
        send(samples, token: token)
        armStallWatch()
    }

    private func send(_ samples: [Float], token: PlaybackLedger<@MainActor () -> Void>.Token) {
        let hop = self.hop
        let epoch = scheduleEpoch
        backend.schedule(samples: samples) { [weak self] in
            hop { [weak self] in
                guard let self, epoch == self.scheduleEpoch else { return }
                self.completed(token)
            }
        }
    }

    public func setDrain(_ callback: (@MainActor () -> Void)?) {
        ledger.setDrain(callback)?()
    }

    public func addTail(_ callback: @escaping @MainActor () -> Void) {
        if let due = ledger.addTail(callback) {
            scheduler.nextTask(due)
        }
    }

    public func stop() {
        ledger.stop()
        backend.stopPlayer()
        unplayed = []
        stallWatch?.cancel()
        stallWatch = nil
    }

    /// Clamp 0.5–2.0, bypass within 0.01 of 1.
    public func setPlaybackRate(_ rate: Double) {
        let clamped = VoicePlaybackRate.clamped(rate)
        playbackRate = clamped
        backend.setRate(clamped, bypassed: VoicePlaybackRate.isBypassed(clamped))
    }

    private func completed(_ token: PlaybackLedger<@MainActor () -> Void>.Token) {
        if let index = unplayed.firstIndex(where: { $0.token == token }) { unplayed.remove(at: index) }
        ledger.complete(token).forEach { $0() }
    }

    // MARK: Stall watch

    private func armStallWatch() {
        guard stallWatch == nil else { return }
        stalledFor = 0
        lastSeenPlayed = ledger.totalPlayed
        stallRebuilds = 0
        scheduleStallCheck()
    }

    private func scheduleStallCheck() {
        stallWatch = scheduler.after(Self.stallPollSeconds) { [weak self] in self?.checkForStall() }
    }

    private func checkForStall() {
        stallWatch = nil
        guard let first = unplayed.first else { return }
        if ledger.totalPlayed != lastSeenPlayed {
            lastSeenPlayed = ledger.totalPlayed
            stalledFor = 0
            stallRebuilds = 0
        } else {
            stalledFor += Self.stallPollSeconds
        }
        let allowed = Double(first.samples.count) / VoiceAudioMath.sampleRate / max(playbackRate, 0.5) + Self.stallGraceSeconds
        if stalledFor >= allowed {
            stalledFor = 0
            recoverFromStall()
        }
        if !unplayed.isEmpty { scheduleStallCheck() }
    }

    private func recoverFromStall() {
        scheduleEpoch += 1
        guard stallRebuilds < Self.stallRebuildLimit else {
            telemetry.log("output stalled after \(stallRebuilds) rebuild(s): dropping \(unplayed.count) buffer(s) so the line can end")
            let dropped = unplayed
            unplayed = []
            for item in dropped { ledger.complete(item.token).forEach { $0() } }
            return
        }
        stallRebuilds += 1
        telemetry.log("output stalled with \(unplayed.count) buffer(s) waiting: rebuilding the engine, attempt \(stallRebuilds)")
        routeRecoveryGeneration += 1
        routeRetry?.cancel()
        isStarting = true
        backend.rebuild { [weak self] outcome in
            guard let self else { return }
            self.isStarting = false
            if case .startFailed(let reason) = outcome { self.telemetry.log("engine rebuild failed: \(reason)") }
        }
        // In order, ahead of whatever arrives while it starts. A player takes buffers before it runs.
        for item in unplayed { send(item.samples, token: item.token) }
    }

    // MARK: Route recovery

    func configurationChanged() {
        routeRecoveryGeneration += 1
        routeRetry?.cancel()
        retryRoute(attempt: 0, generation: routeRecoveryGeneration)
    }

    /// Waits 0.5 s, then 1.0 s, then 2.0 s, trying after each wait. An engine that never renders counts as a failure.
    private func retryRoute(attempt: Int, generation: Int) {
        guard attempt < Self.routeRetryDelays.count else {
            onOutputEngineIrrecoverable?(Self.failedRecoveryMessage)
            return
        }
        routeRetry = scheduler.after(Self.routeRetryDelays[attempt]) { [weak self] in
            guard let self, self.routeRecoveryGeneration == generation else { return }
            self.backend.start { [weak self] outcome in
                guard let self, self.routeRecoveryGeneration == generation else { return }
                switch outcome {
                case .running:
                    self.telemetry.log(
                        "audio output engine came back on delayed retry #\(attempt + 1) after route change")
                case .runningWithoutIOCycle:
                    self.telemetry.log(
                        "engine restart attempt #\(attempt + 1) after route change: engine running but no IO cycle was ever rendered")
                    self.retryRoute(attempt: attempt + 1, generation: generation)
                case .startFailed(let reason):
                    self.telemetry.log("engine restart attempt #\(attempt + 1) after route change failed: \(reason)")
                    self.retryRoute(attempt: attempt + 1, generation: generation)
                }
            }
        }
    }
}
