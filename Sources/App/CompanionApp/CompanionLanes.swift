import HelpiiModel
import DrawingPacing
import Foundation
import AppCore
import TakeoverKit

/// DrawingProgram's statement scanner (`DrawingPacing.StatementScanner`, which `LiveSession` feeds on), so the parser cuts programs where the engine does.
struct CompanionStatementScanner: StatementBoundaryScanning {
    private var scanner = StatementScanner()
    mutating func statementEnds(in code: String) -> [Int] { scanner.scan(code) }
}

/// Every lane HelpiiModel defines, on the person's own key. The key is read when about to send and never logged.
@MainActor public final class CompanionLaneAccess {
    private let composition: () -> CompanionFeature?

    init(composition: @escaping () -> CompanionFeature?) { self.composition = composition }

    public enum Failure: Error { case noKey, gone }

    func resources() throws -> (CompanionFeature, APIKey) {
        guard let owner = composition() else { throw Failure.gone }
        guard let key = (try? owner.environment.keys.currentKey()) ?? nil, !key.isBlank else { throw Failure.noKey }
        return (owner, key)
    }

    public func configuration(for lane: Lane) -> LaneConfiguration {
        var environment = LaneEnvironment()
        if let owner = composition() { environment = owner.laneEnvironment() }
        return LaneBuilder.configuration(for: lane, environment: environment)
    }

    /// One request, no client tools, the reply's text. Relay, labels, interview, starter plan, sweep, research, morning invitation,
    /// compaction and dictation cleanup all run through this.
    public func oneShot(_ lane: Lane, systemAddition: String? = nil, user: String) async throws -> String {
        var configuration = configuration(for: lane)
        if let systemAddition { configuration.system += "\n\n" + systemAddition }
        return try await run(configuration, user: user).text
    }

    public func run(_ configuration: LaneConfiguration, user: String) async throws -> TurnResult {
        let (owner, key) = try resources()
        let model = try await owner.resolveModel(key: key, configuration: configuration)
        var thread = ConversationThread()
        thread.appendUser(text: user)
        let hooks = TurnHooks(execute: { _ in ToolRunResult(content: ToolResults.neverRan, isError: true) })
        return try await owner.turnRunner.run(configuration: configuration, model: model, key: key, thread: &thread, hooks: hooks)
    }
}

/// One turn of the job lanes. JobsKit stays out of this feature: the shell maps `JobTurnRequest` and `JobTurnEvent` onto these.
public struct CompanionJobLaneRequest {
    public enum Kind: Sendable { case job, helpii, routineRun }
    public var kind: Kind
    public var jobID: String?
    public var jobName: String?
    public var threadKey: String
    public var turnID: String
    public var prompt: String
    public var attachmentBlocks: [JSONValue]
    public var systemAdditions: [String]
    /// The app's own tools for this job, offered directly.
    public var ownTools: [ToolDefinition] = []
    /// After the user message.
    public var turnNote: String?
    /// Nil uses this turn's prompt.
    public var goal: String?
    /// Asked before each further segment of a long turn; false ends it there.
    public var approveNextSegment: @MainActor () async -> Bool = { true }

    public init(
        kind: Kind, jobID: String?, jobName: String?, threadKey: String, turnID: String, prompt: String, attachmentBlocks: [JSONValue], systemAdditions: [String]
    ) {
        self.kind = kind
        self.jobID = jobID
        self.jobName = jobName
        self.threadKey = threadKey
        self.turnID = turnID
        self.prompt = prompt
        self.attachmentBlocks = attachmentBlocks
        self.systemAdditions = systemAdditions
    }
}

/// Where a job turn gets its key and model. The shell's `ModelAccess` shares its discovered models with the other outside-voice lanes.
public struct CompanionLaneResources {
    public var key: () throws -> APIKey
    public var model: (LaneConfiguration, APIKey) async throws -> ModelInfo
    public var runner: TurnRunner
    public init(key: @escaping () throws -> APIKey, model: @escaping (LaneConfiguration, APIKey) async throws -> ModelInfo, runner: TurnRunner) {
        self.key = key
        self.model = model
        self.runner = runner
    }
}

public enum CompanionJobLaneEvent: Sendable, Equatable {
    case stream(ModelStreamEventBox)
    case tool(name: String, argument: String?)
    /// An `exec` program's batch so far (the runner's `batch` event).
    case programBatch(HelpiiProgramBatch)
}

/// `ModelStreamEvent` has no `Equatable`; the box compares by nothing, and only carries.
public struct ModelStreamEventBox: Sendable, Equatable {
    public let event: ModelStreamEvent
    public init(_ event: ModelStreamEvent) { self.event = event }
    public static func == (lhs: Self, rhs: Self) -> Bool { false }
}

extension CompanionFeature {
    /// Lane loop for jobs and Helpiis. While it runs it is the only writer of the conversation's `thread`; Work keeps
    /// display messages. `executeTool` runs the shell's file and command tools with their approvals and confinement.
    /// `mac_step` runs here.
    public func runJobLane(
        _ request: CompanionJobLaneRequest, resources: CompanionLaneResources? = nil, executeTool: @escaping @MainActor (StreamedToolCall) async -> ToolRunResult,
        onEvent: @escaping @MainActor (CompanionJobLaneEvent) -> Void, drainSteers: @escaping @MainActor () -> [String]
    ) async throws -> (result: TurnResult, model: ModelInfo) {
        var lane = laneEnvironment()
        lane.jobOwnTools = request.ownTools
        lane.offersMacStep = request.jobID != nil
        // A job shows its plan; a turn without one (a Helpii's) writes its live note.
        lane.hasJob = request.jobID != nil
        lane.jobProgress = request.jobID != nil ? .plan : .note
        let kind: Lane =
            switch request.kind {
            case .job: .job
            case .helpii: .helpii
            case .routineRun: .routineRun
            }
        var configuration = LaneBuilder.configuration(for: kind, environment: lane)
        if !request.systemAdditions.isEmpty { configuration.system += "\n\n" + request.systemAdditions.joined(separator: "\n\n") }
        configuration.wrapUpCopy = .keepsGoing  // Segments carry on (JobKeepGoing); no "wrap up now" at 80%.

        let key: APIKey
        let model: ModelInfo
        if let resources {
            key = try resources.key()
            model = try await resources.model(configuration, key)
        } else {
            key = try laneAccess.resources().1
            model = try await resolveModel(key: key, configuration: configuration)
        }
        guard var record = try environment.conversations.load(threadKey: request.threadKey) else { throw CompanionLaneAccess.Failure.gone }
        var thread = record.thread
        thread.appendUser(text: request.prompt, attachments: request.attachmentBlocks)
        if let note = request.turnNote { thread.appendNote(note) }
        // One call, as the model makes it directly or as an `exec` program makes it: shown, then `mac_step` here, else
        // the shell's tools. Inside a program a call is not shown as its own step.
        let runQuiet: @MainActor (StreamedToolCall) async -> ToolRunResult = { [weak self] call in
            if call.name == JobTools.macStep.name, let self {
                return await self.runMacStep(call, jobID: request.jobID, jobName: request.jobName)
            }
            return await executeTool(call)
        }
        let runOne: @MainActor (StreamedToolCall) async -> ToolRunResult = { call in
            onEvent(.tool(name: call.name, argument: Self.toolArgument(call)))
            return await runQuiet(call)
        }
        let programTools = Set(configuration.programTools.map(\.name))
        let hooks = TurnHooks(
            execute: { [weak self] call in
                if call.name == JobTools.execName, !programTools.isEmpty, let self {
                    await onEvent(.tool(name: call.name, argument: nil))
                    return await self.runProgram(
                        call, threadKey: request.threadKey, programTools: programTools, runOne: runQuiet, executeTool: executeTool,
                        onBatch: { onEvent(.programBatch($0)) })
                }
                return await runOne(call)
            },
            onEvent: { event in await MainActor.run { onEvent(.stream(ModelStreamEventBox(event))) } },
            drainSteers: { await MainActor.run { drainSteers() } })

        do {
            let runner = resources?.runner ?? turnRunner
            // A limit ends a segment, not the job.
            let result = try await JobKeepGoing.run(
                goal: request.goal ?? request.prompt, thread: &thread,
                onSegment: { DrawingFlowLog.logger.notice("job: segment \($0) of a long job") },
                approveNext: { await request.approveNextSegment() },
                segment: { try await runner.run(configuration: configuration, model: model, key: key, thread: &$0, hooks: hooks) },
                save: { [self] in saveLaneThread(&$0, record: &record) })
            saveLaneThread(&thread, record: &record)
            environment.approvals.endTurn(threadKey: request.threadKey, turnID: request.turnID)
            return (result, model)
        } catch {
            // What already happened stays in the thread, so a follow-up can continue it.
            saveLaneThread(&thread, record: &record)
            environment.approvals.endTurn(threadKey: request.threadKey, turnID: request.turnID)
            throw error
        }
    }

    private func saveLaneThread(_ thread: inout ConversationThread, record: inout ConversationRecord) {
        if let fresh = try? environment.conversations.load(record.id) { record = fresh }
        record.thread = thread
        record.updatedAt = Date()
        try? environment.conversations.save(record)
    }

    /// An `exec` program (`ss`, class `script`): each tool it calls runs as a direct call would, shown only through the
    /// program's batch line; its progress lines go out as the `progress` tool's; long output is written to
    /// `tmp/exec-output/<call>.txt` in the work's folder; the job's store is kept across turns and launches.
    /// `update_plan` may be called too.
    func runProgram(
        _ call: StreamedToolCall, threadKey: String, programTools: Set<String>, runOne: @escaping @MainActor (StreamedToolCall) async -> ToolRunResult,
        executeTool: @escaping @MainActor (StreamedToolCall) async -> ToolRunResult,
        onBatch: @escaping @MainActor (HelpiiProgramBatch) -> Void = { _ in }
    ) async -> ToolRunResult {
        let storeURL = Self.programStoreURL(support: environment.paths.support, threadKey: threadKey)
        let store = (try? Data(contentsOf: storeURL)).flatMap { try? JSONValue.parse($0) }?.objectValue ?? [:]
        let allowed = programTools.union([JobTools.updatePlan.name])
        let counter = ProgramCallCounter()
        let programID = call.id
        // Searches and page reads make up the program's one live line, sent as it changes.
        let tracker = HelpiiProgramBatchTracker(id: programID)
        let result = await ExecProgram().run(
            code: call.input["code"]?.stringValue ?? "", store: store, hasTool: { allowed.contains($0) },
            callTool: { name, arguments in
                let inner = StreamedToolCall(id: "\(programID):\(counter.next())", name: name, input: arguments)
                let entry = HelpiiProgramBatchTracker.entry(name: name, input: arguments)
                if let entry {
                    await MainActor.run { if tracker.started(entry) { onBatch(tracker.batch) } }
                }
                let outcome = await runOne(inner)
                if let entry {
                    await MainActor.run {
                        tracker.finished(entry)
                        onBatch(tracker.batch)
                    }
                }
                return ExecProgram.Answer(text: Self.programText(outcome.content), ok: !outcome.isError)
            },
            onProgress: { line in
                Task { @MainActor in _ = await runOne(StreamedToolCall(id: "\(programID):progress", name: JobTools.progress.name, input: ["note": .string(line)])) }
            },
            saveOutput: { text in
                let path = "tmp/exec-output/\(programID.replacingOccurrences(of: "[^A-Za-z0-9_.-]", with: "_", options: .regularExpression)).txt"
                let written = await executeTool(StreamedToolCall(id: "\(programID):saved-output", name: JobTools.write.name, input: ["path": .string(path), "content": .string(text)]))
                return written.isError ? nil : "\(path) (in this work's folder)"
            })
        if let changed = result.store {
            try? FileManager.default.createDirectory(at: storeURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? JSONValue.object(changed).encodedData().write(to: storeURL, options: .atomic)
        }
        return ToolRunResult(content: .string(result.output), isError: !result.ok)
    }

    /// Where a job's `store(...)` values live between its programs.
    nonisolated static func programStoreURL(support: URL, threadKey: String) -> URL {
        let name = String(threadKey.replacingOccurrences(of: "[^A-Za-z0-9_-]", with: "_", options: .regularExpression).prefix(100))
        return support.appendingPathComponent("JobPrograms", isDirectory: true).appendingPathComponent(name + ".json")
    }

    /// `ea`: a tool result's text, its text blocks joined.
    nonisolated public static func programText(_ content: JSONValue) -> String {
        if let text = content.stringValue { return text }
        if let blocks = content.arrayValue {
            return blocks.compactMap { $0["type"]?.stringValue == "text" ? $0["text"]?.stringValue : nil }.joined(separator: "\n")
        }
        return content.compactString
    }

    nonisolated static func toolArgument(_ call: StreamedToolCall) -> String? {
        for field in ["path", "command", "url", "query", "note", "step"] {
            if let value = call.input[field]?.stringValue { return value }
        }
        return nil
    }
}

/// Numbers the calls of one program (`<call id>:1`, `:2`, …).
final class ProgramCallCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    func next() -> Int { lock.lock(); defer { lock.unlock() }; count += 1; return count }
}
