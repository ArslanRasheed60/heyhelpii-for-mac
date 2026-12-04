import HelpiiModel
import Combine
import Foundation
import InkNotesKit
import JobsKit
import LessonsKit
import AppCore
import ViewersKit

/// Runs jobs and Helpii messages: JobsKit decides, `JobTurnRunning` does the turn. Replaces `AppStore.swift` job handling.
@MainActor
public final class JobsLane: ObservableObject {
    public let files: any JobFileAccess
    public let root: JobRootResolver
    public let workFolder: WorkFolderFiles
    public let store: HelpiiJobStore
    public let roster: HelpiiRoster
    public let extras: JobExtrasStore
    public let learned: LearnedHowToStore
    public let standing: StandingContextStore
    public let costs: TurnCostLedger
    public let stepWatcher: JobStepWatcher

    /// Live snapshots by job id. `JobRail.phase` reads these.
    @Published public var tasks: [String: JobTaskSnapshot] = [:]
    /// A Helpii's latest turn, by slug.
    @Published public private(set) var helpiiTasks: [String: JobTaskSnapshot] = [:]
    public private(set) var helpiiStartedAt: [String: Date] = [:]
    /// Helpii turns still running when the app last quit (`helpii.helpiis.runningTurns.v1`), read once at launch.
    private var interruptedHelpiiTurns: [HelpiiRestartInterruptedTurn] = []
    /// Pre-launch window label per job (`Click ✕ to cancel · n`). The job has started; this is how it can be cancelled.
    @Published public private(set) var launchLabels: [String: String] = [:]

    /// Fired after a job's turn ended: routines, ink, approvals hang from it.
    public var onTurnEnded: ((_ request: JobTurnRequest, _ task: JobTaskSnapshot, _ outcome: HelpiiJob.Outcome) -> Void)?
    public var onTurnStarted: ((_ request: JobTurnRequest) -> Void)?
    public var onEvent: ((_ request: JobTurnRequest, _ event: JobTurnEvent) -> Void)?
    /// What a running job just said, for the voice lane.
    public var onCommentary: ((_ request: JobTurnRequest, _ line: String) -> Void)?
    /// Sections and briefs from features of this composition.
    public var standingSkills: () -> String? = { nil }
    public var noteBrief: (_ target: InkNoteTarget, _ folder: String, _ ask: String, _ isRoutineRun: Bool) -> String? = { _, _, _, _ in nil }
    public var routineRunByJob: [String: String] = [:]
    /// A routine run's status line, shown while it starts, by job id.
    public var routineStatusLines: [String: String] = [:]
    /// Jobs whose newest turn was a routine run: the sidebar dot reads "New scheduled message" for them. In memory only;
    /// after a relaunch the dot reads "Unread result", the same blue dot.
    public var routineResultJobs: Set<String> = []
    /// Pieces of the per-turn note that other features hold.
    public var userMemory: () -> String? = { nil }
    public var routinesForTurn: (_ jobID: String?, _ slug: String?) -> [RoutineDigest] = { _, _ in [] }
    /// Debug-gated cost footer, keyed by job.
    public private(set) var costFooters: [String: String] = [:]
    /// Reply text streaming now, by thread. Home's live turn draws it; gone at turn end.
    @Published public private(set) var liveReplies: [String: String] = [:]
    /// Questions from `ask_user`, awaited by the running turn.
    public let questions = WorkQuestionCenter()
    /// Finish sounds, auto-open and announcements hang here, after the store has the result.
    public var onTurnBegan: ((_ request: JobTurnRequest) -> Void)?

    let environment: AppContext
    private let late: WorkLateBindings
    var running: [String: Task<Void, Never>] = [:]  // by thread key
    /// Each Helpii's finished pieces (`HelpiiApps/<slug>/works.json`).
    public private(set) lazy var workPieces = WorkPieceStore(paths: environment.paths.jobPaths, files: files)

    /// The thumbs-up a running turn gives a steer.
    public private(set) lazy var tapbacks = SteerTapbackTracker(isRunning: { [weak self] in self?.running[$0] != nil })
    private var launches: [String: Task<Void, Never>] = [:]  // by job id
    var requests: [String: JobTurnRequest] = [:]  // by thread key
    private var jobEnvironment: JobEnvironment
    private let launchSleep: @Sendable (TimeInterval) async throws -> Void
    private var spawnGuard = SpawnRepeatGuard()
    private var pendingRequestsObserver: AnyCancellable?
    private var savedPendingTexts: [String: String] = [:]
    /// Turns paused between segments for a yes, by thread key.
    private var extraUsageWaits: [String: CheckedContinuation<Bool, Never>] = [:]
    /// A turn paused for extra usage; the shell has the voice say so.
    public var onExtraUsageAsked: ((JobTurnRequest) -> Void)?

    public init(
        environment: AppContext, late: WorkLateBindings, files: any JobFileAccess = LocalJobFileAccess(),
        frontmostBrowser: any FrontmostBrowserReading, jobEnvironment: JobEnvironment = .live,
        launchSleep: @escaping @Sendable (TimeInterval) async throws -> Void = { try await Task.sleep(nanoseconds: UInt64($0 * 1_000_000_000)) }
    ) {
        self.environment = environment
        self.late = late
        self.files = files
        self.jobEnvironment = jobEnvironment
        self.launchSleep = launchSleep
        let defaults = environment.defaults
        let key = SharedPreferenceKey.agentFolder
        nonisolated(unsafe) let unsafeDefaults = defaults
        // A user-chosen root only: not the old default workspace, so new jobs land under projects/jobs (JobsKit "Wiring").
        root = JobRootResolver(paths: environment.paths.jobPaths, files: files, configuredPath: { unsafeDefaults.string(forKey: key) })
        workFolder = WorkFolderFiles(files: files, ownerUserID: NSUserName())
        learned = LearnedHowToStore(documents: environment.jobDocuments)
        store = HelpiiJobStore(documents: environment.jobDocuments, root: root, environment: jobEnvironment, workFolder: workFolder, learnedHowTos: learned)
        roster = HelpiiRoster(documents: environment.jobDocuments, root: root, environment: jobEnvironment)
        extras = JobExtrasStore(documents: environment.jobDocuments)
        standing = StandingContextStore(documents: environment.jobDocuments)
        costs = TurnCostLedger(documents: environment.jobDocuments)
        stepWatcher = JobStepWatcher(browser: frontmostBrowser, now: jobEnvironment.now)
        store.otherCloudColors = { [weak roster] in roster?.stored.createdHelpiis.map { HelpiiRosterRules.baseHue(slug: $0.slug) }.map { "\($0)" } ?? [] }
        store.onSaved = { [weak self] jobs in self?.stepWatcher.refresh(jobs: jobs) }
        stepWatcher.onStepDone = { [weak self] jobID, url in self?.continueStep(jobID: jobID, via: .browser(url: url)) }
        loadRunningHelpiiTurns()
    }

    // MARK: Launch-time steps

    /// Call once at launch. Backfill is once-only by its own key.
    public func afterMigration() {
        let jobs = store.jobs
        workFolder.backfillReports(jobs: jobs, documents: environment.jobDocuments, ownerKey: NSUserName())
        workFolder.syncJobs(jobs, force: true)
        resumeQueuedFollowUps()
        restorePendingRequests()
    }

    // MARK: Short names (each agent gets a short name on its card and in the sidebar)

    /// Names a job from its first ask and the names in use; nil leaves it unnamed.
    public var requestJobName: ((_ prompt: String, _ namesInUse: [String]) async -> String?)?
    private var jobsBeingNamed: Set<String> = []

    public func nameUnnamedJobs(limit: Int?) {
        guard let requestJobName else { return }
        let picked = JobNaming.candidates(store.jobs, naming: jobsBeingNamed, limit: limit)
        guard !picked.isEmpty else { return }
        jobsBeingNamed.formUnion(picked.map(\.id))
        Task { [weak self] in
            for job in picked {
                guard let names = self.map({ JobNaming.namesInUse($0.store.jobs, except: job.id) }) else { return }
                let name = await requestJobName(job.prompt, names)?.trimmingCharacters(in: .whitespacesAndNewlines)
                guard let self else { return }
                jobsBeingNamed.remove(job.id)
                // A name lands only on a job still unnamed (one named meanwhile keeps its own).
                guard let name, !name.isEmpty, let current = store.book.job(id: job.id),
                      JobNaming.candidates([current], naming: [], limit: nil).isEmpty == false else { continue }
                store.mutate(job.id) { $0.nickname = name }
            }
        }
    }

    /// Once, every unnamed job (`helpii.jobNames.allNamedAfterUpdate.v1`).
    public func nameAllJobsOnce() {
        let defaults = environment.defaults
        guard requestJobName != nil, !defaults.bool(forKey: JobNaming.allNamedAfterUpdateKey) else { return }
        defaults.set(true, forKey: JobNaming.allNamedAfterUpdateKey)
        nameUnnamedJobs(limit: nil)
    }

    /// Work cut off by the last quit: jobs the restart rule stopped, and Helpii turns still running. Each is returned once.
    public func takeRestartInterruptions() -> [(jobID: String?, helpiiSlug: String?, title: String, threadID: String?)] {
        let jobs = store.stoppedByRestartIDs.compactMap { id in store.book.job(id: id).map { (jobID: Optional(id), helpiiSlug: String?.none, title: $0.displayName, threadID: $0.threadID) } }
        let helpiis = interruptedHelpiiTurns.map { turn in
            (jobID: String?.none, helpiiSlug: Optional(turn.slug), title: roster.identity(slug: turn.slug)?.name ?? turn.slug, threadID: turn.threadID)
        }
        interruptedHelpiiTurns = []
        return jobs + helpiis
    }

    func loadRunningHelpiiTurns() {
        guard let data = environment.jobDocuments.data(forKey: JobKeys.runningTurns),
              let turns = try? JSONDecoder().decode([HelpiiRestartInterruptedTurn].self, from: data) else { return }
        interruptedHelpiiTurns = turns
        try? environment.jobDocuments.set(nil, forKey: JobKeys.runningTurns)
    }

    private func saveRunningHelpiiTurns() {
        let turns = helpiiTasks.filter { $0.value.lifecycle == .running }.sorted { $0.key < $1.key }.map { slug, task in
            HelpiiRestartInterruptedTurn(slug: slug, threadID: task.threadID, startedAt: helpiiStartedAt[slug] ?? jobEnvironment.now())
        }
        let data = turns.isEmpty ? nil : try? JSONEncoder().encode(turns)
        try? environment.jobDocuments.set(data, forKey: JobKeys.runningTurns)
    }

    /// `ask_user` belongs to the turn that asked. The job itself stopped at load; the request stays on its card, and
    /// answering it continues.
    func restorePendingRequests() {
        let store = PendingRequestStore(documents: environment.jobDocuments)
        for request in store.load() {
            guard let id = request.jobID, let job = self.store.book.job(id: id), !job.isDismissed, tasks[id] == nil else { continue }
            var snapshot = JobTaskSnapshot(jobIdentifier: id, threadID: job.threadID, lifecycle: .interrupted)
            switch request.kind {
            case .computerUse: snapshot.pendingComputerUseRequest = request.requestText
            case .extraUsage: snapshot.requiresExtraEffortApproval = true
            }
            tasks[id] = snapshot
        }
        pendingRequestsObserver = $tasks.sink { [weak self] in self?.savePendingRequests($0) }
    }

    private func savePendingRequests(_ tasks: [String: JobTaskSnapshot]) {
        let waiting = tasks.filter { $0.value.pendingComputerUseRequest != nil || $0.value.requiresExtraEffortApproval }
        let texts = waiting.mapValues { $0.pendingComputerUseRequest ?? HelpiiCardFooterRequestText.extraUsage }
        guard texts != savedPendingTexts else { return }
        savedPendingTexts = texts
        let now = jobEnvironment.now()
        let requests = waiting.sorted { $0.key < $1.key }.compactMap { id, task -> HelpiiPendingAgentRequest? in
            guard let job = store.book.job(id: id) else { return nil }
            if let text = task.pendingComputerUseRequest {
                return HelpiiPendingAgentRequest(threadID: job.threadID ?? "", kind: .computerUse, requestText: text, jobID: id, title: job.title, prompt: job.prompt, askedAt: now)
            }
            return HelpiiPendingAgentRequest(threadID: job.threadID ?? "", kind: .extraUsage, requestText: HelpiiCardFooterRequestText.extraUsage, jobID: id, title: job.title, prompt: job.prompt, askedAt: now)
        }
        try? PendingRequestStore(documents: environment.jobDocuments).save(requests)
    }

    /// Follow-ups still queued from the last run. Each is routed like a new message, then cleared from extras.
    public func resumeQueuedFollowUps() {
        var all = extras.load()
        for (jobID, entry) in all {
            guard let queued = entry.queuedFollowUps, !queued.isEmpty, store.book.job(id: jobID) != nil else { continue }
            for text in queued { followUp(jobID: jobID, text: text) }
            all[jobID]?.queuedFollowUps = nil
        }
        try? extras.save(all)
    }

    // MARK: Starting

    /// Starts now with a cancel window. A job with a thread key continues that conversation and skips the window.
    @discardableResult
    public func startJob(_ request: JobStartRequest, contextNote: String? = nil, offersCancelWindow: Bool = true, dormant: HelpiiJob? = nil) -> HelpiiJob {
        let job = dormant ?? store.createJob(prompt: request.visibleAsk ?? request.prompt, title: request.title)
        let record = conversation(threadKey: request.threadKey, title: job.title, slug: request.agentSlug)
        store.assignThread(record.threadKey, toJob: job.id)
        var entry = extras.load()
        var extra = entry[job.id] ?? JobLocalExtras()
        extra.conversationID = record.id
        entry[job.id] = extra
        try? extras.save(entry)

        let decision = PreLaunchCancelWindow.decide(hasTargetThread: request.threadKey != nil, shouldOffer: offersCancelWindow)
        let threadKey = record.threadKey
        let jobID = job.id
        let prompt = request.prompt
        let sleep = launchSleep
        var snapshot = JobTaskSnapshot(jobIdentifier: jobID, threadID: threadKey, lifecycle: .queued)
        snapshot.latestActivityText = JobCopy.gettingStarted
        tasks[jobID] = snapshot
        launches[jobID] = Task { [weak self] in
            if decision == .offer {
                do {
                    try await PreLaunchCancelWindow.run(sleep: sleep) { remaining in
                        await self?.setLaunchLabel(PreLaunchCancelWindow.label(remaining: remaining), jobID: jobID)
                    }
                } catch {
                    self?.launchCancelled(jobID: jobID)
                    return
                }
            }
            guard let self else { return }
            self.launches[jobID] = nil
            self.launchLabels[jobID] = nil
            self.beginTurn(
                jobID: jobID, helpiiSlug: request.agentSlug, threadKey: threadKey, title: job.title, ask: request.visibleAsk ?? prompt, prompt: prompt, contextNote: contextNote,
                attachments: request.attachments, companion: .newJob, screenshots: request.screenshots, screenshotRule: request.screenshotRule)
        }
        return store.book.job(id: job.id) ?? job
    }

    /// The countdown is the job's status line, so its card, its Home row and the notch say "Click ✕ to cancel · N".
    private func setLaunchLabel(_ label: String, jobID: String) {
        launchLabels[jobID] = label
        tasks[jobID]?.latestActivityText = label
    }

    /// The job is still in its cancel window (or launching).
    public func isLaunching(jobID: String) -> Bool { launches[jobID] != nil }

    /// The ✕ of the cancel window.
    public func cancelLaunch(jobID: String) {
        launches[jobID]?.cancel()
    }

    private func launchCancelled(jobID: String) {
        launches[jobID] = nil
        launchLabels[jobID] = nil
        var task = tasks[jobID] ?? JobTaskSnapshot(jobIdentifier: jobID, lifecycle: .interrupted)
        task.lifecycle = .interrupted
        store.finishTurn(task: task, outcome: .stopped, explicitSummary: JobCopy.earlyCancel)
        tasks[jobID] = nil
    }

    // MARK: Follow-ups (JobsKit "Follow-up", JobRouting)

    /// Their own words to a job (not a retry or a step continuing).
    public var onUserFollowUp: ((String) -> Void)?

    public func followUp(jobID: String, text: String, attachments: [URL] = [], modelNote: String? = nil, fromUser: Bool = true, screenshotRule: JobScreenshotRule = .typed) {
        guard let job = store.book.job(id: jobID) else { return }
        if fromUser { onUserFollowUp?(jobID) }
        if let thread = job.threadID, answerOpenQuestion(threadKey: thread, text: text) { return }
        let task = tasks[jobID]
        let threadIsActive = job.threadID.map { running[$0] != nil } ?? false
        let route = JobRouting.route(.init(job: job, task: task, threadIsActive: threadIsActive, now: jobEnvironment.now()))
        watcherForget(jobID)
        if let target = route.targetThreadID {
            if running[target] != nil {
                // A live turn takes it at the next tool boundary. If it cannot, the message waits in extras for the next launch or turn end.
                if late.turns?.steer(threadKey: target, text: text) == true {
                    tapbacks.steered(threadKey: target, text: text)
                    return
                }
                var all = extras.load()
                var entry = all[jobID] ?? JobLocalExtras()
                entry.queuedFollowUps = (entry.queuedFollowUps ?? []) + [text]
                all[jobID] = entry
                try? extras.save(all)
                return
            }
            let prompt = route.resumesFinishedRun ? JobPrompts.sameThreadFollowUp(text) : text
            store.beginNewRun(jobID: jobID, thread: target, ask: text)
            beginTurn(
                jobID: jobID, helpiiSlug: nil, threadKey: target, title: job.title, ask: text, prompt: prompt, contextNote: modelNote, attachments: attachments,
                companion: fromUser ? .followUp : .none, screenshotRule: screenshotRule)
            return
        }
        let record = conversation(threadKey: nil, title: job.title, slug: nil)
        var prompt = text
        if let earlier = route.newRunFollowsThreadID {
            let turns = transcriptTurns(threadKey: earlier)
            prompt = JobPrompts.freshThreadPrompt(job: job, turns: turns, hasPreviousNote: workFolder.hasPreviousNote(folder: job.folderPath), userText: text)
        }
        store.beginNewRun(jobID: jobID, thread: record.threadKey, ask: text)
        beginTurn(
            jobID: jobID, helpiiSlug: nil, threadKey: record.threadKey, title: job.title, ask: text, prompt: prompt, contextNote: modelNote, attachments: attachments,
            companion: .newJob, screenshotRule: screenshotRule)
    }

    /// I'm done button and the browser watcher.
    public func continueStep(jobID: String, via continuation: UserSteps.Continuation) {
        guard let job = store.book.job(id: jobID), let step = UserStepContinuation(job: job, via: continuation) else { return }
        store.setWaitingStep(nil, jobID: jobID)
        followUp(jobID: jobID, text: step.visibleAsk, modelNote: step.modelNote, fromUser: false)
    }

    /// Retry after a failure.
    public func retry(jobID: String) {
        guard let job = store.book.job(id: jobID) else { return }
        let partway = job.threadID.flatMap { try? environment.conversations.load(threadKey: $0) }?.messages.contains { $0.role == .assistant } ?? false
        // A retry starts from the screen again.
        followUp(jobID: jobID, text: JobCopy.retryVisibleAsk, modelNote: JobPrompts.retryNote(failedPartway: partway, task: job.prompt), fromUser: false, screenshotRule: JobScreenshotRule(source: .retry))
    }

    /// Stop: cancel the loop, then the turn end reports `.stopped` with `JobCopy.stoppedByYou`.
    public func stop(jobID: String) {
        if launches[jobID] != nil { cancelLaunch(jobID: jobID); return }
        guard let thread = tasks[jobID]?.threadID ?? store.book.job(id: jobID)?.threadID else { return }
        environment.approvals.cancelThread(thread)
        questions.cancel(threadKey: thread)
        running[thread]?.cancel()
    }

    // MARK: A named Helpii's chat

    /// A message straight to a Helpii, in its own conversation and folder.
    /// False when a running turn couldn't take the message.
    @discardableResult
    public func sendToHelpii(slug: String, text: String, attachments: [URL] = [], contextNote: String? = nil, screenshotRule: JobScreenshotRule = .typed, screenshots: [URL] = []) -> Bool {
        let name = roster.identity(slug: slug)?.name ?? slug
        roster.ensureWorkspace(slug: slug)
        let existing = environment.conversations.all().first { $0.agentSlug == slug }
        let record = existing ?? conversation(threadKey: nil, title: name, slug: slug)
        if answerOpenQuestion(threadKey: record.threadKey, text: text) { return true }
        if running[record.threadKey] != nil {
            guard late.turns?.steer(threadKey: record.threadKey, text: text) == true else { return false }
            tapbacks.steered(threadKey: record.threadKey, text: text)
            return true
        }
        beginTurn(
            jobID: nil, helpiiSlug: slug, threadKey: record.threadKey, title: name, ask: text, prompt: text, contextNote: contextNote, attachments: attachments,
            companion: .followUp, screenshots: screenshots, screenshotRule: screenshotRule)
        return true
    }

    public func hasQueuedFollowUps(jobID: String) -> Bool { extras.load()[jobID]?.queuedFollowUps?.isEmpty == false }

    public func isThreadRunning(_ threadKey: String) -> Bool { running[threadKey] != nil }

    public func stopHelpii(slug: String) {
        guard let record = environment.conversations.all().first(where: { $0.agentSlug == slug }) else { return }
        environment.approvals.cancelThread(record.threadKey)
        questions.cancel(threadKey: record.threadKey)
        running[record.threadKey]?.cancel()
    }

    // MARK: The turn

    private func beginTurn(
        jobID: String?, helpiiSlug: String?, threadKey: String, title: String, ask: String, prompt: String, contextNote: String?, attachments: [URL],
        companion: RecentCompanionTurns.Selection = .none, screenshots: [URL] = [], screenshotRule: JobScreenshotRule = .none
    ) {
        let turnID = jobEnvironment.makeUUID().uuidString
        let folder = workspaceFolder(jobID: jobID, slug: helpiiSlug)
        var systemAdditions: [String] = []
        var ledger = standing.loadLedger()
        var sections: [StandingContextLedger.Section: String] = [:]
        func section(_ kind: StandingContextLedger.Section, _ text: String?) {
            guard let text, !text.isEmpty, ledger.shouldSend(kind, text: text, thread: threadKey) else { return }
            systemAdditions.append(text)
            sections[kind] = text
        }
        // The system prompt isn't kept in the thread, so a rule sent once per thread was gone from every later turn.
        if let rules = agentInstructions(jobID: jobID, slug: helpiiSlug) { systemAdditions.append(JobKeepGoing.rulesBlock(rules)) }
        section(.activeSkills, standingSkills())
        section(.learnedHowTos, learnedSection(for: ask))
        let target: InkNoteTarget = jobID.map { .job(id: $0) } ?? .helpii(slug: helpiiSlug ?? "")
        if let brief = noteBrief(target, folder.path, ask, jobID.map { routineRunByJob[$0] != nil } ?? false) { systemAdditions.append(brief) }
        if let contextNote, !contextNote.isEmpty { systemAdditions.append(contextNote) }

        var request = JobTurnRequest(
            jobID: jobID, helpiiSlug: helpiiSlug, threadKey: threadKey, turnID: turnID, title: title, prompt: prompt,
            systemAdditions: systemAdditions, workspace: folder, attachments: attachments
        )
        request.isRoutineRun = jobID.map { routineRunByJob[$0] != nil } ?? false
        request.visibleAsk = ask
        if let jobID {
            if request.isRoutineRun { routineResultJobs.insert(jobID) } else { routineResultJobs.remove(jobID) }
        }
        request.goal = jobID.flatMap { store.book.job(id: $0)?.prompt }
        appendMessage(threadKey: threadKey, ConversationMessage(role: .user, text: ask, attachments: attachments.map {
            .init(name: $0.lastPathComponent, path: $0.path, mimeType: "")
        }))
        var snapshot = JobTaskSnapshot(jobIdentifier: jobID, threadID: threadKey, currentTurnID: turnID, lifecycle: .running)
        // The launch's first stage label; the runner reports the next ones, then the work's own lines replace them.
        snapshot.latestActivityText = JobLaunchStage.launching.label
        if let jobID { tasks[jobID] = snapshot } else if let helpiiSlug {
            helpiiStartedAt[helpiiSlug] = jobEnvironment.now()
            helpiiTasks[helpiiSlug] = snapshot
            saveRunningHelpiiTurns()
        }
        requests[threadKey] = request
        compactionsAtStart[threadKey] = threadCompactions(threadKey)
        tapbacks.beginTurn(threadKey: threadKey, prompt: ask)
        onTurnStarted?(request)
        onTurnBegan?(request)
        // The recent voice turns are chosen now, as the launch is routed; the note is finished once any screenshot is
        // taken.
        let recent = recentCompanionContext(companion, threadKey: threadKey, ask: ask)
        running[threadKey] = Task { [weak self] in
            guard let self else { return }
            var request = request
            // With no screenshot given and the rule on, a live one is taken before the first request; a capture that
            // fails fails the launch.
            var shots = screenshots
            if shots.isEmpty, screenshotRule.captures, let capture = self.captureScreens {
                do {
                    shots = try self.saveScreenshots(try await capture(), threadKey: threadKey, turnID: turnID)
                } catch {
                    self.endTurn(request: request, ledger: sections, result: .failed(message: "The job couldn't take a screenshot to start from: \(error.localizedDescription)"))
                    return
                }
            }
            request.attachments = shots + attachments
            request.turnNote = self.turnNote(
                jobID: jobID, slug: helpiiSlug, threadKey: threadKey, folder: folder, ask: ask, screenshots: shots, files: attachments, recent: recent,
                background: screenshotRule.isBackground
            ).text
            self.requests[threadKey] = request
            guard let runner = self.late.turns else {
                self.endTurn(request: request, ledger: sections, result: .failed(message: "The agent isn't ready yet."))
                return
            }
            let result = await runner.runTurn(request) { [weak self] event in self?.handle(event, request: request) }
            self.endTurn(request: request, ledger: sections, result: Task.isCancelled && result != .cancelled ? .cancelled : result)
        }
    }

    /// A job's live screenshot (`captureScreensForJob`, set by the app); nil takes none.
    public var captureScreens: (() async throws -> [Data])?

    func saveScreenshots(_ images: [Data], threadKey: String, turnID: String) throws -> [URL] {
        guard !images.isEmpty else { return [] }
        let folder = Self.jobAssetsFolder(environment.paths.support).appendingPathComponent(Self.safeName(threadKey), isDirectory: true).appendingPathComponent(turnID, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return try images.enumerated().map { index, data in
            let file = folder.appendingPathComponent("screen-\(index + 1).jpg")
            try data.write(to: file, options: .atomic)
            return file
        }
    }

    /// Where jobs' screenshots are kept; a job may read them (its paths are in the prompt).
    public nonisolated static func jobAssetsFolder(_ support: URL) -> URL { support.appendingPathComponent("JobAssets", isDirectory: true) }

    nonisolated static func safeName(_ key: String) -> String {
        String(key.replacingOccurrences(of: "[^A-Za-z0-9_-]", with: "_", options: .regularExpression).prefix(100))
    }

    /// What this session's `web_search` calls returned, by thread. The stored thread has the rest once a turn ends.
    var searchHits: [String: [WebSearchHit]] = [:]

    private func handle(_ event: JobTurnEvent, request: JobTurnRequest) {
        func update(_ change: (inout JobTaskSnapshot) -> Void) {
            if let jobID = request.jobID {
                if tasks[jobID] != nil { change(&tasks[jobID]!) }
            } else if let slug = request.helpiiSlug, helpiiTasks[slug] != nil {
                change(&helpiiTasks[slug]!)
            }
        }
        switch event {
        case .commentary(let line):
            // The commentary is cleaned of citation markers and trimmed; an empty one adds nothing.
            let cleaned = ModelCitationCleaner.clean(line).trimmingCharacters(in: .whitespacesAndNewlines)
            if !cleaned.isEmpty { update { $0.latestActivityText = cleaned } }
        case .thinking(let heading): update { $0.latestThinkingHeading = heading }
        case .tool(let name, let argument):
            let label = AgentActivityLabel.tool(name, argument: argument)
            update { snapshot in
                snapshot.latestActivityText = label
                if let site = AgentActivityLabel.siteRead(tool: name, argument: argument) { snapshot.sitesReadThisTurn.append(site) }
            }
        case .fileDiffs(let items):
            update { JobFileDiffs.record(items, into: &$0.fileDiffItems) }
        case .launchStage(let stage):
            // A routine run says what it is running while it starts; the stages stay behind that line.
            let routineLine = request.jobID.flatMap { routineStatusLines[$0] }
            update { $0.latestActivityText = routineLine ?? stage.label }
            // 8 s later, still on this stage, the slow label goes up.
            if routineLine == nil, let slow = stage.slowLabel {
                let sleep = launchSleep
                Task { [weak self] in
                    try? await sleep(JobLaunchStage.slowThreshold)
                    guard let self else { return }
                    let current = request.jobID.flatMap { self.tasks[$0] } ?? request.helpiiSlug.flatMap { self.helpiiTasks[$0] }
                    guard current?.latestActivityText == stage.label, current?.currentTurnID == request.turnID else { return }
                    update { $0.latestActivityText = slow }
                }
            }
        case .plan, .noteStreamed, .textDelta, .searchResults, .programBatch: break
        }
        if case .commentary(let line) = event { onCommentary?(request, line) }
        if case .textDelta(let delta) = event { liveReplies[request.threadKey, default: ""] += delta }
        if case .searchResults(let hits) = event { searchHits[request.threadKey, default: []] += hits }
        // A tool boundary: a new segment follows, so a blank line keeps segments apart in the live row.
        if case .tool = event, let text = liveReplies[request.threadKey], !text.isEmpty, !text.hasSuffix("\n\n") { liveReplies[request.threadKey] = text + "\n\n" }
        onEvent?(request, event)
    }

    /// `ConversationThread.compactions` when each running turn began.
    private var compactionsAtStart: [String: Int] = [:]

    private func threadCompactions(_ threadKey: String) -> Int {
        (try? environment.conversations.load(threadKey: threadKey))?.thread.compactions ?? 0
    }

    private func endTurn(request: JobTurnRequest, ledger sections: [StandingContextLedger.Section: String], result: JobTurnOutcome) {
        // A turn that compacted its thread dropped the standing context it carried, so the next turn sends it again.
        let compacted = threadCompactions(request.threadKey) > compactionsAtStart.removeValue(forKey: request.threadKey) ?? 0
        running[request.threadKey] = nil
        requests[request.threadKey] = nil
        tapbacks.endTurn(threadKey: request.threadKey)
        liveReplies[request.threadKey] = nil
        questions.cancel(threadKey: request.threadKey)
        var ledger = standing.loadLedger()
        let now = jobEnvironment.now()
        var task = request.jobID.flatMap { tasks[$0] } ?? request.helpiiSlug.flatMap { helpiiTasks[$0] } ?? JobTaskSnapshot(jobIdentifier: request.jobID, threadID: request.threadKey, currentTurnID: request.turnID, lifecycle: .running)
        var outcome = HelpiiJob.Outcome.done
        var summary: String?
        switch result {
        case .finished(let text, let usage):
            // The final output is cleaned of citation markers before its sections are read.
            let reply = FinalReplyParser.parse(ModelCitationCleaner.clean(text), now: now)
            task.apply(reply)
            // A path the model names but that isn't on this Mac must not become a card with an Open button that fails.
            task.userFacingArtifactPaths.removeAll { $0.hasPrefix("/") && !FileManager.default.fileExists(atPath: $0) }
            // A file named from the workspace opens from there.
            task.userFacingArtifactPaths = task.userFacingArtifactPaths.map { path in
                guard !path.hasPrefix("/"), !path.contains("://") else { return path }
                let inside = request.workspace.appendingPathComponent(path).path
                return FileManager.default.fileExists(atPath: inside) ? inside : path
            }
            task.lifecycle = .completed
            if compacted { ledger.forget(thread: request.threadKey) } else { ledger.record(sections, thread: request.threadKey) }
            appendMessage(threadKey: request.threadKey, ConversationMessage(role: .assistant, text: reply.body))
            if let usage, let jobID = request.jobID {
                let record = TurnCostLedger.makeRecord(
                    taskID: task.taskID.uuidString, threadID: request.threadKey, turnID: request.turnID, helpiiSlug: request.helpiiSlug,
                    finishedAt: now, model: usage.model, effort: "", usage: usage.usage
                )
                costFooters[jobID] = TurnCostFormat.footer(record, history: costs.load(), now: now, helpiiName: { [roster] in roster.identity(slug: $0)?.name })
                try? costs.record(record)
            }
        case .failed(let message):
            task.lifecycle = .failed
            task.failureSummary = JobCopy.classifiedFailure(message) ?? message
            outcome = .failed
            ledger.forget(thread: request.threadKey)
            appendMessage(threadKey: request.threadKey, ConversationMessage(role: .system, text: task.failureSummary ?? message, isError: true))
        case .cancelled:
            task.lifecycle = .interrupted
            outcome = .stopped
            summary = JobCopy.stoppedByYou
            appendMessage(threadKey: request.threadKey, ConversationMessage(role: .system, text: JobCopy.stoppedByYou))
            if compacted { ledger.forget(thread: request.threadKey) }
        }
        try? standing.save(ledger)
        if let jobID = request.jobID {
            store.finishTurn(task: task, outcome: outcome, explicitSummary: summary)
            tasks[jobID] = task.isPausedOnRequest || task.pendingUserStep != nil ? task : nil
            if task.pendingUserStep != nil { watcherForget(jobID) }
        } else if let slug = request.helpiiSlug {
            helpiiTasks[slug] = task
            saveRunningHelpiiTurns()
        }
        environment.approvals.endTurn(threadKey: request.threadKey, turnID: request.turnID)
        onTurnEnded?(request, task, outcome)
        if let jobID = request.jobID { drainQueued(jobID: jobID) }
    }

    private func drainQueued(jobID: String) {
        var all = extras.load()
        guard let next = all[jobID]?.queuedFollowUps?.first else { return }
        let rest = Array(all[jobID]?.queuedFollowUps?.dropFirst() ?? [])
        all[jobID]?.queuedFollowUps = rest.isEmpty ? nil : rest
        try? extras.save(all)
        followUp(jobID: jobID, text: next)
    }

    private func watcherForget(_ jobID: String) { stepWatcher.forget(jobID: jobID) }

    // MARK: Pieces

    /// Skills, connected apps, how-tos and routine or retry notes reach the job by their own paths above, so they stay
    /// out of this note.
    private func turnNote(jobID: String?, slug: String?, threadKey: String, folder: URL, ask: String, screenshots: [URL], files: [URL], recent: String?, background: Bool) -> ContextNote {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "EEEE, MMMM d, yyyy"
        let job = jobID.flatMap { store.book.job(id: $0) }
        let run: JobTurnContext.Run = (job?.runs?.count ?? 0) > 1 ? .followUp(earlierConversation: nil) : .newJob
        // A started job has an app-written brief; everything else is their words.
        let brief: JobTurnContext.Brief = jobID != nil && (job?.runs?.count ?? 0) <= 1 ? .appWritten(whereFrom: nil) : .direct
        return JobTurnNote.build(
            JobTurnContext(
                run: run, brief: brief, transcript: ask, workspacePath: folder.path, isHelpii: slug != nil, today: formatter.string(from: jobEnvironment.now()), userMemory: userMemory(),
                routines: routinesForTurn(jobID, slug), attachedScreenshotPaths: screenshots.map(\.path), screenshotsAreBackground: background,
                attachedFilePaths: files.map(\.path), recentCompanionContext: recent, macStepAvailable: jobID != nil))
    }

    /// The recent voice turns this job reads.
    private func recentCompanionContext(_ selection: RecentCompanionTurns.Selection, threadKey: String, ask: String) -> String? {
        let store = environment.conversations
        guard selection != .none, let id = store.selectedID(), let record = try? store.load(id), record.agentSlug == nil else { return nil }
        let turns = RecentCompanionTurns.turns(record.messages)
        let now = jobEnvironment.now()
        let chosen: [RecentCompanionTurns.Turn]
        switch selection {
        case .newJob:
            chosen = RecentCompanionTurns.forNewJob(turns, ask: ask, consumed: consumedCompanionTurns, now: now)
            consumedCompanionTurns.formUnion(chosen.map(\.id))
        case .followUp:
            chosen = RecentCompanionTurns.forFollowUp(turns, lastHeard: lastHeardFromCompanion[threadKey], consumed: consumedCompanionTurns, now: now)
            lastHeardFromCompanion[threadKey] = now
        case .none:
            chosen = []
        }
        return HandOffNote.recentContext(chosen.map { ($0.user, $0.reply) })
    }

    /// And the turns a new job already took (`agentPromptConsumedAt`).
    private var lastHeardFromCompanion: [String: Date] = [:]
    private var consumedCompanionTurns: Set<UUID> = []

    private func workspaceFolder(jobID: String?, slug: String?) -> URL {
        if let jobID, let job = store.book.job(id: jobID) { return URL(fileURLWithPath: job.folderPath, isDirectory: true) }
        // `workspacePath` is the Helpii's AGENTS.md; its folder is the workspace.
        let agentsFile = URL(fileURLWithPath: HelpiiRosterRules.workspacePath(root: root.root(), slug: slug ?? "main"))
        return agentsFile.deletingLastPathComponent()
    }

    /// `JobPrompts.standingParagraph`, plus a Helpii's `AGENTS.md` when it runs as one.
    private func agentInstructions(jobID: String?, slug: String?) -> String? {
        var parts: [String] = []
        if jobID != nil { parts.append(JobPrompts.standingParagraph) }
        if let slug {
            if let text = try? String(contentsOfFile: HelpiiRosterRules.workspacePath(root: root.root(), slug: slug), encoding: .utf8) { parts.append(text) }
        }
        return parts.isEmpty ? nil : parts.joined(separator: "\n\n")
    }

    /// LessonsKit's recall on JobsKit's stored lines: `finishTurn` stores, one store only.
    private func learnedSection(for request: String) -> String? {
        let lines = LessonsKit.HelpiiLearnedHowTos.recall(from: learned.all.map(\.text), request: request)
        guard !lines.isEmpty else { return nil }
        return LessonsKit.HelpiiLearnedHowTos.promptSection(lines: lines)
    }

    private func conversation(threadKey: String?, title: String, slug: String?) -> ConversationRecord {
        if let threadKey, let record = try? environment.conversations.load(threadKey: threadKey) { return record }
        let now = jobEnvironment.now()
        let record = ConversationRecord(id: threadKey.flatMap(UUID.init(uuidString:)) ?? jobEnvironment.makeUUID(), title: title, agentSlug: slug, createdAt: now, updatedAt: now)
        try? environment.conversations.save(record)
        return record
    }

    /// The question goes into the chat as the job's message, with its options (the driver's `question` case: the text,
    /// then `Options: a · b`).
    func showQuestion(threadKey: String, question: String, choices: [String]) {
        appendMessage(threadKey: threadKey, ConversationMessage(role: .assistant, text: Self.questionText(question, choices: choices)))
    }

    nonisolated static func questionText(_ question: String, choices: [String]) -> String {
        choices.isEmpty ? question : question + "\nOptions: " + choices.joined(separator: " \u{B7} ")
    }

    /// Their message answers the open question of this chat, if there is one; it shows as their message. The answer is
    /// cut to 4,000 characters.
    func answerOpenQuestion(threadKey: String, text: String) -> Bool {
        guard let open = questions.question(threadKey: threadKey) else { return false }
        appendMessage(threadKey: threadKey, ConversationMessage(role: .user, text: text))
        questions.answer(open.id, text: String(text.prefix(4_000)))
        return true
    }

    private func appendMessage(threadKey: String, _ message: ConversationMessage) {
        guard var record = try? environment.conversations.load(threadKey: threadKey) else { return }
        record.messages.append(message)
        record.updatedAt = message.date
        try? environment.conversations.save(record)
    }

    /// Transcript turns from a conversation's display messages, for `freshThreadPrompt` and `read_job`.
    /// `helpii_memory`: what a Helpii knows and how its work is going, or a job's thread.
    public func helpiiMemory(slug: String?, jobID: String?) -> String {
        func json(_ object: [String: Any]) -> String {
            (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
        }
        func recent(_ threadKey: String?) -> [[String: String]] {
            guard let threadKey, let record = try? environment.conversations.load(threadKey: threadKey) else { return [] }
            var rows = record.messages.suffix(Self.memoryMessageCount).compactMap { message -> [String: String]? in
                switch message.role {
                case .user: ["role": "user", "text": String(message.text.prefix(Self.memoryMessageCap))]
                case .assistant: ["role": "helpii", "text": String(message.text.prefix(Self.memoryMessageCap))]
                case .tool, .system: nil
                }
            }
            if let live = liveReplies[threadKey]?.trimmingCharacters(in: .whitespacesAndNewlines), !live.isEmpty {
                rows.append(["role": "helpii_progress", "text": String(live.suffix(Self.memoryMessageCap))])
            }
            return rows
        }
        if let slug = slug?.trimmingCharacters(in: .whitespacesAndNewlines), !slug.isEmpty {
            // An archived Helpii is still found, and stays archived.
            let archived = roster.isArchived(slug: slug)
            guard let identity = roster.identityIncludingArchived(slug: slug) else {
                return json([
                    "status": "unknown_helpii", "message": "That helpii_slug doesn't match any Helpii; pick a slug from the [Your Helpiis] note.",
                    "known_slugs": roster.identities.map(\.slug),
                ])
            }
            let record = environment.conversations.all().first { $0.agentSlug == slug }
            let path = HelpiiRosterRules.workspacePath(root: root.root(), slug: slug)
            var memory = (try? String(contentsOfFile: path, encoding: .utf8)) ?? "(no memory file yet; this Helpii hasn't worked yet)"
            if memory.count > Self.memoryFileCap { memory = String(memory.prefix(Self.memoryFileCap)) + "\n(memory file truncated)" }
            let messages = recent(record?.threadKey)
            return json([
                "helpii_slug": slug, "name": identity.name, "is_archived": archived,
                "is_working_now": record.map { isThreadRunning($0.threadKey) } ?? false,
                "has_conversation": !messages.isEmpty, "memory_markdown": memory,
                "recent_messages_note": "Most recent messages from this Helpii's chat, oldest first. role user = messages the user sent it; role helpii = what it answered; role helpii_progress = live progress text from the run currently going.",
                "recent_messages": messages,
            ])
        }
        guard let id = jobID?.trimmingCharacters(in: .whitespacesAndNewlines), let job = store.book.job(id: id) else {
            return json(["status": "error", "message": "No job with that job_id: use one from the [Your jobs] note."])
        }
        return json([
            "job_id": id, "name": job.displayName, "is_working_now": job.threadID.map(isThreadRunning) ?? false,
            "summary": job.summary ?? "", "recent_messages": recent(job.threadID),
        ])
    }

    static let memoryMessageCount = 12
    static let memoryMessageCap = 1_500
    static let memoryFileCap = 12_000

    public func transcriptTurns(threadKey: String) -> [JobTranscriptTurn] {
        guard let record = try? environment.conversations.load(threadKey: threadKey) else { return [] }
        var turns: [JobTranscriptTurn] = []
        for message in record.messages {
            switch message.role {
            case .user:
                turns.append(JobTranscriptTurn(userMessages: [message.text], assistantMessages: []))
            case .assistant:
                if turns.isEmpty { turns.append(JobTranscriptTurn(userMessages: [], assistantMessages: [])) }
                turns[turns.count - 1].assistantMessages.append(message.text)
            case .tool:
                if !turns.isEmpty, let name = message.toolName { turns[turns.count - 1].steps.append(name) }
            case .system:
                if !turns.isEmpty, message.isError || message.text == JobCopy.stoppedByYou { turns[turns.count - 1].ending = message.text }
            }
        }
        return turns
    }

    func nowForCards() -> Date { jobEnvironment.now() }

    // MARK: Spawn guard, for sessions_spawn

    /// Asks the spawn guard whether this task may start. Not keyed on the slug.
    func claimSpawn(task: String) -> SpawnRepeatGuard.Decision { spawnGuard.claim(task: task, now: jobEnvironment.now()) }

    func recordSpawn(task: String, status: String, startedName: String?) { spawnGuard.record(task: task, status: status, startedName: startedName) }
}

// MARK, the extra-usage pause

/// The saved request's text for an extra-usage pause.
enum HelpiiCardFooterRequestText {
    static let extraUsage = "More agent messages needed to continue."
}

extension JobsLane {
    /// The card's "Approve once" and the voice's yes go on, "Always approve" also turns the setting on; "not now", a
    /// stop or a dismissal end the turn there, as a stop between segments does.
    public func approveNextSegment(_ request: JobTurnRequest) async -> Bool {
        if (environment.defaults.object(forKey: SharedPreferenceKey.autoApproveExtraUsage) as? Bool) ?? SharedPreferenceKey.autoApproveExtraUsageDefault { return true }
        let threadKey = request.threadKey
        setExtraUsageFlag(request, true)
        onExtraUsageAsked?(request)
        let approved = await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
                extraUsageWaits[threadKey]?.resume(returning: false)
                extraUsageWaits[threadKey] = continuation
            }
        } onCancel: {
            Task { @MainActor [weak self] in _ = self?.answerExtraUsage(threadKey: threadKey, approve: false) }
        }
        setExtraUsageFlag(request, false)
        return approved
    }

    /// True when a paused turn took the answer.
    @discardableResult
    public func answerExtraUsage(threadKey: String, approve: Bool, always: Bool = false) -> Bool {
        if approve, always { environment.defaults.set(true, forKey: SharedPreferenceKey.autoApproveExtraUsage) }
        if let waiting = extraUsageWaits.removeValue(forKey: threadKey) {
            waiting.resume(returning: approve)
            return true
        }
        // Restored after a relaunch (`helpii.agent.pendingRequests.v1`): the turn is gone, so a yes continues it from the saved work.
        guard let jobID = tasks.first(where: { $0.value.threadID == threadKey && $0.value.requiresExtraEffortApproval })?.key else { return false }
        tasks[jobID]?.requiresExtraEffortApproval = false
        if approve { retry(jobID: jobID) }
        return true
    }

    /// The thread of the one job or Helpii waiting on this answer, by its job id or slug, or the only one waiting.
    public func extraUsageThread(jobID: String?, helpiiSlug: String?) -> String? {
        let waiting = tasks.filter(\.value.requiresExtraEffortApproval).compactMap { $0.value.threadID } + helpiiTasks.filter(\.value.requiresExtraEffortApproval).compactMap { $0.value.threadID }
        if let jobID { return tasks[jobID].flatMap { $0.requiresExtraEffortApproval ? $0.threadID : nil } }
        if let helpiiSlug { return helpiiTasks[helpiiSlug].flatMap { $0.requiresExtraEffortApproval ? $0.threadID : nil } }
        return waiting.count == 1 ? waiting[0] : nil
    }

    public var extraUsageWaitingCount: Int {
        tasks.values.filter(\.requiresExtraEffortApproval).count + helpiiTasks.values.filter(\.requiresExtraEffortApproval).count
    }

    private func setExtraUsageFlag(_ request: JobTurnRequest, _ on: Bool) {
        if let jobID = request.jobID {
            tasks[jobID]?.requiresExtraEffortApproval = on
        } else if let slug = request.helpiiSlug {
            helpiiTasks[slug]?.requiresExtraEffortApproval = on
        }
    }
}
