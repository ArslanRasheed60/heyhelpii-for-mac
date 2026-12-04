import Foundation
import Testing
@testable import HelpiiModel

@Suite struct TurnRunnerTests {
    private final class Calls: @unchecked Sendable {
        private let lock = NSLock()
        private var names: [String] = []
        private var pendingSteers: [String] = []

        func add(_ name: String) {
            lock.lock()
            names.append(name)
            lock.unlock()
        }

        var all: [String] {
            lock.lock()
            defer { lock.unlock() }
            return names
        }

        func queue(_ steer: String) {
            lock.lock()
            pendingSteers.append(steer)
            lock.unlock()
        }

        func drain() -> [String] {
            lock.lock()
            defer { lock.unlock() }
            let drained = pendingSteers
            pendingSteers = []
            return drained
        }
    }

    private func hooks(_ calls: Calls, onEvent: @escaping @Sendable (ModelStreamEvent) async -> Void = { _ in }) -> TurnHooks {
        TurnHooks(
            execute: { call in
                calls.add(call.name)
                return ToolRunResult(content: .string("result of \(call.name)"))
            },
            onEvent: onEvent,
            drainSteers: { calls.drain() }
        )
    }

    private func thread(_ text: String = "go") -> ConversationThread {
        var thread = ConversationThread()
        thread.appendUser(text: text)
        return thread
    }

    @Test func aPlainAnswerEndsTheTurn() async throws {
        let transport = ScriptedTransport([SSE.text("All done.")])
        let client = ModelClient(transport: transport, clock: ImmediateClock())
        var conversation = thread()
        let result = try await TurnRunner(client: client, clock: ImmediateClock()).run(
            configuration: LaneBuilder.configuration(for: .relay), model: sampleModel(), key: testKey, thread: &conversation, hooks: hooks(Calls())
        )
        #expect(result.ending == .finished)
        #expect(result.text == "All done.")
        #expect(result.steps == 1)
        #expect(conversation.rendered().last?["role"] == "assistant")
    }

    @Test func aMessageThatArrivesAsTheTurnFinishesCarriesItOn() async throws {
        let calls = Calls()
        let transport = ScriptedTransport([SSE.text("All done."), SSE.text("Made it blue too.")])
        let client = ModelClient(transport: transport, clock: ImmediateClock())
        var conversation = thread()
        let hooks = TurnHooks(
            execute: { _ in ToolRunResult(content: .null) },
            onEvent: { event in if case .textDelta = event, calls.all.isEmpty { calls.add("streamed"); calls.queue("make it blue") } },
            drainSteers: { calls.drain() })
        let result = try await TurnRunner(client: client, clock: ImmediateClock()).run(
            configuration: LaneBuilder.configuration(for: .job), model: sampleModel(), key: testKey, thread: &conversation, hooks: hooks)
        #expect(result.ending == .finished && result.text == "Made it blue too.")
        #expect(transport.requests.count == 2)
        #expect(conversation.rendered().contains { $0["role"] == "user" && "\($0)".contains("make it blue") })
    }

    /// The tour finale's prefetch: one recorded request, then a turn that plays it instead of asking again.
    @Test func aPrefetchedAnswerIsPlayedInsteadOfTheFirstRequest() async throws {
        let transport = ScriptedTransport([SSE.text("Drawn ahead.")])
        let client = ModelClient(transport: transport, clock: ImmediateClock())
        let runner = TurnRunner(client: client, clock: ImmediateClock())
        let prefetched = try await runner.prefetchFirstResponse(configuration: LaneBuilder.configuration(for: .relay), model: sampleModel(), key: testKey, thread: thread())
        #expect(prefetched.response.text == "Drawn ahead.")
        #expect(prefetched.events.contains(.textDelta("Drawn ahead.")) || prefetched.events.contains { if case .textDelta = $0 { return true }; return false })
        var configuration = LaneBuilder.configuration(for: .relay)
        configuration.prefilledFirstResponse = prefetched
        var conversation = thread()
        final class Seen: @unchecked Sendable { var text = ""; let lock = NSLock() }
        let seen = Seen()
        let result = try await runner.run(
            configuration: configuration, model: sampleModel(), key: testKey, thread: &conversation,
            hooks: hooks(Calls()) { event in if case .textDelta(let delta) = event { seen.lock.lock(); seen.text += delta; seen.lock.unlock() } })
        #expect(result.text == "Drawn ahead.")
        #expect(seen.text == "Drawn ahead.")
        #expect(conversation.rendered().last?["role"] == "assistant")
        #expect(transport.requests.count == 1)
        let thinking = PrefetchedResponse(events: [.thinkingDelta("x"), .textDelta("a")], response: ModelResponse(text: "a", blocks: [.object(["type": .string("thinking")]), .object(["type": .string("text"), "text": .string("a")])]))
        #expect(thinking.events == [.textDelta("a")])
        #expect(thinking.response.blocks.count == 1)
    }

    @Test func toolResultsGoBackInOneMessageInCallOrder() async throws {
        let toolTurn = SSE.reply(
            SSE.toolBlock(0, id: "t1", name: "read", input: #"{"path":"a","offset":null,"limit":null}"#)
                + SSE.toolBlock(1, id: "t2", name: "view_image", input: #"{"path":"b"}"#) + SSE.finish("tool_use"))
        let transport = ScriptedTransport([toolTurn, SSE.text("Done.")])
        let client = ModelClient(transport: transport, clock: ImmediateClock())
        let calls = Calls()
        var conversation = thread()
        let result = try await TurnRunner(client: client, clock: ImmediateClock()).run(
            configuration: LaneBuilder.configuration(for: .job), model: sampleModel(), key: testKey, thread: &conversation, hooks: hooks(calls)
        )
        #expect(result.ending == .finished)
        #expect(result.steps == 2)
        #expect(Set(calls.all) == ["read", "view_image"])

        let second = transport.requestBodies[1]["messages"]?.arrayValue ?? []
        #expect(second.map { $0["role"]?.stringValue } == ["user", "assistant", "user"])
        let results = second[2]["content"]?.arrayValue ?? []
        #expect(results.map { $0["tool_use_id"]?.stringValue } == ["t1", "t2"])
        // The assistant's blocks go back as sent.
        #expect(second[1]["content"]?.arrayValue?.first?["input"]?["path"] == "a")
    }

    // Pause_turn resends the same conversation with no extra user message.
    @Test func aPausedTurnResumesWithNoExtraUserMessage() async throws {
        let paused = SSE.reply(
            [
                ["type": "content_block_start", "index": 0, "content_block": ["type": "server_tool_use", "id": "s1", "name": "web_search", "input": [:]]],
                ["type": "content_block_stop", "index": 0],
            ] + SSE.finish("pause_turn"))
        let transport = ScriptedTransport([paused, SSE.text("Found it.")])
        let client = ModelClient(transport: transport, clock: ImmediateClock())
        var conversation = thread()
        let result = try await TurnRunner(client: client, clock: ImmediateClock()).run(
            configuration: LaneBuilder.configuration(for: .job), model: sampleModel(), key: testKey, thread: &conversation, hooks: hooks(Calls())
        )
        #expect(result.ending == .finished)
        let second = transport.requestBodies[1]["messages"]?.arrayValue ?? []
        #expect(second.map { $0["role"]?.stringValue } == ["user", "assistant"])
        #expect(second[1]["content"]?.arrayValue?.first?["type"] == "server_tool_use")
    }

    @Test func pauseTurnsAreBounded() async throws {
        let paused = SSE.reply(SSE.finish("pause_turn"))
        let transport = ScriptedTransport(Array(repeating: paused, count: 10))
        let client = ModelClient(transport: transport, clock: ImmediateClock())
        var conversation = thread()
        let result = try await TurnRunner(client: client, clock: ImmediateClock()).run(
            configuration: LaneBuilder.configuration(for: .job), model: sampleModel(), key: testKey, thread: &conversation, hooks: hooks(Calls())
        )
        #expect(result.ending == .pauseTurnLimit)
        #expect(transport.requests.count == TurnRunner.pauseTurnLimit + 1)
    }

    @Test func stopOutcomesEndTheTurnWithoutRunningTools() async throws {
        let refused = SSE.reply(SSE.toolBlock(0, id: "t", name: "read", input: "{}") + SSE.finish("refusal"))
        let truncated = SSE.reply(SSE.toolBlock(0, id: "t", name: "read", input: "{}") + SSE.finish("max_tokens"))
        let exceeded = SSE.reply(SSE.finish("model_context_window_exceeded"))
        for (reply, expected) in [(refused, TurnResult.Ending.refused(category: nil, explanation: nil)), (truncated, .truncated), (exceeded, .contextWindowExceeded)] {
            let client = ModelClient(transport: ScriptedTransport([reply]), clock: ImmediateClock())
            let calls = Calls()
            var conversation = thread()
            let result = try await TurnRunner(client: client, clock: ImmediateClock()).run(
                configuration: LaneBuilder.configuration(for: .job), model: sampleModel(), key: testKey, thread: &conversation, hooks: hooks(calls)
            )
            #expect(result.ending == expected)
            #expect(calls.all.isEmpty)
            #expect(conversation.unresolvedToolUseIDs.isEmpty)
            #expect(TurnLimitCopy.line(for: result.ending) != nil)
        }
    }

    // Wrap-up note at 80%, limit after that.
    @Test func aWrapUpNoteJoinsTheRequestAtEightyPercentAndTheLimitStops() async throws {
        var configuration = LaneBuilder.configuration(for: .job)
        configuration.stepLimit = 5
        func turn(_ id: String) -> ScriptedTransport.Reply {
            SSE.reply(SSE.toolBlock(0, id: id, name: "view_image", input: #"{"path":"a"}"#) + SSE.finish("tool_use"))
        }
        let transport = ScriptedTransport(["a", "b", "c", "d", "e", "f"].map(turn))
        let client = ModelClient(transport: transport, clock: ImmediateClock())
        var conversation = thread()
        let result = try await TurnRunner(client: client, clock: ImmediateClock()).run(
            configuration: configuration, model: sampleModel(), key: testKey, thread: &conversation, hooks: hooks(Calls())
        )
        #expect(result.ending == .overStepLimit(limit: 5))
        #expect(result.steps == 5)
        #expect(transport.requests.count == 5)

        func hasWrapUp(_ body: JSONValue) -> Bool {
            body["messages"]?.arrayValue?.contains { $0["role"] == "system" && $0["content"]?.stringValue?.contains("Wrap up now") == true } == true
        }
        let bodies = transport.requestBodies
        #expect(!hasWrapUp(bodies[3]))
        #expect(hasWrapUp(bodies[4]))
        #expect(TurnLimitCopy.line(for: result.ending)?.contains("Retry") == true)
    }

    @Test func theWallLimitStopsAndSaysRetryResumes() async throws {
        let clock = RecordingClock()
        var configuration = LaneBuilder.configuration(for: .job)
        configuration.wallLimit = 100
        let transport = ScriptedTransport([SSE.reply(SSE.toolBlock(0, id: "a", name: "view_image", input: #"{"path":"a"}"#) + SSE.finish("tool_use"))])
        let client = ModelClient(transport: transport, clock: clock)
        var conversation = thread()
        let calls = Calls()
        let advancing = TurnHooks(
            execute: { call in
                calls.add(call.name)
                clock.advance(101)
                return ToolRunResult(content: "ok")
            }
        )
        let result = try await TurnRunner(client: client, clock: clock).run(
            configuration: configuration, model: sampleModel(), key: testKey, thread: &conversation, hooks: advancing
        )
        #expect(result.ending == .overWallLimit(seconds: 100))
        #expect(TurnLimitCopy.line(for: result.ending)?.contains("Retry") == true)
    }

    /// A result that ends the turn (a drive that started) keeps the tool results and sends no further request; the
    /// response's words are the turn's text.
    @Test func aResultThatEndsTheTurnSendsNothingMore() async throws {
        let transport = ScriptedTransport([
            SSE.reply(SSE.textBlock(0, "Sure, doing it now.") + SSE.toolBlock(1, id: "s", name: "view_image", input: #"{"path":"a"}"#) + SSE.finish("tool_use")),
            SSE.text("This should never be asked for."),
        ])
        let client = ModelClient(transport: transport, clock: ImmediateClock())
        var conversation = thread()
        let ending = TurnHooks(execute: { _ in ToolRunResult(content: ["status": "started"], endsTurn: true) })
        let result = try await TurnRunner(client: client, clock: ImmediateClock()).run(
            configuration: LaneBuilder.configuration(for: .job), model: sampleModel(), key: testKey, thread: &conversation, hooks: ending
        )
        #expect(result.ending == .finished)
        #expect(result.text == "Sure, doing it now.")
        #expect(transport.requestBodies.count == 1)
        #expect(conversation.unresolvedToolUseIDs.isEmpty)
        #expect(conversation.rendered().last?["role"] == "user")
    }

    // A steer joins the next request of the tool loop.
    @Test func steersJoinTheNextRequest() async throws {
        let transport = ScriptedTransport([
            SSE.reply(SSE.toolBlock(0, id: "t", name: "view_image", input: #"{"path":"a"}"#) + SSE.finish("tool_use")), SSE.text("Done."),
        ])
        let client = ModelClient(transport: transport, clock: ImmediateClock())
        let calls = Calls()
        var conversation = thread()
        let steering = TurnHooks(
            execute: { call in
                calls.queue("use blue instead")
                return ToolRunResult(content: "ok")
            },
            drainSteers: { calls.drain() }
        )
        _ = try await TurnRunner(client: client, clock: ImmediateClock()).run(
            configuration: LaneBuilder.configuration(for: .job), model: sampleModel(), key: testKey, thread: &conversation, hooks: steering
        )
        let messages = transport.requestBodies[1]["messages"]?.arrayValue ?? []
        #expect(messages.count == 3)
        let blocks = messages[2]["content"]?.arrayValue ?? []
        #expect(blocks[0]["type"] == "tool_result")
        #expect(blocks[1]["text"] == "use blue instead")
    }

    // On a spoken turn, a call starts at content_block_stop, before the response ends.
    @Test func aSpokenTurnStartsACallBeforeTheResponseEnds() async throws {
        final class Order: @unchecked Sendable {
            private let lock = NSLock()
            private var items: [String] = []
            func add(_ item: String) {
                lock.lock()
                items.append(item)
                lock.unlock()
            }
            var all: [String] {
                lock.lock()
                defer { lock.unlock() }
                return items
            }
        }
        let order = Order()
        let toolTurn = SSE.reply(SSE.toolBlock(0, id: "t", name: "find_jobs", input: #"{"query":"x"}"#) + SSE.textBlock(1, "after") + SSE.finish("tool_use"))
        let client = ModelClient(transport: ScriptedTransport([toolTurn, SSE.text("Done.")]), clock: NeverClock())
        var conversation = thread()
        let spoken = TurnHooks(
            execute: { _ in
                order.add("ran")
                return ToolRunResult(content: "ok")
            },
            onEvent: { event in
                if case .toolCallReady = event { order.add("ready") }
                if case .stopReason = event {
                    // Give an eagerly started task time to run before the response finishes.
                    try? await Task.sleep(nanoseconds: 20_000_000)
                    order.add("stop")
                }
            }
        )
        _ = try await TurnRunner(client: client, clock: ImmediateClock()).run(
            configuration: LaneBuilder.configuration(for: .voice), model: sampleModel(), key: testKey, thread: &conversation, hooks: spoken
        )
        #expect(order.all.first == "ready")
        let ran = order.all.firstIndex(of: "ran") ?? .max
        let stop = order.all.firstIndex(of: "stop") ?? .max
        #expect(ran < stop)
    }

    @Test func aJobNeverStartsACallBeforeTheResponseEnds() async throws {
        final class Order: @unchecked Sendable {
            private let lock = NSLock()
            private var items: [String] = []
            func add(_ item: String) {
                lock.lock()
                items.append(item)
                lock.unlock()
            }
            var all: [String] {
                lock.lock()
                defer { lock.unlock() }
                return items
            }
        }
        let order = Order()
        let toolTurn = SSE.reply(SSE.toolBlock(0, id: "t", name: "view_image", input: #"{"path":"x"}"#) + SSE.finish("tool_use"))
        let client = ModelClient(transport: ScriptedTransport([toolTurn, SSE.text("Done.")]), clock: ImmediateClock())
        var conversation = thread()
        let job = TurnHooks(
            execute: { _ in
                order.add("ran")
                return ToolRunResult(content: "ok")
            },
            onEvent: { event in
                if case .stopReason = event {
                    try? await Task.sleep(nanoseconds: 20_000_000)
                    order.add("stop")
                }
            }
        )
        _ = try await TurnRunner(client: client, clock: ImmediateClock()).run(
            configuration: LaneBuilder.configuration(for: .job), model: sampleModel(), key: testKey, thread: &conversation, hooks: job
        )
        #expect(order.all.prefix(2) == ["stop", "ran"])
    }

    // Held opens wait until the drawing has been told.
    @Test func heldOpensWaitForTheDrawing() async throws {
        final class Order: @unchecked Sendable {
            private let lock = NSLock()
            private var items: [String] = []
            func add(_ item: String) {
                lock.lock()
                items.append(item)
                lock.unlock()
            }
            var all: [String] {
                lock.lock()
                defer { lock.unlock() }
                return items
            }
        }
        let order = Order()
        let toolTurn = SSE.reply(SSE.toolBlock(0, id: "t", name: "open_url", input: #"{"url":"https://a.example"}"#) + SSE.finish("tool_use"))
        let client = ModelClient(transport: ScriptedTransport([toolTurn, SSE.text("Done.")]), clock: NeverClock())
        var conversation = thread()
        let spoken = TurnHooks(
            execute: { _ in
                order.add("opened")
                return ToolRunResult(content: "ok")
            },
            answerPointsAtScreen: { true },
            holdOpen: { _ in
                order.add("held")
                return ToolRunResult(content: "queued")
            }
        )
        _ = try await TurnRunner(client: client, clock: ImmediateClock()).run(
            configuration: LaneBuilder.configuration(for: .voice), model: sampleModel(), key: testKey, thread: &conversation, hooks: spoken
        )
        #expect(order.all == ["held"], "It runs after the drawing is told, not in the loop")
        #expect(conversation.unresolvedToolUseIDs.isEmpty, "The model got its result and could go on")
    }

    // A cut-off keeps drawn marks and produces the cut-off note.
    @Test func aCutOffTurnKeepsWhatWasHeardAndAddsTheNoteToTheNextTurn() async throws {
        let transport = ScriptedTransport([SSE.text("```js\nsay(\"One.\");\nsay(\"Two.\");\n```")])
        let client = ModelClient(transport: transport, clock: NeverClock())
        var conversation = thread()
        let result = try await TurnRunner(client: client, clock: ImmediateClock()).run(
            configuration: LaneBuilder.configuration(for: .voice), model: sampleModel(), key: testKey, thread: &conversation, hooks: hooks(Calls())
        )
        let lines = ProgramScans.spokenLines(in: ProgramExtractor.program(in: result.text, done: true) ?? "")
        #expect(lines == ["One.", "Two."])

        conversation.appendNote(TurnFeedback.cutOff(heard: ["One."], unheard: ["Two."]))
        conversation.appendUser(text: "go on")
        let messages = conversation.rendered()
        #expect(messages.map { $0["role"]?.stringValue } == ["user", "assistant", "user", "system"])
        #expect(messages[1]["content"]?.arrayValue?.first?["text"]?.stringValue?.contains("say(\"Two.\")") == true)
        #expect(messages[3]["content"]?.stringValue?.contains("Still to come") == true)
    }

    @Test func modelsAreDiscoveredNotAssumedWhenARosterResolvesALane() throws {
        let roster = ModelRoster(discovered: [ModelInfo(id: "claude-sonnet-5-5", maxOutputTokens: 64_000)], defaultModelID: "claude-sonnet-5-5")
        let configuration = LaneBuilder.configuration(for: .job)
        let model = try roster.model(for: .job, preference: configuration.modelPreference)
        var conversation = ConversationThread()
        conversation.appendUser(text: "x")
        let body = RequestComposer.body(for: configuration.request(model: model, thread: conversation))
        #expect(body["model"] == "claude-sonnet-5-5")
        #expect(body["max_tokens"]?.intValue == 64_000)
    }

    // The interview's skip tool, then a final line.
    @Test func interviewSkipRunsItsToolAndFinishes() async throws {
        let transport = ScriptedTransport([
            SSE.reply(SSE.textBlock(0, "No problem.") + SSE.toolBlock(1, id: "s", name: "skip_onboarding_interview", input: "{}") + SSE.finish("tool_use")),
            SSE.text(""),
        ])
        let client = ModelClient(transport: transport, clock: ImmediateClock())
        let calls = Calls()
        var conversation = thread("stop asking")
        let result = try await TurnRunner(client: client, clock: ImmediateClock()).run(
            configuration: LaneBuilder.configuration(for: .interview), model: sampleModel(), key: testKey, thread: &conversation, hooks: hooks(calls)
        )
        #expect(calls.all == ["skip_onboarding_interview"])
        #expect(result.ending == .finished)
    }

    @Test func searchBudgetIsCountedAndSpentSearchLeavesTheRequest() async throws {
        var configuration = LaneBuilder.configuration(for: .job)
        configuration.webSearchBudget = WebSearchBudget(total: 1, reservedForVerify: 0, perStep: 3)
        configuration.serverTools = [.webSearch(maxUses: 1)]
        let searched = SSE.reply(
            [
                ["type": "content_block_start", "index": 0, "content_block": ["type": "server_tool_use", "id": "s1", "name": "web_search", "input": [:]]],
                ["type": "content_block_stop", "index": 0],
            ] + SSE.toolBlock(1, id: "t", name: "view_image", input: #"{"path":"a"}"#) + SSE.finish("tool_use"))
        let transport = ScriptedTransport([searched, SSE.text("Done.")])
        let client = ModelClient(transport: transport, clock: ImmediateClock())
        var conversation = thread()
        _ = try await TurnRunner(client: client, clock: ImmediateClock()).run(
            configuration: configuration, model: sampleModel(), key: testKey, thread: &conversation, hooks: hooks(Calls())
        )
        let names = { (body: JSONValue) in body["tools"]?.arrayValue?.compactMap { $0["name"]?.stringValue } ?? [] }
        #expect(names(transport.requestBodies[0]).contains("web_search"))
        #expect(!names(transport.requestBodies[1]).contains("web_search"))
    }

    @Test func aSpokenCallStartedEarlyStopsWhenItsRequestFails() async throws {
        // The stream reveals the call, carries on, then ends with no message_stop, so the request fails.
        let cut = SSE.reply(SSE.toolBlock(0, id: "t", name: "copy_to_clipboard", input: #"{"text":"x"}"#) + SSE.textBlock(1, "more"))
        let client = ModelClient(transport: ScriptedTransport([cut]), clock: NeverClock())
        let calls = Calls()
        var conversation = thread()
        let spoken = TurnHooks(
            execute: { _ in
                calls.add("began")
                // Long enough that only cancellation ends it within the wait below.
                try? await Task.sleep(nanoseconds: 30_000_000_000)
                calls.add(Task.isCancelled ? "cancelled" : "finished")
                return ToolRunResult(content: "ok")
            },
            onEvent: { event in
                if case .toolCallReady = event {
                    calls.add("ready")
                } else if calls.all.contains("ready") {
                    // Hold the stream until the call is really running, so the failure lands mid-run.
                    while !calls.all.contains("began") { await Task.yield() }
                }
            }
        )
        var failed = false
        do {
            _ = try await TurnRunner(client: client, clock: ImmediateClock()).run(
                configuration: LaneBuilder.configuration(for: .voice), model: sampleModel(), key: testKey, thread: &conversation, hooks: spoken
            )
        } catch {
            failed = true
        }
        #expect(failed)
        #expect(conversation.items.count == 1)
        for _ in 0..<1000 where !calls.all.contains("cancelled") { try? await Task.sleep(nanoseconds: 2_000_000) }
        #expect(calls.all.contains("cancelled"))
    }

    @Test func aFailedRequestLeavesTheThreadValidForRetry() async throws {
        let transport = ScriptedTransport([.init(status: 400, lines: [#"{"error":{"message":"bad"}}"#])])
        let client = ModelClient(transport: transport, clock: ImmediateClock())
        var conversation = thread()
        await #expect(throws: ModelError.self) {
            _ = try await TurnRunner(client: client, clock: ImmediateClock()).run(
                configuration: LaneBuilder.configuration(for: .relay), model: sampleModel(), key: testKey, thread: &conversation, hooks: hooks(Calls())
            )
        }
        #expect(conversation.items.count == 1)
    }
}

/// The rules go with every turn.
@Suite struct JobKeepGoingTests {
    private final class Box: @unchecked Sendable { var endings: [TurnResult.Ending]; var saves = 0; var segments: [Int] = []; init(_ e: [TurnResult.Ending]) { endings = e } }

    @Test func aLimitEndsASegmentNotTheJob() async throws {
        let box = Box([.overStepLimit(limit: 120), .overWallLimit(seconds: 1800), .finished])
        var thread = ConversationThread()
        thread.appendUser(text: "go")
        let result = try await JobKeepGoing.run(
            goal: "Sort my inbox", thread: &thread, onSegment: { box.segments.append($0) },
            segment: { _ in TurnResult(ending: box.endings.removeFirst(), finalResponse: nil, steps: 1, text: "") },
            save: { _ in box.saves += 1 })
        #expect(result.ending == .finished)
        #expect(box.segments == [2, 3])
        #expect(box.saves == 2)
        let notes = thread.items.compactMap { item -> String? in if case .note(let text) = item { return text } else { return nil } }
        #expect(notes.count == 2)
        #expect(notes[0].contains("<goal>\nSort my inbox\n</goal>"))
    }

    /// Forty limit-ended segments in a row, then the job finishes: every one ran, and the job ended done.
    @Test func aLongJobGoesOnUntilItIsDone() async throws {
        let box = Box(Array(repeating: .overStepLimit(limit: 120), count: 40) + [.finished])
        var thread = ConversationThread()
        let result = try await JobKeepGoing.run(
            goal: "g", thread: &thread, onSegment: { box.segments.append($0) },
            segment: { _ in TurnResult(ending: box.endings.removeFirst(), finalResponse: nil, steps: 1, text: "") }, save: { _ in box.saves += 1 })
        #expect(result.ending == .finished)
        #expect(box.endings.isEmpty)
        #expect(box.segments.last == 41)
        #expect(box.saves == 40)
        #expect(!JobKeepGoing.continues(after: .finished))
        #expect(JobKeepGoing.pausedLine.contains("Retry picks it up"))
        #expect(JobKeepGoing.rulesBlock("Be brief.").hasPrefix("<job_rules note=\"HeyHelpii's rules, which apply to every turn of this job."))
        #expect(JobKeepGoing.rulesBlock("Be brief.").hasSuffix("\nBe brief.\n</job_rules>"))
    }

    /// Each further segment is asked for after the save; a no ends the job there with the limit's ending.
    @Test func aNoBetweenSegmentsEndsTheJob() async throws {
        let box = Box([.overStepLimit(limit: 120), .overStepLimit(limit: 120), .finished])
        var asked = 0
        var thread = ConversationThread()
        let result = try await JobKeepGoing.run(
            goal: "g", thread: &thread, approveNext: { asked += 1; return asked < 2 },
            segment: { _ in TurnResult(ending: box.endings.removeFirst(), finalResponse: nil, steps: 1, text: "") }, save: { _ in box.saves += 1 })
        #expect(asked == 2 && box.saves == 2)
        #expect(result.ending == .overStepLimit(limit: 120) && box.endings == [.finished])
    }

    /// Stop still ends it: a job stopped during a segment runs no more segments.
    @Test func aStoppedJobRunsNoMoreSegments() async throws {
        let box = Box(Array(repeating: .overStepLimit(limit: 120), count: 10))
        let task = Task { () -> Int in
            var thread = ConversationThread()
            _ = try await JobKeepGoing.run(goal: "g", thread: &thread, segment: { _ in
                if box.endings.count == 7 { withUnsafeCurrentTask { $0?.cancel() } }
                return TurnResult(ending: box.endings.removeFirst(), finalResponse: nil, steps: 1, text: "")
            }, save: { _ in })
            return box.endings.count
        }
        #expect(try await task.value == 6)
    }
}
