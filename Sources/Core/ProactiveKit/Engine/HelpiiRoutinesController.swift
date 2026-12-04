import Combine
import Foundation

@MainActor
public protocol RoutineNetworkStatusProviding: AnyObject {
    var isOnline: Bool? { get }
}

@MainActor
public protocol RoutineDisplayStateProviding: AnyObject {
    var isMainDisplayAsleep: Bool { get }
}

/// `IOPMAssertionCreateWithName("PreventUserIdleSystemSleep", 255, …)`, only on AC power.
@MainActor
public protocol RoutineKeepAwakeControlling: AnyObject {
    var isOnACPower: Bool { get }
    func setKeepAwake(_ active: Bool)
}

/// Sleep raises both awaiting flags; the hold releases 180 s after screens are first awake.
public struct RoutineFullWakeTracker: Equatable, Sendable {
    public private(set) var isAwaitingScreensSinceSleep = false
    public private(set) var isAwaitingFullWakeSinceSleep = false
    public private(set) var awakeScreensFirstObservedAt: Date?

    public init() {}

    public mutating func willSleep() {
        isAwaitingScreensSinceSleep = true
        isAwaitingFullWakeSinceSleep = true
        awakeScreensFirstObservedAt = nil
    }

    public mutating func screensDidWake() {
        isAwaitingScreensSinceSleep = false
    }

    public func isDarkWake(displayAsleep: Bool) -> Bool {
        isAwaitingScreensSinceSleep && displayAsleep
    }

    /// Asleep holds; first awake sample starts the clock; holds until `seconds` passed, then clears.
    public mutating func holdForFullWake(seconds: TimeInterval, now: Date, displayAsleep: Bool) -> Bool {
        guard isAwaitingFullWakeSinceSleep else { return false }
        if displayAsleep { return true }
        guard let first = awakeScreensFirstObservedAt else {
            awakeScreensFirstObservedAt = now
            return true
        }
        if now.timeIntervalSince(first) >= seconds {
            isAwaitingFullWakeSinceSleep = false
            awakeScreensFirstObservedAt = nil
            return false
        }
        return true
    }
}

/// Fixed routine lines.
public enum RoutineTexts {
    public static func waitingForNetwork(title: String) -> String {
        "\"\(title)\" came due while I was offline, so it hasn't started. It'll run once I'm back online."
    }

    public static let serversUnreachable = "HeyHelpii's servers didn't answer, so this run didn't begin. I'll retry in a few minutes."
    public static let offlineNotStarted = "There was no internet, so this run didn't begin. I'll retry once the connection returns."
    public static let lostResult = "The last run stopped before its result could be saved."
    public static let firstRun = "This routine repeats, and this is its first run. Do the full task now; later runs will only report what changed."
    public static let postInChat = "Reply with the answer here in this chat. Only create files if the task itself calls for them."
    public static let retryAfterFailure = "The last attempt failed or got interrupted. Look at the conversation and any existing results first, then finish only the parts still missing. Never redo a message, post, upload or other external action that already went through. When you can't tell whether an external action worked, check before retrying."
    public static let earlierRuns = " Earlier runs appear above in this conversation; build on them and report what's new instead of repeating them."

    public static func repeatRun(previousStart: String) -> String {
        "This routine repeats; its previous run began \(previousStart) and that answer is above in this conversation. Report only what is NEW or different since then, keep it brief, and if nothing changed, say that in one line."
    }

    public static func turnContext(title: String, cadence: String, runNumber: Int, appName: String = "HeyHelpii") -> String {
        var text = "This turn is run #\(runNumber) of the routine \"\(title)\" (\(cadence)), which the user set up on this job; \(appName) started it automatically, following the user's standing instructions."
        if runNumber > 1 { text += earlierRuns }
        return text
    }

    /// The job's own title follows in parentheses when it differs from the routine's.
    public static func statusLine(title: String, jobTitle: String?) -> String {
        guard let jobTitle, title.caseInsensitiveCompare(jobTitle) != .orderedSame else {
            return "Running your routine: \(title)"
        }
        return "Running your routine: \(title) (\(jobTitle))"
    }

    /// Marker, task, then the first or repeat line, the retry line if it applies, and the chat line.
    public static func runMessage(for routine: HelpiiRoutine, runNumber: Int, startedAt: Date, calendar: Calendar) -> String {
        var lines = [
            HelpiiRoutineRunMarker.text(
                title: routine.title,
                runNumber: runNumber,
                cadenceLabel: RoutineCadence.label(for: routine, calendar: calendar),
                startedAt: startedAt,
                calendar: calendar
            ),
            "",
            routine.taskPrompt,
            "",
        ]
        if let previous = routine.lastRunStartedAt, runNumber >= 2 {
            lines.append(repeatRun(previousStart: RoutineCadence.dateAndTime(previous, calendar: calendar)))
        } else {
            lines.append(firstRun)
        }
        if routine.pendingRetryAt != nil, routine.lastRunFailed {
            lines.append(retryAfterFailure)
        }
        lines.append(postInChat)
        return lines.joined(separator: "\n")
    }

    public static func isInterruptionText(_ summary: String?) -> Bool {
        summary == "The connection dropped while background agent tasks were still running."
            || summary == "HeyHelpii stopped before the agent task was done."
    }
}

/// Local routine scheduler. Job execution goes through `ProactiveJobLaunching`.
@MainActor
public final class HelpiiRoutinesController: ObservableObject, ApprovedRoutineRegistering {
    public enum LaunchResult: Equatable, Sendable {
        case dispatched(runNumber: Int)
        case refused
    }

    /// Why a tick did nothing to due routines. Exposed for tests and a diagnostics view.
    public enum TickOutcome: Equatable, Sendable {
        case signedOut
        case nothingDue
        case waitingForNetwork(reason: String, count: Int)
        case holdingForFullWake(count: Int)
        case launched(count: Int)
    }

    @Published public private(set) var routines: [HelpiiRoutine] = []
    @Published public private(set) var resumeNotBefore: Date?
    public private(set) var wakeTracker = RoutineFullWakeTracker()

    /// The first time a routine pauses after repeated failures, so a surface can tell the user.
    public var onRoutinePaused: (HelpiiRoutine) -> Void = { _ in }
    /// A line the routine's chat should show.
    public var onRoutineChatLine: (HelpiiRoutine, String) -> Void = { _, _ in }

    private let store: ProactiveKeyValueStore
    private let clock: ProactiveClock
    private let calendar: Calendar
    private let appState: ProactiveAppStateProviding
    private let jobs: ProactiveJobLaunching
    private let network: RoutineNetworkStatusProviding
    private let display: RoutineDisplayStateProviding
    private let keepAwake: RoutineKeepAwakeControlling
    private let events: ProactiveEventSink

    private var timerTask: Task<Void, Never>?

    public init(
        store: ProactiveKeyValueStore,
        clock: ProactiveClock,
        calendar: Calendar,
        appState: ProactiveAppStateProviding,
        jobs: ProactiveJobLaunching,
        network: RoutineNetworkStatusProviding,
        display: RoutineDisplayStateProviding,
        keepAwake: RoutineKeepAwakeControlling,
        events: ProactiveEventSink = SilentProactiveEventSink()
    ) {
        self.store = store
        self.clock = clock
        self.calendar = calendar
        self.appState = appState
        self.jobs = jobs
        self.network = network
        self.display = display
        self.keepAwake = keepAwake
        self.events = events
    }

    deinit {
        timerTask?.cancel()
    }

    // MARK: Store

    public func load() {
        routines = store.decoded([HelpiiRoutine].self, forKey: ProactiveKeys.routines) ?? []
    }

    private func save() {
        store.store(routines, forKey: ProactiveKeys.routines)
    }

    private func update(id: String, _ change: (inout HelpiiRoutine) -> Void) {
        guard let index = routines.firstIndex(where: { $0.id == id }) else { return }
        change(&routines[index])
        save()
    }

    public func routine(id: String) -> HelpiiRoutine? {
        routines.first { $0.id == id }
    }

    // MARK: Arm

    /// Load; with routines, settle overdue, start the 30 s timer, tick now. With none, nothing runs.
    public func arm() {
        load()
        guard !routines.isEmpty else {
            disarm()
            return
        }
        settleOverdue()
        tick()
        startTimer()
    }

    private func startTimer() {
        guard timerTask == nil else { return }
        let clock = clock
        timerTask = Task { [weak self] in
            while !Task.isCancelled {
                do {
                    try await clock.sleep(seconds: ProactiveConstants.routineTimerInterval)
                } catch {
                    return
                }
                guard !Task.isCancelled, let self else { return }
                self.tick()
            }
        }
    }

    public func disarm() {
        timerTask?.cancel()
        timerTask = nil
        keepAwake.setKeepAwake(false)
    }

    public func handleWillSleep() {
        wakeTracker.willSleep()
    }

    public func handleScreensDidWake() {
        wakeTracker.screensDidWake()
    }

    /// `NSWorkspaceDidWakeNotification`: missed runs run once, 3 minutes after wake, not once per missed slot.
    public func handleDidWake() {
        settleOverdue()
        tick()
    }

    /// Returns how many routines moved.
    @discardableResult
    public func settleOverdue() -> Int {
        let now = clock.now
        let resume = now.addingTimeInterval(ProactiveConstants.routineWakeHold)
        resumeNotBefore = resume
        var moved = 0
        for index in routines.indices where routines[index].isDue(now: now) {
            routines[index].applyOverdueSettle(resume: resume)
            moved += 1
        }
        if moved > 0 { save() }
        return moved
    }

    // MARK: Tick

    @discardableResult
    public func tick() -> TickOutcome {
        let now = clock.now
        let anyActive = routines.contains { !$0.isPaused }
        keepAwake.setKeepAwake(anyActive && keepAwake.isOnACPower)

        let app = appState.snapshot
        guard app.isSignedIn else { return .signedOut }
        reconcileLostRuns(now: now)

        let due = routines.filter { $0.isDue(now: now) }
        guard !due.isEmpty else { return .nothingDue }

        if network.isOnline == false {
            waitForNetwork(due, now: now, reason: "offline")
            return .waitingForNetwork(reason: "offline", count: due.count)
        }
        let displayAsleep = display.isMainDisplayAsleep
        if wakeTracker.isDarkWake(displayAsleep: displayAsleep) {
            waitForNetwork(due, now: now, reason: "dark wake")
            return .waitingForNetwork(reason: "dark wake", count: due.count)
        }
        if wakeTracker.holdForFullWake(seconds: ProactiveConstants.routineWakeHold, now: now, displayAsleep: displayAsleep) {
            events.record("routine_waking_hold", properties: ["count": String(due.count)])
            return .holdingForFullWake(count: due.count)
        }

        var launched = 0
        for routine in due {
            if case .dispatched = launch(id: routine.id, trigger: .scheduled) { launched += 1 }
        }
        return .launched(count: launched)
    }

    private func waitForNetwork(_ due: [HelpiiRoutine], now: Date, reason: String) {
        for routine in due {
            let firstNotice = routine.waitingForNetworkSince == nil
            update(id: routine.id) { $0.applyWaitingForNetwork(now: now) }
            if firstNotice { onRoutineChatLine(routine, RoutineTexts.waitingForNetwork(title: routine.title)) }
        }
        events.record("routine_waiting", properties: ["reason": reason, "count": String(due.count)])
    }

    /// A started run without a finish whose task is gone or done gets its end recorded now.
    private func reconcileLostRuns(now: Date) {
        for routine in routines where routine.hasRunInProgress {
            guard let task = routine.lastRunTaskIdentifier else {
                recordLostResult(id: routine.id, now: now)
                continue
            }
            switch jobs.routineTaskStatus(taskIdentifier: task) {
            case .running:
                continue
            case .missing:
                recordLostResult(id: routine.id, now: now)
            case let .finished(outcome):
                runEnded(id: routine.id, outcome: outcome)
            }
        }
    }

    /// Failed, retry eligible, counted.
    private func recordLostResult(id: String, now: Date) {
        applyEnd(id: id, now: now, summary: RoutineTexts.lostResult, failed: true, retryEligible: true, counted: true)
    }

    // MARK: Launch

    /// Starts one routine run now; no cap on how many run at once.
    @discardableResult
    public func launch(id: String, trigger: HelpiiRoutineRunTrigger) -> LaunchResult {
        guard let routine = routine(id: id), appState.snapshot.isSignedIn else {
            events.record("routine_launch_refused", properties: ["routine_id": id, "trigger": trigger.rawValue])
            return .refused
        }
        let now = clock.now
        let runNumber = routine.runCount + 1
        let request = RoutineRunLaunchRequest(
            routineID: routine.id,
            jobID: routine.jobID,
            title: routine.title,
            runNumber: runNumber,
            trigger: trigger,
            userText: RoutineTexts.runMessage(for: routine, runNumber: runNumber, startedAt: now, calendar: calendar),
            contextNote: RoutineTexts.turnContext(
                title: routine.title,
                cadence: RoutineCadence.label(for: routine, calendar: calendar),
                runNumber: runNumber
            ),
            statusLine: RoutineTexts.statusLine(title: routine.title, jobTitle: routine.jobID.flatMap(jobs.jobTitle(jobID:)))
        )
        let outcome = jobs.launchRoutineRun(request)
        guard outcome.dispatched else {
            events.record("routine_launch_refused", properties: ["routine_id": id, "trigger": trigger.rawValue])
            return .refused
        }
        update(id: id) { record in
            record.applyStart(now: now, taskIdentifier: outcome.taskIdentifier, calendar: calendar)
            if record.jobID == nil { record.jobID = outcome.jobID }
        }
        events.record("routine_run_started", properties: [
            "routine_id": id,
            "run_number": String(runNumber),
            "trigger": trigger.rawValue,
        ])
        return .dispatched(runNumber: runNumber)
    }

    // MARK: Run end

    /// Vendor billing is dropped, so it never blocks a retry or skips the count.
    public func runEnded(id: String, outcome: RoutineRunOutcome) {
        let eligible: Bool
        if outcome.stoppedByUser {
            eligible = false
        } else if outcome.interrupted {
            eligible = RoutineTexts.isInterruptionText(outcome.summary)
        } else {
            eligible = true
        }
        applyEnd(
            id: id,
            now: clock.now,
            summary: outcome.summary,
            failed: outcome.failed,
            retryEligible: eligible,
            counted: !outcome.transientConnectivity
        )
    }

    private func applyEnd(id: String, now: Date, summary: String?, failed: Bool, retryEligible: Bool, counted: Bool) {
        var paused = false
        update(id: id) { record in
            paused = record.applyRunEnd(
                now: now,
                summary: summary,
                failed: failed,
                retryEligible: retryEligible,
                countsTowardFailures: counted,
                calendar: calendar
            )
        }
        if paused, let record = routine(id: id) {
            events.record("routine_paused", properties: [
                "routine_id": id,
                "source": "repeated_failures",
                "failed_runs_in_a_row": String(record.consecutiveFailedRunCount ?? 0),
            ])
            onRoutinePaused(record)
        }
    }

    // MARK: Editing

    /// Setting a time of day goes through the schedule change.
    @discardableResult
    public func create(
        title: String,
        taskPrompt: String,
        intervalSeconds: Double,
        jobID: String? = nil,
        scheduledMinuteOfDay: Int? = nil,
        scheduledWeekday: Int? = nil,
        scheduledWeekdays: [Int]? = nil,
        runImmediately: Bool = false
    ) -> HelpiiRoutine {
        let now = clock.now
        var routine = HelpiiRoutine(
            jobID: jobID,
            title: title,
            taskPrompt: RoutineCadence.strippingLeadingCadence(from: taskPrompt),
            intervalSeconds: intervalSeconds,
            createdAt: now,
            nextRunAt: now.addingTimeInterval(intervalSeconds),
            scheduledMinuteOfDay: scheduledMinuteOfDay,
            scheduledWeekday: scheduledWeekday,
            scheduledWeekdays: scheduledWeekdays
        )
        if scheduledMinuteOfDay != nil {
            routine.applyScheduleChange(now: now, calendar: calendar)
        }
        routines.append(routine)
        save()
        if timerTask == nil { startTimer() }
        if runImmediately { launch(id: routine.id, trigger: .manual) }
        return routine
    }

    public func setPaused(id: String, _ paused: Bool) {
        let now = clock.now
        update(id: id) { $0.applyPaused(paused, now: now) }
    }

    public func delete(id: String) {
        routines.removeAll { $0.id == id }
        save()
        if routines.isEmpty { disarm() }
    }

    /// Schedule edit with.
    public func updateSchedule(
        id: String,
        intervalSeconds: Double,
        scheduledMinuteOfDay: Int?,
        scheduledWeekday: Int?,
        scheduledWeekdays: [Int]?
    ) {
        let now = clock.now
        update(id: id) { record in
            record.intervalSeconds = intervalSeconds
            record.scheduledMinuteOfDay = scheduledMinuteOfDay
            record.scheduledWeekday = scheduledWeekday
            record.scheduledWeekdays = scheduledWeekdays
            record.applyScheduleChange(now: now, calendar: calendar)
        }
    }

    public func rename(id: String, title: String) {
        update(id: id) { $0.title = title }
    }

    public func updateTask(id: String, taskPrompt: String) {
        update(id: id) { $0.taskPrompt = taskPrompt }
    }

    /// Applies the routine tool. Matching by exact title, case-insensitive. Returns what changed, or nil when no
    /// routine matched. Keeps the app's review step in front of this.
    @discardableResult
    /// With `schedule` (from `RoutineVoiceSchedule.parse`), a time of day and weekdays reach the routine as well as the
    /// interval; `runImmediately` does the first run of a new routine now.
    public func apply(
        _ request: CodexAgentRoutineRequest, jobID: String? = nil,
        schedule: (intervalMinutes: Int?, minuteOfDay: Int?, weekdays: [Int]?)? = nil, runImmediately: Bool = false
    ) -> HelpiiRoutine? {
        let target = routines.first { $0.title.caseInsensitiveCompare(request.title) == .orderedSame && (jobID == nil || $0.jobID == jobID) }
        let given = schedule.flatMap { fields -> (intervalMinutes: Int?, minuteOfDay: Int?, weekdays: [Int]?)? in
            fields.intervalMinutes == nil && fields.minuteOfDay == nil && fields.weekdays == nil ? nil : fields
        }
        switch request.action {
        case .create:
            let title = request.title.isEmpty ? request.task : request.title
            let planned = given.flatMap {
                RoutineVoiceSchedule.schedule(
                    intervalMinutes: $0.intervalMinutes, minuteOfDay: $0.minuteOfDay, weekdays: $0.weekdays, keeping: nil)
            }
            return create(
                title: title,
                taskPrompt: request.task,
                intervalSeconds: Double(planned?.intervalMinutes ?? SuggestionPolicy.clampedRoutineMinutes(request.everyMinutes)) * 60,
                jobID: jobID,
                scheduledMinuteOfDay: planned?.minuteOfDay,
                scheduledWeekday: planned?.weekday,
                scheduledWeekdays: planned?.weekdays,
                runImmediately: runImmediately
            )
        case .update:
            guard let target else { return nil }
            if !request.newTitle.isEmpty { rename(id: target.id, title: request.newTitle) }
            if !request.task.isEmpty { updateTask(id: target.id, taskPrompt: request.task) }
            if let given, let planned = RoutineVoiceSchedule.schedule(
                intervalMinutes: given.intervalMinutes, minuteOfDay: given.minuteOfDay, weekdays: given.weekdays, keeping: target) {
                updateSchedule(
                    id: target.id, intervalSeconds: Double(planned.intervalMinutes) * 60, scheduledMinuteOfDay: planned.minuteOfDay,
                    scheduledWeekday: planned.weekday, scheduledWeekdays: planned.weekdays)
            } else if request.everyMinutes > 0 {
                updateSchedule(
                    id: target.id,
                    intervalSeconds: Double(SuggestionPolicy.clampedRoutineMinutes(request.everyMinutes)) * 60,
                    scheduledMinuteOfDay: target.scheduledMinuteOfDay,
                    scheduledWeekday: target.scheduledWeekday,
                    scheduledWeekdays: target.scheduledWeekdays
                )
            }
            return routine(id: target.id)
        case .pause:
            guard let target else { return nil }
            setPaused(id: target.id, true)
            return routine(id: target.id)
        case .resume:
            guard let target else { return nil }
            setPaused(id: target.id, false)
            return routine(id: target.id)
        case .delete:
            guard let target else { return nil }
            delete(id: target.id)
            return target
        }
    }

    // MARK: Approved cards

    /// An empty trimmed prompt registers nothing; an earlier routine on this job goes first (`suggestion_restarted`);
    /// the running turn counts as run 1.
    @discardableResult
    public func registerApprovedCardRoutine(
        title: String,
        taskPrompt: String,
        everyMinutes: Int,
        jobID: String?,
        taskIdentifier: UUID?,
        now: Date
    ) -> HelpiiRoutine? {
        guard !taskPrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        if let jobID, routines.contains(where: { $0.jobID == jobID }) {
            routines.removeAll { $0.jobID == jobID }
            events.record("routine_deleted", properties: ["source": "suggestion_restarted"])
        }
        let routine = HelpiiRoutine.approvedCardRoutine(
            title: title,
            taskPrompt: taskPrompt,
            everyMinutes: everyMinutes,
            jobID: jobID,
            taskIdentifier: taskIdentifier,
            now: now
        )
        routines.append(routine)
        save()
        if timerTask == nil { startTimer() }
        events.record("routine_created", properties: [
            "routine_id": routine.id,
            "interval_minutes": String(routine.intervalMinutes),
            "is_job": String(jobID != nil),
        ])
        return routine
    }
}
