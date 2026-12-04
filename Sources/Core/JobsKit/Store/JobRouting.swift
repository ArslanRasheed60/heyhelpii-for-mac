import Foundation

public enum JobRouting {
    public struct Input: Sendable {
        public var job: HelpiiJob
        public var task: JobTaskSnapshot?
        /// The turn loop reports this thread as busy.
        public var threadIsActive: Bool
        /// True when the conversation can still be continued by the current backend.
        public var backendStillMatches: Bool
        /// One parameter covers both.
        public var skipsRunningTaskCheck: Bool
        public var now: Date

        public init(job: HelpiiJob, task: JobTaskSnapshot?, threadIsActive: Bool = false, backendStillMatches: Bool = true, skipsRunningTaskCheck: Bool = false, now: Date) {
            self.job = job
            self.task = task
            self.threadIsActive = threadIsActive
            self.backendStillMatches = backendStillMatches
            self.skipsRunningTaskCheck = skipsRunningTaskCheck
            self.now = now
        }
    }

    /// `resumesFinishedRun` when routing to a live or paused task: off.
    public static let defaultResumesForLiveTask = false

    public static func route(_ input: Input) -> HelpiiJobMessageRoute {
        let job = input.job
        if !input.skipsRunningTaskCheck, let task = input.task, let thread = task.threadID,
           !task.lifecycle.isTerminal || input.threadIsActive || task.isPausedOnRequest {
            return HelpiiJobMessageRoute(targetThreadID: thread, resumesFinishedRun: defaultResumesForLiveTask)
        }
        guard let thread = job.threadID else {
            return HelpiiJobMessageRoute(targetThreadID: nil)
        }
        if !input.threadIsActive,
           job.outcome == .done || job.outcome == .stopped,
           input.now.timeIntervalSince(job.finishedAt ?? .distantPast) < JobLimits.sameThreadResumeWindow,
           input.backendStillMatches {
            return HelpiiJobMessageRoute(targetThreadID: thread, resumesFinishedRun: true)
        }
        return HelpiiJobMessageRoute(targetThreadID: nil, newRunFollowsThreadID: thread)
    }
}

/// One finished exchange of a conversation, for carrying it into a fresh thread.
public struct JobTranscriptTurn: Equatable, Sendable {
    public var userMessages: [String]
    public var assistantMessages: [String]
    public var steps: [String]
    /// How the turn ended when it did not finish normally, shown as `It replied (<ending>):`.
    public var ending: String?

    public init(userMessages: [String], assistantMessages: [String], steps: [String] = [], ending: String? = nil) {
        self.userMessages = userMessages
        self.assistantMessages = assistantMessages
        self.steps = steps
        self.ending = ending
    }
}

/// Text the job adds to agent turns.
public enum JobPrompts {
    public static let runEntryCap = 400

    public static let standingParagraph = "This work was handed to you for the user. Your working directory is its folder: put deliverables in output/ and working files in tmp/. find_jobs and read_job reach earlier work, and ../WORK.md lists it."

    public static let answerInLanguage = "Reply in whatever language this newest message uses."

    public static func sameThreadFollowUp(_ text: String) -> String {
        "Here is a new message for this job, in the same conversation as the earlier work. Build on that work and change only what they ask now. \(answerInLanguage)\n\n\(text)"
    }

    /// `They asked: …\nYou replied:\n…`, turns with nothing at all are skipped.
    public static func transcript(turns: [JobTranscriptTurn]) -> [String] {
        turns.compactMap { turn in
            let asks = turn.userMessages.map(JobText.trimmed).filter { !$0.isEmpty }.joined(separator: "\n")
            let replies = turn.assistantMessages.map(JobText.trimmed).filter { !$0.isEmpty }.joined(separator: "\n\n")
            if asks.isEmpty && replies.isEmpty { return nil }
            return "They asked: \(asks.isEmpty ? "(nothing new)" : asks)\nYou replied:\n\(replies.isEmpty ? "(no reply)" : replies)"
        }
    }

    /// The same conversation told from the job's runs when no turns are kept.
    public static func runsTranscript(job: HelpiiJob) -> String {
        let entries = (job.runs ?? []).map { run -> String in
            let ending = JobText.nonEmpty(run.summary) ?? WorkFolderFormat.reportState(run.outcome)
            return "They asked: \(run.ask)\nIt ended: \(ending)"
        }
        guard !entries.isEmpty else { return "(nothing recorded)" }
        return entries.map { $0.count > runEntryCap ? String($0.prefix(runEntryCap)) + "…" : $0 }.joined(separator: "\n\n")
    }

    public static func earlierConversation(job: HelpiiJob, turns: [JobTranscriptTurn]) -> String {
        let lines = transcript(turns: turns)
        if !lines.isEmpty { return lines.joined(separator: "\n\n") }
        var text = runsTranscript(job: job)
        if let reply = JobText.nonEmpty(job.replyText) { text += "\n\nYour last reply, in full:\n\(reply)" }
        return text
    }

    /// The note on how the last run ended.
    public static func lastRunNote(job: HelpiiJob) -> String {
        switch job.runs?.last?.outcome ?? job.outcome {
        case .failed: " The last run failed partway; carry on from what it finished."
        case .stopped: " The user halted the last run before it finished."
        case .working, .done: ""
        }
    }

    /// The parts in a fixed order.
    public static func freshThreadPrompt(job: HelpiiJob, turns: [JobTranscriptTurn], hasPreviousNote: Bool, userText: String) -> String {
        let folder = hasPreviousNote
            ? ".helpii/previous-note.md holds the page the last run left, and the folder holds everything made earlier."
            : "The folder holds everything made earlier."
        return "This message carries on earlier work in this folder, which you are picking up anew. Here is the conversation up to now, oldest first:\n<earlier_conversation>\n\(earlierConversation(job: job, turns: turns))\n</earlier_conversation>\n\(folder) Only open an earlier file if this message calls for it.\(lastRunNote(job: job)) Keep what's already done; change what the user is asking for now. \(answerInLanguage)\n\n\(userText)"
    }

    public static func adjustedOfferPrompt(original: String, userWords: String) -> String {
        "\(original)\n\nBefore it started, the user adjusted this task. Their words: \(userWords)"
    }

    /// The two retry notes. A retry in a fresh thread only sees the failed run before it, so after a second
    /// failure the task itself has to travel with the note.
    public static func retryNote(failedPartway: Bool, task: String? = nil) -> String {
        let note = failedPartway
            ? "The last attempt failed partway. Check what this conversation already finished, keep it, and continue from there without repeating anything that worked."
            : "The last attempt failed before it started any work. Start the task now."
        guard let task, !task.isEmpty else { return note }
        return note + "\n\nThe task this job was given: " + task
    }

    /// The opening line, `Asked:`, the answer line, the reply (first 1,200), the note (first 4,000), the first
    /// six files; parts joined by a newline.
    public static func showMeMessage(job: HelpiiJob, note: String?) -> String {
        var parts = [
            "[Job result] The user hit Show me on the job \"\(job.title)\". Lay out what it found: lead with the answer in your first line, then draw it at the size it warrants (a single card for a number or a choice, a card with rows or a small chart for a comparison or a plan, a timeline for a schedule). Use only what follows and never add facts. Keep it to a few beats, and finish by asking what they'd like to do with it."
        ]
        parts.append("Asked: \(job.latestAsk)")
        if let summary = JobText.nonEmpty(job.summary) { parts.append("Its answer in one line: \(summary)") }
        if let reply = JobText.nonEmpty(job.replyText) { parts.append("Its reply:\n\(String(reply.prefix(1200)))") }
        if let note = JobText.nonEmpty(note) { parts.append("Its note (the page the user sees):\n\(String(note.prefix(4000)))") }
        if !job.artifactEntries.isEmpty {
            parts.append("Files it made (open one with open_artifact if they ask): " + job.artifactEntries.prefix(6).joined(separator: ", "))
        }
        return parts.joined(separator: "\n")
    }
}
