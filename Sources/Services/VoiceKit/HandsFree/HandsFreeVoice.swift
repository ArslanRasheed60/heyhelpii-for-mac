import Foundation

/// Hands-free voice, behind a flag. The toggle stays unwired until a live test shows it is needed.
public enum HandsFreeGate {
    public enum StartDecision: Sendable, Equatable {
        case start
        case flagOff
        case refused(message: String)
    }

    public static func decideStart(experimentEnabled: Bool, outputIsHeadphones: Bool) -> StartDecision {
        guard experimentEnabled else { return .flagOff }
        return outputIsHeadphones ? .start : .refused(message: VoiceCopy.alwaysOnNeedsHeadphones)
    }

    /// `nil` while it may go on. The output moved to speakers mid-session: stop with this message.
    public static func midSessionCheck(outputIsHeadphones: Bool) -> String? {
        outputIsHeadphones ? nil : VoiceCopy.alwaysOnEndedSpeakers
    }
}

/// Stands in for server VAD.
public struct LocalVoiceActivityDetector: Sendable, Equatable {
    public static let prefixPaddingSeconds = 0.3
    public static let silenceSeconds = 0.3
    public static let speechLevel = TurnAudioAudit.alwaysOnSpeechLikeLevel

    public enum Event: Sendable, Equatable {
        case speechStarted
        case speechStopped
        /// `input_audio_buffer.committed`: what the prefix and the speech held.
        case committed(Data)
    }

    private var prefix: [Data] = []
    private var prefixSeconds = 0.0
    private var speaking = false
    private var quietSeconds = 0.0
    private var buffered = Data()

    public init() {}

    public var isSpeaking: Bool { speaking }

    public mutating func chunk(_ data: Data, level: Double) -> [Event] {
        let seconds = VoiceAudioMath.seconds(forChunkBytes: data.count)
        guard speaking else {
            prefix.append(data)
            prefixSeconds += seconds
            while prefixSeconds - VoiceAudioMath.seconds(forChunkBytes: prefix[0].count) >= Self.prefixPaddingSeconds {
                prefixSeconds -= VoiceAudioMath.seconds(forChunkBytes: prefix[0].count)
                prefix.removeFirst()
            }
            guard level >= Self.speechLevel else { return [] }
            speaking = true
            quietSeconds = 0
            buffered = prefix.reduce(into: Data()) { $0.append($1) }
            prefix = []
            prefixSeconds = 0
            return [.speechStarted]
        }
        buffered.append(data)
        if level >= Self.speechLevel {
            quietSeconds = 0
            return []
        }
        quietSeconds += seconds
        guard quietSeconds >= Self.silenceSeconds else { return [] }
        speaking = false
        quietSeconds = 0
        defer { buffered = Data() }
        return [.speechStopped, .committed(buffered)]
    }

    public mutating func reset() {
        self = LocalVoiceActivityDetector()
    }
}

/// The always-on turn: speech start, 220 ms confirmation, barge-in, commit gates and the settle after a response.
public struct HandsFreeTurnMachine: Sendable, Equatable {
    public static let confirmationSeconds = 0.220
    public static let settleSeconds = 0.65
    public static let settleSecondsTrusted = 0.15

    public enum DiscardReason: String, Sendable, Equatable {
        case silentCommit = "silent always-on commit"
        case outputEcho = "always-on output echo commit"
        case selfOrPostResponse = "always-on own or after-reply audio"
        case noSpeechStart = "always-on commit with no speech_start"
    }

    public enum Effect: Sendable, Equatable {
        case log(String)
        case scheduleConfirmation(after: TimeInterval, sequence: Int)
        /// `cancelForConfirmedSpeech`: bump the transcript generation, cancel or stop local, truncate, stop the sink.
        case cancelResponseForConfirmedSpeech
        /// The barge-in failed: the voice state may return to responding.
        case bargeInRejected
        case listening
        case discardCommit(DiscardReason)
        /// Mark the turn, attach the screen and notes, send the words to the brain.
        case submitTurn(Data)
    }

    public private(set) var sequence = 0
    public private(set) var speechStartedAt: TimeInterval?
    public private(set) var suppressSpeechUntil: TimeInterval?
    public private(set) var suppressCurrentTurn = false
    public private(set) var startedDuringOutput = false
    public private(set) var audit = TurnAudioAudit()

    public init() {}

    public mutating func chunk(_ data: Data, level: Double, now: TimeInterval) {
        audit.add(chunkBytes: data.count, level: level, at: now)
    }

    public mutating func speechStarted(now: TimeInterval, outputIsActive: Bool) -> [Effect] {
        sequence += 1
        speechStartedAt = now
        if let until = suppressSpeechUntil, now < until {
            let remaining = Int((until - now) * 1000)
            suppressCurrentTurn = true
            return [.log("ignored while the reply settles remainingMs=\(remaining)")]
        }
        suppressCurrentTurn = false
        startedDuringOutput = outputIsActive
        audit.reset()
        return [.scheduleConfirmation(after: Self.confirmationSeconds, sequence: sequence)]
    }

    /// 220 ms later. During output the barge-in gate decides, otherwise the normal gate.
    public mutating func confirm(
        sequence confirmed: Int, echo: EchoCancellationState, secondsSinceResponseFirstAudio: TimeInterval?
    ) -> [Effect] {
        guard confirmed == sequence, !suppressCurrentTurn else { return [] }
        let passed =
            startedDuringOutput
            ? VoiceCommitGates.alwaysOnBargeIn(
                audit, echoCancellationTrusted: echo.isTrusted,
                secondsSinceResponseFirstAudio: secondsSinceResponseFirstAudio)
            : VoiceCommitGates.alwaysOnNormal(audit)
        guard passed else {
            guard startedDuringOutput else { return [] }
            suppressCurrentTurn = true
            speechStartedAt = nil
            return [.bargeInRejected]
        }
        return startedDuringOutput ? [.cancelResponseForConfirmedSpeech, .listening] : [.listening]
    }

    /// `input_audio_buffer.committed`: gate again. A failed commit is dropped and speech is suppressed through the
    /// settle.
    public mutating func commit(
        _ audio: Data, now: TimeInterval, echo: EchoCancellationState, secondsSinceResponseFirstAudio: TimeInterval?
    ) -> [Effect] {
        defer {
            speechStartedAt = nil
            suppressCurrentTurn = false
            audit.reset()
        }
        let settle = echo.isTrusted ? Self.settleSecondsTrusted : Self.settleSeconds
        func discard(_ reason: DiscardReason) -> [Effect] {
            suppressSpeechUntil = now + settle
            return [.discardCommit(reason)]
        }
        guard speechStartedAt != nil || suppressCurrentTurn else { return discard(.noSpeechStart) }
        if suppressCurrentTurn { return discard(.selfOrPostResponse) }
        if startedDuringOutput {
            guard
                VoiceCommitGates.alwaysOnBargeIn(
                    audit, echoCancellationTrusted: echo.isTrusted,
                    secondsSinceResponseFirstAudio: secondsSinceResponseFirstAudio)
            else { return discard(.outputEcho) }
        } else {
            guard VoiceCommitGates.alwaysOnNormal(audit) else { return discard(.silentCommit) }
        }
        return [.submitTurn(audio)]
    }

    /// A response finished. The settle window starts.
    public mutating func responseFinished(now: TimeInterval, echo: EchoCancellationState) {
        suppressSpeechUntil = now + (echo.isTrusted ? Self.settleSecondsTrusted : Self.settleSeconds)
    }
}

/// The verdict for an audio topology, kept 14 days.
public enum DuplexVerdict: String, Sendable, Equatable, Codable {
    case promoted, zombie
}

public struct DuplexTopologyVerdicts: Sendable, Equatable, Codable {
    public static let lifetimeSeconds: TimeInterval = 1_209_600  // 14 days

    public struct Entry: Sendable, Equatable, Codable {
        public var verdict: DuplexVerdict
        public var recordedAt: TimeInterval
    }

    public private(set) var entries: [String: Entry] = [:]

    public init() {}

    /// From the default input and output devices.
    public static func fingerprint(defaultInput: String?, defaultOutput: String?) -> String {
        "\(defaultInput ?? "no_default_input")|\(defaultOutput ?? "no_default_output")"
    }

    public func verdict(for fingerprint: String, now: TimeInterval) -> DuplexVerdict? {
        guard let entry = entries[fingerprint], now - entry.recordedAt < Self.lifetimeSeconds else { return nil }
        return entry.verdict
    }

    public mutating func record(_ verdict: DuplexVerdict, for fingerprint: String, now: TimeInterval) {
        entries[fingerprint] = Entry(verdict: verdict, recordedAt: now)
    }
}

/// The echo-cancelled duplex upgrade's timing and decisions. The engine itself is `AVDuplexEngineBackend`.
public struct DuplexUpgradeMachine: Sendable, Equatable {
    public static let attemptBudget = 3
    public static let delayCachedPromoted = 0.8
    public static let delayUncached = 4.0
    public static let lullPollSeconds = 0.25
    public static let lullQuietSeconds = 1.5
    public static let proofSeconds = 1.8
    public static let proofPollSeconds = 0.1
    public static let watchSeconds = 5.0
    public static let deviceDebounceSeconds = 0.5
    public static let heldRecheckSeconds = 1.5

    public enum ProbeDecision: Sendable, Equatable {
        case skipBudgetExhausted
        case skipZombie
        case scheduleProbe(after: TimeInterval)
    }

    public enum ProofResult: Sendable, Equatable {
        case keepWaiting
        case deaf(reason: String)
        case proven
    }

    public enum WatchResult: Sendable, Equatable {
        case healthy
        case demote(reason: String)
    }

    public private(set) var attempts = 0

    public init() {}

    public mutating func decide(cached: DuplexVerdict?) -> ProbeDecision {
        guard attempts < Self.attemptBudget else { return .skipBudgetExhausted }
        if cached == .zombie { return .skipZombie }
        attempts += 1
        return .scheduleProbe(after: cached == .promoted ? Self.delayCachedPromoted : Self.delayUncached)
    }

    public mutating func resetSession() {
        attempts = 0
    }

    /// No speech for 1.5 s, no response in flight, nothing playing.
    public static func isLull(
        secondsSinceSpeech: TimeInterval?, isResponseInFlight: Bool, isOutputPlaying: Bool
    ) -> Bool {
        guard !isResponseInFlight, !isOutputPlaying else { return false }
        return (secondsSinceSpeech ?? .infinity) >= lullQuietSeconds
    }

    /// Up to 1.8 s: audible proves it. At the deadline, no chunks or only zeros mean the engine is deaf.
    public static func proof(elapsed: TimeInterval, chunkCount: Int, sawNonZero: Bool) -> ProofResult {
        if chunkCount > 0, sawNonZero { return .proven }
        guard elapsed >= proofSeconds else { return .keepWaiting }
        return .deaf(reason: chunkCount == 0 ? "deaf_at_start_no_chunks" : "deaf_at_start_all_zeros")
    }

    /// Every 5 s once promoted.
    public static func watch(chunksSinceLastCheck: Int, sawNonZeroSinceLastCheck: Bool) -> WatchResult {
        if chunksSinceLastCheck == 0 { return .demote(reason: "capture_stalled") }
        return sawNonZeroSinceLastCheck ? .healthy : .demote(reason: "capture_went_all_zeros")
    }
}

/// Server VAD's settings, kept for reference and for the session note. `create_response` and `interrupt_response` stay
/// false: nothing here answers by itself.
public struct VoiceActivitySettings: Sendable, Equatable {
    public var threshold: Double
    public var prefixPaddingMilliseconds = 300
    public var silenceDurationMilliseconds = 300
    public var noiseReduction: String

    public init(echoCancellationTrusted: Bool, echoCancellationActive: Bool) {
        threshold = echoCancellationTrusted ? 0.5 : 0.72
        noiseReduction = echoCancellationActive ? "near_field" : "far_field"
    }
}
