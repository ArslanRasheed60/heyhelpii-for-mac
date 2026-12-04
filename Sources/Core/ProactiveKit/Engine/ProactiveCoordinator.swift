import Foundation

/// What the app hands the coordinator.
public struct ProactiveServices {
    public var appState: ProactiveAppStateProviding
    public var idle: ProactiveIdleTimeProviding
    public var sound: ProactiveSoundPlaying
    public var jobs: ProactiveJobLaunching
    public var voice: ProactiveVoiceLane
    public var navigation: ProactiveNavigating
    public var sweepContext: ProactiveSweepContextProviding
    public var sweepBackend: ProactiveSweepBackend
    public var catalog: LearningSkillCatalogProviding
    public var frontmost: FrontmostAppContextProviding
    public var calendar: UpcomingCalendarProviding
    public var greetingPresenter: MorningGreetingPresenting
    public var network: RoutineNetworkStatusProviding
    public var display: RoutineDisplayStateProviding
    public var keepAwake: RoutineKeepAwakeControlling

    public init(
        appState: ProactiveAppStateProviding,
        idle: ProactiveIdleTimeProviding,
        sound: ProactiveSoundPlaying,
        jobs: ProactiveJobLaunching,
        voice: ProactiveVoiceLane,
        navigation: ProactiveNavigating,
        sweepContext: ProactiveSweepContextProviding,
        sweepBackend: ProactiveSweepBackend,
        catalog: LearningSkillCatalogProviding,
        frontmost: FrontmostAppContextProviding,
        calendar: UpcomingCalendarProviding,
        greetingPresenter: MorningGreetingPresenting,
        network: RoutineNetworkStatusProviding,
        display: RoutineDisplayStateProviding,
        keepAwake: RoutineKeepAwakeControlling
    ) {
        self.appState = appState
        self.idle = idle
        self.sound = sound
        self.jobs = jobs
        self.voice = voice
        self.navigation = navigation
        self.sweepContext = sweepContext
        self.sweepBackend = sweepBackend
        self.catalog = catalog
        self.frontmost = frontmost
        self.calendar = calendar
        self.greetingPresenter = greetingPresenter
        self.network = network
        self.display = display
        self.keepAwake = keepAwake
    }
}

/// Owns the controllers and wires them as `CompanionManager` does.
@MainActor
public final class ProactiveCoordinator {
    public let flags: ProactiveFlags
    public let routines: HelpiiRoutinesController
    public let suggestions: ProactiveSuggestionsController
    public let invitation: MorningInvitationController
    public let brief: GoodMorningBriefController
    public let sweep: ProactiveSweepController
    public let greeting: MorningGreetingController
    public let meetings: UpcomingMeetingsController
    public let appTips: FrontmostAppTipsController

    private let services: ProactiveServices
    private let store: ProactiveKeyValueStore
    private let clock: ProactiveClock

    public init(
        services: ProactiveServices,
        store: ProactiveKeyValueStore,
        researchFileURL: URL,
        clock: ProactiveClock = SystemProactiveClock(),
        calendar: Calendar = .autoupdatingCurrent,
        random: ProactiveRandomSource = SystemProactiveRandomSource(),
        events: ProactiveEventSink = SilentProactiveEventSink()
    ) {
        self.services = services
        self.store = store
        self.clock = clock
        let flags = ProactiveFlags(store: store)
        self.flags = flags

        let routines = HelpiiRoutinesController(
            store: store,
            clock: clock,
            calendar: calendar,
            appState: services.appState,
            jobs: services.jobs,
            network: services.network,
            display: services.display,
            keepAwake: services.keepAwake,
            events: events
        )
        let suggestions = ProactiveSuggestionsController(
            store: store,
            clock: clock,
            jobs: services.jobs,
            voice: services.voice,
            routines: routines,
            events: events
        )
        let invitation = MorningInvitationController(
            store: store,
            clock: clock,
            calendar: calendar,
            flags: flags,
            appState: services.appState,
            idle: services.idle,
            sound: services.sound,
            voice: services.voice,
            events: events
        )
        let brief = GoodMorningBriefController(
            fileURL: researchFileURL,
            clock: clock,
            calendar: calendar,
            flags: flags,
            appState: services.appState,
            backend: services.sweepBackend,
            voice: services.voice,
            events: events
        )
        let sweep = ProactiveSweepController(
            store: store,
            clock: clock,
            calendar: calendar,
            flags: flags,
            appState: services.appState,
            idle: services.idle,
            backend: services.sweepBackend,
            context: services.sweepContext,
            routines: { [weak routines] in routines?.routines ?? [] },
            suggestions: suggestions,
            events: events
        )
        let greeting = MorningGreetingController(
            store: store,
            clock: clock,
            calendar: calendar,
            random: random,
            appState: services.appState,
            idle: services.idle,
            presenter: services.greetingPresenter,
            events: events
        )
        let meetings = UpcomingMeetingsController(
            clock: clock,
            flags: flags,
            appState: services.appState,
            provider: services.calendar,
            sound: services.sound,
            events: events
        )
        let appTips = FrontmostAppTipsController(
            store: store,
            clock: clock,
            appState: services.appState,
            frontmost: services.frontmost,
            catalog: services.catalog,
            sound: services.sound,
            events: events
        )

        self.routines = routines
        self.suggestions = suggestions
        self.invitation = invitation
        self.brief = brief
        self.sweep = sweep
        self.greeting = greeting
        self.meetings = meetings
        self.appTips = appTips

        suggestions.onCardsChanged = { [weak invitation] in invitation?.cardsDidChange() }
        suggestions.onMorningCardsPresented = { [weak invitation] cards in invitation?.arm(cards: cards) }

        invitation.cardsProvider = { [weak suggestions] in suggestions?.cards ?? [] }
        invitation.sweepStartedAtProvider = { [weak sweep] in sweep?.morningSweepStartedAt }
        invitation.postOnboardingQuiet = { [weak sweep] now in sweep?.postOnboardingQuiet(now: now) ?? false }
        invitation.hasPaperToday = { [weak brief] in brief?.hasPaperToday ?? false }
        invitation.headlineProvider = { [weak brief] in (brief?.notchHeadline, brief?.notchHeadlineLine) }
        invitation.foldNotch = { [weak navigation = services.navigation] in navigation?.foldNotchAway() }
        invitation.playPaper = { [weak brief] source in brief?.play(source: source) }

        sweep.isResting = { [weak invitation] now in invitation?.isResting(now: now) ?? false }
        sweep.rebuildNotice = { [weak invitation] reason in invitation?.rebuild(reason: reason) }
        sweep.readsForMorningPaper = { [weak brief] reason in brief?.readsForMorningPaper(reason: reason) ?? false }
        sweep.saveResearch = { [weak brief] status in brief?.saveResearch(from: status) }

        brief.cardsProvider = { [weak suggestions] in suggestions?.cards ?? [] }
        brief.calendarEventsProvider = { [weak meetings] in meetings?.events ?? [] }

        greeting.onTriggerPassed = { [weak sweep] in sweep?.slotCheck() }
    }

    // MARK: Startup

    /// Order: frontmost-app monitor, proactive setup, greeting, meeting scheduler, routines.
    public func start() {
        appTips.start()
        proactiveSetup()
        greeting.start()
        brief.refresh()
        meetings.start()
        routines.arm()
    }

    public func proactiveSetup() {
        let app = services.appState.snapshot
        if app.isSignedIn { suggestions.loadPersistedCards() }
        guard flags.suggestionsOn else {
            stopProactive(clearingSignedOutState: false)
            return
        }
        guard app.isSignedIn else {
            stopProactive(clearingSignedOutState: true)
            return
        }
        sweep.restoreAfterLaunch()
        invitation.rebuild(reason: "rebuilt from today's cards")
        sweep.startSlotTimer()
    }

    /// Stop slots and clear the notice; with `true` also drop the last fetch date. Cards stay either way unless signed
    /// out, where the storage key goes too.
    private func stopProactive(clearingSignedOutState: Bool) {
        sweep.stopSlotTimer()
        invitation.clearNotice()
        if clearingSignedOutState {
            suggestions.resetCardsAndHistoryKeepingHistory()
        }
    }

    /// `NSWorkspaceDidWakeNotification`. Each part keeps its own rule.
    public func handleDidWake() {
        sweep.handleWake()
        greeting.handleWake()
        routines.handleDidWake()
    }

    public func handleWillSleep() {
        routines.handleWillSleep()
    }

    public func handleScreensDidWake() {
        routines.handleScreensDidWake()
    }

    public func stop() {
        appTips.stop(clearingActive: false)
        sweep.stopSlotTimer()
        greeting.stop()
        meetings.stop()
        routines.disarm()
        invitation.clearNotice()
    }
}
