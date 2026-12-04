import Foundation

/// Strip copy and label rules that do not need a view.
public enum NotchActivityLabels {
    public static let agentFallbackTitle = "Agent working"

    /// Trim, then under 26 characters unchanged, otherwise the first 24 plus an ellipsis.
    public static func normalizedTitle(_ title: String) -> String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 26 else { return trimmed }
        return String(trimmed.prefix(24)) + "…"
    }

    /// Custom goes through the normalizer; `Always on` replaces `Listening` under always-on voice.
    public static func label(for phase: NotchActivityPhase, isAlwaysOnVoiceModeEnabled: Bool) -> String {
        switch phase {
        case .custom(let label):
            normalizedTitle(label)
        case .agentMulti:
            "Agents"
        case .dictation(let label, _):
            label
        case .listening:
            isAlwaysOnVoiceModeEnabled ? "Always on" : "Listening"
        case .thinking:
            "Thinking"
        case .speaking:
            "Speaking"
        case .docked:
            "HeyHelpii is docked"
        }
    }

    public static func hidesLabel(for phase: NotchActivityPhase, showAgentLabels: Bool, runningTaskCount: Int) -> Bool {
        guard !showAgentLabels else { return false }
        switch phase {
        case .custom: return runningTaskCount > 0
        case .agentMulti: return true
        default: return false
        }
    }
}

/// Title rotation for the multi-agent strip.
public struct NotchMultiAgentRotation: Equatable, Sendable {
    public static let interval: TimeInterval = 5.0
    /// Added to the layer path's sleep at.
    public static let wakeSlack: TimeInterval = 0.002

    public private(set) var cursorIndex = 0
    public private(set) var lastAdvancedAtElapsedTime: TimeInterval = 0

    public init() {}

    /// Returns true when the cursor advanced; the view wraps this in `timingCurve(0.23, 1, 0.32, 1, duration: 0.34)`.
    @discardableResult
    public mutating func advanceIfDue(elapsed: TimeInterval, count: Int) -> Bool {
        guard count > 1, elapsed - lastAdvancedAtElapsedTime >= Self.interval else { return false }
        lastAdvancedAtElapsedTime = elapsed
        cursorIndex += 1
        return true
    }

    /// Clamp the cursor when the running count changes. A count of 0 or less leaves it alone.
    public mutating func reindex(count: Int) {
        guard count > 0 else { return }
        cursorIndex %= count
    }

    /// How long the layer path's loop sleeps before its next pass.
    public func sleepInterval(elapsed: TimeInterval) -> TimeInterval {
        max(0, Self.interval - (elapsed - lastAdvancedAtElapsedTime)) + Self.wakeSlack
    }
}
