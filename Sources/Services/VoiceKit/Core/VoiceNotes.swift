import Foundation

public enum VoiceAnnouncement {
    /// `[helpii update] <text>`, the user message of `injectAnnouncement`.
    public static func message(_ text: String) -> String { "[helpii update] \(text)" }

    /// The turn is sent with no tools, as `tool_choice: none` does.
    public static let approximateInstructions =
        "Say this in one or two short natural sentences. Don't read it word for word, mention no ids, and add no new facts."
}

/// The `[Current time]` system note, at most once every 600 s.
public struct CurrentTimeNoteGate: Sendable, Equatable {
    public static let intervalSeconds: TimeInterval = 600
    public static let prefix = "[Current time]"

    private var lastSentAt: TimeInterval?

    public init() {}

    public mutating func shouldSend(now: TimeInterval) -> Bool {
        if let lastSentAt, now - lastSentAt < Self.intervalSeconds { return false }
        lastSentAt = now
        return true
    }
}

/// Screens on a full-voice turn: none in drawing mode, otherwise JPEG re-encoded to a long edge of 768 for one screen
/// and 640 for two or more.
public enum VoiceScreenAttachment {
    public static let oneScreenLongEdge = 768
    public static let manyScreensLongEdge = 640

    public static func longEdge(screenCount: Int, drawingMode: Bool) -> Int? {
        guard screenCount > 0, !drawingMode else { return nil }
        return screenCount == 1 ? oneScreenLongEdge : manyScreensLongEdge
    }
}
