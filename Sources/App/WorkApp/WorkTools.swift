import HelpiiDesign
import UniformTypeIdentifiers
import HelpiiModel
import SkillsKit
import Foundation
import HomeWindowKit
import InkNotesKit
import JobsKit
import LessonsKit
import AppCore
import ProactiveKit

extension JobsLane {
    public func request(threadKey: String) -> JobTurnRequest? { requests[threadKey] }

    public func jobID(forThread thread: String) -> String? {
        store.jobs.first { $0.threadID == thread }?.id
    }

    /// A line in a job's chat from outside a turn, such as a routine that couldn't get online.
    public func appendSystemLine(_ text: String, jobID: String) {
        guard let thread = store.book.job(id: jobID)?.threadID, var record = try? environment.conversations.load(threadKey: thread) else { return }
        record.messages.append(ConversationMessage(role: .system, text: text))
        try? environment.conversations.save(record)
    }

    /// `find_jobs`: entries = jobs + scanned folders.
    public func findJobs(query: String?, limit: Int?, thisJobID: String?) -> JobToolValue {
        let jobs = store.jobs
        var entries = jobs.map { job in JobsKit.JobTools.entry(job: job, task: tasks[job.id], reportText: workFolder.readReport(folder: job.folderPath)) }
        let known = Set(jobs.map(\.folderPath))
        entries += workFolder.scanFolders(in: (root.root() as NSString).appendingPathComponent("jobs"), excluding: known)
        return JobsKit.JobTools.findJobs(entries: entries, query: query, limit: limit ?? JobsKit.JobTools.defaultFindLimit, thisJobID: thisJobID)
    }

    public func readJob(id: String?, detail: String?) -> JobToolValue {
        let job = id.flatMap { store.book.job(id: $0) }
        let turns = job?.threadID.map(transcriptTurns(threadKey:)) ?? []
        let report = job.flatMap { workFolder.readReport(folder: $0.folderPath) }
        let entry = job.map { JobsKit.JobTools.entry(job: $0, task: tasks[$0.id]) }
        return JobsKit.JobTools.readJob(jobID: id, detail: detail == "conversation" ? .conversation : .report, job: job, entry: entry, reportText: report, turns: turns)
    }
}

/// Work's agent tools. Companion's `TurnHooks.execute` asks here first.
@MainActor
extension WorkFeature {
    public var toolDefinitions: [ToolDefinition] {
        var tools: [ToolDefinition] = [
            VoiceTools.sessionsSpawn, VoiceTools.sessionsSend, VoiceTools.sessionsInterrupt, VoiceTools.sessionStatus, VoiceTools.sessionsYield, VoiceTools.viewImage, VoiceTools.sessionsAnswerRequest,
            VoiceTools.routines, VoiceTools.helpiiArtifacts, VoiceTools.openArtifact, VoiceTools.revealArtifact, VoiceTools.saveDrawing, VoiceTools.openAgentDashboard,
            SpotifyPlayback.tool, SharedTools.findJobs, SharedTools.readJob,
        ]
        tools += HelpiiModel.JobTools.noteTools
        return tools
    }

    /// Work's own tools for one job turn, called directly.
    public func ownLaneTools(for request: JobTurnRequest) -> [ToolDefinition] {
        if let job = request.jobID, skillResearchSlugs[job] != nil { return [BackgroundTools.saveResearchedSkillDraft] }
        return []
    }

    /// What a job's `read` may reach beyond its folder: the skill files and the note guide its prompt names.
    public var jobReadOnlyRoots: [URL] {
        // Their own skill folders, so a job can read the SKILL.md files `<their_skills>` names.
        [environment.paths.skillsRoot, ink.guideFile] + UserSkillFolders.roots.map { userHome.appendingPathComponent($0, isDirectory: true) }
    }

    /// The home folder the person's own skill folders sit in; tests point it elsewhere.
    public var userHome: URL { userHomeOverride ?? FileManager.default.homeDirectoryForCurrentUser }

    public func execute(_ call: StreamedToolCall, threadKey: String?) async -> ToolRunResult? {
        let input = call.input
        let job = threadKey.flatMap { jobs.jobID(forThread: $0) }
        switch call.name {
        case "find_jobs":
            return text(jobs.findJobs(query: input["query"]?.stringValue, limit: input["limit"]?.intValue, thisJobID: job).jsonText)
        case "read_job":
            return text(jobs.readJob(id: input["job_id"]?.stringValue, detail: input["detail"]?.stringValue).jsonText)
        case JobTools.askUser.name:
            return await askUser(input, threadKey: threadKey)
        case "sessions_spawn":
            return await spawn(input)
        case "sessions_send":
            return send(input)
        case "sessions_interrupt":
            return interrupt(input)
        case VoiceTools.helpiiMemory.name:
            return text(jobs.helpiiMemory(slug: input["helpii_slug"]?.stringValue, jobID: input["job_id"]?.stringValue))
        case "session_status":
            return ToolRunResult(content: sessionStatus())
        case VoiceTools.sessionsYield.name:
            return yieldStatus(input)
        case VoiceTools.showResult.name:
            return showResult(input)
        case VoiceTools.viewImage.name:
            return viewImage(input)
        case "sessions_answer_request":
            return await answerRequest(input)
        case "routines":
            return await routinesTool(input, threadKey: threadKey)
        case JobTools.repeatThisJob.name:
            return repeatThisJob(input, jobID: job)
        case "helpii_artifacts":
            return artifacts(input)
        case "open_artifact":
            return await artifactAction(.open, input: input, threadKey: threadKey)
        case "reveal_artifact":
            return await artifactAction(.reveal, input: input, threadKey: threadKey)
        case SpotifyPlayback.tool.name:
            return await playOnSpotify(input, threadKey: threadKey)
        case "open_agent_dashboard":
            if input["action"]?.stringValue == "close" { home.controller.close() } else { openHomeWindow(key: nil) }
            return ToolRunResult(content: ToolResults.status("completed"))
        case "save_drawing":
            let data = try? JSONEncoder().encode(input)
            return text(await lessons.runSaveDrawing(arguments: data))
        case "save_researched_skill_draft":
            return await saveSkillDraft(input, jobID: job, threadKey: threadKey)
        case let name where InkNoteTools.names.contains(name):
            return noteTool(name, input: input, threadKey: threadKey, jobID: job)
        default:
            return nil
        }
    }

    /// `[Your jobs]` for the voice brain's context. Companion reads it when composing a turn.
    public func yourJobsNote() -> String {
        JobVoiceContext.text(items: jobs.store.visibleJobs.map { job in
            JobVoiceContext.Item(job: job, task: jobs.tasks[job.id], routineID: proactive.coordinator.routines.routines.first { $0.jobID == job.id }?.id)
        })
    }

    /// The Helpiis paragraph for the voice brain.
    public func helpiisNote() -> String {
        let all = environment.conversations.all()
        return HelpiiVoiceContext.text(items: jobs.roster.identities.map { identity in
            let record = all.first { $0.agentSlug == identity.slug }
            return HelpiiVoiceContext.Item(
                slug: identity.slug, name: identity.name, roleText: identity.roleText, hasHistory: record != nil,
                isWorking: record.map { jobs.isThreadRunning($0.threadKey) } ?? false,
                latestReport: jobs.helpiiTasks[identity.slug]?.finalSummary,
                pendingRequest: jobs.helpiiTasks[identity.slug]?.requiresExtraEffortApproval == true
                    ? Self.extraUsagePending : record.flatMap { jobs.questions.question(threadKey: $0.threadKey)?.question }
            )
        })
    }

    private func text(_ value: String) -> ToolRunResult { ToolRunResult(content: .string(value)) }
    private func failure(_ message: String) -> ToolRunResult { ToolRunResult(content: ToolResults.status("error", message: message), isError: true) }

    private func spawn(_ input: JSONValue) async -> ToolRunResult {
        guard let task = input["task"]?.stringValue, !task.isEmpty else { return ToolRunResult(content: ToolResults.spawnMissingTask, isError: true) }
        // ProactiveKit: "before normal sessions_spawn routing".
        if let result = proactive.coordinator.suggestions.handleVoiceAction(task: task) {
            let data = (try? JSONEncoder().encode(result)) ?? Data()
            return ToolRunResult(content: (try? JSONValue.parse(data)) ?? .string(result.message))
        }
        let label = input["label"]?.stringValue
        // JobsKit: a yes to an offered job starts that job and never a second.
        if let label, let offered = jobs.store.visibleJobs.first(where: { $0.isOffered && $0.title == label }) {
            proactive.startOffered(jobID: offered.id, adjustedWords: nil)
            return ToolRunResult(content: ToolResults.spawned(jobID: offered.id, who: offered.title, sayLine: "On it."))
        }
        let slug = input["helpii_slug"]?.stringValue.flatMap(resolvedSlug)
        // The marked screen of a highlight is the launch's screenshot; the turn's own files stay their files.
        let screenshots = input[CompanionHighlightInput.imagePath]?.stringValue.map { [URL(fileURLWithPath: $0)] } ?? []
        var attachments: [URL] = []
        if case .array(let paths)? = input[CompanionHighlightInput.attachmentPaths] { attachments += paths.compactMap(\.stringValue).map { URL(fileURLWithPath: $0) } }
        return await guardedSpawn(task: task) { await self.startSpawn(input, task: task, label: label, slug: slug, attachments: attachments, screenshots: screenshots) }
    }

    /// `include_screenshot` as a Bool; only false keeps the screen out of a voice launch.
    static func screenshotRule(_ input: JSONValue) -> JobScreenshotRule { .voice(includeScreenshot: input["include_screenshot"]?.boolValue) }

    private func startSpawn(_ input: JSONValue, task: String, label: String?, slug start: String?, attachments: [URL], screenshots: [URL] = []) async -> ToolRunResult {
        var slug = start
        var restored = false
        var founded = false
        if slug == nil, let new = input["new_helpii"], let name = new["name"]?.stringValue, !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            // The resolver: an active Helpii of that name, else an archived one brought back, else a new one.
            let resolution = jobs.roster.resolveNewHelpii(name: name, role: new["role"]?.stringValue, oneLiner: new["description"]?.stringValue)
            if case .founded(let founded) = resolution { portraits.assignStarterPortrait(slug: founded) }
            if case .restored = resolution { restored = true }
            if case .founded = resolution { founded = true }
            // Founded, with nothing started.
            if new["start_idle"]?.boolValue == true {
                return ToolRunResult(content: ToolResults.status("founded", extra: ["helpii_slug": .string(resolution.slug)]))
            }
            slug = resolution.slug
        }
        if let slug {
            var text = handOffBrief(input, task: task)
            // A Helpii founded for this work starts its chat with the founding header and its first words; the chat
            // shows those words, or its hello.
            if founded {
                let name = jobs.roster.identity(slug: slug)?.name ?? slug
                text = HeyHelpiiChatMarkers.foundingLines(name: name, firstMessage: input["first_message"]?.stringValue ?? "", rest: text)
            }
            guard jobs.sendToHelpii(slug: slug, text: text, attachments: attachments, screenshotRule: Self.screenshotRule(input), screenshots: screenshots)
            else { return failure(Self.busyHelpii) }
            let name = jobs.roster.identity(slug: slug)?.name ?? slug
            var content = ToolResults.spawned(jobID: "helpii:\(slug)", who: name, sayLine: "On it.")
            if restored { content = ToolResults.restoredFromArchive(content, name: name) }
            return ToolRunResult(content: content)
        }
        // The chat shows their words. The open file or page follows the task; the chat still shows only their words.
        let told = input[CompanionHighlightInput.openContext]?.stringValue.map { task + "\n\n" + $0 } ?? task
        var start = JobStartRequest(title: label ?? "", prompt: handOffBrief(input, task: told))
        start.visibleAsk = task
        start.attachments = attachments
        start.screenshots = screenshots
        start.screenshotRule = Self.screenshotRule(input)
        guard let id = await startJob(start) else { return failure("The job couldn't start.") }
        let title = jobs.store.book.job(id: id)?.title ?? task
        return ToolRunResult(content: ToolResults.spawned(jobID: id, who: title, sayLine: "On it."))
    }

    /// `sessions_send`: with words of theirs this turn, those words go unchanged (their files with them) and the
    /// model's message is only a note; `from: "heyhelpii"` sends the model's own instruction, their words as
    /// background; the frame goes with it as the work's launch note; the result says which was sent.
    private func send(_ input: JSONValue) -> ToolRunResult {
        let message = input["message"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !message.isEmpty else { return ToolRunResult(content: ToolResults.status("error", message: "missing message"), isError: true) }
        let userWords = input[CompanionHighlightInput.turnWords]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let fromHeyHelpii = input["from"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "heyhelpii"
        let verbatim = !userWords.isEmpty && !fromHeyHelpii
        let text = verbatim ? userWords : message
        var frame = HandOffNote.sendFrame(message: message, userWords: userWords, isTyped: input[CompanionHighlightInput.turnTyped]?.boolValue ?? false, fromHeyHelpii: fromHeyHelpii)
        if let earlier = HandOffNote.buildsOn(earlierWork(input["builds_on"])) { frame += " " + earlier }
        var attachments: [URL] = []
        if !userWords.isEmpty, case .array(let paths)? = input[CompanionHighlightInput.attachmentPaths] { attachments = paths.compactMap(\.stringValue).map { URL(fileURLWithPath: $0) } }
        let sentAs = verbatim ? ToolResults.sentAsTheirWords : ToolResults.sentAsYourMessage
        if let id = input["job_id"]?.stringValue {
            guard let job = jobs.store.book.job(id: id) else { return ToolRunResult(content: ToolResults.readJobUnknownID, isError: true) }
            jobs.followUp(jobID: id, text: text, attachments: attachments, modelNote: frame, screenshotRule: Self.screenshotRule(input))
            return ToolRunResult(content: ToolResults.sent(sentAs: sentAs, threadID: jobs.store.book.job(id: id)?.threadID ?? job.threadID))
        }
        if let raw = input["helpii_slug"]?.stringValue {
            guard let slug = resolvedSlug(raw) else {
                return ToolRunResult(content: ToolResults.status("error", message: "Unknown helpii_slug \u{2014} check the [Your Helpiis] note for valid slugs."), isError: true)
            }
            let thread = environment.conversations.all().first { $0.agentSlug == slug }?.threadKey
            guard jobs.sendToHelpii(slug: slug, text: text, attachments: attachments, contextNote: frame, screenshotRule: Self.screenshotRule(input)) else {
                return ToolRunResult(content: ToolResults.status("blocked", message: Self.busyHelpii, extra: thread.map { ["codexThreadId": .string($0)] } ?? [:]), isError: true)
            }
            let after = thread ?? environment.conversations.all().first { $0.agentSlug == slug }?.threadKey
            return ToolRunResult(content: ToolResults.sent(sentAs: sentAs, threadID: after))
        }
        return failure("Say which job or Helpii.")
    }

    /// `builds_on` as one job id or a list; the first three that are jobs.
    private func earlierWork(_ value: JSONValue?) -> [(title: String, jobID: String)] {
        let ids: [String]
        if let one = value?.stringValue { ids = [one] } else { ids = value?.arrayValue?.compactMap(\.stringValue) ?? [] }
        var seen = Set<String>()
        return ids.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty && seen.insert($0).inserted }.prefix(3)
            .compactMap { id in jobs.store.book.job(id: id).map { (title: $0.title, jobID: id) } }
    }

    func handOffBrief(_ input: JSONValue, task: String) -> String {
        let earlier = input["builds_on"]?.stringValue.flatMap { id in jobs.store.book.job(id: id).map { (title: $0.title, jobID: id) } }
        return HandOffNote.brief(task: task, agreed: input["agreed"]?.stringValue, buildsOn: earlier)
    }

    private static let busyHelpii = "That Helpii can't take a message right now. Try again in a moment."

    /// The exact slug, then lowercased, sanitised and trimmed. Nil for anyone else, so no turn runs for a Helpii that
    /// doesn't exist.
    private func resolvedSlug(_ raw: String) -> String? {
        let known = Set(jobs.roster.identities.map(\.slug))
        if known.contains(raw) { return raw }
        let cleaned = raw.lowercased().map { $0.isLetter || $0.isNumber ? String($0) : "-" }.joined().trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        return known.contains(cleaned) ? cleaned : nil
    }

    /// `session_status`: the agents started, active (queued or running) and previous (the rest, newest first, at most
    /// 10). Each entry: title, prompt, state, summary, the thread when there is one, a Helpii's slug, and its artifacts
    /// (the count, the first 6).
    func sessionStatus() -> JSONValue {
        var active: [(entry: JSONValue, date: Date)] = []
        var previous: [(entry: JSONValue, date: Date)] = []
        for job in jobs.store.visibleJobs {
            let task = jobs.tasks[job.id]
            let running = task.map { $0.lifecycle == .queued || $0.lifecycle == .running } ?? false
            let title = Self.nonBlank(task?.completedThreadName) ?? Self.nonBlank(job.displayName) ?? Self.untitledAgent
            var ids: [String: JSONValue] = ["job_id": .string(job.id)]
            if let thread = job.threadID { ids["codexThreadId"] = .string(thread) }
            if running, let task {
                let summary = Self.nonBlank(task.finalSummary) ?? task.latestActivityText ?? ""
                active.append((Self.statusEntry(ids: ids, title: title, prompt: Self.shortPrompt(job.latestAsk), state: task.lifecycle.rawValue, summary: summary, artifacts: artifactPaths(job)), job.lastActive))
            } else {
                let state: String
                switch job.outcome {
                case .done: state = "completed"
                case .failed: state = "failed"
                case .stopped: state = "interrupted"
                case .working: state = task == nil ? "idle" : "running"
                }
                // A previous agent's prompt and summary are both its preview text, untruncated.
                previous.append((Self.statusEntry(ids: ids, title: title, prompt: job.latestAsk, state: state, summary: job.latestAsk, artifacts: artifactPaths(job)), job.lastActive))
            }
        }
        for identity in jobs.roster.identities {
            guard let task = jobs.helpiiTasks[identity.slug] else { continue }
            let record = environment.conversations.all().first { $0.agentSlug == identity.slug }
            var ids: [String: JSONValue] = ["helpii_slug": .string(identity.slug), "is_persistent_helpii": true]
            if let thread = record?.threadKey { ids["codexThreadId"] = .string(thread) }
            let ask = record?.messages.last { $0.role == .user }?.text ?? ""
            let date = record?.updatedAt ?? .distantPast
            if task.lifecycle == .queued || task.lifecycle == .running {
                let summary = Self.nonBlank(task.finalSummary) ?? task.latestActivityText ?? ""
                active.append((Self.statusEntry(ids: ids, title: identity.name, prompt: Self.shortPrompt(ask), state: task.lifecycle.rawValue, summary: summary, artifacts: task.userFacingArtifactPaths), date))
            } else {
                previous.append((Self.statusEntry(ids: ids, title: identity.name, prompt: ask, state: task.lifecycle.rawValue, summary: ask, artifacts: task.userFacingArtifactPaths), date))
            }
        }
        let recent = previous.sorted { $0.date > $1.date }.prefix(Self.previousAgentLimit).map(\.entry)
        let note = active.isEmpty && recent.isEmpty ? Self.noAgentsNote : Self.agentsNote
        return [
            "status": "ok", "activeCount": .number(Double(active.count)), "previousCount": .number(Double(recent.count)),
            "activeAgents": .array(active.map(\.entry)), "previousAgents": .array(Array(recent)), "note": .string(note),
        ]
    }

    static let previousAgentLimit = 10
    static let artifactLimit = 6
    static let untitledAgent = "HeyHelpii Agent Task"
    static let noAgentsNote = "No agent has run in this session yet."
    static let agentsNote = "Here are the agents you started. To open an artifact listed here, call open_artifact with its job_id, or pass its uri as path."

    static func nonBlank(_ text: String?) -> String? {
        guard let value = text?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return nil }
        return value
    }

    static func shortPrompt(_ text: String) -> String {
        let flat = text.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        return flat.count > 90 ? String(flat.prefix(90)) + "..." : flat
    }

    /// Title, prompt, state and summary always; the ids given; `artifactCount` and the first 6 artifacts when there are
    /// any.
    static func statusEntry(ids: [String: JSONValue], title: String, prompt: String, state: String, summary: String, artifacts: [String]) -> JSONValue {
        var fields = ids
        fields["title"] = .string(title)
        fields["prompt"] = .string(prompt)
        fields["state"] = .string(state)
        fields["summary"] = .string(summary)
        if !artifacts.isEmpty {
            fields["artifactCount"] = .number(Double(artifacts.count))
            fields["artifacts"] = .array(artifacts.prefix(artifactLimit).map(artifactEntry))
        }
        return .object(fields)
    }

    /// `{title, uri, kind}`; the title is the last path component or the host.
    static func artifactEntry(_ path: String) -> JSONValue {
        if let url = URL(string: path), let scheme = url.scheme, scheme.hasPrefix("http") {
            return ["title": .string(url.host ?? path), "uri": .string(path), "kind": "url"]
        }
        let name = (path as NSString).lastPathComponent
        return ["title": .string(name), "uri": .string(path), "kind": .string(name.lowercased() == "report.md" ? "report" : "file")]
    }

    /// `show_result`: the card a job that just came back shows. The answer parsed from the call becomes the job's card,
    /// so the deck card and the notch rows show it. "Just came back" is a finished job whose hand-off is under a day
    /// old.
    func showResult(_ input: JSONValue) -> ToolRunResult {
        let raw = String(decoding: (try? input.encodedData()) ?? Data("{}".utf8), as: UTF8.self)
        let now = Date()
        let outcome = showResultTally.handle(argumentsJSON: raw, idKey: "job_id") { id in
            guard let job = jobs.store.jobs.first(where: { $0.id == id }), job.outcome == .done, let finished = job.finishedAt else { return false }
            return now.timeIntervalSince(finished) < Self.showResultWindow
        }
        guard outcome.status == "shown", let id = outcome.threadID, let answer = outcome.answer else {
            return ToolRunResult(content: (try? JSONValue.parse(outcome.json)) ?? ToolResults.status(outcome.status, message: outcome.message), isError: true)
        }
        jobs.store.mutate(id) { $0.answer = answer }
        LocalNoTelemetry.voice.log("🧠 [one brain] show_result: card for \(String(id.prefix(8))) blocks=\(answer.blocks.map(\.rawValue).joined(separator: ","))")
        return ToolRunResult(content: ToolResults.status("shown"))
    }

    static let showResultWindow: TimeInterval = 86_400

    /// Show me on a finished job marks it seen and has the voice present it.
    public func showMe(jobID: String) {
        guard let job = jobs.store.jobs.first(where: { $0.id == jobID }) else { return }
        markSeen(jobID: jobID)
        environment.features.companion?.presentJobResult(JobPrompts.showMeMessage(job: job, note: showMeNote(job)))
    }

    /// The job's note, the page the person sees (`InkNotePaths`), when it has one.
    func showMeNote(_ job: HelpiiJob) -> String? {
        guard !job.folderPath.isEmpty else { return nil }
        return try? String(contentsOfFile: InkNotePaths.notePath(inFolder: job.folderPath), encoding: .utf8)
    }

    /// The 5 MB image limit is the API's own, as for attached images.
    func viewImage(_ input: JSONValue) -> ToolRunResult {
        guard let raw = input["path"]?.stringValue, !raw.isEmpty else { return failure("view_image needs a path.") }
        let url = URL(fileURLWithPath: (raw as NSString).expandingTildeInPath).standardizedFileURL.resolvingSymlinksInPath()
        guard let type = Self.voiceImageTypes[url.pathExtension.lowercased()] else { return failure("That isn't an image I can show.") }
        guard isWorkFile(url) else { return failure("That image isn't one of their jobs' files.") }
        guard let data = try? Data(contentsOf: url) else { return failure("That image couldn't be read.") }
        guard data.count <= Self.voiceImageByteLimit else { return failure("That image is too big to look at.") }
        return ToolRunResult(content: ToolResults.status("shown"), attachments: [ContentBlock.image(base64: data.base64EncodedString(), mediaType: type)])
    }

    static let voiceImageTypes = ["png": "image/png", "jpg": "image/jpeg", "jpeg": "image/jpeg", "gif": "image/gif", "webp": "image/webp"]
    static let voiceImageByteLimit = 5_000_000

    private func isWorkFile(_ url: URL) -> Bool {
        let path = url.path
        let normalize = { (text: String) in URL(fileURLWithPath: (text as NSString).expandingTildeInPath).standardizedFileURL.resolvingSymlinksInPath().path }
        for job in jobs.store.jobs {
            let folder = normalize(job.folderPath)
            if !job.folderPath.isEmpty, path.hasPrefix(folder.hasSuffix("/") ? folder : folder + "/") { return true }
            if (job.artifactEntries + (job.latestReplyArtifactEntries ?? [])).contains(where: { normalize($0) == path }) { return true }
        }
        return jobs.helpiiTasks.values.contains { $0.userFacingArtifactPaths.contains { normalize($0) == path } }
    }

    /// The agent's title, state and summary with `status: ok`, `not_found` with the id asked for, or with no id the
    /// `session_status` answer.
    func yieldStatus(_ input: JSONValue) -> ToolRunResult {
        if let id = input["job_id"]?.stringValue {
            guard let job = jobs.store.jobs.first(where: { $0.id == id }) else { return ToolRunResult(content: ["status": "not_found", "job_id": .string(id)]) }
            let task = jobs.tasks[job.id]
            return ToolRunResult(content: Self.yieldAnswer(
                ["job_id": .string(job.id)], title: job.title, state: Self.yieldState(JobRail.phase(job: job, task: task)),
                summary: task?.finalSummary ?? task?.latestActivityText))
        }
        if let slug = input["helpii_slug"]?.stringValue {
            guard let identity = jobs.roster.identities.first(where: { $0.slug == slug }) else {
                return ToolRunResult(content: ["status": "not_found", "helpii_slug": .string(slug)])
            }
            let record = environment.conversations.all().first { $0.agentSlug == slug }
            let task = jobs.helpiiTasks[slug]
            let state = record.map { jobs.isThreadRunning($0.threadKey) } == true ? "running" : task.map { Self.yieldState(JobRail.phase(task: $0)) } ?? "completed"
            return ToolRunResult(content: Self.yieldAnswer(["helpii_slug": .string(slug)], title: identity.name, state: state, summary: task?.finalSummary))
        }
        return ToolRunResult(content: sessionStatus())
    }

    static func yieldAnswer(_ id: [String: JSONValue], title: String, state: String, summary: String?) -> JSONValue {
        var fields = id
        fields["status"] = "ok"
        fields["title"] = .string(title)
        fields["state"] = .string(state)
        if let summary, !summary.isEmpty { fields["summary"] = .string(summary) }
        return .object(fields)
    }

    static func yieldState(_ phase: HelpiiJobRailPhase) -> String {
        switch phase {
        case .queued: return "queued"
        case .working, .needsYou: return "running"
        case .done: return "completed"
        case .failed: return "failed"
        case .stopped: return "interrupted"
        }
    }

    private func interrupt(_ input: JSONValue) -> ToolRunResult {
        if let id = input["job_id"]?.stringValue {
            jobs.stop(jobID: id)
        } else if let slug = input["helpii_slug"]?.stringValue {
            jobs.stopHelpii(slug: slug)
        } else {
            return failure("Say which job or Helpii.")
        }
        return ToolRunResult(content: ToolResults.status("stopped"))
    }

    nonisolated static let extraUsagePending = "extra_usage (paused: a big task needing more agent messages to finish; approving resumes it to completion)"

    private func answerRequest(_ input: JSONValue) async -> ToolRunResult {
        let decision = input["decision"]?.stringValue
        if input["request"]?.stringValue == "extra_usage" {
            // A yes lets the paused turn go on (with `always`, Auto-approve extra usage turns on); a no ends it there.
            guard let thread = jobs.extraUsageThread(jobID: input["job_id"]?.stringValue, helpiiSlug: input["helpii_slug"]?.stringValue) else {
                return ToolRunResult(content: jobs.extraUsageWaitingCount == 0 ? ToolResults.noWaitingRequest : ToolResults.severalWaitingRequests, isError: true)
            }
            jobs.answerExtraUsage(threadKey: thread, approve: decision == "approve", always: input["always"]?.boolValue == true)
            return ToolRunResult(content: ToolResults.status("answered"))
        }
        let waiting = jobs.tasks.filter { $0.value.pendingComputerUseRequest != nil }
        let id = input["job_id"]?.stringValue ?? (waiting.count == 1 ? waiting.first?.key : nil)
        guard let id else {
            return ToolRunResult(content: waiting.isEmpty ? ToolResults.noWaitingRequest : ToolResults.severalWaitingRequests, isError: true)
        }
        // A Mac step is approved through the visible card when it runs; here only the answer goes on to the job.
        jobs.tasks[id]?.pendingComputerUseRequest = nil
        jobs.followUp(jobID: id, text: decision == "approve" ? "Yes, go ahead." : ConsentReplyLabel.declineMessage)
        return ToolRunResult(content: ToolResults.status("answered"))
    }

    private func routinesTool(_ input: JSONValue, threadKey: String?) async -> ToolRunResult {
        let controller = proactive.coordinator.routines
        let action = input["action"]?.stringValue ?? ""
        if action == "list" {
            let lines = controller.routines.map { "- \($0.title) (routine_id \($0.id))" }.joined(separator: "\n")
            return text(lines.isEmpty ? "No routines yet." : lines)
        }
        let turn = threadKey.flatMap { jobs.request(threadKey: $0)?.turnID }
        // The app's review step stands in front of the routine tool (ProactiveKit "Routine tool").
        let decision = await environment.approvals.request(ApprovalRequest(
            kind: .externalTool, title: "Routine", detail: action, payload: input.compactString, threadKey: threadKey, turnID: turn
        ))
        guard decision != .decline else { return ToolRunResult(content: ToolResults.status("declined", message: "They said no."), isError: true) }
        if let id = input["routine_id"]?.stringValue {
            switch action {
            case "pause": controller.setPaused(id: id, true)
            case "resume": controller.setPaused(id: id, false)
            case "delete": controller.delete(id: id)
            case "run": _ = controller.launch(id: id, trigger: .manual)
            default: break
            }
            if ["pause", "resume", "delete", "run"].contains(action) { return ToolRunResult(content: ToolResults.status("completed")) }
        }
        // Days, a time of day and a time zone reach the routine too (`RoutineVoiceSchedule`).
        let fields = (try? JSONSerialization.jsonObject(with: Data(input.compactString.utf8))) as? [String: Any] ?? [:]
        let zone = input["timezone"]?.stringValue.flatMap(TimeZone.init(identifier:))
        let schedule: (intervalMinutes: Int?, minuteOfDay: Int?, weekdays: [Int]?)
        switch RoutineVoiceSchedule.parse(fields, timeZone: zone) {
        case .failure(let error): return failure(error.message)
        case .success(let parsed): schedule = parsed
        }
        // The request's own rules want `every_minutes`; a day or time schedule decides the interval itself.
        var requestFields = fields
        if requestFields["every_minutes"] == nil, schedule.minuteOfDay != nil || schedule.weekdays != nil {
            requestFields["every_minutes"] = ProactiveConstants.dailyIntervalMinutes
        }
        let requestText = (try? JSONSerialization.data(withJSONObject: requestFields)).flatMap { String(data: $0, encoding: .utf8) } ?? input.compactString
        guard let request = CodexAgentRoutineRequest.parse(requestText) else { return failure("That routine request isn't valid.") }
        guard let routine = controller.apply(
            request, jobID: input["job_id"]?.stringValue, schedule: schedule, runImmediately: input["run_immediately"]?.boolValue == true)
        else { return failure("No routine matched.") }
        return ToolRunResult(content: ToolResults.status("completed", extra: ["routine_id": .string(routine.id)]))
    }

    /// No card: it schedules nothing beyond this job.
    private func repeatThisJob(_ input: JSONValue, jobID: String?) -> ToolRunResult {
        let fields = (try? JSONSerialization.jsonObject(with: Data(input.compactString.utf8))) as? [String: Any] ?? [:]
        let controller = proactive.coordinator.routines
        let formatter = DateFormatter()
        formatter.doesRelativeDateFormatting = true
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        let outcome = JobRepeatRequest.parse(fields).flatMap { controller.applyJobRepeat($0, jobID: jobID, nextRunText: formatter.string(from:)) }
        switch outcome {
        case .failure(let error):
            return failure(error.message)
        case .success(let result):
            var extra: [String: JSONValue] = [:]
            if let next = result.nextRun { extra["next_run"] = .string(ISO8601DateFormatter().string(from: next)) }
            return ToolRunResult(content: ToolResults.status(result.status, message: result.message, extra: extra))
        }
    }

    /// It drives another app, so it asks. Only a track URI starts playback.
    private func playOnSpotify(_ input: JSONValue, threadKey: String?) async -> ToolRunResult {
        let query = input["query"]?.stringValue ?? ""
        let uri = input["spotify_uri"]?.stringValue
        guard let script = SpotifyPlayback.script(query: query, spotifyURI: uri) else { return failure("Say which song.") }
        let turn = threadKey.flatMap { jobs.request(threadKey: $0)?.turnID }
        let decision = await environment.approvals.request(ApprovalRequest(kind: .externalTool, title: "Play this on Spotify", payload: uri ?? query, threadKey: threadKey, turnID: turn))
        guard decision != .decline else { return ToolRunResult(content: ToolResults.status("declined", message: "They declined, so nothing played.")) }
        guard let output = await platform.runAppleScript(script) else { return failure("Spotify didn't respond.") }
        return ToolRunResult(content: ToolResults.status("completed", extra: ["summary": .string(SpotifyPlayback.summary(query: query, played: uri != nil, output: output))]))
    }

    var declinedArtifact: ToolRunResult { ToolRunResult(content: ToolResults.status("declined", message: "They said no."), isError: true) }

    /// A file inside a job's folder opens without a card when it is a plain document. Anything else asks:
    /// LaunchServices would launch an app, a script or a `.command`, which is a command by another door, even one a job
    /// wrote into its own folder. Symlinks resolve first. The path that opens is the resolved one.
    func artifactPath(_ path: String, title: String, needsPlainDocument: Bool, threadKey: String?) async -> (path: String, wasApproved: Bool)? {
        let resolved = jobs.store.book.jobs.lazy.compactMap { [environment] job in
            try? environment.confinement(workspace: URL(fileURLWithPath: job.folderPath)).resolve(path)
        }.first
        if let resolved, !needsPlainDocument || ArtifactOpening.isPlainDocument(resolved) { return (resolved.path, false) }
        let turn = threadKey.flatMap { jobs.request(threadKey: $0)?.turnID }
        let decision = await environment.approvals.request(ApprovalRequest(kind: .externalTool, title: title, payload: resolved?.path ?? path, threadKey: threadKey, turnID: turn))
        return decision == .decline ? nil : (resolved?.path ?? path, true)
    }

    private func noteTool(_ name: String, input: JSONValue, threadKey: String?, jobID: String?) -> ToolRunResult {
        let request = threadKey.flatMap { jobs.request(threadKey: $0) }
        guard let request else { return failure("A note belongs to a job or a Helpii's turn.") }
        let target: InkNoteTarget = jobID.map { .job(id: $0) } ?? .helpii(slug: request.helpiiSlug ?? "")
        var arguments: [String: String] = [:]
        for (key, value) in input.objectValue ?? [:] {
            arguments[key] = value.stringValue ?? value.boolValue.map { String($0) } ?? value.compactString
        }
        do {
            let result = try ink.applyTool(name, arguments: arguments, target: target, folder: request.workspace.path)
            return ToolRunResult(content: .string(result), isError: result.hasPrefix("Error"))
        } catch {
            return ToolRunResult(content: .string("Error: op failed: \(error.localizedDescription)"), isError: true)
        }
    }

    /// Finishes the research job's skill. Inactive until reviewed. Every cited URL must be one this job's searches
    /// returned, `SkillResearch.citedSources`.
    private func saveSkillDraft(_ input: JSONValue, jobID: String?, threadKey: String?) async -> ToolRunResult {
        guard let jobID, let slug = skillResearchSlugs[jobID] else { return failure("Only a skill research job can save a draft.") }
        let sources: [ResearchSource]
        do {
            let requested = input["source_urls"]?.arrayValue.map { SkillJSON.array($0.map { $0.stringValue.map(SkillJSON.string) ?? .null }) }
            sources = try SkillResearch.citedSources(requested: requested, observed: searchSources(threadKey: threadKey))
        } catch {
            return failure(error.localizedDescription)
        }
        let now = Date()
        let skill = LocalSkill(
            id: UUID(), name: input["name"]?.stringValue ?? "", summary: input["description"]?.stringValue ?? "",
            instructions: input["instructions"]?.stringValue ?? "", status: .draft, isEnabled: false, createdAt: now, updatedAt: now
        )
        var drafted = skill
        drafted.researchSources = sources
        do {
            try await skillsBridge.skillBackend.finishCreation(slug: slug, skill: drafted)
            await skillsBridge.skills.refreshLibrary()
            skillResearchSlugs[jobID] = nil
            return ToolRunResult(content: ToolResults.status("saved"))
        } catch {
            return failure(error.localizedDescription)
        }
    }

    /// This turn's hits from the lane, plus what earlier turns left in the stored thread (follow-ups, a relaunch).
    private func searchSources(threadKey: String?) -> [ResearchSource] {
        guard let threadKey else { return [] }
        var hits: [WebSearchHit] = []
        for case .assistant(let blocks) in ((try? environment.conversations.load(threadKey: threadKey))??.thread.items ?? []) {
            for block in blocks where block["type"]?.stringValue == "web_search_tool_result" {
                for item in block["content"]?.arrayValue ?? [] where item["type"]?.stringValue == "web_search_result" {
                    if let url = item["url"]?.stringValue { hits.append(WebSearchHit(url: url, title: item["title"]?.stringValue ?? url)) }
                }
            }
        }
        hits += jobs.searchHits[threadKey] ?? []
        return hits.map { ResearchSource(url: $0.url, title: $0.title) }
    }

    func finishedSkill(jobID: String) async -> String? {
        guard let slug = skillCreations[jobID] else { return nil }
        await skillsBridge.skills.refreshLibrary()
        return skillsBridge.skills.powerUps.first { $0.id == slug && !$0.isCreating }?.id
    }

    /// `startCreation`, then a research job.
    public func startSkillResearch(topic: String) async -> String? {
        guard let slug = try? await skillsBridge.skills.startCreation(rawText: topic) else { return nil }
        let job = jobs.startJob(JobStartRequest(title: "Researching a skill", prompt: SkillResearch.prompt(topic: topic)), offersCancelWindow: false)
        skillResearchSlugs[job.id] = slug
        skillCreations[job.id] = slug
        return job.id
    }
}

/// What may open from a job's folder with no card.
enum ArtifactOpening {
    static func isPlainDocument(_ url: URL) -> Bool {
        guard let type = UTType(filenameExtension: url.pathExtension) else { return false }
        if type.conforms(to: .executable) || type.conforms(to: .script) || type.conforms(to: .sourceCode) || type.conforms(to: .application) || type.conforms(to: .urlBookmarkData) { return false }
        let plain: [UTType] = [.image, .pdf, .audiovisualContent, .plainText, .rtf, .html, .commaSeparatedText, .json, .spreadsheet, .presentation]
        if plain.contains(where: type.conforms(to:)) { return true }
        return ["docx", "xlsx", "pptx", "doc", "xls", "ppt", "pages", "numbers", "key"].contains(url.pathExtension.lowercased())
    }
}
