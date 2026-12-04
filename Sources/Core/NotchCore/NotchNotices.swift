import CoreGraphics
import Foundation

/// What the expanded notice template draws.
public struct NotchNoticeContent: Hashable, Sendable {
    public var glyph: String
    public var smallLine: String
    public var largeLine: String
    public var accessibilityLabel: String
    public var actionTitle: String?
    public var actionHelp: String?

    public static func dictionaryLearned(word: String) -> NotchNoticeContent {
        NotchNoticeContent(
            glyph: "text.book.closed.fill",
            smallLine: "Added to your dictionary",
            largeLine: "“\(word)”",
            accessibilityLabel: "Added \(word) to your dictionary",
            actionTitle: "Remove",
            actionHelp: "Take this word out of your dictionary"
        )
    }

    /// Drawn order is title small, subtitle large: the reverse of what the field names suggest.
    public static func microphoneTrouble(_ notice: MicrophoneTroubleNotice) -> NotchNoticeContent {
        NotchNoticeContent(
            glyph: notice.showsMicrophoneSettingsAction ? "mic.slash.fill" : "mic.fill",
            smallLine: notice.title,
            largeLine: notice.subtitle,
            accessibilityLabel: "\(notice.title). \(notice.subtitle)",
            actionTitle: notice.showsMicrophoneSettingsAction ? "Mic settings" : nil,
            actionHelp: notice.showsMicrophoneSettingsAction ? "Open microphone settings" : nil
        )
    }
}

public extension MicrophoneTroubleNotice {
    static func notSendingAudio(device: String) -> MicrophoneTroubleNotice {
        MicrophoneTroubleNotice(
            title: "\(device) isn't sending audio",
            subtitle: "No sound is reaching HeyHelpii from your mic",
            showsMicrophoneSettingsAction: true
        )
    }

    static func stoppedSendingAudio(device: String) -> MicrophoneTroubleNotice {
        MicrophoneTroubleNotice(
            title: "\(device) stopped sending audio",
            subtitle: "Now using your Mac's built-in mic",
            showsMicrophoneSettingsAction: false
        )
    }
}

public enum NotchNotices {
    public static let clipboardTitle = "Copied to your clipboard"
    public static let clipboardSubtitle = "Press ⌘V to paste"
    public static let clipboardLifetime: TimeInterval = 6
    public static let dictionaryLifetime: TimeInterval = 6
    public static let microphoneLifetime: TimeInterval = 8

    public static let dictating = "Dictating"
    public static let dictatingHandsFree = "Dictating (hands-free)"
    public static let transcribing = "Transcribing"
    public static let dictationFailed = "Dictation failed. Try again"
    public static let dictationFailedClearDelay: TimeInterval = 2.5

    /// Trim; an empty word publishes nothing.
    public static func learnableWord(_ word: String) -> String? {
        let trimmed = word.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    public static func templateTopPadding(top: CGFloat) -> CGFloat { max(0, top + 4) }

    /// Where the close button sits on a hardware notch.
    public static func closeTopPadding(top: CGFloat, isClipboard: Bool) -> CGFloat? {
        if top > 1 { return 2 }
        return isClipboard ? 8 : nil
    }

    public static func handoffCopy(for event: NotchLiveEvent) -> (title: String, subtitle: String, fallbackGlyph: String)? {
        switch event {
        case .handoffQueued(let count):
            (count == 1 ? "Region queued" : "\(count) regions queued", "Pick text or voice to send.", "rectangle.stack.badge.plus")
        case .handoffSent(let name):
            ("Sent", "Pasted into \(name).", "paperplane.fill")
        default:
            nil
        }
    }

    /// Rounds to nearest, then whole-minute division.
    public static func meetingStatus(startsAt: Date, now: Date) -> String {
        let seconds = Int(startsAt.timeIntervalSince(now).rounded())
        if seconds > 0 {
            return String(format: "Starting in %d:%02d", seconds / 60, seconds % 60)
        }
        let minutes = -seconds / 60
        if minutes < 1 { return "Starting now" }
        if minutes < 60 { return "Started \(minutes)m ago" }
        return "Started \(minutes / 60)h \(minutes % 60)m ago"
    }

    public static func meetingHasEnded(startsAt: Date, endsAt: Date?, now: Date) -> Bool {
        now > (endsAt ?? startsAt.addingTimeInterval(3600))
    }

    public static func morningSuggestionsHeadline(count: Int) -> String {
        count == 1 ? "1 thing I could do for you today" : "\(count) things I could do for you today"
    }
}

public enum NotchUseCaseMarquee {
    public static let maskLocations: [Double] = [0, 0.055, 0.945, 1]

    public static func period(rowWidth: CGFloat) -> Double { max(22, rowWidth / 14) }

    public static func copies(viewWidth: CGFloat, rowWidth: CGFloat, groupSpacing: CGFloat) -> Int {
        guard rowWidth > 1 else { return 1 }
        return Int(ceil((viewWidth + rowWidth + groupSpacing) / rowWidth))
    }
}

/// The card's ring reads the remaining time against 10.
public struct NotchMutedReplyCountdown: Equatable, Sendable {
    public static let lifetime: TimeInterval = 10
    public static let step: TimeInterval = 0.1

    public private(set) var remaining: TimeInterval = NotchMutedReplyCountdown.lifetime

    public init() {}

    /// One step; true when the notice should go.
    public mutating func tick(isHovered: Bool) -> Bool {
        guard !isHovered else { return false }
        remaining = max(0, remaining - Self.step)
        return remaining <= 0
    }

    public var progress: Double { remaining / Self.lifetime }
}

/// `HelpiiNotchUpdates` queue and timer.
public struct HelpiiNotchUpdates: Equatable, Sendable {
    public static let doneLifetime: TimeInterval = 12
    public static let tickInterval: TimeInterval = 0.1

    public enum TickResult: Equatable, Sendable {
        case none
        case published(TimeInterval)
        /// Analytics `auto_closed`; the card was dismissed, call `advance` on the next main hop.
        case autoClosed
    }

    public private(set) var current: HelpiiNotchUpdateSummary?
    public private(set) var waiting: [HelpiiNotchUpdateSummary] = []
    public private(set) var remaining: TimeInterval?
    private var lastTickAt: Date?
    public var isShowing = false
    public var isHovered = false

    public init() {}

    public var hasTimer: Bool { lastTickAt != nil }

    public mutating func present(_ update: HelpiiNotchUpdateSummary, now: Date) {
        waiting.removeAll { $0.railKey == update.railKey }
        if current == nil || current?.railKey == update.railKey {
            setCurrent(update, now: now)
        } else {
            waiting.append(update)
        }
    }

    public mutating func removeWaiting(railKey: String) {
        waiting.removeAll { $0.railKey == railKey }
    }

    /// `done` runs a 12 s timer; `needsYou` and `failed` have none.
    private mutating func setCurrent(_ update: HelpiiNotchUpdateSummary?, now: Date) {
        current = update
        if update?.kind == .done {
            remaining = Self.doneLifetime
            lastTickAt = now
        } else {
            remaining = nil
            lastTickAt = nil
        }
    }

    /// Hover and hidden time advance `lastTickAt` without charging, so resuming does not jump.
    public mutating func tick(now: Date) -> TickResult {
        let elapsed = now.timeIntervalSince(lastTickAt ?? now)
        lastTickAt = now
        guard isShowing, !isHovered, let value = remaining else { return .none }
        let next = value - elapsed
        if next > 0 {
            remaining = next
            return .published(next)
        }
        dismissCurrent(now: now)
        return .autoClosed
    }

    public mutating func dismissCurrent(now: Date) {
        setCurrent(nil, now: now)
    }

    public mutating func advance(now: Date) {
        guard current == nil, !waiting.isEmpty else { return }
        setCurrent(waiting.removeFirst(), now: now)
    }

    public mutating func reset(now: Date) {
        waiting.removeAll()
        setCurrent(nil, now: now)
    }
}
