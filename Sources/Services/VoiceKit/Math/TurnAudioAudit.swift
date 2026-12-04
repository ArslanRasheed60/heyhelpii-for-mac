import Foundation

/// The per-turn accumulators behind every commit gate.
public struct TurnAudioAudit: Sendable, Equatable {
    public static let speechLikeLevel = 0.045
    public static let alwaysOnSpeechLikeLevel = 0.075
    public static let bargeInSpeechLikeLevel = 0.22

    public var capturedSeconds = 0.0
    public var speechLikeSeconds = 0.0
    public var alwaysOnSpeechLikeSeconds = 0.0
    public var bargeInSpeechLikeSeconds = 0.0
    public var peakLevel = 0.0
    public var lastSpeechLikeCaptureAt: TimeInterval?
    public var nonSilentChunkCount = 0
    /// Bytes handed on or queued this turn, which is what "any audio" means in the gates.
    public var audioBytes = 0

    public init() {}

    public var hasAnyAudio: Bool { audioBytes > 0 }

    public mutating func add(chunkBytes: Int, level: Double, at now: TimeInterval) {
        let seconds = VoiceAudioMath.seconds(forChunkBytes: chunkBytes)
        audioBytes += chunkBytes
        capturedSeconds += seconds
        if level >= Self.speechLikeLevel { speechLikeSeconds += seconds }
        if level >= Self.alwaysOnSpeechLikeLevel {
            alwaysOnSpeechLikeSeconds += seconds
            lastSpeechLikeCaptureAt = now
        }
        if level >= Self.bargeInSpeechLikeLevel { bargeInSpeechLikeSeconds += seconds }
        peakLevel = max(peakLevel, level)
        if level > 0 { nonSilentChunkCount += 1 }
    }

    public mutating func add(chunk: Data, at now: TimeInterval) {
        guard let level = VoiceAudioMath.level(pcm16: chunk) else { return }
        add(chunkBytes: chunk.count, level: level, at: now)
    }

    public mutating func reset() {
        self = TurnAudioAudit()
    }
}

public enum VoiceCommitGates {
    public static let holdSpeechSeconds = 0.16
    public static let holdSpeechPeak = 0.16
    public static let alwaysOnSpeechSeconds = 0.28
    public static let alwaysOnPeak = 0.22
    public static let bargeInSeconds = 0.20
    public static let bargeInPeak = 0.22
    public static let recentFirstAudioWindow = 0.7

    /// Hold has speech (push to talk).
    public static func holdHasSpeech(_ audit: TurnAudioAudit) -> Bool {
        audit.hasAnyAudio && (audit.speechLikeSeconds >= holdSpeechSeconds || audit.peakLevel >= holdSpeechPeak)
    }

    /// Dead air: no audio at all, or a peak that never rose above zero.
    public static func isDeadAir(_ audit: TurnAudioAudit) -> Bool {
        !audit.hasAnyAudio || audit.peakLevel <= 0
    }

    public static func alwaysOnNormal(_ audit: TurnAudioAudit) -> Bool {
        audit.hasAnyAudio && (audit.alwaysOnSpeechLikeSeconds >= alwaysOnSpeechSeconds || audit.peakLevel >= alwaysOnPeak)
    }

    /// With trusted echo cancellation and no fresh response audio, barge-in uses the normal gate.
    public static func alwaysOnBargeIn(
        _ audit: TurnAudioAudit, echoCancellationTrusted: Bool, secondsSinceResponseFirstAudio: TimeInterval?
    ) -> Bool {
        guard audit.hasAnyAudio else { return false }
        let firstAudioIsRecent = secondsSinceResponseFirstAudio.map { $0 < recentFirstAudioWindow } ?? false
        if echoCancellationTrusted && !firstAudioIsRecent {
            return alwaysOnNormal(audit)
        }
        return audit.bargeInSpeechLikeSeconds >= bargeInSeconds && audit.peakLevel >= bargeInPeak
    }
}

public struct EchoCancellationState: Sendable, Equatable {
    public var isActive = false
    public var hasDuplexEngine = false
    public var lastObservedOutputTransport: String?

    public init(isActive: Bool = false, hasDuplexEngine: Bool = false, lastObservedOutputTransport: String? = nil) {
        self.isActive = isActive
        self.hasDuplexEngine = hasDuplexEngine
        self.lastObservedOutputTransport = lastObservedOutputTransport
    }

    public var isTrusted: Bool {
        isActive && hasDuplexEngine && lastObservedOutputTransport == "built_in"
    }

    /// The `aec=` word.
    public var snapshotWord: String {
        guard isActive else { return "upgrading" }
        return isTrusted ? "trusted" : "untrusted_route"
    }
}
