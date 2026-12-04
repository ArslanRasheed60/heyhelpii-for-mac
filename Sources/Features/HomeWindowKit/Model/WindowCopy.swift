import Foundation

public enum HeyHelpiiWindowCopy {
    public static let windowTitle = "HeyHelpii"
    public static let yourChat = "Your chat"
    public static let answering = "Answering…"
    public static let hideSidebar = "Hide sidebar"
    public static let showSidebar = "Show sidebar"
    public static let close = "Close"
    public static let minimize = "Minimize"
    public static let enterFullScreen = "Enter full screen"
    public static let exitFullScreen = "Exit full screen"
    public static let back = "Back"
    public static let backToChats = "Back to chats"
    public static let settings = "Settings"
    public static let account = "Account"
    public static let yourAccount = "Your account"
    public static let openInWindow = "Open in a window"
    public static let dragToResize = "Drag to resize"
    public static let dropToAttach = "Drop to attach"
    public static let noAgentsTitle = "No agents yet"
    public static let noAgentsBody = "Agent work shows up here."
    public static let chatGone = "This chat is gone."
    public static let working = "Working"
    public static let stopTask = "Stop this task"
    public static let recents = "Recents"
    public static let earlier = "Earlier"
    public static let showEarlierChats = "Show earlier chats"
    public static let hideEarlierChats = "Hide earlier chats"
    public static let openInItsApp = "Open in its app"
    public static let showInFinder = "Show in Finder"
    public static let closeEsc = "Close (esc)"
    public static let loadingDocument = "Loading document…"
    public static let documentFailed = "This document couldn’t be loaded."
    public static let attachFiles = "Attach files"
    public static let send = "Send"
    public static let earlierMessages = "Earlier messages"
    public static let emptyThread = "No messages yet"
    public static let jumpToNewest = "Jump to the newest message"
    public static let monthlyUsage = "Monthly usage"
    public static let agentMessages = "AGENT MESSAGES"
    public static let voiceMessages = "VOICE MESSAGES"
    public static let unlimited = "Unlimited"
    public static let unlimitedVoice = "Unlimited voice messages."

    public static func placeholder(name: String) -> String { "Message \(name)…" }
    public static func talkChip(key: String) -> String { "Hold \(key) to talk" }
    public static func talkHelp(key: String) -> String { "Hold \(key) over this window to talk" }
}

public enum HeyHelpiiWindowFormat {
    /// `%dh %02dm`, `Nm Ss`, `Ss`.
    public static func duration(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds))
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let rest = total % 60
        if hours > 0 { return String(format: "%dh %02dm", hours, minutes) }
        if minutes > 0 { return "\(minutes)m \(rest)s" }
        return "\(rest)s"
    }

    /// Date separator text. Returns the two styled parts.
    public static func dateSeparator(_ date: Date, now: Date, calendar: Calendar, locale: Locale = .current) -> (day: String, time: String) {
        var style = Date.FormatStyle(date: .omitted, time: .shortened)
        style.locale = locale
        style.calendar = calendar
        style.timeZone = calendar.timeZone
        let time = " at " + date.formatted(style)
        if calendar.isDate(date, inSameDayAs: now) { return ("Today", time) }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: yesterday) {
            return ("Yesterday", time)
        }
        var dayStyle = Date.FormatStyle().weekday(.abbreviated).month(.abbreviated).day()
        dayStyle.locale = locale
        dayStyle.calendar = calendar
        dayStyle.timeZone = calendar.timeZone
        return (date.formatted(dayStyle), time)
    }

    /// Split on space, `@` or `.`, first two, uppercased; `?` when empty.
    public static func initials(name: String?) -> String {
        let parts = (name ?? "").split { $0 == " " || $0 == "@" || $0 == "." }
        let letters = parts.prefix(2).compactMap(\.first).map(String.init).joined().uppercased()
        return letters.isEmpty ? "?" : letters
    }
}

/// Monthly usage, for the ring and card. Plans are excluded by decision, so the app passes this only when it has a
/// local count to show; the row hides the ring otherwise.
public struct HeyHelpiiWindowUsage: Equatable, Sendable {
    public var agentUsed: Int
    public var agentLimit: Int
    public var voiceUsed: Int
    public var voiceLimit: Int
    public var isVoiceUnlimited: Bool
    public var resetsPhrase: String
    public static let defaultNearLimitFraction = 0.9
    public static let minimumArcFraction = 0.03

    public init(agentUsed: Int, agentLimit: Int, voiceUsed: Int, voiceLimit: Int, isVoiceUnlimited: Bool, resetsPhrase: String) {
        self.agentUsed = agentUsed
        self.agentLimit = agentLimit
        self.voiceUsed = voiceUsed
        self.voiceLimit = voiceLimit
        self.isVoiceUnlimited = isVoiceUnlimited
        self.resetsPhrase = resetsPhrase
    }

    public var agentFraction: Double { Self.fraction(agentUsed, agentLimit) }
    public var voiceFraction: Double { isVoiceUnlimited ? 0 : Self.fraction(voiceUsed, voiceLimit) }
    public var ringFraction: Double { max(agentFraction, voiceFraction) }
    public var arcFraction: Double { max(Self.minimumArcFraction, ringFraction) }
    public var isNearLimit: Bool { ringFraction >= Self.defaultNearLimitFraction }

    public var accessibilityValue: String {
        let agent = "\(agentUsed) of \(agentLimit) agent messages. "
        return agent + (isVoiceUnlimited ? HeyHelpiiWindowCopy.unlimitedVoice : "\(voiceUsed) of \(voiceLimit) voice messages.")
    }

    private static func fraction(_ used: Int, _ limit: Int) -> Double {
        limit > 0 ? min(1, Double(used) / Double(limit)) : 0
    }
}
