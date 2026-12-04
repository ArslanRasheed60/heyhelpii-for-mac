import Foundation

/// How one model turn ended.
public struct TurnResult: Sendable, Equatable {
    public enum Ending: Sendable, Equatable {
        case finished
        case truncated
        case refused(category: String?, explanation: String?)
        case contextWindowExceeded
        /// Limits. Over the wall the person is told a retry resumes.
        case overStepLimit(limit: Int)
        case overWallLimit(seconds: TimeInterval)
        case pauseTurnLimit
    }

    public var ending: Ending
    public var finalResponse: ModelResponse?
    public var steps: Int
    /// All visible text of the last response.
    public var text: String
    /// Compactions of the thread during this turn (`JobCompaction`), in order.
    public var compactions: [JobCompaction.Record] = []
}

/// What the app plugs into a turn.
public struct TurnHooks: Sendable {
    public typealias Execute = @Sendable (StreamedToolCall) async -> ToolRunResult

    /// Runs a tool that passed validation. Approval and confinement happen here, in the app.
    public var execute: Execute
    /// Fires for every stream event, in order.
    public var onEvent: @Sendable (ModelStreamEvent) async -> Void
    /// Words queued for a running job. They join the next request of the tool loop.
    public var drainSteers: @Sendable () async -> [String]
    /// False once the turn has moved on. Calls then return `cancelled` instead of running.
    public var isCurrent: @Sendable () async -> Bool
    /// Whether the answer being spoken points at the screen, so opens wait.
    public var answerPointsAtScreen: @Sendable () async -> Bool
    /// Nil runs it now.
    public var holdOpen: @Sendable (StreamedToolCall) async -> ToolRunResult?

    public init(
        execute: @escaping Execute, onEvent: @escaping @Sendable (ModelStreamEvent) async -> Void = { _ in },
        drainSteers: @escaping @Sendable () async -> [String] = { [] }, isCurrent: @escaping @Sendable () async -> Bool = { true },
        answerPointsAtScreen: @escaping @Sendable () async -> Bool = { false }, holdOpen: @escaping @Sendable (StreamedToolCall) async -> ToolRunResult? = { _ in nil }
    ) {
        self.execute = execute
        self.onEvent = onEvent
        self.drainSteers = drainSteers
        self.isCurrent = isCurrent
        self.answerPointsAtScreen = answerPointsAtScreen
        self.holdOpen = holdOpen
    }
}

/// Runs a lane's request and tool loop on an append-only thread. The caller owns the thread and persists it as it grows.
public struct TurnRunner: Sendable {
    /// A hosted tool loop can pause. Bounded so it cannot resume forever.
    public static let pauseTurnLimit = 5

    private let client: ModelClient
    private let clock: any ModelClock

    public init(client: ModelClient, clock: any ModelClock = SystemModelClock()) {
        self.client = client
        self.clock = clock
    }

    /// One request, recorded and run nowhere: no tools, no compaction. Thinking is left out, since it would be replayed
    /// after a history it was not made for.
    public func prefetchFirstResponse(
        configuration: LaneConfiguration, model: ModelInfo, key: APIKey, thread: ConversationThread
    ) async throws -> PrefetchedResponse {
        let recorder = PrefetchRecorder()
        let response = try await client.send(configuration.request(model: model, thread: thread), key: key) { event in recorder.append(event) }
        return PrefetchedResponse(events: recorder.events, response: response)
    }

    public func run(
        configuration: LaneConfiguration, model: ModelInfo, key: APIKey, thread: inout ConversationThread, hooks: TurnHooks
    ) async throws -> TurnResult {
        var budget = TurnBudget(stepLimit: configuration.stepLimit, wallLimit: configuration.wallLimit, copy: configuration.wrapUpCopy)
        var searches = configuration.webSearchBudget
        var configuration = configuration
        let startedAt = clock.now()
        var pauses = 0
        var lastResponse: ModelResponse?
        var warnedVerifyOnly = false
        var compactions: [JobCompaction.Record] = []
        // A job thread compacts past the threshold until a compaction fails or leaves it still over.
        var compactsAtThreshold = configuration.lane.compactsJobThread

        var policy = configuration.lane == .voice ? ToolCallPolicy.voice : ToolCallPolicy.job(tools: configuration.tools)
        // The configuration's cap rules: a drive turn clears it, so its screen actions are not cut at the voice lane's seventh call.
        if configuration.lane == .voice { policy.callCap = configuration.toolCallCap }
        // Where the provider has no hosted search in this request, `web_search` arrives as a function call and is run
        // here, reported as a hosted search is.
        let searchesByFunction = await client.offersSearchFunction(key: key, model: model)
        let fallbackSearches = WebSearchFallbackCounter()
        let execute: TurnHooks.Execute = { [client] call in
            guard searchesByFunction, call.name == WebSearchFallback.toolName else { return await hooks.execute(call) }
            guard let query = call.input["query"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines), !query.isEmpty else {
                return ToolRunResult(content: WebSearchFallback.missingQuery, isError: true)
            }
            guard await fallbackSearches.admit() else { return ToolRunResult(content: WebSearchFallback.limitReached, isError: true) }
            await hooks.onEvent(.serverToolStarted(id: call.id, name: WebSearchFallback.toolName))
            do {
                let answer = try await client.searchWeb(query: query, key: key, model: model)
                if !answer.hits.isEmpty { await hooks.onEvent(.webSearchResults(answer.hits)) }
                await hooks.onEvent(.serverToolFinished(toolUseID: call.id, type: "web_search_tool_result", isError: false))
                return ToolRunResult(content: WebSearchFallback.result(query: query, answer: answer))
            } catch {
                await hooks.onEvent(.serverToolFinished(toolUseID: call.id, type: "web_search_tool_result", isError: true))
                return ToolRunResult(content: WebSearchFallback.failed(WebSearchFallback.reason(error)), isError: true)
            }
        }
        let runner = ToolCallRunner(policy: policy, tools: configuration.tools, isCurrent: hooks.isCurrent, execute: execute)

        while true {
            try Task.checkCancellation()
            switch budget.beginStep(elapsed: clock.now().timeIntervalSince(startedAt)) {
            case .proceed:
                break
            case .proceedWithWrapUp(let note):
                thread.appendNote(note)
            case .overStepLimit(let limit):
                return result(.overStepLimit(limit: limit), lastResponse, budget, compactions)
            case .overWallLimit(let seconds):
                return result(.overWallLimit(seconds: seconds), lastResponse, budget, compactions)
            }

            for words in await hooks.drainSteers() { thread.appendUser(text: words) }

            if var current = searches {
                current.beginStep()
                searches = current
                configuration.serverTools = Self.serverTools(configuration.serverTools, budget: current)
                if !warnedVerifyOnly, let note = current.verifyOnlyNote {
                    warnedVerifyOnly = true
                    thread.appendNote(note)
                }
            }

            if compactsAtThreshold, JobCompaction.estimate(thread) > JobCompaction.thresholdTokens {
                if let record = try await compact(&thread, reason: .threshold, model: model, key: key) {
                    compactions.append(record)
                    if record.tokensAfter > JobCompaction.thresholdTokens { compactsAtThreshold = false }
                } else {
                    compactsAtThreshold = false
                }
            }

            await fallbackSearches.beginRequest(limit: configuration.serverTools.first { $0.name == WebSearchFallback.toolName }.map { $0.maxUses ?? Int.max })

            var response: ModelResponse
            // A job request the model rejects as too long is compacted once and sent again.
            var overflowCompacted = !configuration.lane.compactsJobThread
            var prefetched = configuration.prefilledFirstResponse
            configuration.prefilledFirstResponse = nil
            while true {
                if let recorded = prefetched {
                    // Played as if it streamed now; its tool calls go through the same runner.
                    prefetched = nil
                    for event in recorded.events {
                        await hooks.onEvent(event)
                        if policy.startsAsStreamReveals, case .toolCallReady(let call) = event {
                            await runner.offer(call, answerPointsAtScreen: await hooks.answerPointsAtScreen())
                        }
                    }
                    response = recorded.response
                    break
                }
                do {
                    response = try await client.send(configuration.request(model: model, thread: thread), key: key) { [policy] event in
                        await hooks.onEvent(event)
                        if policy.startsAsStreamReveals, case .toolCallReady(let call) = event {
                            let pointing = await hooks.answerPointsAtScreen()
                            await runner.offer(call, answerPointsAtScreen: pointing)
                        }
                    }
                } catch {
                    // A call started eagerly must not outlive the request that revealed it.
                    await runner.cancelAll()
                    if !overflowCompacted, JobCompaction.isOverflow(error) {
                        overflowCompacted = true
                        if let record = try await compact(&thread, reason: .overflow, model: model, key: key) {
                            compactions.append(record)
                            continue
                        }
                    }
                    throw error
                }
                if !overflowCompacted, response.outcome == .contextWindowExceeded {
                    overflowCompacted = true
                    await runner.cancelAll()
                    if let record = try await compact(&thread, reason: .overflow, model: model, key: key) {
                        compactions.append(record)
                        continue
                    }
                }
                break
            }
            lastResponse = response
            thread.appendAssistant(response.blocksForHistory)
            if var current = searches {
                current.recordHostedSearches(WebSearchBudget.hostedSearchCount(in: response.blocks))
                searches = current
            }

            switch response.outcome {
            case .truncated, .refused, .contextWindowExceeded:
                await runner.cancelAll()  // ModelResponse.Outcome: tools of such a turn must not run
            default:
                break
            }

            switch response.outcome {
            case .finished:
                // Finish or take notes: words that joined the turn while it was finishing carry it on, so a
                // message the sender was told joined the running turn is never dropped.
                let late = await hooks.drainSteers()
                if !late.isEmpty {
                    for words in late { thread.appendUser(text: words) }
                    continue
                }
                return result(.finished, response, budget, compactions)
            case .truncated:
                return result(.truncated, response, budget, compactions)
            case .refused(let category, let explanation):
                return result(.refused(category: category, explanation: explanation), response, budget, compactions)
            case .contextWindowExceeded:
                return result(.contextWindowExceeded, response, budget, compactions)
            case .pauseTurn:
                pauses += 1
                if pauses > Self.pauseTurnLimit { return result(.pauseTurnLimit, response, budget, compactions) }
            case .toolUse:
                pauses = 0
                let calls = response.runnableToolCalls
                for call in policy.deferredOpens(in: calls, answerPointsAtScreen: await hooks.answerPointsAtScreen()) {
                    guard await !runner.hasStarted(call), let held = await hooks.holdOpen(call) else { continue }
                    await runner.record(call, result: held)
                }
                let collected = await runner.collectEndingTurn(calls)
                thread.appendToolResults(collected.blocks)
                if var current = searches {
                    current.recordHostedSearches(await fallbackSearches.admitted)
                    searches = current
                }
                // A result that ends the turn: this response's words were the turn's last, and nothing more is asked.
                if collected.endsTurn { return result(.finished, response, budget, compactions) }
            }
        }
    }

    /// Hosted search leaves the request when the budget is spent. `max_uses` shrinks only near the end, because changing tools
    /// invalidates the prompt cache.
    private static func serverTools(_ tools: [ServerTool], budget: WebSearchBudget) -> [ServerTool] {
        tools.compactMap { tool in
            guard case .webSearch = tool else { return tool }
            return budget.hostedMaxUses.map { .webSearch(maxUses: $0) }
        }
    }

    private func result(_ ending: TurnResult.Ending, _ response: ModelResponse?, _ budget: TurnBudget, _ compactions: [JobCompaction.Record]) -> TurnResult {
        TurnResult(ending: ending, finalResponse: response, steps: budget.stepsTaken, text: response?.text ?? "", compactions: compactions)
    }

    /// Nil, with the thread unchanged, when compaction could not be done; cancellation still ends the turn.
    private func compact(_ thread: inout ConversationThread, reason: JobCompaction.Reason, model: ModelInfo, key: APIKey) async throws -> JobCompaction.Record? {
        do {
            return try await JobCompaction.compact(&thread, reason: reason, client: client, model: model, key: key)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            if (error as? URLError)?.code == .cancelled || Task.isCancelled { throw CancellationError() }
            return nil
        }
    }
}

/// The over-limit lines a job's card shows.
public enum TurnLimitCopy {
    public static func line(for ending: TurnResult.Ending) -> String? {
        switch ending {
        case .overStepLimit(let limit): return "This reached the \(limit)-step limit. Retry to carry on from the saved work."
        case .overWallLimit: return "This ran out of time. Retry to pick up where it stopped."
        case .pauseTurnLimit: return "The web search kept pausing, so this stopped. Retry to carry on."
        case .truncated: return ModelFailureCopy(kind: .outputLimit).line
        case .refused(let category, _):
            return ModelFailureCopy(kind: SafetyFilterRefusal.isCyber(category: category) ? .safetyFilter : .refused).line
        case .contextWindowExceeded: return ModelFailureCopy(kind: .contextWindowExceeded).line
        case .finished: return nil
        }
    }

    /// Helpii has just asked "Want me to keep going?" (`TakeOverCopy.stoppedShort`). A yes within thirty minutes needs
    /// no new card. An offer would raise the card again.
    static let driveCarryOn =
        "If they say yes, call start_screen_takeover with the goal to carry on: within thirty minutes of this drive no new card is needed. Do not call offer_screen_takeover for it."

    /// The same endings on a drive's turn, where a limit ends the take-over: the next turn hears that the screen is the person's again.
    public static func driveLine(for ending: TurnResult.Ending) -> String? {
        switch ending {
        case .overStepLimit(let limit): return "The drive stopped at its \(limit)-step limit, so the screen is theirs again. \(driveCarryOn)"
        case .overWallLimit: return "The drive ran out of time, so the screen is theirs again. \(driveCarryOn)"
        default: return line(for: ending)
        }
    }
}

/// A first answer fetched ahead of its turn, with the events it streamed.
public struct PrefetchedResponse: Sendable, Equatable {
    public var events: [ModelStreamEvent]
    public var response: ModelResponse

    public init(events: [ModelStreamEvent], response: ModelResponse) {
        self.events = events.filter { if case .thinkingDelta = $0 { return false }; return true }
        var response = response
        response.blocks = response.blocks.filter { block in
            let type = block["type"]?.stringValue
            return type != "thinking" && type != "redacted_thinking"
        }
        self.response = response
    }
}

private final class PrefetchRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [ModelStreamEvent] = []
    func append(_ event: ModelStreamEvent) { lock.lock(); stored.append(event); lock.unlock() }
    var events: [ModelStreamEvent] { lock.lock(); defer { lock.unlock() }; return stored }
}
