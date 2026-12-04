import Combine
import Foundation

@MainActor
public final class UpcomingMeetingsController: ObservableObject {
    @Published public private(set) var events: [UpcomingCalendarEvent] = []
    @Published public private(set) var activeEvent: UpcomingCalendarEvent?
    @Published public private(set) var isConnected = false

    private let clock: ProactiveClock
    private let flags: ProactiveFlags
    private let appState: ProactiveAppStateProviding
    private let provider: UpcomingCalendarProviding
    private let sound: ProactiveSoundPlaying
    private let events_: ProactiveEventSink

    private var announcedKeys: Set<String> = []
    private var lastRefreshAt: Date?
    private var lastFailureAt: Date?
    private var isRefreshing = false
    private var authGeneration = 0
    private var schedulerTask: Task<Void, Never>?
    private var refreshTask: Task<Void, Never>?

    public init(
        clock: ProactiveClock,
        flags: ProactiveFlags,
        appState: ProactiveAppStateProviding,
        provider: UpcomingCalendarProviding,
        sound: ProactiveSoundPlaying,
        events: ProactiveEventSink = SilentProactiveEventSink()
    ) {
        self.clock = clock
        self.flags = flags
        self.appState = appState
        self.provider = provider
        self.sound = sound
        events_ = events
    }

    deinit {
        schedulerTask?.cancel()
        refreshTask?.cancel()
    }

    // MARK: Scheduler

    /// One main actor task, a 15 s sleep, then the tick.
    public func start() {
        guard schedulerTask == nil else { return }
        let clock = clock
        schedulerTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                self.schedulerTick()
                do {
                    try await clock.sleep(seconds: ProactiveConstants.meetingTickInterval)
                } catch {
                    return
                }
            }
        }
    }

    public func stop() {
        schedulerTask?.cancel()
        schedulerTask = nil
        refreshTask?.cancel()
        refreshTask = nil
        isRefreshing = false
    }

    /// Signed in and enabled refreshes and ticks; otherwise everything clears.
    public func schedulerTick() {
        guard flags.upcomingMeetingsEnabled, appState.snapshot.isSignedIn else {
            clear()
            return
        }
        refresh(force: false)
        countdownTick()
    }

    /// A changed account generation makes any in-flight fetch stale.
    public func clear() {
        authGeneration += 1
        events = []
        activeEvent = nil
        isConnected = false
        lastRefreshAt = nil
        lastFailureAt = nil
        isRefreshing = false
        refreshTask?.cancel()
        refreshTask = nil
    }

    // MARK: Refresh

    public func refresh(force: Bool) {
        guard flags.upcomingMeetingsEnabled, appState.snapshot.isSignedIn else {
            clear()
            return
        }
        let now = clock.now
        let interval = MeetingCountdownPolicy.refreshInterval(
            forced: force,
            hasPreviousRefresh: lastRefreshAt != nil,
            backendConnected: isConnected
        )
        if let last = lastRefreshAt, now.timeIntervalSince(last) < interval { return }
        if let failed = lastFailureAt, now.timeIntervalSince(failed) < ProactiveConstants.calendarFailureCooldown { return }
        guard !isRefreshing else { return }
        isRefreshing = true

        let generation = authGeneration
        let provider = provider
        refreshTask = Task { [weak self] in
            do {
                let result = try await provider.fetchUpcomingEvents(now: now)
                self?.refreshFinished(result, generation: generation)
            } catch {
                self?.refreshFailed(generation: generation)
            }
        }
    }

    /// Suspends until an in-flight refresh ends. For tests and for the morning paper, which reads today's calendar.
    public func waitForRefresh() async {
        await refreshTask?.value
    }

    private func refreshFinished(_ result: UpcomingCalendarFetchResult, generation: Int) {
        guard generation == authGeneration else { return }
        let now = clock.now
        isRefreshing = false
        lastRefreshAt = now
        lastFailureAt = nil
        isConnected = result.connected
        events = result.connected ? MeetingCountdownPolicy.normalized(result.events, now: now) : []
    }

    private func refreshFailed(generation: Int) {
        guard generation == authGeneration else { return }
        isRefreshing = false
        lastFailureAt = clock.now
    }

    // MARK: Tick

    public func countdownTick() {
        let now = clock.now
        if let active = activeEvent, MeetingCountdownPolicy.hasEnded(active, now: now) {
            recordDismissal(active, reason: "meeting_ended", now: now)
            activeEvent = nil
        }
        if let active = activeEvent {
            if let current = events.first(where: { $0.id == active.id }) {
                if current != active { activeEvent = current }
            } else {
                recordDismissal(active, reason: "removed_from_schedule", now: now)
                activeEvent = nil
            }
        }
        guard activeEvent == nil else { return }
        let app = appState.snapshot
        guard app.onboardingComplete, app.corePermissionsGranted else { return }
        guard let next = events.first(where: { MeetingCountdownPolicy.isEligible($0, announced: announcedKeys, now: now) }) else { return }
        announcedKeys.insert(MeetingCountdownPolicy.announcementKey(for: next))
        activeEvent = next
        sound.play(.connectionQuestion, volume: ProactiveConstants.meetingChimeVolume)
        events_.record("meeting_countdown_presented", properties: properties(for: next, now: now))
    }

    private func properties(for event: UpcomingCalendarEvent, now: Date) -> [String: String] {
        [
            "action_kind": MeetingCountdownPolicy.primaryAction(for: event)?.rawValue ?? "none",
            "seconds_until_start": String(Int(event.startsAt.timeIntervalSince(now))),
        ]
    }

    private func recordDismissal(_ event: UpcomingCalendarEvent, reason: String, now: Date) {
        var values = properties(for: event, now: now)
        values["reason"] = reason
        events_.record("meeting_countdown_dismissed", properties: values)
    }

    // MARK: Actions

    /// Returns the URL for the app to open, and closes the countdown.
    public func tapPrimaryAction(source: String = "notch") -> URL? {
        guard let active = activeEvent, let url = MeetingCountdownPolicy.primaryURL(for: active) else { return nil }
        var values = properties(for: active, now: clock.now)
        values["source"] = source
        events_.record("meeting_countdown_action_clicked", properties: values)
        activeEvent = nil
        return url
    }

    /// The announced key stays, so it does not come back.
    public func dismiss() {
        guard let active = activeEvent else { return }
        recordDismissal(active, reason: "closed_by_user", now: clock.now)
        activeEvent = nil
    }

    public var viewModel: MeetingCountdownViewModel? {
        activeEvent.map { MeetingCountdownViewModel(event: $0) }
    }
}

/// Meeting URL from free text, for the EventKit provider.
public enum MeetingLinkExtractor {
    public static func meetingURL(in texts: [String?]) -> URL? {
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return nil }
        for text in texts.compactMap({ $0 }) {
            let range = NSRange(text.startIndex..., in: text)
            for match in detector.matches(in: text, range: range) {
                if let url = match.url, MeetingCountdownPolicy.isConferencingLink(url) { return url }
            }
        }
        return nil
    }
}
