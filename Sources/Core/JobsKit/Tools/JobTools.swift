import Foundation

/// A small JSON value for tool results, with sorted keys so output is stable.
public indirect enum JobToolValue: Equatable, Sendable {
    case string(String)
    case int(Int)
    case bool(Bool)
    case array([JobToolValue])
    case object([String: JobToolValue])

    var foundationValue: Any {
        switch self {
        case .string(let value): value
        case .int(let value): value
        case .bool(let value): value
        case .array(let value): value.map(\.foundationValue)
        case .object(let value): value.mapValues(\.foundationValue)
        }
    }

    public var jsonText: String {
        let data = (try? JSONSerialization.data(withJSONObject: foundationValue, options: [.sortedKeys, .withoutEscapingSlashes, .fragmentsAllowed])) ?? Data()
        return String(data: data, encoding: .utf8) ?? "{}"
    }

    public subscript(key: String) -> JobToolValue? {
        if case .object(let value) = self { return value[key] }
        return nil
    }
}

/// Output of the agent tools `find_jobs` and `read_job`.
public enum JobTools {
    public static let stopWords: Set<String> = ["the", "of", "to", "at", "about", "from", "my", "me", "it", "that", "this", "which", "did", "you", "your", "was", "were", "job", "jobs", "work", "thing"]
    public static let defaultFindLimit = 5
    public static let maximumFindLimit = 10
    public static let entryTextLimit = 300
    public static let reportLimit = 24_000
    public static let runAskLimit = 400

    /// Folded, lowercased, alphanumeric tokens longer than one character.
    public static func tokens(_ text: String) -> [String] {
        text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .lowercased()
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber })
            .map(String.init)
            .filter { $0.count > 1 }
    }

    static func tokenMatches(_ token: String, term: String) -> Bool {
        token == term || (term.count >= 3 && token.hasPrefix(term))
    }

    /// Title counts 4, asks 2, result 2, report 1, per matching term.
    public static func score(_ entry: HelpiiWorkEntry, terms: [String]) -> Int {
        let fields: [([String], Int)] = [
            (tokens(entry.title), 4),
            (tokens(entry.asks.joined(separator: " ")), 2),
            (tokens(entry.result ?? ""), 2),
            (tokens(entry.reportText ?? ""), 1),
        ]
        var total = 0
        for term in terms {
            for (tokens, weight) in fields where tokens.contains(where: { tokenMatches($0, term: term) }) {
                total += weight
            }
        }
        return total
    }

    /// No usable terms lists the most recent; otherwise best score, then most recent.
    public static func search(_ entries: [HelpiiWorkEntry], query: String, limit: Int = defaultFindLimit) -> [HelpiiWorkEntry] {
        let count = max(1, min(maximumFindLimit, limit))
        let terms = tokens(query).filter { !stopWords.contains($0) }
        if terms.isEmpty {
            return Array(entries.sorted { $0.lastActive > $1.lastActive }.prefix(count))
        }
        return Array(entries
            .compactMap { entry -> (HelpiiWorkEntry, Int)? in
                let value = score(entry, terms: terms)
                return value > 0 ? (entry, value) : nil
            }
            .sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0.lastActive > $1.0.lastActive }
            .prefix(count)
            .map(\.0))
    }

    public static func entry(job: HelpiiJob, task: JobTaskSnapshot? = nil, reportText: String? = nil) -> HelpiiWorkEntry {
        let asks = (job.runs ?? []).map(\.ask).filter { !$0.isEmpty }
        return HelpiiWorkEntry(
            id: job.id,
            title: job.title,
            lastActive: job.lastActive,
            asks: asks.isEmpty ? [job.prompt] : asks,
            result: job.summary,
            state: JobRail.stateWords(job: job, task: task),
            folderPath: job.folderPath,
            reportText: reportText
        )
    }

    public static func entryValue(_ entry: HelpiiWorkEntry, includeFolder: Bool, isThisJob: Bool, timeZone: TimeZone = .current) -> JobToolValue {
        var value: [String: JobToolValue] = [
            "job_id": .string(entry.id),
            "title": .string(entry.title),
            "last_active": .string(WorkFolderFormat.dateText(entry.lastActive, timeZone: timeZone)),
            "state": .string(entry.state),
        ]
        if let first = entry.asks.first { value["asked"] = .string(JobText.collapsed(first, limit: entryTextLimit)) }
        if entry.asks.count > 1, let last = entry.asks.last {
            value["latest_ask"] = .string(JobText.collapsed(last, limit: entryTextLimit))
            value["runs"] = .int(entry.asks.count)
        }
        if let result = entry.result, !result.isEmpty { value["result"] = .string(JobText.collapsed(result, limit: entryTextLimit)) }
        if entry.isEarlierHelpii { value["kind"] = .string("a Helpii from before jobs") }
        if includeFolder, let folder = entry.folderPath { value["folder"] = .string(folder) }
        if isThisJob { value["this_job"] = .bool(true) }
        return .object(value)
    }

    public static func findJobs(entries: [HelpiiWorkEntry], query: String?, limit: Int = defaultFindLimit, includeFolder: Bool = true, thisJobID: String? = nil, timeZone: TimeZone = .current) -> JobToolValue {
        let trimmed = JobText.trimmed(query ?? "")
        let found = search(entries, query: trimmed, limit: limit)
        var result: [String: JobToolValue] = [
            "status": .string(found.isEmpty ? "none" : "found"),
            "jobs": .array(found.map { entryValue($0, includeFolder: includeFolder, isThisJob: $0.id == thisJobID, timeZone: timeZone) }),
        ]
        if found.isEmpty {
            result["message"] = .string(trimmed.isEmpty ? "Nothing has been done on this Mac yet." : "Nothing matches \"\(trimmed)\". Search again with different words (a name, a site, a topic).")
        }
        return .object(result)
    }

    public enum ReadDetail: String, Sendable { case report, conversation }

    public static func runSummaryLine(_ run: HelpiiJob.Run, timeZone: TimeZone = .current) -> String {
        let when = run.finishedAt.map { WorkFolderFormat.dateText($0, timeZone: timeZone) } ?? "working"
        let suffix = JobText.nonEmpty(run.summary).map { ": \($0)" } ?? ""
        return "- \(when) · asked: \(JobText.collapsed(run.ask, limit: runAskLimit)) · \(WorkFolderFormat.reportState(run.outcome))\(suffix)"
    }

    public static func conversationText(turns: [JobTranscriptTurn]) -> String {
        let parts = turns.compactMap { turn -> String? in
            let ask = turn.userMessages.map(JobText.trimmed).filter { !$0.isEmpty }.joined(separator: "\n")
            let reply = turn.assistantMessages.map(JobText.trimmed).filter { !$0.isEmpty }.joined(separator: "\n\n")
            if ask.isEmpty && reply.isEmpty && turn.steps.isEmpty { return nil }
            var text = "They asked: \(ask)"
            if !turn.steps.isEmpty { text += "\nIt did:\n" + turn.steps.joined(separator: "\n") }
            let ending = JobText.nonEmpty(turn.ending).map { " (\($0))" } ?? ""
            return text + "\nIt replied\(ending):\n" + (reply.isEmpty ? "(no reply)" : reply)
        }
        return parts.isEmpty ? "(nothing recorded)" : parts.joined(separator: "\n\n")
    }

    /// `reportText` is the folder's report.md, when any.
    public static func readJob(jobID: String?, detail: ReadDetail = .report, job: HelpiiJob?, entry: HelpiiWorkEntry?, reportText: String?, turns: [JobTranscriptTurn] = [], timeZone: TimeZone = .current) -> JobToolValue {
        guard let id = JobText.nonEmpty(jobID) else {
            return .object(["error": .string("Name the job by its job_id (find_jobs has them).")])
        }
        guard job != nil || entry != nil else {
            return .object(["error": .string("No job with that job_id. find_jobs lists them.")])
        }
        let title = job?.title ?? entry?.title ?? ""
        if detail == .conversation {
            return .object(["job_id": .string(id), "title": .string(title), "conversation": .string(conversationText(turns: turns))])
        }
        if let report = JobText.nonEmpty(reportText) ?? JobText.nonEmpty(entry?.reportText) {
            return .object(["job_id": .string(id), "title": .string(title), "report": .string(WorkFolderFormat.trimmedReport(report, limit: reportLimit))])
        }
        if let job {
            let runs = (job.runs ?? []).map { runSummaryLine($0, timeZone: timeZone) }.joined(separator: "\n")
            return .object(["job_id": .string(id), "title": .string(title), "report": .string("\(runs)\n\nLatest reply:\n\(JobText.nonEmpty(job.replyText) ?? "(none)")")])
        }
        return .object(["job_id": .string(id), "title": .string(title), "report": .string("(this folder has no report; read its conversation or the files in output/)")])
    }
}

/// `[Your jobs]` for the voice brain.
public enum JobVoiceContext {
    public static let recentOthers = 6
    public static let emptyText = "(nothing to attend to; use find_jobs for earlier work)"

    public struct Item: Sendable {
        public var job: HelpiiJob
        public var task: JobTaskSnapshot?
        public var routineID: String?

        public init(job: HelpiiJob, task: JobTaskSnapshot? = nil, routineID: String? = nil) {
            self.job = job
            self.task = task
            self.routineID = routineID
        }
    }

    /// Working, waiting on them, offered, not opened yet, repeating.
    public static func needsAttention(_ item: Item) -> Bool {
        if item.job.isDismissed { return false }
        if item.job.isOffered || item.routineID != nil { return true }
        switch JobRail.phase(job: item.job, task: item.task) {
        case .queued, .working, .needsYou: return true
        case .done, .failed, .stopped: return !item.job.isSeen
        }
    }

    public static func line(_ item: Item) -> String {
        let job = item.job
        var line = "- \"\(job.title)\" (job_id: \(job.id), "
        if job.isOffered {
            line += "OFFERED, NOT STARTED: it waits until they click it. A yes means sessions_spawn with this exact title as the label, which starts this one and never a second job"
        } else {
            line += phrase(item)
        }
        if let routine = item.routineID { line += ", repeats (routine_id \(routine))" }
        return line + ")"
    }

    private static func phrase(_ item: Item) -> String {
        let job = item.job
        switch JobRail.phase(job: job, task: item.task) {
        case .queued: return "STARTING"
        case .working: return "WORKING NOW"
        case .needsYou:
            if let request = JobText.nonEmpty(item.task?.pendingComputerUseRequest) {
                return "WAITING ON THE USER to allow you to control their Mac for one step: \(request) (sessions_answer_request with request computer_use)"
            }
            if item.task?.requiresExtraEffortApproval == true {
                return "WAITING ON THE USER for more agent messages (sessions_answer_request with request extra_usage)"
            }
            if let step = job.waitingStep ?? item.task?.pendingUserStep {
                let tail = step.doneWhenURLContains == nil ? "it waits for them" : "it also moves on by itself when their browser shows the step is finished"
                return "WAITING ON THE USER to: \(step.step) (once they say they've done it, sessions_send it; \(tail))"
            }
            return "WAITING ON THE USER"
        case .done: return job.isSeen ? "done" : "done, not opened yet"
        case .failed: return "failed"
        case .stopped: return "stopped"
        }
    }

    /// Jobs needing attention plus the six most recent others, oldest first.
    public static func text(items: [Item]) -> String {
        let attention = items.filter(needsAttention)
        let attentionIDs = Set(attention.map(\.job.id))
        let others = items
            .filter { !attentionIDs.contains($0.job.id) }
            .sorted { $0.job.lastActive > $1.job.lastActive }
            .prefix(recentOthers)
        let listed = (attention + others).sorted { $0.job.lastActive < $1.job.lastActive }
        let header = "[Your jobs] Jobs that need attention now (working, waiting on them, offered, not opened yet, repeating) and the six most recent others, oldest first. Use a job's job_id to address it; find_jobs finds anything else by what it was about."
        guard !listed.isEmpty else { return header + "\n" + emptyText }
        var text = header
        if listed.contains(where: { $0.routineID != nil }) {
            text += " A repeating job names its routine_id: its schedule belongs to the routines tool, not sessions_send."
        }
        return text + "\n" + listed.map(line).joined(separator: "\n")
    }
}
