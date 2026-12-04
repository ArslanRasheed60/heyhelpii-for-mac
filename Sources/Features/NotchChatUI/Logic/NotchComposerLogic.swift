import CoreGraphics
import Foundation

public enum NotchTextComposerContext: Hashable, Sendable {
    case notchTakeover
    case textResponseFollowUp
}

/// Takeover composer metrics and formulas.
public enum NotchTextComposerMetrics {
    public static let actionButton: CGFloat = 24
    public static let maxAttachmentCount = 10
    public static let rowSpacing: CGFloat = 10
    public static let leadingPadding: CGFloat = 12
    public static let trailingPadding: CGFloat = 8
    public static let verticalPadding: CGFloat = 8
    public static let cornerRadius: CGFloat = 14
    public static let outerMargin: CGFloat = 8
    public static let minimumInputWidth: CGFloat = 220
    public static let fallbackSurfaceWidth: CGFloat = 376
    public static let thumb: CGFloat = 40
    public static let thumbBorder: CGFloat = 3
    public static let maxVisibleLines = 8
    public static let followUpPillHeight: CGFloat = 22
    public static let stripHeight: CGFloat = 46
    public static let capNoticeDuration: TimeInterval = 2.5
    public static let widthProbeThreshold: CGFloat = 0.5
    public static let thumbnailMaxSide: CGFloat = 120

    public static func surfaceWidth(availableWidth: CGFloat?, measured: CGFloat) -> CGFloat {
        if let availableWidth, availableWidth > 0 { return availableWidth - outerMargin * 2 }
        return measured > 0 ? measured : fallbackSurfaceWidth - outerMargin * 2
    }

    public static func chrome(attachVisible: Bool) -> CGFloat {
        let actions: CGFloat = attachVisible ? 2 : 1
        return leadingPadding + trailingPadding + (actionButton + rowSpacing) * actions
    }

    public static func inputWidth(surfaceWidth: CGFloat, attachVisible: Bool) -> CGFloat {
        max(minimumInputWidth, surfaceWidth - chrome(attachVisible: attachVisible))
    }

    public static func inputHeight(lines: Int, lineHeight: CGFloat) -> CGFloat {
        CGFloat(min(max(lines, 1), maxVisibleLines)) * lineHeight + 6
    }

    public static func extraLines(_ lines: Int) -> Int { max(0, lines - 1) }

    /// Empty is `nil` and counts as one line.
    public static func measuredText(for draft: String) -> String? {
        if draft.isEmpty { return nil }
        return draft.hasSuffix("\n") ? draft + " " : draft
    }

    public static func placeholder(context: NotchTextComposerContext, isAgentFollowUp: Bool) -> String {
        switch context {
        case .textResponseFollowUp: "ask a follow-up…"
        case .notchTakeover: isAgentFollowUp ? "follow up with agent…" : "ask HeyHelpii…"
        }
    }

    /// First active job's trimmed display name, else `this agent`.
    public static func agentFollowUpTarget(firstActiveJobName: String?) -> String {
        let trimmed = firstActiveJobName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? "this agent" : trimmed
    }

    /// Also required sign-in.
    public static func attachVisible(tutorialLocked: Bool) -> Bool { !tutorialLocked }

    public static func attachHelp(isFull: Bool) -> String { isFull ? "Up to \(maxAttachmentCount) files" : "Attach files" }
}

/// Draft text and attachments shared by both composers.
public struct NotchComposerDraft: Equatable, Sendable {
    public var text: String
    public private(set) var attachments: [URL]

    public init(text: String = "", attachments: [URL] = []) {
        self.text = text
        self.attachments = Array(attachments.prefix(NotchTextComposerMetrics.maxAttachmentCount))
    }

    public var isFull: Bool { attachments.count >= NotchTextComposerMetrics.maxAttachmentCount }
    public var trimmedText: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    public var canSend: Bool { !trimmedText.isEmpty || !attachments.isEmpty }
    public var hasContent: Bool { !text.isEmpty || !attachments.isEmpty }

    /// Takes the prefix that fits. Returns true when something did not fit, which shows the cap notice.
    @discardableResult
    public mutating func add(_ urls: [URL]) -> Bool {
        let room = max(0, NotchTextComposerMetrics.maxAttachmentCount - attachments.count)
        attachments.append(contentsOf: urls.prefix(room))
        return urls.count > room
    }

    public mutating func remove(_ url: URL) { attachments.removeAll { $0 == url } }

    public mutating func clear() {
        text = ""
        attachments = []
    }

    /// Missing files are dropped when a saved draft comes back.
    public mutating func filterMissingFiles(exists: (URL) -> Bool) { attachments = attachments.filter(exists) }
}

/// A notice that hides after a delay; re-triggering extends it through a generation counter.
public struct NotchCapNoticeState: Equatable, Sendable {
    public private(set) var isVisible = false
    public private(set) var generation = 0

    public init() {}

    public mutating func trigger() -> Int {
        generation += 1
        isVisible = true
        return generation
    }

    public mutating func expire(generation expired: Int) {
        if expired == generation { isVisible = false }
    }
}

/// `NotchTextInputFocusBridge` timing and the chat composer's.
public enum NotchFocusTiming {
    public static let takeoverRetries: [TimeInterval] = [0.05, 0.15, 0.3]
    public static let gentleInterval: TimeInterval = 1.0
    public static let gentleAttempts = 12
    public static let firstAppearDelay: TimeInterval = 0.2
    public static let dragTypeClearInterval: TimeInterval = 0.2
    /// The chat composer's timings live on `NotchChatComposerModel`: `focusRequestDelays` and `caretToEndDelays`.
}

/// Stops forcing focus once another app became active after a failed attempt.
public struct NotchFocusRetryState: Equatable, Sendable {
    public private(set) var gentleAttemptsUsed = 0
    public private(set) var userMovedAwayAfterFailedFocus = false
    public private(set) var isFocused = false

    public init() {}

    public mutating func noteFocused() { isFocused = true }

    public mutating func noteOtherAppActivated() {
        if !isFocused { userMovedAwayAfterFailedFocus = true }
    }

    public var mayForceFocus: Bool { !isFocused && !userMovedAwayAfterFailedFocus }

    /// One gentle tick. True when an attempt should run now.
    public mutating func takeGentleAttempt() -> Bool {
        guard mayForceFocus, gentleAttemptsUsed < NotchFocusTiming.gentleAttempts else { return false }
        gentleAttemptsUsed += 1
        return true
    }
}

/// Chat composer formulas.
public enum NotchChatComposerMetrics {
    public static let baseReservedHeight: CGFloat = 64
    public static let capsuleMinHeight: CGFloat = 42
    public static let rowMinHeight: CGFloat = 30
    /// The Read aloud switch in the chat's text row.
    public static let readAloudDiameter: CGFloat = 30
    public static let stripHeight: CGFloat = 50

    public static func extraHeight(measured: CGFloat) -> CGFloat { max(0, measured - baseReservedHeight) }

    /// Changed only when the difference exceeds 0.5.
    public static func shouldPublish(extraHeight: CGFloat, current: CGFloat) -> Bool { abs(extraHeight - current) > 0.5 }

    public static func verticalCentering(lineHeight: CGFloat) -> CGFloat { max(0, (rowMinHeight - lineHeight.rounded()) / 2) }

    public static func placeholder(isFollowUp: Bool) -> String { isFollowUp ? "Follow up…" : "Ask HeyHelpii…" }

    public static func isEmphasized(isFocused: Bool, draft: NotchComposerDraft, isDropTargeting: Bool) -> Bool {
        isFocused || draft.hasContent || isDropTargeting
    }

    public static func fillWhite(isEmphasized: Bool) -> Double { isEmphasized ? 0.16 : 0.12 }
}

public enum NotchVoicePlate {
    public enum VoiceState: Hashable, Sendable {
        case idle, listening, thinking, speaking
    }

    public static func title(_ state: VoiceState, shortcut: String) -> String {
        switch state {
        case .idle: "Hold \(shortcut.lowercased()) to talk"
        case .listening: "Listening… release to send"
        case .thinking: "Thinking…"
        case .speaking: "Speaking…"
        }
    }

    public static func help(shortcut: String, hasEntry: Bool) -> String {
        hasEntry ? "Hold \(shortcut) to follow up" : "Hold \(shortcut) to talk to HeyHelpii"
    }

    public static func accessibilityLabel(hasEntry: Bool) -> String { hasEntry ? "Follow up by voice" : "Talk to HeyHelpii" }
    public static func accessibilityHint(shortcut: String) -> String { "Hold \(shortcut) to talk. Release to send." }
}

public enum NotchChatSessionOpenVia: Int, Sendable {
    case doubleControl, composerClick, chatTab, fileDrag, fileDrop, send
}
