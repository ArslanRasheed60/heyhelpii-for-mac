import Foundation
import Testing
@testable import HelpiiModel

@Suite struct JobCompactionTests {
    private func text(_ count: Int, _ letter: Character = "x") -> String { String(repeating: letter, count: count) }

    private func toolUse(_ id: String, input: String = "{}") -> JSONValue {
        ["type": "tool_use", "id": .string(id), "name": "read", "input": (try? JSONValue.parse(Data(input.utf8))) ?? [:]]
    }

    private var hooks: TurnHooks {
        TurnHooks(execute: { _ in ToolRunResult(content: .string("ok")) })
    }

    /// Two finished turns and a third that alone is over the kept size: a clean cut at the third turn.
    private func longThread(history: Int = 330_000) -> ConversationThread {
        var thread = ConversationThread()
        thread.appendUser(text: "first ask")
        thread.appendAssistant([ContentBlock.text(text(history, "a"))])
        thread.appendUser(text: "second ask")
        thread.appendAssistant([ContentBlock.text(text(history, "b")), ["type": "text", "text": "tail", "x_kept": true]])
        thread.appendUser(text: "third ask " + text(90_000, "c"))
        return thread
    }

    private func firstText(_ body: JSONValue) -> String {
        body["messages"]?.arrayValue?.first?["content"]?.arrayValue?.first?["text"]?.stringValue ?? ""
    }

    private func roles(_ thread: ConversationThread) -> [String] {
        thread.rendered().compactMap { $0["role"]?.stringValue }
    }

    @Test func estimateIsCharactersOverFourWithImagesAtAFixedSize() {
        var thread = ConversationThread()
        thread.appendUser(text: "abcde", attachments: [ContentBlock.image(base64: text(100_000))])
        #expect(JobCompaction.estimate(thread) == 1_202)  // ceil((5 + 4800) / 4)
        thread.appendAssistant([toolUse("t1", input: #"{"path":"a"}"#)])
        thread.appendToolResults([ContentBlock.toolResult(id: "t1", content: "12345678")])
        #expect(JobCompaction.estimate(thread) == (5 + 4_800 + 4 + 12 + 8 + 3) / 4)
    }

    @Test func overflowMessagesAreRecognized() {
        for message in [
            "prompt is too long: 210000 tokens > 200000 maximum", "This model's maximum context length is 128000 tokens", "context_length_exceeded",
            "Input is too long for requested model.", "too many input tokens", "exceeds the context window",
        ] {
            #expect(JobCompaction.isOverflow(ModelError.api(APIFailure(status: 400, type: "invalid_request_error", message: message))))
        }
        #expect(!JobCompaction.isOverflow(ModelError.api(APIFailure(status: 400, message: "tools.0: bad"))))
        #expect(!JobCompaction.isOverflow(ModelError.network("offline")))
    }

    @Test func aCutNeverSeparatesAToolCallFromItsResult() throws {
        var thread = ConversationThread()
        thread.appendUser(text: "ask")
        thread.appendAssistant([toolUse("t1")])
        thread.appendToolResults([ContentBlock.toolResult(id: "t1", content: text(100_000))])
        thread.appendAssistant([toolUse("t2")])
        thread.appendToolResults([ContentBlock.toolResult(id: "t2", content: text(100_000))])
        thread.appendAssistant([ContentBlock.text("almost there")])

        // The newest 20,000 tokens start at t2's result; the cut moves on to the next assistant message, mid-turn.
        let plan = try #require(JobCompaction.plan(thread.items))
        #expect(plan.keepFrom == 5)
        #expect(plan.pinned == 0)
        #expect(plan.history.isEmpty)
        #expect(plan.turnPrefix.count == 4)

        // Wherever the kept part starts, no result is kept without its call.
        for index in 1..<thread.items.count where JobCompaction.isToolResults(thread.items[index]) {
            #expect(plan.keepFrom != index)
        }
    }

    @Test func aMidTurnCutKeepsTheOpeningMessageAndSummarizesTheTurnsSteps() async throws {
        var thread = ConversationThread()
        thread.appendUser(text: "ask")
        thread.appendAssistant([toolUse("t1")])
        thread.appendToolResults([ContentBlock.toolResult(id: "t1", content: text(100_000))])
        thread.appendAssistant([toolUse("t2")])
        thread.appendToolResults([ContentBlock.toolResult(id: "t2", content: text(100_000))])
        thread.appendAssistant([ContentBlock.text("almost there")])

        let transport = ScriptedTransport([SSE.text("## Original Request\nask")])
        let client = ModelClient(transport: transport, clock: ImmediateClock())
        let record = try await JobCompaction.compact(&thread, reason: .threshold, client: client, model: sampleModel(), key: testKey)

        #expect(thread.items.count == 3)
        #expect(thread.items[0] == .user([ContentBlock.text("ask")]))
        #expect(JobCompaction.compactionSummary(thread.items[1], opening: JobCompaction.turnPrefixOpening) == "## Original Request\nask")
        #expect(thread.unresolvedToolUseIDs.isEmpty)
        #expect(roles(thread) == ["user", "assistant"])
        #expect(record.tokensAfter < record.tokensBefore)

        let body = try #require(transport.requestBodies.first)
        #expect(body["max_tokens"]?.intValue == JobCompaction.turnPrefixMaxTokens)
        let prompt = firstText(body)
        #expect(prompt.contains("[Assistant tool calls]: read({})"))
        #expect(prompt.contains("[... 98000 more characters truncated]"))
        #expect(prompt.contains("## Context Needed to Continue"))
    }

    @Test func pastTheThresholdTheHistoryBecomesOneSummaryMessage() async throws {
        let transport = ScriptedTransport([SSE.text("## Goal\nThree asks."), SSE.text("Done.")])
        let client = ModelClient(transport: transport, clock: ImmediateClock())
        var thread = longThread()
        let kept = thread.items.last
        #expect(JobCompaction.estimate(thread) > JobCompaction.thresholdTokens)

        let result = try await TurnRunner(client: client, clock: ImmediateClock()).run(
            configuration: LaneBuilder.configuration(for: .job), model: sampleModel(), key: testKey, thread: &thread, hooks: hooks)

        #expect(result.ending == .finished)
        #expect(result.compactions.map(\.reason) == [.threshold])
        #expect(thread.compactions == 1)
        #expect(thread.items[0] == .user([ContentBlock.text(JobCompaction.summaryOpening + "## Goal\nThree asks.\n</summary>")]))
        #expect(thread.items[1] == kept)
        #expect(roles(thread) == ["user", "assistant"])

        let summarizer = transport.requestBodies[0]
        #expect(summarizer["max_tokens"]?.intValue == JobCompaction.summaryMaxTokens)
        #expect(summarizer["tools"] == nil)
        #expect(summarizer["system"]?.compactString.contains("Do NOT carry on the conversation") == true)
        let prompt = firstText(summarizer)
        // The summarizer's own input is held to about three quarters of the window, newest part first.
        #expect(prompt.hasPrefix("<conversation>\n[... earlier conversation omitted]"))
        #expect(prompt.contains("[User]: second ask"))
        #expect(prompt.contains("## User Answers & Approvals"))
        #expect(!prompt.contains("<previous-summary>"))
        // The job's own request follows on the compacted thread.
        let job = transport.requestBodies[1]
        #expect(firstText(job).hasPrefix(JobCompaction.summaryOpening))
    }

    @Test func aLaterCompactionUpdatesThePreviousSummary() async throws {
        var thread = ConversationThread(items: [JobCompaction.summaryMessage("old summary")] + longThread().items)
        let transport = ScriptedTransport([SSE.text("merged")])
        let client = ModelClient(transport: transport, clock: ImmediateClock())
        try await JobCompaction.compact(&thread, reason: .threshold, client: client, model: sampleModel(), key: testKey)
        let prompt = firstText(transport.requestBodies[0])
        #expect(prompt.contains("<previous-summary>\nold summary\n</previous-summary>"))
        #expect(prompt.contains("KEEP everything from the previous summary"))
        #expect(!prompt.contains("[User]: The conversation history before this point"))
        #expect(JobCompaction.compactionSummary(thread.items[0], opening: JobCompaction.summaryOpening) == "merged")
    }

    @Test func keptBlocksKeepTheirExtraFields() async throws {
        var thread = longThread(history: 50_000)
        thread.appendAssistant([["type": "text", "text": .string(text(90_000)), "x_source": "kept"]])
        let last = thread.items.last
        let transport = ScriptedTransport([SSE.text("summary")])
        try await JobCompaction.compact(&thread, reason: .threshold, client: ModelClient(transport: transport, clock: ImmediateClock()), model: sampleModel(), key: testKey)
        #expect(thread.items.last == last)
    }

    @Test func anIncompleteSummaryLeavesTheThreadUnchanged() async throws {
        var thread = longThread()
        let before = thread
        let cutOff = ScriptedTransport([SSE.text("## Goal\nhalf", stop: "max_tokens")])
        await #expect(throws: JobCompaction.Failure.incompleteSummary) {
            try await JobCompaction.compact(&thread, reason: .threshold, client: ModelClient(transport: cutOff, clock: ImmediateClock()), model: sampleModel(), key: testKey)
        }
        #expect(thread == before)

        // In a turn the job goes on without compacting, and does not try again on the next step.
        let transport = ScriptedTransport([SSE.text("half", stop: "max_tokens"), SSE.text("Done.")])
        let result = try await TurnRunner(client: ModelClient(transport: transport, clock: ImmediateClock()), clock: ImmediateClock()).run(
            configuration: LaneBuilder.configuration(for: .job), model: sampleModel(), key: testKey, thread: &thread, hooks: hooks)
        #expect(result.ending == .finished)
        #expect(result.compactions.isEmpty)
        #expect(Array(thread.items.prefix(before.items.count)) == before.items)
        #expect(thread.compactions == 0)
    }

    private func overflowReply() -> ScriptedTransport.Reply {
        .init(status: 400, lines: [#"{"type":"error","error":{"type":"invalid_request_error","message":"prompt is too long: 210000 tokens > 200000 maximum"}}"#])
    }

    @Test func anOverflowCompactsOnceAndRetriesTheCall() async throws {
        let transport = ScriptedTransport([overflowReply(), SSE.text("summary"), SSE.text("Done.")])
        var thread = longThread(history: 100_000)
        #expect(JobCompaction.estimate(thread) < JobCompaction.thresholdTokens)
        let result = try await TurnRunner(client: ModelClient(transport: transport, clock: ImmediateClock()), clock: ImmediateClock()).run(
            configuration: LaneBuilder.configuration(for: .job), model: sampleModel(), key: testKey, thread: &thread, hooks: hooks)
        #expect(result.ending == .finished)
        #expect(result.text == "Done.")
        #expect(result.compactions.map(\.reason) == [.overflow])
        #expect(transport.requests.count == 3)
        #expect(roles(thread) == ["user", "assistant"])
    }

    @Test func aSecondOverflowOnTheSameCallFails() async throws {
        let transport = ScriptedTransport([overflowReply(), SSE.text("summary"), overflowReply()])
        var thread = longThread(history: 100_000)
        await #expect(throws: ModelError.self) {
            try await TurnRunner(client: ModelClient(transport: transport, clock: ImmediateClock()), clock: ImmediateClock()).run(
                configuration: LaneBuilder.configuration(for: .job), model: sampleModel(), key: testKey, thread: &thread, hooks: hooks)
        }
        #expect(transport.requests.count == 3)
        #expect(thread.compactions == 1)
    }

    @Test func theContextWindowStopReasonAlsoCompacts() async throws {
        let transport = ScriptedTransport([SSE.text("partial", stop: "model_context_window_exceeded"), SSE.text("summary"), SSE.text("Done.")])
        var thread = longThread(history: 100_000)
        let result = try await TurnRunner(client: ModelClient(transport: transport, clock: ImmediateClock()), clock: ImmediateClock()).run(
            configuration: LaneBuilder.configuration(for: .helpii), model: sampleModel(), key: testKey, thread: &thread, hooks: hooks)
        #expect(result.ending == .finished)
        #expect(result.compactions.map(\.reason) == [.overflow])
        // The cut-off answer is not kept.
        #expect(!thread.rendered().contains { $0.compactString.contains("partial") })
    }

    @Test func otherLanesDoNotCompact() async throws {
        let transport = ScriptedTransport([overflowReply()])
        var thread = longThread()
        await #expect(throws: ModelError.self) {
            try await TurnRunner(client: ModelClient(transport: transport, clock: ImmediateClock()), clock: ImmediateClock()).run(
                configuration: LaneBuilder.configuration(for: .relay), model: sampleModel(), key: testKey, thread: &thread, hooks: hooks)
        }
        #expect(transport.requests.count == 1)
        #expect(thread.compactions == 0)
    }

    @Test func theCountSurvivesCodingAndOldThreadsDecode() throws {
        let thread = ConversationThread(items: [.note("n")], compactions: 2)
        let decoded = try JSONDecoder().decode(ConversationThread.self, from: JSONEncoder().encode(thread))
        #expect(decoded == thread)
        let old = try JSONDecoder().decode(ConversationThread.self, from: Data(#"{"items":[]}"#.utf8))
        #expect(old.compactions == 0)
    }
}
