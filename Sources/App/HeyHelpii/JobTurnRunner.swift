import HelpiiModel
import CompanionApp
import WorkApp
import Foundation
import JobsKit
import AppCore
import DocumentText

/// `JobTurnRunning`: maps Work's request and events onto the Companion's job lane. While `runTurn` is awaited the lane is the only writer
/// of the conversation's `thread`; display messages stay Work's.
@MainActor
final class ShellJobTurnRunner: JobTurnRunning {
    private let environment: AppContext
    private let access: ModelAccess
    private let companion: CompanionFeature
    private var steers: [String: [String]] = [:]
    private var running: Set<String> = []
    /// Work's tools for this turn's lane: the draft tool on a skill research job.
    var ownTools: (JobTurnRequest) -> [ToolDefinition] = { _ in [] }
    /// Folders `read` and `view_image` may also look in (the skill files). Nothing writes there.
    var readOnlyRoots: () -> [URL] = { [] }
    /// Work's extra-usage pause, asked before each further segment.
    var approveNextSegment: @MainActor (JobTurnRequest) async -> Bool = { _ in true }

    init(environment: AppContext, access: ModelAccess, companion: CompanionFeature) {
        self.environment = environment
        self.access = access
        self.companion = companion
    }

    func steer(threadKey: String, text: String) -> Bool {
        guard running.contains(threadKey) else { return false }
        steers[threadKey, default: []].append(text)
        return true
    }

    private func drain(_ threadKey: String) -> [String] {
        steers.removeValue(forKey: threadKey) ?? []
    }

    /// The lane loop is the Companion's (`runJobLane`): it offers and runs `mac_step`. Here: Work's types, the toolbox with its approvals and confinement, failure copy.
    func runTurn(_ request: JobTurnRequest, events: @escaping @MainActor (JobTurnEvent) -> Void) async -> JobTurnOutcome {
        running.insert(request.threadKey)
        defer {
            running.remove(request.threadKey)
            steers[request.threadKey] = nil
            environment.approvals.endTurn(threadKey: request.threadKey, turnID: request.turnID)
        }
        events(.launchStage(.connectingTools))
        let approvals = environment.approvals
        var toolbox = JobToolbox(
            workspace: request.workspace, confinement: environment.confinement(workspace: request.workspace), readConfinement: environment.confinement(workspace: request.workspace, additional: readOnlyRoots() + [Self.commandOutputFolder(environment), JobsLane.jobAssetsFolder(environment.paths.support)]), threadKey: request.threadKey, turnID: request.turnID,
            approvals: { await approvals.request($0) })
        toolbox.commandOutputFolder = Self.commandOutputFolder(environment)
        let threadKey = request.threadKey
        let stream = StreamMapper(events: events)
        let diffs = JobFileDiffCollector(turnStartedAt: Date())
        defer { events(.fileDiffs(diffs.turnCompleted())) }
        events(.launchStage(.loadingPreferences))
        var lane = CompanionJobLaneRequest(
            kind: request.isRoutineRun ? .routineRun : (request.helpiiSlug == nil ? .job : .helpii), jobID: request.jobID, jobName: request.title, threadKey: request.threadKey, turnID: request.turnID,
            prompt: request.prompt, attachmentBlocks: await Self.attachmentBlocks(request.attachments), systemAdditions: request.systemAdditions)
        lane.ownTools = ownTools(request)
        lane.turnNote = request.turnNote
        lane.goal = request.goal
        let approveNext = approveNextSegment
        lane.approveNextSegment = { await approveNext(request) }
        let access = access
        events(.launchStage(.openingConversation))
        let resources = CompanionLaneResources(
            key: { try access.key() }, model: { configuration, key in try await access.model(for: configuration, key: key) }, runner: access.runner)
        do {
            let (result, model) = try await companion.runJobLane(
                lane, resources: resources,
                executeTool: { [weak self] call in
                    await self?.executeCollecting(call, diffs: diffs, toolbox: toolbox, threadKey: threadKey, events: events)
                        ?? ToolRunResult(content: ToolResults.cancelled, isError: true)
                },
                onEvent: { event in
                    switch event {
                    case .tool(let name, let argument): events(.tool(name: name, argument: argument))
                    case .programBatch(let batch): events(.programBatch(batch))
                    case .stream(let box): stream.handle(box.event)
                    }
                },
                drainSteers: { [weak self] in self?.drain(threadKey) ?? [] })
            return Self.outcome(result, model: model)
        } catch is CancellationError {
            environment.approvals.cancelThread(request.threadKey)
            return .cancelled
        } catch ModelAccess.Failure.noKey {
            return .failed(message: ModelFailureCopy(kind: .keyNeedsAttention).line)
        } catch CompanionLaneAccess.Failure.gone {
            return .failed(message: "I couldn't open this conversation.")
        } catch {
            return .failed(message: ModelFailureCopy(error: error).line)
        }
    }

    /// A command is looked at before and after it runs; a write or edit that worked is a created or changed file.
    private func executeCollecting(
        _ call: StreamedToolCall, diffs: JobFileDiffCollector, toolbox: JobToolbox, threadKey: String, events: @escaping @MainActor (JobTurnEvent) -> Void
    ) async -> ToolRunResult {
        switch call.name {
        case JobTools.runCommand.name:
            let command = call.input["command"]?.stringValue ?? ""
            diffs.commandStarted(command)
            let result = await execute(call, toolbox: toolbox, threadKey: threadKey, events: events)
            let found = diffs.commandCompleted(command, output: CompanionFeature.programText(result.content))
            if !found.isEmpty { events(.fileDiffs(found)) }
            return result
        case JobTools.write.name, JobTools.edit.name:
            guard let raw = call.input["path"]?.stringValue else { return await execute(call, toolbox: toolbox, threadKey: threadKey, events: events) }
            let expanded = (raw as NSString).expandingTildeInPath
            let path = expanded.hasPrefix("/") ? expanded : toolbox.workspace.appendingPathComponent(expanded).path
            let existed = FileManager.default.fileExists(atPath: path)
            let result = await execute(call, toolbox: toolbox, threadKey: threadKey, events: events)
            if !result.isError { events(.fileDiffs(diffs.fileWritten(path: URL(fileURLWithPath: path).standardizedFileURL.path, existedBefore: existed))) }
            return result
        default:
            return await execute(call, toolbox: toolbox, threadKey: threadKey, events: events)
        }
    }

    private func execute(_ call: StreamedToolCall, toolbox: JobToolbox, threadKey: String, events: @MainActor (JobTurnEvent) -> Void) async -> ToolRunResult {
        if JobToolbox.handled.contains(call.name) { return await toolbox.run(call) }
        switch call.name {
        case JobTools.progress.name:
            events(.commentary(call.input["note"]?.stringValue ?? ""))
            return ToolRunResult(content: ToolResults.status("shown"))
        case JobTools.updatePlan.name:
            // Each step keeps its status; an unknown one reads as pending.
            let steps = (call.input["plan"]?.arrayValue ?? []).compactMap { item -> JobPlanStep? in
                guard let text = item["step"]?.stringValue else { return nil }
                let status = item["status"]?.stringValue.flatMap(JobPlanStep.Status.init(rawValue:)) ?? .pending
                return JobPlanStep(text: String(text.prefix(JobTools.planStepCharacters)), status: status)
            }
            events(.plan(Array(steps.prefix(JobTools.planStepsKept))))
            return ToolRunResult(content: ToolResults.status("shown"))
        default:
            if let result = await environment.features.work?.execute(call, threadKey: threadKey) { return result }
            return JobToolbox.failure("\(call.name) isn't available right now.")
        }
    }

    /// Where a cut `bash` output is kept whole; the job's `read` may open it.
    static func commandOutputFolder(_ environment: AppContext) -> URL {
        environment.paths.support.appendingPathComponent("CommandOutput", isDirectory: true)
    }

    /// Images as images, office files as extracted text, anything else named. A bad file never blocks the turn.
    static func attachmentBlocks(_ urls: [URL]) async -> [JSONValue] {
        var blocks: [JSONValue] = []
        for url in urls {
            let type = ["png": "image/png", "jpg": "image/jpeg", "jpeg": "image/jpeg", "gif": "image/gif", "webp": "image/webp"][url.pathExtension.lowercased()]
            if let type, let data = try? Data(contentsOf: url) {
                blocks.append(ContentBlock.image(base64: data.base64EncodedString(), mediaType: type))
            } else if ["docx", "pptx", "xlsx"].contains(url.pathExtension.lowercased()) {
                if let extraction = try? await DocumentTextExtractor.extract(from: url) {
                    blocks.append(ContentBlock.text("[Attached: \(url.lastPathComponent)]\n" + extraction.formattedText))
                } else {
                    blocks.append(ContentBlock.text("[Attachment unavailable: \(url.lastPathComponent). Its contents were not read.]"))
                }
            } else {
                blocks.append(ContentBlock.text("[Attached: \(url.path)]"))
            }
        }
        return blocks
    }

    private static func outcome(_ result: TurnResult, model: ModelInfo) -> JobTurnOutcome {
        var usage: JobTurnUsage?
        if let response = result.finalResponse {
            let tokens = response.usage
            usage = JobTurnUsage(
                model: response.model ?? model.id,
                usage: AnthropicUsage(
                    inputTokens: tokens.inputTokens, cacheCreationInputTokens: tokens.cacheCreationInputTokens, cacheReadInputTokens: tokens.cacheReadInputTokens,
                    outputTokens: tokens.outputTokens))
        }
        if case .refused(_, let explanation) = result.ending, result.text.isEmpty {
            return .failed(message: explanation ?? "The model declined this.")
        }
        // It says so.
        if JobKeepGoing.continues(after: result.ending) { return .failed(message: JobKeepGoing.pausedLine) }
        if let line = TurnLimitCopy.line(for: result.ending) {
            return result.text.isEmpty ? .failed(message: line) : .finished(text: result.text + "\n\n" + line, usage: usage)
        }
        return .finished(text: result.text, usage: usage)
    }
}

/// Stream events to what the job's surfaces show. A note tool's input so far goes out whole; `InkBridge` turns it into note text.
/// Main-actor and synchronous: the lane delivers events in order on the main actor, and live note JSON is concatenated, so no event may overtake another.
@MainActor
final class StreamMapper {
    private let events: @MainActor (JobTurnEvent) -> Void
    private var noteInput: [String: String] = [:]
    private var thinking = ""

    init(events: @escaping @MainActor (JobTurnEvent) -> Void) { self.events = events }

    private func note(id: String, delta: String) -> String {
        noteInput[id, default: ""] += delta
        return noteInput[id] ?? ""
    }

    private var lastHeading: String?

    /// A part's leading bold heading, 1 to 80 characters (the runner's `C5`), once per part.
    private func heading(delta: String) -> String? {
        thinking += delta
        guard let heading = ThinkingHeading.leading(in: ThinkingHeading.currentPart(of: thinking)), heading != lastHeading else { return nil }
        lastHeading = heading
        return heading
    }

    func handle(_ event: ModelStreamEvent) {
        switch event {
        case .textDelta(let delta):
            events(.textDelta(delta))
        case .thinkingDelta(let delta):
            if let heading = heading(delta: delta) { events(.thinking(heading)) }
        case .messageStarted, .toolCallStarted:
            thinking = ""  // A new message or call starts a new reasoning part.
        case .webSearchResults(let hits):
            events(.searchResults(hits))
        case .toolInputDelta(let id, let name, let partial):
            guard JobTools.noteTools.contains(where: { $0.name == name }) else { return }
            events(.noteStreamed(tool: name, arguments: note(id: id, delta: partial)))
        default:
            break
        }
    }
}
