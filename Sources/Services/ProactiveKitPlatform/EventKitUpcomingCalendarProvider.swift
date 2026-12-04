import EventKit
import Foundation
import ProactiveKit

/// Reading never prompts: without access it reports not connected. `requestAccessIfNeeded()` is separate: only the
/// person turning the row on asks.
public final class EventKitUpcomingCalendarProvider: UpcomingCalendarProviding, @unchecked Sendable {
    /// The countdown only needs the next 75 s and the paper reads today, so a day ahead covers both.
    public static let defaultLookAhead: TimeInterval = 86400
    /// A meeting that started up to this long ago can still be ongoing; matches the default meeting length.
    public static let lookBehind: TimeInterval = ProactiveConstants.defaultMeetingLength

    private let store = EKEventStore()

    public init() {}

    public var hasAccess: Bool {
        EKEventStore.authorizationStatus(for: .event) == .fullAccess
    }

    /// Shows the system prompt.
    public func requestAccess() async throws -> Bool {
        try await store.requestFullAccessToEvents()
    }

    /// Here the Developer row is the one place that asks.
    public func requestAccessIfNeeded() async {
        guard EKEventStore.authorizationStatus(for: .event) == .notDetermined else { return }
        _ = try? await requestAccess()
    }

    public func fetchUpcomingEvents(now: Date) async throws -> UpcomingCalendarFetchResult {
        guard hasAccess else { return UpcomingCalendarFetchResult(connected: false, events: []) }
        let predicate = store.predicateForEvents(
            withStart: now.addingTimeInterval(-Self.lookBehind),
            end: now.addingTimeInterval(Self.defaultLookAhead),
            calendars: nil
        )
        let events = store.events(matching: predicate).map { event in
            UpcomingCalendarEvent(
                id: event.calendarItemIdentifier,
                title: event.title ?? "",
                startsAt: event.startDate,
                endsAt: event.endDate,
                isAllDay: event.isAllDay,
                meetingURL: MeetingLinkExtractor.meetingURL(in: [event.url?.absoluteString, event.location, event.notes]) ?? event.url,
                location: event.location,
                htmlLink: nil
            )
        }
        return UpcomingCalendarFetchResult(connected: true, events: events)
    }
}
