import Foundation

/// A proactive card a job can be offered from. The app maps `ProactiveSuggestedAgentCard` onto this.
public struct OfferedJobCard: Equatable, Sendable {
    public var id: UUID
    public var title: String
    public var agentPrompt: String

    public init(id: UUID, title: String, agentPrompt: String) {
        self.id = id
        self.title = title
        self.agentPrompt = agentPrompt
    }
}

/// What a finished turn hands to the job.
public struct JobTurnEnd: Equatable, Sendable {
    public var outcome: HelpiiJob.Outcome
    public var summary: String?
    public var reply: String?
    public var artifacts: [String]
    public var answer: HelpiiAnswer?
    public var waitingStep: HelpiiJobUserStep?

    public init(outcome: HelpiiJob.Outcome, summary: String? = nil, reply: String? = nil, artifacts: [String] = [], answer: HelpiiAnswer? = nil, waitingStep: HelpiiJobUserStep? = nil) {
        self.outcome = outcome
        self.summary = summary
        self.reply = reply
        self.artifacts = artifacts
        self.answer = answer
        self.waitingStep = waitingStep
    }

    /// Steps 3 and 6: reply trimmed; done takes finalSummary, others failureSummary; explicit arguments win.
    public init(outcome: HelpiiJob.Outcome, task: JobTaskSnapshot, explicitSummary: String? = nil, explicitReply: String? = nil) {
        self.outcome = outcome
        reply = JobText.nonEmpty(explicitReply) ?? JobText.nonEmpty(task.finalResponseMarkdown)
        summary = JobText.nonEmpty(explicitSummary) ?? JobText.nonEmpty(outcome == .done ? task.finalSummary : task.failureSummary)
        artifacts = task.userFacingArtifactPaths
        answer = task.finalAnswer
        waitingStep = outcome == .done ? task.pendingUserStep : nil
    }
}

extension HelpiiJob {
    public mutating func reopen(now: Date, calendar: Calendar) {
        if threadID != nil, !calendar.isDate(createdAt, inSameDayAs: now) {
            followedUpOnLaterDay = true
        }
        outcome = .working
        finishedAt = nil
        waitingStep = nil
        isSeen = false
        isDismissed = false
        isArchived = nil
    }

    public mutating func assignThread(_ thread: String) {
        threadID = thread
        if var runs, let last = runs.indices.last, runs[last].threadID == nil {
            runs[last].threadID = thread
            self.runs = runs
        }
    }

    /// A job saved without `runs` gets one run made from the job itself.
    public mutating func migrateLegacyRuns() {
        guard runs == nil else { return }
        runs = [Run(
            threadID: threadID,
            startedAt: createdAt,
            ask: prompt,
            finishedAt: finishedAt,
            outcome: outcome == .working ? .stopped : outcome,
            summary: summary.map { JobText.capped($0, JobLimits.runSummaryCap) }
        )]
    }

    public mutating func appendRun(thread: String?, ask: String, now: Date) {
        migrateLegacyRuns()
        runs?.append(Run(threadID: thread, startedAt: now, ask: ask))
        waitingStep = nil
    }

    /// Steps 4 and 6 of the turn end.
    public mutating func applyTurnEnd(_ end: JobTurnEnd, now: Date) {
        outcome = end.outcome
        finishedAt = now
        if let summary = JobText.nonEmpty(end.summary) { self.summary = summary }
        if let reply = JobText.nonEmpty(end.reply) { replyText = JobText.capped(reply, JobLimits.replyCap) }
        if !end.artifacts.isEmpty { artifactEntries = end.artifacts }
        latestReplyArtifactEntries = end.artifacts
        isSeen = false
        if var runs, let last = runs.indices.last {
            runs[last].finishedAt = now
            runs[last].outcome = end.outcome
            runs[last].summary = JobText.nonEmpty(end.summary).map { JobText.capped($0, JobLimits.runSummaryCap) }
            self.runs = runs
        }
        answer = end.answer
        waitingStep = end.outcome == .done ? end.waitingStep : nil
    }

    /// An offered job waits on the dock.
    public mutating func markOffered(cardID: UUID, now: Date) {
        outcome = .stopped
        finishedAt = now
        isSeen = true
        suggestionCardID = cardID
        runs = []
    }

    public mutating func startOffered(now: Date, calendar: Calendar) {
        suggestionCardID = nil
        runs = [Run(startedAt: now, ask: prompt)]
        reopen(now: now, calendar: calendar)
    }

    /// A restart leaves no job working. No summary is written, so the card reads `Stopped before it finished.`
    public mutating func applyRestartRule(now: Date) {
        guard outcome == .working else { return }
        outcome = .stopped
        finishedAt = finishedAt ?? now
    }
}

/// Decoding, retention and list rules. Pure, with the store adding persistence on top.
public struct JobBook: Equatable, Sendable {
    public var jobs: [HelpiiJob]
    public var jobIDsWithRoutines: Set<String>

    public init(jobs: [HelpiiJob] = [], jobIDsWithRoutines: Set<String> = []) {
        self.jobs = jobs
        self.jobIDsWithRoutines = jobIDsWithRoutines
    }

    public var visibleJobs: [HelpiiJob] {
        jobs.filter { !$0.isDismissed }.sorted { $0.createdAt < $1.createdAt }
    }

    public func job(id: String) -> HelpiiJob? {
        jobs.first { $0.id == id }
    }

    /// By job identifier, else by thread.
    public func job(for task: JobTaskSnapshot) -> HelpiiJob? {
        if let id = task.jobIdentifier, let job = job(id: id) { return job }
        guard let thread = task.threadID else { return nil }
        return jobs.first { $0.threadID == thread }
    }

    public func job(forCard id: UUID) -> HelpiiJob? {
        jobs.first { $0.suggestionCardID == id }
    }

    /// Copy, apply, compare; only a real change counts.
    @discardableResult
    public mutating func update(id: String, _ change: (inout HelpiiJob) -> Void) -> Bool {
        guard let index = jobs.firstIndex(where: { $0.id == id }) else { return false }
        var copy = jobs[index]
        change(&copy)
        guard copy != jobs[index] else { return false }
        jobs[index] = copy
        return true
    }

    /// Over 80, oldest dismissed non-routine jobs go. Others are never pruned, so the list can stay above 80.
    @discardableResult
    public mutating func applyRetention() -> [HelpiiJob] {
        guard jobs.count > JobLimits.retentionThreshold else { return [] }
        let excess = jobs.count - JobLimits.retentionThreshold
        let candidates = jobs
            .filter { $0.isDismissed && !jobIDsWithRoutines.contains($0.id) }
            .sorted { $0.createdAt < $1.createdAt }
        let removed = Array(candidates.prefix(excess))
        let ids = Set(removed.map(\.id))
        jobs.removeAll { ids.contains($0.id) }
        return removed
    }

    /// An offered job whose card vanished moves to the one unused card with its exact prompt.
    public func relinkedOfferedJobs(cards: [OfferedJobCard]) -> [String: UUID] {
        var used = Set(jobs.filter { $0.isOffered && !$0.isDismissed }.compactMap(\.suggestionCardID))
        let current = Set(cards.map(\.id))
        var result: [String: UUID] = [:]
        for job in jobs where job.isOffered && !job.isDismissed {
            guard let linked = job.suggestionCardID, !current.contains(linked) else { continue }
            let matches = cards.filter { !used.contains($0.id) && JobText.capped($0.agentPrompt, JobLimits.promptCap) == job.prompt }
            guard matches.count == 1 else { continue }
            used.insert(matches[0].id)
            result[job.id] = matches[0].id
        }
        return result
    }
}
