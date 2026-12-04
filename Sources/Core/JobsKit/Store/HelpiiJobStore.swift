import Foundation
import Combine

/// `HelpiiJobStore`. All job mutations go through here, each ending in a save.
@MainActor
public final class HelpiiJobStore: ObservableObject {
    @Published public private(set) var book: JobBook
    /// Set when the saved file exists but could not be decoded.
    public private(set) var didFailToDecodeSavedJobs = false
    /// Jobs that were still working when the app quit, stopped by the restart rule at load.
    public private(set) var stoppedByRestartIDs: [String] = []

    public var otherCloudColors: () -> [String] = { [] }
    /// Called after every save: the app refreshes `JobStepWatcher` from here.
    public var onSaved: (([HelpiiJob]) -> Void)?
    /// Save errors surface here; the in-memory list stays authoritative.
    public var onSaveError: ((Error) -> Void)?

    private let documents: JobDocumentStore
    private let files: any JobFileAccess
    private let root: JobRootResolver
    private let environment: JobEnvironment
    public let workFolder: WorkFolderFiles?
    public let learnedHowTos: LearnedHowToStore?

    public init(documents: JobDocumentStore, root: JobRootResolver, environment: JobEnvironment = .live, workFolder: WorkFolderFiles? = nil, learnedHowTos: LearnedHowToStore? = nil, jobIDsWithRoutines: Set<String> = []) {
        self.documents = documents
        files = documents.files
        self.root = root
        self.environment = environment
        self.workFolder = workFolder
        self.learnedHowTos = learnedHowTos
        var loaded: [HelpiiJob] = []
        if let data = documents.data(forKey: JobKeys.jobs) {
            if let decoded = try? JobJSON.decoder().decode([HelpiiJob].self, from: data) {
                loaded = decoded
            } else {
                didFailToDecodeSavedJobs = true
            }
        }
        let now = environment.now()
        for index in loaded.indices {
            if loaded[index].outcome == .working { stoppedByRestartIDs.append(loaded[index].id) }
            loaded[index].applyRestartRule(now: now)
        }
        book = JobBook(jobs: loaded, jobIDsWithRoutines: jobIDsWithRoutines)
        if !stoppedByRestartIDs.isEmpty, let data = try? JobJSON.encoder().encode(loaded) { try? documents.set(data, forKey: JobKeys.jobs) }
    }

    public var jobs: [HelpiiJob] { book.jobs }
    public var visibleJobs: [HelpiiJob] { book.visibleJobs }

    public func setJobIDsWithRoutines(_ ids: Set<String>) {
        book.jobIDsWithRoutines = ids
    }

    // MARK: Creation

    /// `startsNow` false makes the dormant job a routine attaches to.
    @discardableResult
    public func createJob(prompt: String, title: String? = nil, startsNow: Bool = true) -> HelpiiJob {
        let colors = book.visibleJobs.compactMap(\.cloudColorName) + otherCloudColors()
        let job = JobCreation.makeJob(prompt: prompt, title: title, root: root.root(), startsNow: startsNow, colorsInUse: colors, environment: environment)
        try? files.createDirectory(atPath: JobText.join(job.folderPath, "tmp"))
        try? files.createDirectory(atPath: JobText.join(job.folderPath, "output"))
        book.jobs.append(job)
        book.applyRetention()
        save()
        return job
    }

    /// Find by card or create, then mark offered.
    @discardableResult
    public func offerJob(card: OfferedJobCard) -> HelpiiJob {
        if let existing = book.job(forCard: card.id) { return existing }
        let job = createJob(prompt: card.agentPrompt, title: card.title)
        let now = environment.now()
        mutate(job.id) { $0.markOffered(cardID: card.id, now: now) }
        return book.job(id: job.id) ?? job
    }

    public func startOfferedJob(id: String) {
        let now = environment.now()
        let calendar = environment.calendar
        mutate(id) { $0.startOffered(now: now, calendar: calendar) }
    }

    public func relinkOfferedJobs(cards: [OfferedJobCard]) {
        for (id, card) in book.relinkedOfferedJobs(cards: cards) {
            mutate(id) { $0.suggestionCardID = card }
        }
    }

    // MARK: Transitions

    /// Writes and saves only when something changed.
    public func mutate(_ id: String, _ change: (inout HelpiiJob) -> Void) {
        if book.update(id: id, change) { save() }
    }

    public func assignThread(_ thread: String, toJob id: String) {
        mutate(id) { $0.assignThread(thread) }
    }

    /// New message to a finished job: new run, then reopen.
    public func beginNewRun(jobID: String, thread: String?, ask: String) {
        let now = environment.now()
        let calendar = environment.calendar
        mutate(jobID) { job in
            job.appendRun(thread: thread, ask: ask, now: now)
            if let thread { job.assignThread(thread) }
            job.reopen(now: now, calendar: calendar)
        }
    }

    /// Returns false when no job matches or a paused job kept its state.
    @discardableResult
    public func finishTurn(task: JobTaskSnapshot, outcome: HelpiiJob.Outcome, explicitSummary: String? = nil, explicitReply: String? = nil, reportBody: String? = nil) -> Bool {
        guard let job = book.job(for: task) else { return false }
        // A job paused for extra usage is not a failure.
        if outcome == .failed && task.requiresExtraEffortApproval { return false }
        let end = JobTurnEnd(outcome: outcome, task: task, explicitSummary: explicitSummary, explicitReply: explicitReply)
        let now = environment.now()
        let ask = job.runs?.last?.ask ?? job.prompt
        mutate(job.id) { $0.applyTurnEnd(end, now: now) }
        workFolder?.appendReport(
            job: book.job(id: job.id) ?? job,
            turnKey: task.currentTurnID ?? task.taskID.uuidString,
            ask: ask,
            state: WorkFolderFormat.reportState(outcome),
            body: reportBody ?? end.reply,
            summary: end.summary,
            files: end.artifacts,
            date: now
        )
        if outcome == .done, !task.learnedHowTos.isEmpty {
            learnedHowTos?.add(task.learnedHowTos, jobID: job.id, now: now)
        }
        return true
    }

    public func markSeen(_ id: String) {
        mutate(id) { $0.isSeen = true }
    }

    public func dismiss(_ id: String) {
        mutate(id) { $0.isDismissed = true }
    }

    public func setWaitingStep(_ step: HelpiiJobUserStep?, jobID: String) {
        mutate(jobID) { $0.waitingStep = step }
    }

    /// Kept for a reset action.
    public func reset() {
        book.jobs = []
        try? documents.set(nil, forKey: JobKeys.jobs)
    }

    // MARK: Saving

    private func save() {
        do {
            try documents.set(try JobJSON.encoder().encode(book.jobs), forKey: JobKeys.jobs)
            didFailToDecodeSavedJobs = false
        } catch {
            onSaveError?(error)
        }
        workFolder?.syncJobs(book.jobs)
        onSaved?(book.jobs)
    }
}
