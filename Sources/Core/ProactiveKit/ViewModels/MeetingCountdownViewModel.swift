import Foundation

public struct MeetingCountdownViewModel: Equatable, Sendable {
    public var event: UpcomingCalendarEvent

    public init(event: UpcomingCalendarEvent) {
        self.event = event
    }

    public var title: String { event.title }

    public func statusLabel(now: Date) -> String {
        MeetingCountdownPolicy.countdownLabel(startsAt: event.startsAt, now: now)
    }

    public var accessibilityLabel: String { "Meeting starting soon: \(event.title)" }

    public var primaryAction: UpcomingMeetingPrimaryActionKind? { MeetingCountdownPolicy.primaryAction(for: event) }

    public var primaryURL: URL? { MeetingCountdownPolicy.primaryURL(for: event) }

    /// `Get directions` for the directions action. The join and open buttons draw a glyph rather than text.
    public var primaryActionTitle: String? { primaryAction == .directions ? "Get directions" : nil }

    public let dismissTitle = "Dismiss"

    /// `meetingCountdown` row of the notch size table: `max(440, closedW+210)` by `top+10+34+16`.
    public static func notchSize(closedWidth: Double, topInset: Double) -> (width: Double, height: Double) {
        (max(440, closedWidth + 210), topInset + 10 + 34 + 16)
    }
}
