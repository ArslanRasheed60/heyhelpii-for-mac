import Foundation

public enum UpcomingMeetingPrimaryActionKind: String, Codable, Sendable {
    case join
    case open
    case directions
}

/// `UpcomingCalendarEvent`, as the EventKit provider fills it.
public struct UpcomingCalendarEvent: Identifiable, Equatable, Sendable, Codable {
    public var id: String
    public var title: String
    public var startsAt: Date
    public var endsAt: Date?
    public var isAllDay: Bool
    public var meetingURL: URL?
    public var location: String?
    public var htmlLink: URL?

    public init(
        id: String,
        title: String,
        startsAt: Date,
        endsAt: Date? = nil,
        isAllDay: Bool = false,
        meetingURL: URL? = nil,
        location: String? = nil,
        htmlLink: URL? = nil
    ) {
        self.id = id
        self.title = title
        self.startsAt = startsAt
        self.endsAt = endsAt
        self.isAllDay = isAllDay
        self.meetingURL = meetingURL
        self.location = location
        self.htmlLink = htmlLink
    }

    enum CodingKeys: String, CodingKey {
        case id, title
        case startsAt = "starts_at"
        case endsAt = "ends_at"
        case isAllDay = "is_all_day"
        case meetingURL = "meeting_url"
        case location
        case htmlLink = "html_link"
    }
}

public enum MeetingCountdownPolicy {
    /// Seconds print as Swift's `Double` description of `timeIntervalSince1970`.
    public static func announcementKey(for event: UpcomingCalendarEvent) -> String {
        "\(event.id)|\(event.startsAt.timeIntervalSince1970)"
    }

    /// End of a meeting: `endsAt ?? startsAt + 3600`.
    public static func effectiveEnd(of event: UpcomingCalendarEvent) -> Date {
        event.endsAt ?? event.startsAt.addingTimeInterval(ProactiveConstants.defaultMeetingLength)
    }

    /// Not all-day, `startsAt <= now`, end later than now.
    public static func isOngoing(_ event: UpcomingCalendarEvent, now: Date) -> Bool {
        !event.isAllDay && event.startsAt <= now && effectiveEnd(of: event) > now
    }

    /// Not all-day, not announced, within the 75 s lead, and either upcoming or ongoing.
    public static func isEligible(_ event: UpcomingCalendarEvent, announced: Set<String>, now: Date) -> Bool {
        guard !event.isAllDay, !announced.contains(announcementKey(for: event)) else { return false }
        let secondsUntilStart = event.startsAt.timeIntervalSince(now)
        guard secondsUntilStart <= ProactiveConstants.meetingLead else { return false }
        return secondsUntilStart > 0 || isOngoing(event, now: now)
    }

    /// A shown meeting that is over.
    public static func hasEnded(_ event: UpcomingCalendarEvent, now: Date) -> Bool {
        now > event.startsAt && !isOngoing(event, now: now)
    }

    /// Whether the link is on a known conferencing service (Google Meet, Zoom, Microsoft Teams).
    public static func isConferencingLink(_ url: URL?) -> Bool {
        guard let host = url?.host?.lowercased() else { return false }
        if host == "meet.google.com" { return true }
        if host == "zoom.us" || host.hasSuffix(".zoom.us") || host == "zoom.com" || host.hasSuffix(".zoom.com") { return true }
        return host == "teams.microsoft.com" || host == "teams.live.com"
    }

    /// Maps search for a non-empty location.
    public static func directionsURL(for event: UpcomingCalendarEvent) -> URL? {
        guard let location = event.location, !location.isEmpty,
              var components = URLComponents(string: "https://www.google.com/maps/search/") else { return nil }
        components.queryItems = [URLQueryItem(name: "api", value: "1"), URLQueryItem(name: "query", value: location)]
        return components.url
    }

    /// The meeting URL, else directions.
    public static func primaryURL(for event: UpcomingCalendarEvent) -> URL? {
        event.meetingURL ?? directionsURL(for: event)
    }

    /// Branch read during implementation: a meeting URL on a known conferencing host is `join`, any other meeting URL
    /// is `open`, a location without a URL is `directions`, nothing else has an action.
    public static func primaryAction(for event: UpcomingCalendarEvent) -> UpcomingMeetingPrimaryActionKind? {
        if event.meetingURL != nil {
            return isConferencingLink(event.meetingURL) ? .join : .open
        }
        return directionsURL(for: event) != nil ? .directions : nil
    }

    /// Seconds round to nearest, away from zero.
    public static func countdownLabel(startsAt: Date, now: Date) -> String {
        let seconds = Int(startsAt.timeIntervalSince(now).rounded(.toNearestOrAwayFromZero))
        if seconds > 0 {
            return String(format: "Starting in %d:%02d", seconds / 60, seconds % 60)
        }
        let elapsedMinutes = -seconds / 60
        if elapsedMinutes < 1 { return "Starting now" }
        if elapsedMinutes < 60 { return "Started \(elapsedMinutes)m ago" }
        return "Started \(elapsedMinutes / 60)h \(elapsedMinutes % 60)m ago"
    }

    /// Refresh gate of. Returns the minimum gap to require since the last refresh.
    public static func refreshInterval(forced: Bool, hasPreviousRefresh: Bool, backendConnected: Bool) -> TimeInterval {
        if forced { return ProactiveConstants.calendarRefreshForced }
        if hasPreviousRefresh, !backendConnected { return ProactiveConstants.calendarRefreshNotConnected }
        return ProactiveConstants.calendarRefreshNormal
    }

    public static func normalized(_ events: [UpcomingCalendarEvent], now: Date) -> [UpcomingCalendarEvent] {
        events
            .filter { effectiveEnd(of: $0) >= now }
            .sorted { $0.startsAt < $1.startsAt }
    }
}
