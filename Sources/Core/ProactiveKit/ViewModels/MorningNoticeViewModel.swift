import Foundation

/// Data for the morning notch surface.
public struct MorningNoticeViewModel: Equatable, Sendable {
    public struct Action: Equatable, Sendable {
        public var title: String
        public var symbol: String?
        public var help: String

        public init(title: String, symbol: String?, help: String) {
            self.title = title
            self.symbol = symbol
            self.help = help
        }
    }

    public var noticeID: UUID
    public var taskCount: Int
    public var hasPaperToday: Bool
    public var headline: String?
    public var headlineLine: String?
    public var remainingSeconds: TimeInterval

    public init(noticeID: UUID, taskCount: Int, hasPaperToday: Bool, headline: String?, headlineLine: String?, remainingSeconds: TimeInterval) {
        self.noticeID = noticeID
        self.taskCount = taskCount
        self.hasPaperToday = hasPaperToday
        self.headline = headline
        self.headlineLine = headlineLine
        self.remainingSeconds = remainingSeconds
    }

    public var title: String {
        taskCount == 1 ? "1 thing I could do for you today" : "\(taskCount) things I could do for you today"
    }

    public let subtitle = "Choose what I should handle."

    private static let closesHelp = "You'll find today's ideas in Suggestions"

    public var primaryAction: Action {
        hasPaperToday
            ? Action(title: "Read it", symbol: "newspaper.fill", help: "Show this morning's paper")
            : Action(title: "Show me", symbol: "lightbulb.fill", help: "Open Suggestions")
    }

    public var secondaryAction: Action {
        Action(title: hasPaperToday ? "Not now" : "Dismiss", symbol: nil, help: Self.closesHelp)
    }

    /// `morningSuggestions` row of the notch size table. notch-shell.md.
    public func notchSize(closedWidth: Double, topInset: Double) -> (width: Double, height: Double) {
        hasPaperToday
            ? (max(540, closedWidth + 220), topInset + 130)
            : (max(440, closedWidth + 220), topInset + 92)
    }

    /// Content frame in the notch.
    public static let contentSize = (width: 260.0, height: 94.0)
}
