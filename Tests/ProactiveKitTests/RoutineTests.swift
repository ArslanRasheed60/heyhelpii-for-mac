import Foundation
import Testing
@testable import ProactiveKit

@Suite struct RoutineModelTests {
    let now = at(2026, 3, 7, 9) // a Saturday

    func routine(minutes: Double = 60, nextRun: Date? = nil, minuteOfDay: Int? = nil, weekday: Int? = nil, weekdays: [Int]? = nil, failures: Int? = nil, paused: Bool = false) -> HelpiiRoutine {
        HelpiiRoutine(id: "r", title: "News", taskPrompt: "Read news", intervalSeconds: minutes * 60, createdAt: now, isPaused: paused, nextRunAt: nextRun ?? now, consecutiveFailedRunCount: failures, scheduledMinuteOfDay: minuteOfDay, scheduledWeekday: weekday, scheduledWeekdays: weekdays)
    }

    @Test func dueNeedsUnpausedAndNextRunReached() {
        #expect(routine().isDue(now: now))
        #expect(!routine(nextRun: now.addingTimeInterval(1)).isDue(now: now))
        #expect(!routine(paused: true).isDue(now: now))
    }

    @Test func timeOfDayOnlyForDailyAndWeekly() {
        #expect(routine(minutes: 1440, minuteOfDay: 540).isTimeOfDaySchedule)
        #expect(routine(minutes: 10080, minuteOfDay: 540).isTimeOfDaySchedule)
        #expect(!routine(minutes: 60, minuteOfDay: 540).isTimeOfDaySchedule)
        #expect(!routine(minutes: 1440).isTimeOfDaySchedule)
        #expect(routine(minutes: 60, minuteOfDay: 540).calendarOccurrence(after: now, calendar: utc) == nil)
    }

    @Test func dailyOccurrence() {
        let daily = routine(minutes: 1440, minuteOfDay: 10 * 60 + 30)
        #expect(daily.nextRun(after: now, calendar: utc) == at(2026, 3, 7, 10, 30))
        #expect(daily.nextRun(after: at(2026, 3, 7, 11), calendar: utc) == at(2026, 3, 8, 10, 30))
    }

    @Test func weeklyOccurrenceUsesScheduledOrCurrentWeekday() {
        // Weekday 2 is Monday.
        #expect(routine(minutes: 10080, minuteOfDay: 540, weekday: 2).nextRun(after: now, calendar: utc) == at(2026, 3, 9, 9))
        // No weekday: the current one. 09:00 today is not after 09:00, so a week on.
        #expect(routine(minutes: 10080, minuteOfDay: 540).nextRun(after: now, calendar: utc) == at(2026, 3, 14, 9))
    }

    @Test func selectedDaysTakeTheEarliest() {
        let chosen = routine(minutes: 1440, minuteOfDay: 480, weekdays: [4, 2])
        #expect(chosen.nextRun(after: now, calendar: utc) == at(2026, 3, 9, 8))
        // All seven days means no selection.
        #expect(routine(minutes: 1440, minuteOfDay: 480, weekdays: Array(1...7)).selectedWeekdays == nil)
        #expect(routine(minutes: 1440, minuteOfDay: 480, weekdays: []).selectedWeekdays == nil)
    }

    @Test func intervalFallback() {
        #expect(routine(minutes: 90).nextRun(after: now, calendar: utc) == now.addingTimeInterval(5400))
    }

    @Test func startRecord() {
        var record = routine(failures: 2)
        record.waitingForNetworkSince = now
        record.lastRunSummary = "old"
        record.lastRunFailed = true
        record.pendingRetryAt = now
        let id = UUID()
        record.applyStart(now: now, taskIdentifier: id, calendar: utc)
        #expect(record.waitingForNetworkSince == nil)
        #expect(record.runCount == 1)
        #expect(record.lastRunStartedAt == now)
        #expect(record.lastRunFinishedAt == nil)
        #expect(record.lastRunSummary == nil)
        #expect(!record.lastRunFailed)
        #expect(record.lastRunTaskIdentifier == id)
        #expect(record.pendingRetryAt == nil)
        #expect(record.nextRunAt == now.addingTimeInterval(3600))
        #expect(record.consecutiveFailedRunCount == 2)
    }

    @Test func successClearsFailuresAndTrimsSummary() {
        var record = routine(failures: 2)
        record.pendingRetryAt = now
        let paused = record.applyRunEnd(now: now, summary: "  " + String(repeating: "s", count: 600) + " ", failed: false, retryEligible: true, countsTowardFailures: true, calendar: utc)
        #expect(!paused)
        #expect(record.consecutiveFailedRunCount == 0)
        #expect(record.lastRunSummary?.count == 500)
        #expect(record.pendingRetryAt == nil)
        #expect(record.lastRunFinishedAt == now)
    }

    @Test func failureRetriesThenPausesOnTheThird() {
        var record = routine()
        do { let paused = record.applyRunEnd(now: now, summary: nil, failed: true, retryEligible: true, countsTowardFailures: true, calendar: utc); #expect(!paused) }
        #expect(record.consecutiveFailedRunCount == 1)
        #expect(record.nextRunAt == now.addingTimeInterval(300))
        #expect(record.pendingRetryAt == now.addingTimeInterval(300))
        do { let paused = record.applyRunEnd(now: now, summary: nil, failed: true, retryEligible: true, countsTowardFailures: true, calendar: utc); #expect(!paused) }
        #expect(!record.isPaused)
        do { let paused = record.applyRunEnd(now: now, summary: nil, failed: true, retryEligible: true, countsTowardFailures: true, calendar: utc); #expect(paused) }
        #expect(record.isPaused)
        #expect(record.consecutiveFailedRunCount == 3)
        #expect(record.pendingRetryAt == nil)
    }

    @Test func uncountedFailureRetriesWithoutCounting() {
        var record = routine(failures: 2)
        do { let paused = record.applyRunEnd(now: now, summary: nil, failed: true, retryEligible: true, countsTowardFailures: false, calendar: utc); #expect(!paused) }
        #expect(record.consecutiveFailedRunCount == 2)
        #expect(record.pendingRetryAt == now.addingTimeInterval(300))
    }

    @Test func ineligibleFailureMovesToTheLaterOfNextRuns() {
        var record = routine(nextRun: now.addingTimeInterval(100))
        record.applyRunEnd(now: now, summary: nil, failed: true, retryEligible: false, countsTowardFailures: true, calendar: utc)
        #expect(record.nextRunAt == now.addingTimeInterval(3600))
        #expect(record.pendingRetryAt == nil)
        var later = routine(nextRun: now.addingTimeInterval(7200))
        later.applyRunEnd(now: now, summary: nil, failed: true, retryEligible: false, countsTowardFailures: true, calendar: utc)
        #expect(later.nextRunAt == now.addingTimeInterval(7200))
    }

    @Test func resumeAndScheduleChange() {
        var record = routine(failures: 3, paused: true)
        record.pendingRetryAt = now
        record.applyPaused(false, now: now)
        #expect(!record.isPaused)
        #expect(record.consecutiveFailedRunCount == 0)
        #expect(record.pendingRetryAt == nil)
        #expect(record.nextRunAt == now.addingTimeInterval(60))

        var changed = routine(minutes: 60)
        changed.lastRunStartedAt = now.addingTimeInterval(-3590)
        changed.applyScheduleChange(now: now, calendar: utc)
        #expect(changed.nextRunAt == now.addingTimeInterval(60))
        changed.lastRunStartedAt = now.addingTimeInterval(-1800)
        changed.applyScheduleChange(now: now, calendar: utc)
        #expect(changed.nextRunAt == now.addingTimeInterval(1800))
    }

    @Test func overdueSettleMovesPendingRetryOnlyIfSet() {
        var plain = routine()
        plain.applyOverdueSettle(resume: now.addingTimeInterval(180))
        #expect(plain.nextRunAt == now.addingTimeInterval(180))
        #expect(plain.pendingRetryAt == nil)
        var retrying = routine()
        retrying.pendingRetryAt = now
        retrying.applyOverdueSettle(resume: now.addingTimeInterval(180))
        #expect(retrying.pendingRetryAt == now.addingTimeInterval(180))
    }

    @Test func waitingSinceIsSetOnce() {
        var record = routine()
        record.applyWaitingForNetwork(now: now)
        record.applyWaitingForNetwork(now: now.addingTimeInterval(30))
        #expect(record.waitingForNetworkSince == now)
    }

    @Test func approvedCardRecord() {
        let id = UUID()
        let record = HelpiiRoutine.approvedCardRoutine(title: "T", taskPrompt: "P", everyMinutes: 1, jobID: "j", taskIdentifier: id, now: now)
        #expect(record.intervalSeconds == 120)
        #expect(record.runCount == 1)
        #expect(record.lastRunStartedAt == now)
        #expect(record.lastRunFinishedAt == nil)
        #expect(record.lastRunTaskIdentifier == id)
        #expect(record.nextRunAt == now.addingTimeInterval(120))
    }

    @Test func storedJSONRoundTrips() throws {
        let record = routine(minutes: 1440, minuteOfDay: 540, weekdays: [2, 3])
        #expect(try JSONDecoder().decode(HelpiiRoutine.self, from: JSONEncoder().encode(record)) == record)
    }
}

@Suite struct RoutineTextTests {
    let now = at(2026, 3, 7, 9)

    @Test func intervalLabels() {
        #expect(RoutineCadence.intervalLabel(minutes: 1440) == "Every day")
        #expect(RoutineCadence.intervalLabel(minutes: 2880) == "Every 2 days")
        #expect(RoutineCadence.intervalLabel(minutes: 60) == "Every hour")
        #expect(RoutineCadence.intervalLabel(minutes: 180) == "Every 3 hours")
        #expect(RoutineCadence.intervalLabel(minutes: 45) == "Every 45 min")
    }

    @Test func proseForms() {
        #expect(RoutineCadence.prose(minutes: 1440) == "every day")
        #expect(RoutineCadence.prose(minutes: 4320) == "every 3 days")
        #expect(RoutineCadence.prose(minutes: 60) == "every hour")
        #expect(RoutineCadence.prose(minutes: 120) == "every 2 hours")
        #expect(RoutineCadence.prose(minutes: 45) == "every 45 minutes")
        #expect(RoutineCadence.cardProse(everyMinutes: 1) == "every 2 minutes")
    }

    @Test func calendarLabels() {
        func label(_ minutes: Double, weekday: Int? = nil, weekdays: [Int]? = nil) -> String {
            RoutineCadence.label(for: HelpiiRoutine(title: "t", taskPrompt: "p", intervalSeconds: minutes * 60, createdAt: now, nextRunAt: now, scheduledMinuteOfDay: 540, scheduledWeekday: weekday, scheduledWeekdays: weekdays), calendar: utc)
        }
        #expect(label(1440).hasPrefix("Every day at "))
        #expect(label(10080, weekday: 2).hasPrefix("Every Monday at "))
        #expect(label(1440, weekdays: [2, 3, 4, 5, 6]).hasPrefix("Every weekday at "))
        #expect(label(1440, weekdays: [1, 7]).hasPrefix("Every weekend at "))
        #expect(label(1440, weekdays: [2, 4]).hasPrefix("Every Monday and Wednesday at "))
        #expect(label(60) == "Every hour")
    }

    @Test func markerRoundTripsThroughTheRegex() {
        let text = HelpiiRoutineRunMarker.text(title: "News", runNumber: 4, cadenceLabel: "Every Day", startedAt: now, calendar: utc)
        #expect(text.hasPrefix("[Routine \"News\" run #4, every day, started "))
        #expect(text.hasSuffix("]"))
        #expect(HelpiiRoutineRunMarker.parse(text) == .init(title: "News", runNumber: 4, cadenceLabel: "every day"))
        #expect(HelpiiRoutineRunMarker.parse("[Scheduled routine: x]") == nil)
    }

    @Test func leadingCadenceIsStripped() {
        #expect(RoutineCadence.strippingLeadingCadence(from: "every morning at 9, check the news") == "Check the news")
        #expect(RoutineCadence.strippingLeadingCadence(from: "Daily: send a report") == "Send a report")
        #expect(RoutineCadence.strippingLeadingCadence(from: "Check the news") == "Check the news")
        #expect(RoutineCadence.strippingLeadingCadence(from: "every morning at 9 check my inbox and summarize it") == "Check my inbox and summarize it")
        #expect(RoutineCadence.strippingLeadingCadence(from: "Every day at 9:30am summarize the news") == "Summarize the news")
        #expect(RoutineCadence.strippingLeadingCadence(from: "Daily standup notes for the team") == "Daily standup notes for the team")
        #expect(RoutineCadence.strippingLeadingCadence(from: "Every weekday between 9 and 5 watch my inbox") == "Watch my inbox")
    }

    @Test func runMessageLines() {
        let first = HelpiiRoutine(title: "N", taskPrompt: "Do it", intervalSeconds: 3600, createdAt: now, nextRunAt: now)
        let text = RoutineTexts.runMessage(for: first, runNumber: 1, startedAt: now, calendar: utc)
        #expect(text.contains("Do it"))
        #expect(text.contains(RoutineTexts.firstRun))
        #expect(text.contains(RoutineTexts.postInChat))
        #expect(!text.contains(RoutineTexts.retryAfterFailure))

        var retrying = first
        retrying.lastRunStartedAt = now.addingTimeInterval(-3600)
        retrying.pendingRetryAt = now
        retrying.lastRunFailed = true
        let again = RoutineTexts.runMessage(for: retrying, runNumber: 2, startedAt: now, calendar: utc)
        #expect(!again.contains(RoutineTexts.firstRun))
        #expect(again.contains("This routine repeats; its previous run began "))
        #expect(again.contains(RoutineTexts.retryAfterFailure))
    }

    @Test func waitingLineText() {
        #expect(RoutineTexts.waitingForNetwork(title: "News") == "\"News\" came due while I was offline, so it hasn't started. It'll run once I'm back online.")
    }

    @Test func interruptionTexts() {
        #expect(RoutineTexts.isInterruptionText("The connection dropped while background agent tasks were still running."))
        #expect(RoutineTexts.isInterruptionText("HeyHelpii stopped before the agent task was done."))
        #expect(!RoutineTexts.isInterruptionText("All done"))
        #expect(!RoutineTexts.isInterruptionText(nil))
    }

    @Test func toolRequestParsing() {
        typealias Request = CodexAgentRoutineRequest
        #expect(Request.parse(#"note {"task":"x","every_minutes":60}"#) == .init(action: .create, task: "x", everyMinutes: 60))
        #expect(Request.parse(#"{"task":"x","every_minutes":"90"}"#)?.everyMinutes == 90)
        #expect(Request.parse(#"{"task":"x"}"#) == nil)
        #expect(Request.parse(#"{"action":"update","title":"t"}"#) == nil)
        #expect(Request.parse(#"{"action":"update","title":"t","new_title":"u"}"#)?.newTitle == "u")
        #expect(Request.parse(#"{"action":"pause"}"#) == nil)
        #expect(Request.parse(#"{"action":"explode","title":"t"}"#) == nil)
        #expect(Request.parse("no json") == nil)
    }
}

@MainActor @Suite struct RoutineControllerTests {
    let clock = TestClock(at(2026, 3, 7, 9))
    let store = InMemoryProactiveStore()
    let app = FakeAppState()
    let jobs = FakeJobs()
    let network = FakeNetwork()
    let display = FakeDisplay()
    let keepAwake = FakeKeepAwake()
    let events = RecordingEvents()

    func make(_ routines: [HelpiiRoutine] = []) -> HelpiiRoutinesController {
        store.store(routines, forKey: ProactiveKeys.routines)
        let controller = HelpiiRoutinesController(store: store, clock: clock, calendar: utc, appState: app, jobs: jobs, network: network, display: display, keepAwake: keepAwake, events: events)
        controller.load()
        return controller
    }

    func due(_ id: String = "r", paused: Bool = false) -> HelpiiRoutine {
        HelpiiRoutine(id: id, title: "News", taskPrompt: "Read", intervalSeconds: 3600, createdAt: clock.now, isPaused: paused, nextRunAt: clock.now)
    }

    @Test func dueRoutineLaunchesAndPersists() {
        let controller = make([due()])
        #expect(controller.tick() == .launched(count: 1))
        #expect(jobs.routineRequests.count == 1)
        #expect(jobs.routineRequests[0].runNumber == 1)
        #expect(jobs.routineRequests[0].trigger == .scheduled)
        #expect(jobs.routineRequests[0].statusLine.hasPrefix("Running your routine: News"))
        #expect(controller.routine(id: "r")?.nextRunAt == clock.now.addingTimeInterval(3600))
        let reloaded = store.decoded([HelpiiRoutine].self, forKey: "helpii.starterAgents.routines.v1")
        #expect(reloaded?.first?.runCount == 1)
    }

    @Test func refusedLaunchLeavesTheRecordUntouched() {
        jobs.outcome = .refused
        let controller = make([due()])
        #expect(controller.tick() == .launched(count: 0))
        #expect(controller.routine(id: "r")?.runCount == 0)
        #expect(events.named("routine_launch_refused").count == 1)
    }

    @Test func offlineWaitsAndSaysSoOnce() {
        network.isOnline = false
        let controller = make([due()])
        var lines: [String] = []
        controller.onRoutineChatLine = { _, line in lines.append(line) }
        #expect(controller.tick() == .waitingForNetwork(reason: "offline", count: 1))
        let first = clock.now
        clock.advance(30)
        #expect(controller.tick() == .waitingForNetwork(reason: "offline", count: 1))
        #expect(controller.routine(id: "r")?.waitingForNetworkSince == first)
        #expect(lines == [RoutineTexts.waitingForNetwork(title: "News")])
        #expect(jobs.routineRequests.isEmpty)

        network.isOnline = true
        #expect(controller.tick() == .launched(count: 1))
        #expect(controller.routine(id: "r")?.waitingForNetworkSince == nil)
    }

    @Test func unknownNetworkDoesNotBlock() {
        network.isOnline = nil
        #expect(make([due()]).tick() == .launched(count: 1))
    }

    @Test func darkWakeWaitsThenFullWakeHoldsOneEightyFromFirstAwakeSample() {
        let controller = make([due()])
        controller.handleWillSleep()
        display.isMainDisplayAsleep = true
        #expect(controller.tick() == .waitingForNetwork(reason: "dark wake", count: 1))

        controller.handleScreensDidWake()
        display.isMainDisplayAsleep = false
        #expect(controller.tick() == .holdingForFullWake(count: 1))
        clock.advance(179)
        #expect(controller.tick() == .holdingForFullWake(count: 1))
        clock.advance(1)
        #expect(controller.tick() == .launched(count: 1))
    }

    @Test func settleOverdueMovesOnlyDueRoutinesOnce() {
        let later = HelpiiRoutine(id: "later", title: "L", taskPrompt: "p", intervalSeconds: 3600, createdAt: clock.now, nextRunAt: clock.now.addingTimeInterval(1000))
        let controller = make([due(), due("paused", paused: true), later])
        #expect(controller.settleOverdue() == 1)
        let resume = clock.now.addingTimeInterval(180)
        #expect(controller.resumeNotBefore == resume)
        #expect(controller.routine(id: "r")?.nextRunAt == resume)
        #expect(controller.routine(id: "later")?.nextRunAt == clock.now.addingTimeInterval(1000))
        #expect(controller.tick() == .nothingDue)
    }

    @Test func signedOutDoesNotRun() {
        app.snapshot.isSignedIn = false
        #expect(make([due()]).tick() == .signedOut)
        #expect(jobs.routineRequests.isEmpty)
    }

    @Test func keepAwakeNeedsActiveRoutineAndACPower() {
        let controller = make([due()])
        controller.tick()
        #expect(keepAwake.states.last == true)
        keepAwake.isOnACPower = false
        controller.tick()
        #expect(keepAwake.states.last == false)
        keepAwake.isOnACPower = true
        controller.setPaused(id: "r", true)
        controller.tick()
        #expect(keepAwake.states.last == false)
    }

    @Test func threeFailedRunsPauseAndReport() {
        let controller = make([due()])
        var paused: [String] = []
        controller.onRoutinePaused = { paused.append($0.id) }
        let failed = RoutineRunOutcome(summary: "boom", failed: true)
        controller.runEnded(id: "r", outcome: failed)
        controller.runEnded(id: "r", outcome: failed)
        #expect(paused.isEmpty)
        controller.runEnded(id: "r", outcome: failed)
        #expect(paused == ["r"])
        let record = events.named("routine_paused")[0]
        #expect(record["source"] == "repeated_failures")
        #expect(record["failed_runs_in_a_row"] == "3")
    }

    @Test func runEndFlags() {
        let controller = make([due()])
        controller.runEnded(id: "r", outcome: .init(summary: nil, failed: true, stoppedByUser: true))
        #expect(controller.routine(id: "r")?.pendingRetryAt == nil)
        #expect(controller.routine(id: "r")?.consecutiveFailedRunCount == nil)

        controller.runEnded(id: "r", outcome: .init(summary: nil, failed: true, transientConnectivity: true))
        #expect(controller.routine(id: "r")?.pendingRetryAt != nil)
        #expect(controller.routine(id: "r")?.consecutiveFailedRunCount == nil)

        controller.runEnded(id: "r", outcome: .init(summary: "HeyHelpii stopped before the agent task was done.", failed: true, interrupted: true))
        #expect(controller.routine(id: "r")?.consecutiveFailedRunCount == 1)

        controller.runEnded(id: "r", outcome: .init(summary: "something else", failed: true, interrupted: true))
        #expect(controller.routine(id: "r")?.consecutiveFailedRunCount == 1)
    }

    @Test func lostRunIsRecordedAsFailure() {
        var running = due()
        running.nextRunAt = clock.now.addingTimeInterval(1000)
        running.lastRunStartedAt = clock.now.addingTimeInterval(-10)
        running.lastRunTaskIdentifier = UUID()
        jobs.taskStatus = .missing
        let controller = make([running])
        controller.tick()
        let record = controller.routine(id: "r")
        #expect(record?.lastRunSummary == RoutineTexts.lostResult)
        #expect(record?.lastRunFailed == true)
        #expect(record?.pendingRetryAt == clock.now.addingTimeInterval(300))
    }

    @Test func runningTaskIsLeftAlone() {
        var running = due()
        running.nextRunAt = clock.now.addingTimeInterval(1000)
        running.lastRunStartedAt = clock.now
        running.lastRunTaskIdentifier = UUID()
        let controller = make([running])
        controller.tick()
        #expect(controller.routine(id: "r")?.lastRunFinishedAt == nil)
    }

    @Test func createSetsNextRunAndStripsCadence() {
        let controller = make()
        let created = controller.create(title: "T", taskPrompt: "every day, read mail", intervalSeconds: 3600)
        #expect(created.taskPrompt == "Read mail")
        #expect(created.nextRunAt == clock.now.addingTimeInterval(3600))
        controller.disarm()
    }

    @Test func toolActions() {
        let controller = make([due()])
        #expect(controller.apply(.init(action: .pause, title: "NEWS"))?.isPaused == true)
        #expect(controller.apply(.init(action: .resume, title: "news"))?.nextRunAt == clock.now.addingTimeInterval(60))
        #expect(controller.apply(.init(action: .update, title: "News", newTitle: "Daily"))?.title == "Daily")
        #expect(controller.apply(.init(action: .pause, title: "missing")) == nil)
        #expect(controller.apply(.init(action: .create, title: "Fast", task: "go", everyMinutes: 1))?.intervalSeconds == 120)
        #expect(controller.apply(.init(action: .delete, title: "Daily"))?.id == "r")
        #expect(controller.routine(id: "r") == nil)
        controller.disarm()
    }

    @Test func approvedRegistrationRules() {
        let controller = make()
        let now = clock.now
        #expect(controller.registerApprovedCardRoutine(title: "T", taskPrompt: "  ", everyMinutes: 60, jobID: "j", taskIdentifier: nil, now: now) == nil)
        let first = controller.registerApprovedCardRoutine(title: "T", taskPrompt: "p", everyMinutes: 60, jobID: "j", taskIdentifier: nil, now: now)
        #expect(first?.runCount == 1)
        let second = controller.registerApprovedCardRoutine(title: "T2", taskPrompt: "p", everyMinutes: 60, jobID: "j", taskIdentifier: nil, now: now)
        #expect(controller.routines.map(\.id) == [second?.id])
        #expect(events.named("routine_deleted")[0]["source"] == "suggestion_restarted")
        controller.disarm()
    }

    @Test func armWithoutRoutinesReleasesKeepAwake() {
        let controller = make()
        controller.arm()
        #expect(keepAwake.states == [false])
        #expect(clock.sleeps.isEmpty)
    }
}

@Suite struct RoutineWakeTrackerTests {
    @Test func noHoldWithoutSleep() {
        var tracker = RoutineFullWakeTracker()
        #expect(!tracker.isDarkWake(displayAsleep: true))
        do { let held = tracker.holdForFullWake(seconds: 180, now: at(2026, 3, 7), displayAsleep: false); #expect(!held) }
    }

    @Test func asleepDisplayRestartsNothingButKeepsHolding() {
        var tracker = RoutineFullWakeTracker()
        tracker.willSleep()
        #expect(tracker.isDarkWake(displayAsleep: true))
        #expect(!tracker.isDarkWake(displayAsleep: false))
        do { let held = tracker.holdForFullWake(seconds: 180, now: at(2026, 3, 7), displayAsleep: true); #expect(held) }
        tracker.screensDidWake()
        #expect(!tracker.isDarkWake(displayAsleep: true))
        do { let held = tracker.holdForFullWake(seconds: 180, now: at(2026, 3, 7, 0, 1), displayAsleep: false); #expect(held) }
        #expect(tracker.awakeScreensFirstObservedAt == at(2026, 3, 7, 0, 1))
        do { let held = tracker.holdForFullWake(seconds: 180, now: at(2026, 3, 7, 0, 4), displayAsleep: false); #expect(!held) }
        #expect(!tracker.isAwaitingFullWakeSinceSleep)
    }
}
