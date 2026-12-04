import Foundation

/// How a turn treats its tool calls: which run together, which wait, which never start early.
public struct ToolCallPolicy: Sendable, Equatable {
    /// They run concurrently on a spoken turn.
    public static let voiceReadOnlyNames: Set<String> = [
        "file_read", "file_list", "helpii_memory", "session_status", "helpii_artifacts", "google_calendar_find_events", "find_jobs",
    ]
    /// They move the screen, so they wait while the answer points at it.
    public static let opensNames: Set<String> = ["open_url", "open_artifact", "reveal_artifact", "open_agent_dashboard", "play_on_spotify"]
    /// Never start as the stream reveals them.
    public static let neverEagerNames: Set<String> = ["offer_screen_takeover", "start_screen_takeover", "end_screen_takeover"]
    /// Still runs when the turn has moved on.
    public static let exemptName = "show_result"
    /// Consecutive call cap: the 7th and later get `tool_limit_reached`.
    public static let consecutiveCallCap = 7

    public var concurrentNames: Set<String>
    /// Commands and external actions keep visible approval, so a gated tool never starts by itself.
    public var approvalGatedNames: Set<String>
    /// Calls start as the stream reveals them, while the answer is still being spoken.
    public var startsAsStreamReveals: Bool
    /// `tool_limit_reached` from this call on. Nil turns the cap off.
    public var callCap: Int?

    public init(concurrentNames: Set<String>, approvalGatedNames: Set<String> = [JobTools.runCommand.name], startsAsStreamReveals: Bool, callCap: Int?) {
        self.concurrentNames = concurrentNames
        self.approvalGatedNames = approvalGatedNames
        self.startsAsStreamReveals = startsAsStreamReveals
        self.callCap = callCap
    }

    /// A spoken turn.
    public static let voice = ToolCallPolicy(concurrentNames: voiceReadOnlyNames, startsAsStreamReveals: true, callCap: consecutiveCallCap)

    /// A job: reads go together, nothing starts until the response ends, and there is no cap beyond the step limit.
    public static func job(tools: [ToolDefinition]) -> ToolCallPolicy {
        ToolCallPolicy(concurrentNames: Set(tools.filter(\.isReadOnly).map(\.name)), startsAsStreamReveals: false, callCap: nil)
    }

    public func startsEagerly(_ call: StreamedToolCall, answerPointsAtScreen: Bool) -> Bool {
        guard startsAsStreamReveals else { return false }
        if Self.neverEagerNames.contains(call.name) || approvalGatedNames.contains(call.name) { return false }
        if answerPointsAtScreen, Self.opensNames.contains(call.name) { return false }
        return true
    }

    /// Opens that must wait until the drawing has been told.
    public func deferredOpens(in calls: [StreamedToolCall], answerPointsAtScreen: Bool) -> [StreamedToolCall] {
        guard startsAsStreamReveals, answerPointsAtScreen else { return [] }
        return calls.filter { Self.opensNames.contains($0.name) }
    }
}

/// What a tool returned, ready for a `tool_result` block.
public struct ToolRunResult: Sendable, Equatable {
    public var content: JSONValue
    public var isError: Bool
    /// Extra blocks such as a fresh screenshot.
    public var attachments: [JSONValue]
    /// The turn ends with this result: the results join the thread and no further request is sent. A drive that started
    /// carries on in its own turn, so the turn that started it asks nothing more and its words so far are its last.
    public var endsTurn: Bool

    public init(content: JSONValue, isError: Bool = false, attachments: [JSONValue] = [], endsTurn: Bool = false) {
        self.content = content
        self.isError = isError
        self.attachments = attachments
        self.endsTurn = endsTurn
    }

    func block(callID: String) -> JSONValue {
        let text = content.stringValue ?? content.compactString
        if attachments.isEmpty { return ContentBlock.toolResult(id: callID, content: text, isError: isError) }
        return ContentBlock.toolResult(id: callID, blocks: attachments + [ContentBlock.text(text)], isError: isError)
    }
}

public actor ToolCallRunner {
    public typealias Execute = @Sendable (StreamedToolCall) async -> ToolRunResult
    public typealias IsCurrent = @Sendable () async -> Bool

    private let policy: ToolCallPolicy
    private let schemas: [String: JSONValue]
    private let isCurrent: IsCurrent
    private let execute: Execute
    private var tasks: [String: Task<ToolRunResult, Never>] = [:]
    private var lastOrderedTask: Task<ToolRunResult, Never>?
    private var exemptIDs: Set<String> = []
    private var callCount = 0

    public init(policy: ToolCallPolicy, tools: [ToolDefinition] = [], isCurrent: @escaping IsCurrent = { true }, execute: @escaping Execute) {
        self.policy = policy
        schemas = Dictionary(tools.map { ($0.name, $0.inputSchema) }, uniquingKeysWith: { first, _ in first })
        self.isCurrent = isCurrent
        self.execute = execute
    }

    /// As the stream reveals a finished call. Does nothing for calls that must wait.
    public func offer(_ call: StreamedToolCall, answerPointsAtScreen: Bool) {
        if policy.startsEagerly(call, answerPointsAtScreen: answerPointsAtScreen) { start(call) }
    }

    /// Starts a call once. Reads get their own task. Actions chain behind the previous action.
    public func start(_ call: StreamedToolCall) {
        guard tasks[call.id] == nil else { return }
        callCount += 1
        if call.name == ToolCallPolicy.exemptName { exemptIDs.insert(call.id) }

        if let cap = policy.callCap, callCount >= cap {
            let limited = ToolRunResult(content: ToolResults.toolLimitReached, isError: true)
            tasks[call.id] = Task { limited }
            return
        }

        let run = runner(for: call)
        if policy.concurrentNames.contains(call.name) {
            tasks[call.id] = Task { await run() }
        } else {
            let previous = lastOrderedTask
            let task = Task<ToolRunResult, Never> {
                _ = await previous?.value
                return await run()
            }
            tasks[call.id] = task
            lastOrderedTask = task
        }
    }

    public func hasStarted(_ call: StreamedToolCall) -> Bool { tasks[call.id] != nil }

    /// A call that was taken elsewhere: its result is already known, and `collect` returns it in its place. It counts toward the cap.
    public func record(_ call: StreamedToolCall, result: ToolRunResult) {
        guard tasks[call.id] == nil else { return }
        callCount += 1
        tasks[call.id] = Task { result }
    }

    /// Stops every call except the exempt one. A call still waiting reports `cancelled` and never runs; a running one sees
    /// cancellation through its task.
    public func cancelAll() {
        for (id, task) in tasks where !exemptIDs.contains(id) { task.cancel() }
    }

    /// Starts anything not yet started, then waits for every call. Results come back in `calls` order whatever finished first.
    /// Cancelling the caller stops the calls, so a cancelled turn does not wait for its tools to finish on their own.
    public func collect(_ calls: [StreamedToolCall]) async -> [JSONValue] {
        await collectEndingTurn(calls).blocks
    }

    /// As `collect`, and whether any result ends the turn (`ToolRunResult.endsTurn`).
    public func collectEndingTurn(_ calls: [StreamedToolCall]) async -> (blocks: [JSONValue], endsTurn: Bool) {
        await withTaskCancellationHandler {
            await collectInOrder(calls)
        } onCancel: {
            Task { await self.cancelAll() }
        }
    }

    private func collectInOrder(_ calls: [StreamedToolCall]) async -> (blocks: [JSONValue], endsTurn: Bool) {
        for call in calls { start(call) }
        var blocks: [JSONValue] = []
        var endsTurn = false
        for call in calls {
            guard let task = tasks[call.id] else {
                blocks.append(ToolRunResult(content: ToolResults.neverRan, isError: true).block(callID: call.id))
                continue
            }
            let result = await task.value
            endsTurn = endsTurn || result.endsTurn
            blocks.append(result.block(callID: call.id))
        }
        return (blocks, endsTurn)
    }

    private func runner(for call: StreamedToolCall) -> @Sendable () async -> ToolRunResult {
        let isCurrent = self.isCurrent
        let execute = self.execute
        let schema = schemas[call.name]
        return {
            let exempt = call.name == ToolCallPolicy.exemptName
            if !exempt, Task.isCancelled { return ToolRunResult(content: ToolResults.cancelled) }
            if !exempt, !(await isCurrent()) { return ToolRunResult(content: ToolResults.cancelled) }
            if call.inputIsMalformed { return ToolRunResult(content: ToolResults.invalidJSON(raw: call.rawInput), isError: true) }
            if let schema {
                let problems = ToolInputValidator.problems(in: call.input, schema: schema)
                if !problems.isEmpty { return ToolRunResult(content: ToolResults.invalidInput(problems), isError: true) }
            }
            let result = await execute(call)
            // A reply that arrives after they moved on is discarded.
            if !exempt, !(await isCurrent()) { return ToolRunResult(content: ToolResults.superseded) }
            return result
        }
    }
}

/// Refuses a repeat of work started moments ago: `sessions_spawn` compares the words of each new task against recent
/// claims.
public struct SpawnRepeatGuard: Sendable, Equatable {
    public static let windowSeconds: TimeInterval = 30
    public static let similarityThreshold = 0.6
    public static let minimumWordLength = 3

    private struct Claim: Sendable, Equatable {
        var words: Set<String>
        var at: Date
        var jobID: String?
        var startedName: String?
    }

    private var claims: [Claim] = []

    public init() {}

    /// Lowercase alphanumeric words longer than two characters.
    static func words(in task: String) -> Set<String> {
        Set(task.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted).filter { $0.count >= minimumWordLength })
    }

    static func similarity(_ first: Set<String>, _ second: Set<String>) -> Double {
        let union = first.union(second).count
        return union < 1 ? 0 : Double(first.intersection(second).count) / Double(union)
    }

    public enum Decision: Sendable, Equatable {
        case proceed
        /// A repeat. Returns `already_started`.
        case refused(startedSecondsAgo: Int, jobID: String?, startedName: String? = nil)
    }

    /// Claims the task unless it repeats a recent one. A task with no usable words is never refused.
    public mutating func claim(task: String, now: Date, jobID: String? = nil) -> Decision {
        claims.removeAll { now.timeIntervalSince($0.at) > Self.windowSeconds }
        let words = Self.words(in: task)
        guard !words.isEmpty else { return .proceed }
        if let earlier = claims.first(where: { Self.similarity(words, $0.words) >= Self.similarityThreshold }) {
            return .refused(startedSecondsAgo: Int(now.timeIntervalSince(earlier.at)), jobID: earlier.jobID, startedName: earlier.startedName)
        }
        claims.append(Claim(words: words, at: now, jobID: jobID))
        return .proceed
    }

    public static let releasingStatuses: Set<String> = ["error", "unavailable", "blocked", "paywall", "already_started"]

    public mutating func record(task: String, status: String, startedName: String?) {
        let words = Self.words(in: task)
        guard let index = claims.lastIndex(where: { $0.words == words }) else { return }
        if Self.releasingStatuses.contains(status) {
            claims.remove(at: index)
        } else {
            claims[index].startedName = startedName
        }
    }

    /// Records which job a claim became, so a later repeat can name it.
    public mutating func attach(jobID: String, toTask task: String) {
        let words = Self.words(in: task)
        guard let index = claims.lastIndex(where: { $0.words == words }) else { return }
        claims[index].jobID = jobID
    }
}
