import Combine
import Foundation

/// Daily slot scheduler and the sweep job pipeline.
///
/// Timers are driven by `startSlotTimer()` and `handleWake()`. `tick()` and `slotCheck()` are public so the rules can be
/// exercised directly.
@MainActor
public final class ProactiveSweepController: ObservableObject {
    /// Why a morning needs the morning-sweep start time. Read by the invitation policy.
    @Published public private(set) var morningSweepStartedAt: Date?

    /// Hooks owned by the coordinator so this type does not know the invitation or paper types.
    public var isResting: (Date) -> Bool = { _ in false }
    public var rebuildNotice: (String) -> Void = { _ in }
    public var readsForMorningPaper: (ProactiveAgentCheckReason) -> Bool = { _ in false }
    public var saveResearch: (ProactiveSweepJobStatus) -> Void = { _ in }

    private let store: ProactiveKeyValueStore
    private let clock: ProactiveClock
    private let calendar: Calendar
    private let flags: ProactiveFlags
    private let appState: ProactiveAppStateProviding
    private let idle: ProactiveIdleTimeProviding
    private let backend: ProactiveSweepBackend
    private let context: ProactiveSweepContextProviding
    private let routines: () -> [HelpiiRoutine]
    private let suggestions: ProactiveSuggestionsController
    private let events: ProactiveEventSink
    private let scope: String

    private var runID: UUID?
    private var jobTask: Task<Void, Never>?
    private var slotTask: Task<Void, Never>?

    public init(
        store: ProactiveKeyValueStore,
        clock: ProactiveClock,
        calendar: Calendar,
        flags: ProactiveFlags,
        appState: ProactiveAppStateProviding,
        idle: ProactiveIdleTimeProviding,
        backend: ProactiveSweepBackend,
        context: ProactiveSweepContextProviding,
        routines: @escaping () -> [HelpiiRoutine],
        suggestions: ProactiveSuggestionsController,
        events: ProactiveEventSink = SilentProactiveEventSink(),
        scope: String = ProactiveConstants.defaultStorageScope
    ) {
        self.store = store
        self.clock = clock
        self.calendar = calendar
        self.flags = flags
        self.appState = appState
        self.idle = idle
        self.backend = backend
        self.context = context
        self.routines = routines
        self.suggestions = suggestions
        self.events = events
        self.scope = scope
    }

    deinit {
        slotTask?.cancel()
        jobTask?.cancel()
    }

    private var identity: ProactiveIdentity {
        ProactiveIdentity(scope: scope, userID: appState.snapshot.userID)
    }

    public var isJobRunning: Bool { jobTask != nil }

    // MARK: Day state

    public func loadDayState(now: Date) -> ProactiveAgentSlotDayState {
        let stored = store.decoded(ProactiveAgentSlotDayState.self, forKey: ProactiveKeys.dailySlots(identity))
        return SuggestionPolicy.currentDayState(stored, now: now, calendar: calendar)
    }

    private func saveDayState(_ state: ProactiveAgentSlotDayState) {
        store.store(state, forKey: ProactiveKeys.dailySlots(identity))
    }

    public func postOnboardingQuiet(now: Date) -> Bool {
        SuggestionPolicy.isPostOnboardingQuiet(
            now: now,
            firstCompletedAt: store.date(ProactiveKeys.onboardingFirstCompletedAt),
            calendar: calendar
        )
    }

    /// On the ignored-suggestions break while `now < until`.
    public func isOnIgnoredBreak(now: Date) -> Bool {
        guard let until = store.date(ProactiveKeys.ignoredSuggestionsBreakUntil(identity)) else { return false }
        return now < until
    }

    // MARK: Scheduler

    /// In order, stopping on the first failure.
    @discardableResult
    public func slotCheck() -> Bool {
        suggestions.expireCards()
        guard flags.suggestionsOn else { return false }
        let app = appState.snapshot
        guard app.sweepGuardsPass else { return false }
        let now = clock.now
        if postOnboardingQuiet(now: now) { return false }
        if isResting(now) { return false }
        if isOnIgnoredBreak(now: now) { return false }
        let state = loadDayState(now: now)
        guard SuggestionPolicy.shouldFire(
            now: now,
            firedAt: state.morningFiredAt,
            retryAfter: state.retryAfter,
            calendar: calendar,
            cadence: flags.cadence
        ) else { return false }
        return startSweep(reason: .morning, resumeOnly: false)
    }

    /// Expire, rebuild notice, then the slot check only with recent input.
    public func tick() {
        suggestions.expireCards()
        rebuildNotice("rebuilt from today's cards")
        if idle.secondsSinceLastInput() <= ProactiveConstants.idleLimit {
            slotCheck()
        }
    }

    /// A repeating 30 s timer, evaluated immediately. Only when the gate is open and signed in.
    public func startSlotTimer() {
        guard flags.suggestionsOn, appState.snapshot.isSignedIn, slotTask == nil else { return }
        tick()
        let clock = clock
        slotTask = Task { [weak self] in
            while !Task.isCancelled {
                do {
                    try await clock.sleep(seconds: ProactiveConstants.slotTimerInterval)
                } catch {
                    return
                }
                guard !Task.isCancelled, let self else { return }
                self.tick()
            }
        }
    }

    /// `NSWorkspaceDidWakeNotification` arm of.
    public func handleWake() {
        guard slotTask != nil else { return }
        tick()
    }

    public func stopSlotTimer() {
        slotTask?.cancel()
        slotTask = nil
        cancelJob()
    }

    public func cancelJob() {
        jobTask?.cancel()
        jobTask = nil
        runID = nil
        suggestions.fetchInFlight = false
    }

    // MARK: Pending job

    private func loadPending(now: Date) -> ProactiveSweepPendingJob? {
        let key = ProactiveKeys.pendingSweepJob(identity)
        guard let pending = store.decoded(ProactiveSweepPendingJob.self, forKey: key) else { return nil }
        if now.timeIntervalSince(pending.startedAt) > ProactiveConstants.pendingJobLifetime {
            store.removeObject(forKey: key)
            return nil
        }
        return pending
    }

    // MARK: Job pipeline

    /// Returns true when a task started.
    @discardableResult
    public func startSweep(reason: ProactiveAgentCheckReason, resumeOnly: Bool) -> Bool {
        guard jobTask == nil else { return false }
        let app = appState.snapshot
        guard flags.suggestionsOn, app.sweepGuardsPass, let userID = app.userID else { return false }

        let now = clock.now
        let pending = loadPending(now: now)
        if resumeOnly, pending == nil { return false }
        let effective = pending?.checkReason ?? reason
        if effective == .morning {
            if postOnboardingQuiet(now: now) { return false }
            morningSweepStartedAt = pending?.startedAt ?? now
        }

        let run = UUID()
        runID = run
        suggestions.fetchInFlight = true
        suggestions.fetchError = nil
        saveDayState(SuggestionPolicy.dayStateAfterJobStart(loadDayState(now: now), now: now))

        jobTask = Task { [weak self] in
            await self?.runJob(run: run, userID: userID, reason: effective, pending: pending)
        }
        return true
    }

    /// Checked before every step.
    private func mayContinue(run: UUID, userID: String) -> Bool {
        guard !Task.isCancelled, runID == run, flags.suggestionsOn else { return false }
        let app = appState.snapshot
        return app.userID == userID && app.sweepGuardsPass
    }

    /// Ends without a verdict; a pending job stays for a later resume.
    private func abandon(run: UUID) {
        guard runID == run else { return }
        jobTask = nil
        runID = nil
        suggestions.fetchInFlight = false
    }

    private func makeBody(reason: ProactiveAgentCheckReason, now: Date) -> ProactiveSweepRequestBody {
        ProactiveSweepRequestBody(
            helpiis: context.helpiiSummaries(),
            checkReason: reason,
            recentAgentSuggestions: suggestions.recentForModel(),
            localDay: SuggestionPolicy.localDay(for: now, calendar: calendar),
            researchOnlyForGoodMorning: false,
            readsForMorningPaper: readsForMorningPaper(reason),
            existingRoutines: routines().map {
                ProactiveSweepRequestBody.RoutineSummary(title: $0.title, everyMinutes: $0.intervalMinutes)
            }
        )
    }

    private func runJob(run: UUID, userID: String, reason: ProactiveAgentCheckReason, pending: ProactiveSweepPendingJob?) async {
        let key = ProactiveKeys.pendingSweepJob(identity)
        let jobID: String
        let startedAt: Date
        if let pending {
            jobID = pending.jobID
            startedAt = pending.startedAt
        } else {
            guard mayContinue(run: run, userID: userID) else { return abandon(run: run) }
            let now = clock.now
            do {
                let first = try await backend.startJob(makeBody(reason: reason, now: now))
                guard mayContinue(run: run, userID: userID) else { return abandon(run: run) }
                jobID = first.jobID
                startedAt = now
                store.store(ProactiveSweepPendingJob(jobID: jobID, startedAt: startedAt, checkReason: reason), forKey: key)
                events.record("suggestion_job_started", properties: ["job_id": jobID, "origin": reason.rawValue])
                recordBreak(from: first)
                if settle(first, run: run, reason: reason) { return }
            } catch {
                events.record("suggestion_job_start_failed", properties: ["error": "\(error)"])
                return finish(run: run, reason: reason, cards: nil)
            }
        }

        var failures = 0
        while true {
            let elapsed = clock.now.timeIntervalSince(startedAt)
            if elapsed >= ProactiveConstants.pendingJobLifetime {
                store.removeObject(forKey: key)
                events.record("suggestion_job_timed_out", properties: ["job_id": jobID])
                return finish(run: run, reason: reason, cards: nil)
            }
            do {
                try await clock.sleep(seconds: elapsed < ProactiveConstants.pollSwitchAfter
                    ? ProactiveConstants.pollIntervalEarly
                    : ProactiveConstants.pollIntervalLate)
            } catch {
                return abandon(run: run)
            }
            guard mayContinue(run: run, userID: userID) else { return abandon(run: run) }
            do {
                let status = try await backend.pollJob(jobID: jobID)
                guard mayContinue(run: run, userID: userID) else { return abandon(run: run) }
                failures = 0
                recordBreak(from: status)
                if settle(status, run: run, reason: reason) { return }
            } catch {
                failures += 1
                events.record("suggestion_job_poll_failed", properties: ["count": String(failures), "error": "\(error)"])
                if failures >= ProactiveConstants.pollFailureLimit {
                    store.removeObject(forKey: key)
                    return finish(run: run, reason: reason, cards: nil)
                }
            }
        }
    }

    /// A response can carry `break_until` at any time.
    private func recordBreak(from status: ProactiveSweepJobStatus) {
        guard let until = status.breakUntilDate else { return }
        store.set(until, forKey: ProactiveKeys.ignoredSuggestionsBreakUntil(identity))
    }

    /// True when the status ended the job.
    private func settle(_ status: ProactiveSweepJobStatus, run: UUID, reason: ProactiveAgentCheckReason) -> Bool {
        switch status.status {
        case .queued, .running:
            return false
        case .succeeded:
            store.removeObject(forKey: ProactiveKeys.pendingSweepJob(identity))
            let now = clock.now
            let cards = (status.suggestedAgents ?? []).compactMap { $0.card(reason: reason, now: now) }
            if cards.isEmpty {
                events.record("proactive_agent_silence", properties: ["reason": reason.rawValue])
            }
            saveResearch(status)
            finish(run: run, reason: reason, cards: cards)
            return true
        case .failed:
            store.removeObject(forKey: ProactiveKeys.pendingSweepJob(identity))
            events.record("suggestion_job_failed", properties: ["job_id": status.jobID, "error": status.error ?? ""])
            finish(run: run, reason: reason, cards: nil)
            return true
        }
    }

    /// `cards == nil` is failure.
    private func finish(run: UUID, reason: ProactiveAgentCheckReason, cards: [ProactiveSuggestedAgentCard]?) {
        guard runID == run else { return }
        let now = clock.now
        let state = loadDayState(now: now)
        if let cards {
            suggestions.lastFetchedAt = now
            saveDayState(SuggestionPolicy.dayStateAfterSuccess(state, now: now))
            if !cards.isEmpty {
                suggestions.present(newCards: cards, isMorning: reason == .morning)
            }
        } else {
            saveDayState(SuggestionPolicy.dayStateAfterFailure(state, now: now))
            if suggestions.fetchError != ProactiveSweepText.fetchFailed {
                suggestions.fetchError = ProactiveSweepText.fetchFailed
            }
        }
        suggestions.fetchInFlight = false
        jobTask = nil
        runID = nil
    }

    // MARK: Startup and reset

    /// After the gate check: seed the last fetch date and resume a job left pending.
    public func restoreAfterLaunch() {
        let now = clock.now
        suggestions.lastFetchedAt = suggestions.lastFetchedAt ?? loadDayState(now: now).morningFiredAt
        startSweep(reason: .homeSpace, resumeOnly: true)
    }

    public func resetSweepState() {
        cancelJob()
        store.removeObject(forKey: ProactiveKeys.pendingSweepJob(identity))
        store.removeObject(forKey: ProactiveKeys.dailySlots(identity))
        morningSweepStartedAt = nil
    }
}

/// Job state lives in memory; a job orphaned by a restart polls as failed, which retries with the normal backoff.
public final class LocalProactiveSweepBackend: ProactiveSweepBackend, @unchecked Sendable {
    private let runner: ProactiveSweepModelRunning
    private let lock = NSLock()
    private var jobs: [String: ProactiveSweepJobStatus] = [:]

    public init(runner: ProactiveSweepModelRunning) {
        self.runner = runner
    }

    public func startJob(_ body: ProactiveSweepRequestBody) async throws -> ProactiveSweepJobStatus {
        let jobID = UUID().uuidString
        let queued = ProactiveSweepJobStatus(jobID: jobID, status: .running)
        set(queued, for: jobID)

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let json = String(decoding: try encoder.encode(body), as: UTF8.self)
        let researchOnly = body.researchOnly == true
        let prompt = researchOnly ? ProactiveSweepPrompt.researchSystemPrompt : ProactiveSweepPrompt.systemPrompt

        Task { [runner, weak self] in
            let result: ProactiveSweepJobStatus
            do {
                let text = try await runner.runSweep(systemPrompt: prompt, requestJSON: json, researchOnly: researchOnly)
                result = ProactiveSweepPrompt.parseResult(text, jobID: jobID)
            } catch {
                result = ProactiveSweepJobStatus(jobID: jobID, status: .failed, error: error.localizedDescription)
            }
            self?.set(result, for: jobID)
        }
        return queued
    }

    public func pollJob(jobID: String) async throws -> ProactiveSweepJobStatus {
        status(for: jobID) ?? ProactiveSweepJobStatus(jobID: jobID, status: .failed, error: "The job ended when the app last quit.")
    }

    private func status(for jobID: String) -> ProactiveSweepJobStatus? {
        lock.lock()
        defer { lock.unlock() }
        return jobs[jobID]
    }

    private func set(_ status: ProactiveSweepJobStatus, for jobID: String) {
        lock.lock()
        defer { lock.unlock() }
        jobs[jobID] = status
    }
}
