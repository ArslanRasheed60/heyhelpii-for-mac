import HelpiiSound
import Foundation
import AppCore
import VoiceKit

/// What the orchestrator touches on the machine. Live: `CoreAudioTopologyMonitor`, `AVDuplexEngineBackend`, `MicrophoneCapture`.
@MainActor public protocol CompanionDuplexEngine: AnyObject {
    var onChunk: (@Sendable (Data) -> Void)? { get set }
    var onConfigurationChange: (@Sendable () -> Void)? { get set }
    func bringUp() throws
    func tearDown()
}

extension AVDuplexEngineBackend: CompanionDuplexEngine {}

/// Topology readings and changes. Live is `CoreAudioTopologyMonitor`. No test touches CoreAudio.
public protocol CompanionTopologySource: AnyObject {
    func snapshot() -> AudioTopologySnapshot
    func start(onChange: @escaping @Sendable (AudioTopologySnapshot) -> Void)
    func stop()
}

public final class LiveTopologySource: CompanionTopologySource {
    private let monitor = CoreAudioTopologyMonitor()
    public init() {}
    public func snapshot() -> AudioTopologySnapshot { CoreAudioTopologyMonitor.readSnapshot() }
    public func start(onChange: @escaping @Sendable (AudioTopologySnapshot) -> Void) { monitor.start(onChange: onChange) }
    public func stop() { monitor.stop() }
}

/// Always-on voice, joined from VoiceKit's tested pieces: topology gate, local voice activity, turn gates, duplex upgrade with verdict cache.
@MainActor public final class CompanionHandsFree {
    public enum Phase: Sendable, Equatable { case off, listening, hearing, submitting }

    public private(set) var phase = Phase.off
    public private(set) var isEchoCancellationActive = false
    public private(set) var lastLog: String?
    public private(set) var isProbingDuplex = false

    private let preferences: VoicePreferences
    private let topology: any CompanionTopologySource
    private let microphone: MicrophoneCapture
    private let makeEngine: @MainActor () -> (any CompanionDuplexEngine)?
    private let clock: any VoiceClock
    private let sleeper: any VoiceSleeper
    private let isOutputActive: @MainActor () -> Bool
    private let secondsSinceFirstAudio: @MainActor () -> TimeInterval?
    private let cancelResponse: @MainActor () -> Void
    private let submit: @MainActor (Data) -> Void
    private let notice: @MainActor (String) -> Void
    private let cue: @MainActor (ChimeTrigger) -> Void

    private var detector = LocalVoiceActivityDetector()
    private var machine = HandsFreeTurnMachine()
    private var upgrade = DuplexUpgradeMachine()
    private var engine: (any CompanionDuplexEngine)?
    private var echo = EchoCancellationState()
    private var lastSpeechAt: TimeInterval = 0
    private var probeTask: Task<Void, Never>?
    private var watchTask: Task<Void, Never>?
    private var outputFingerprint: String?
    private var chunksSinceCheck = 0
    private var sawNonZeroSinceCheck = false

    init(
        preferences: VoicePreferences, topology: any CompanionTopologySource, microphone: MicrophoneCapture, makeEngine: @escaping @MainActor () -> (any CompanionDuplexEngine)?,
        clock: any VoiceClock, sleeper: any VoiceSleeper, isOutputActive: @escaping @MainActor () -> Bool, secondsSinceFirstAudio: @escaping @MainActor () -> TimeInterval?,
        cancelResponse: @escaping @MainActor () -> Void, submit: @escaping @MainActor (Data) -> Void, notice: @escaping @MainActor (String) -> Void,
        cue: @escaping @MainActor (ChimeTrigger) -> Void
    ) {
        self.preferences = preferences
        self.topology = topology
        self.microphone = microphone
        self.makeEngine = makeEngine
        self.clock = clock
        self.sleeper = sleeper
        self.isOutputActive = isOutputActive
        self.secondsSinceFirstAudio = secondsSinceFirstAudio
        self.cancelResponse = cancelResponse
        self.submit = submit
        self.notice = notice
        self.cue = cue
    }

    public var isOn: Bool { phase != .off }

    /// The triple tap, when the experiment is set.
    public func toggle() {
        if isOn { stop() } else { start() }
    }

    public func start() {
        guard !isOn else { return }
        let reading = topology.snapshot()
        switch HandsFreeGate.decideStart(experimentEnabled: preferences.handsFreeExperimentEnabled, outputIsHeadphones: reading.outputIsHeadphones) {
        case .flagOff:
            return
        case .refused(let message):
            notice(message)
            return
        case .start:
            break
        }
        phase = .listening
        echo = EchoCancellationState(lastObservedOutputTransport: reading.defaultOutputTransportCategory)
        outputFingerprint = reading.duplexFingerprint
        upgrade.resetSession()
        topology.start { [weak self] snapshot in
            Task { @MainActor [weak self] in self?.topologyChanged(snapshot) }
        }
        microphone.onChunk = { [weak self] data in
            Task { @MainActor [weak self] in self?.chunk(data) }
        }
        do {
            try microphone.start()
        } catch {
            notice(VoiceCopy.nothingHeardEarsFailed)
            stop()
            return
        }
        cue(.pushToTalkStarted)
        scheduleDuplexProbe()
    }

    public func stop() {
        guard isOn else { return }
        phase = .off
        probeTask?.cancel()
        watchTask?.cancel()
        topology.stop()
        microphone.onChunk = nil
        microphone.stop()
        engine?.tearDown()
        engine = nil
        isEchoCancellationActive = false
        isProbingDuplex = false
        detector.reset()
    }

    /// Otherwise the verdict for the new route applies.
    func topologyChanged(_ snapshot: AudioTopologySnapshot) {
        guard isOn else { return }
        if let line = HandsFreeGate.midSessionCheck(outputIsHeadphones: snapshot.outputIsHeadphones) {
            notice(line)
            stop()
            return
        }
        echo.lastObservedOutputTransport = snapshot.defaultOutputTransportCategory
        if snapshot.duplexFingerprint != outputFingerprint {
            outputFingerprint = snapshot.duplexFingerprint
            demote(reason: "default_device_changed")
        }
    }

    /// One PCM16 chunk from the microphone or the duplex engine.
    func chunk(_ data: Data) {
        guard isOn else { return }
        let samples = VoiceAudioMath.level(pcm16: data) ?? 0
        let now = clock.now()
        chunksSinceCheck += 1
        if samples > 0 { sawNonZeroSinceCheck = true }
        machine.chunk(data, level: samples, now: now)
        for event in detector.chunk(data, level: samples) {
            switch event {
            case .speechStarted:
                lastSpeechAt = now
                perform(machine.speechStarted(now: now, outputIsActive: isOutputActive()))
            case .speechStopped:
                lastSpeechAt = now
            case .committed(let audio):
                perform(machine.commit(audio, now: now, echo: echo, secondsSinceResponseFirstAudio: secondsSinceFirstAudio()))
            }
        }
    }

    /// The reply ended: the settle window starts. Call from the mouth's finish.
    func responseFinished() {
        machine.responseFinished(now: clock.now(), echo: echo)
    }

    private func perform(_ effects: [HandsFreeTurnMachine.Effect]) {
        for effect in effects {
            switch effect {
            case .log(let line):
                lastLog = line
            case .scheduleConfirmation(let seconds, let sequence):
                let sleeper = sleeper
                Task { [weak self] in
                    await sleeper.sleep(seconds: seconds)
                    self?.confirm(sequence)
                }
            case .cancelResponseForConfirmedSpeech:
                cancelResponse()
            case .bargeInRejected:
                lastLog = "barge-in rejected"
            case .listening:
                phase = .hearing
            case .discardCommit(let reason):
                lastLog = reason.rawValue
                phase = .listening
            case .submitTurn(let audio):
                phase = .submitting
                submit(audio)
                phase = .listening
            @unknown default:
                break
            }
        }
    }

    func confirm(_ sequence: Int) {
        perform(machine.confirm(sequence: sequence, echo: echo, secondsSinceResponseFirstAudio: secondsSinceFirstAudio()))
    }

    // MARK: Duplex upgrade.

    private func scheduleDuplexProbe() {
        let verdicts = preferences.duplexVerdicts
        let cached = outputFingerprint.flatMap { verdicts.verdict(for: $0, now: clock.now()) }
        switch upgrade.decide(cached: cached) {
        case .skipBudgetExhausted:
            lastLog = "duplex upgrade: no attempts left"
        case .skipZombie:
            lastLog = "duplex skipped: zombie topology"
        case .scheduleProbe(let delay):
            let sleeper = sleeper
            probeTask = Task { [weak self] in
                await sleeper.sleep(seconds: delay)
                await self?.runProbe()
            }
        }
    }

    private func isLull() -> Bool {
        DuplexUpgradeMachine.isLull(
            secondsSinceSpeech: lastSpeechAt > 0 ? clock.now() - lastSpeechAt : nil, isResponseInFlight: isOutputActive(), isOutputPlaying: isOutputActive())
    }

    func runProbe() async {
        while isOn, !Task.isCancelled, !isLull() { await sleeper.sleep(seconds: DuplexUpgradeMachine.lullPollSeconds) }
        guard isOn, !Task.isCancelled, !isProbingDuplex, !isEchoCancellationActive, let candidate = makeEngine() else { return }
        isProbingDuplex = true
        defer { isProbingDuplex = false }
        microphone.stop()  // sequential bring-up
        let tally = ChunkTally()
        candidate.onChunk = { data in tally.add(data) }
        do {
            try candidate.bringUp()
        } catch {
            finishProbe(candidate, verdict: .zombie, log: "duplex bring-up failed")
            return
        }
        let started = clock.now()
        var result = DuplexUpgradeMachine.ProofResult.keepWaiting
        while isOn, !Task.isCancelled, result == .keepWaiting {
            await sleeper.sleep(seconds: DuplexUpgradeMachine.proofPollSeconds)
            let reading = tally.read()
            result = DuplexUpgradeMachine.proof(elapsed: clock.now() - started, chunkCount: reading.count, sawNonZero: reading.sawNonZero)
        }
        switch result {
        case .proven:
            promote(candidate)
        case .deaf(let reason):
            finishProbe(candidate, verdict: .zombie, log: reason)
        case .keepWaiting:
            candidate.tearDown()
        }
    }

    private func finishProbe(_ candidate: any CompanionDuplexEngine, verdict: DuplexVerdict, log: String) {
        lastLog = log
        candidate.tearDown()
        record(verdict)
        try? microphone.start()
        if verdict == .promoted || upgrade.attempts < DuplexUpgradeMachine.attemptBudget { scheduleDuplexProbe() }
    }

    private func record(_ verdict: DuplexVerdict) {
        guard let fingerprint = outputFingerprint else { return }
        var verdicts = preferences.duplexVerdicts
        verdicts.record(verdict, for: fingerprint, now: clock.now())
        preferences.duplexVerdicts = verdicts
    }

    private func promote(_ candidate: any CompanionDuplexEngine) {
        lastLog = "duplex AEC engine PROMOTED"
        engine = candidate
        record(.promoted)
        isEchoCancellationActive = true
        echo.isActive = true
        echo.hasDuplexEngine = true
        candidate.onChunk = { [weak self] data in
            Task { @MainActor [weak self] in self?.chunk(data) }
        }
        candidate.onConfigurationChange = { [weak self] in
            Task { @MainActor [weak self] in self?.demote(reason: "engine_configuration_change") }
        }
        watchTask = Task { [weak self, sleeper] in
            while !Task.isCancelled {
                await sleeper.sleep(seconds: DuplexUpgradeMachine.watchSeconds)
                self?.watchTick()
            }
        }
    }

    private func watchTick() {
        guard isEchoCancellationActive else { return }
        let verdict = DuplexUpgradeMachine.watch(chunksSinceLastCheck: chunksSinceCheck, sawNonZeroSinceLastCheck: sawNonZeroSinceCheck)
        chunksSinceCheck = 0
        sawNonZeroSinceCheck = false
        if case .demote(let reason) = verdict { demote(reason: reason) }
    }

    private func demote(reason: String) {
        guard isEchoCancellationActive else { return }
        lastLog = reason
        watchTask?.cancel()
        engine?.tearDown()
        engine = nil
        isEchoCancellationActive = false
        echo.isActive = false
        echo.hasDuplexEngine = false
        try? microphone.start()
        scheduleDuplexProbe()
    }
}

private final class ChunkTally: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    private var nonZero = false
    func add(_ data: Data) {
        lock.lock()
        defer { lock.unlock() }
        count += 1
        if !nonZero { nonZero = data.contains { $0 != 0 } }
    }
    func read() -> (count: Int, sawNonZero: Bool) {
        lock.lock()
        defer { lock.unlock() }
        return (count, nonZero)
    }
}

extension CompanionFeature {
    func makeHandsFree() -> CompanionHandsFree {
        CompanionHandsFree(
            preferences: preferences, topology: system.audioTopology, microphone: microphone, makeEngine: system.makeDuplexEngine, clock: system.voiceClock, sleeper: system.voiceSleeper,
            isOutputActive: { [weak self] in self.map { !$0.isMouthQuiet } ?? false },
            secondsSinceFirstAudio: { [weak self] in self?.secondsSinceFirstResponseAudio() },
            cancelResponse: { [weak self] in self?.interruptResponse() },
            submit: { [weak self] audio in self?.submitHandsFreeTurn(audio) },
            notice: { [weak self] line in self?.environment.features.surfaces?.showNotice(SurfaceNotice(text: line, duration: 10)) },
            cue: { [weak self] trigger in self?.system.chimes.play(trigger) })
    }

    /// A committed always-on turn: the words come from the file fallback, then it runs as a voice turn.
    func submitHandsFreeTurn(_ audio: Data) {
        guard let ears = system.earsFallback else { return }
        state.beginTurn()
        startScreenCapture(highResolution: false)
        let language = earsRequest().language
        turnTask = Task { [weak self] in
            guard let self else { return }
            let wav = VoiceWAV.file(pcm16: audio)
            guard let words = try? await ears.transcribe(wav: wav, language: language), !words.isEmpty else { return }
            await self.performTurn(.init(words: words, threadKey: nil, isTyped: false))
        }
    }
}

extension CompanionFeature {
    func secondsSinceFirstResponseAudio() -> TimeInterval? {
        voiceExtras.responseFirstAudioAt.map { system.voiceClock.now() - $0 }
    }
}
