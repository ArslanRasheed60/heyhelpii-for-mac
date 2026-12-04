import Foundation
import os

/// Where diagnostics and analytics go. Nothing in this package logs transcripts' audio, keys or account data.
public struct VoiceTelemetry: Sendable {
    public var log: @Sendable (String) -> Void
    public var event: @Sendable (_ name: String, _ properties: [String: String]) -> Void

    public init(
        log: @escaping @Sendable (String) -> Void,
        event: @escaping @Sendable (String, [String: String]) -> Void = { _, _ in }
    ) {
        self.log = log
        self.event = event
    }

    public static let silent = VoiceTelemetry(log: { _ in })

    public static let system: VoiceTelemetry = {
        let logger = Logger(subsystem: "com.devfamz.helpii", category: "voice")
        return VoiceTelemetry(log: { message in logger.log("\(message, privacy: .public)") })
    }()
}

public enum VoiceAnalyticsEvent {
    public static let micCaptureRebuild = "realtime/mic_capture_rebuild"
    public static let micCaptureRebuildFailed = "mic_capture_rebuild_failed"
    public static let micCaptureRebuildGaveUp = "mic_capture_rebuild_gave_up"
    public static let micCaptureRuntimeError = "mic_capture_runtime_error"
    public static let micCaptureFailoverToBuiltIn = "mic_capture_failover_to_built_in"
    public static let micCaptureIrrecoverable = "mic_capture_irrecoverable"
    public static let micCaptureDeadAirTurn = "mic_capture_dead_air_turn"
    public static let mouthSilentSocket = "one_brain/mouth_silent_socket"
    public static let mouthDroppedBetweenLines = "mouth_dropped_between_lines"
    /// The system synthesizer's stand-in for `one_brain/gemini_mouth_line_failed`.
    public static let mouthLineFailed = "one_brain/mouth_line_failed"
    /// The system synthesizer's stand-in for `gemini_mouth_line_cut_off`.
    public static let mouthLineCutOff = "mouth_line_cut_off"
    public static let oneBrainTurnTiming = "one_brain_turn_timing"
    public static let legacyCaptureDead = "legacy_capture_dead"
}
