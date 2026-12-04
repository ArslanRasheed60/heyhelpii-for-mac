import Foundation
import Testing
@testable import HelpiiModel

@Suite struct JSONValueTests {
    @Test func integersEncodeWithoutDecimalsAndKeysAreSorted() throws {
        let value: JSONValue = ["b": 5, "a": ["x": true, "c": nil], "s": "a/b"]
        #expect(try value.encodedString() == #"{"a":{"c":null,"x":true},"b":5,"s":"a/b"}"#)
    }

    @Test func parseRoundTripsEveryKind() throws {
        let text = #"{"arr":[1,2.5,"s",null,true],"o":{"k":"v"}}"#
        let parsed = try JSONValue.parse(text)
        #expect(parsed["arr"]?.arrayValue?.count == 5)
        #expect(parsed["arr"]?.arrayValue?[1].doubleValue == 2.5)
        #expect(parsed["arr"]?.arrayValue?[0].intValue == 1)
        #expect(parsed["arr"]?.arrayValue?[3].isNull == true)
        #expect(try JSONValue.parse(try parsed.encodedString()) == parsed)
    }
}

@Suite struct SSEFramingTests {
    private func frame(_ bytes: String) throws -> [String] {
        var framer = SSELineFramer()
        var lines: [String] = []
        for byte in Array(bytes.utf8) {
            if let line = try framer.append(byte) { lines.append(line) }
        }
        if let last = framer.finish() { lines.append(last) }
        return lines
    }

    @Test func blankLinesSurviveBecauseTheyDelimitEvents() throws {
        #expect(try frame("a\n\nb\n\n") == ["a", "", "b", ""])
    }

    @Test func handlesCRLFAndLoneCR() throws {
        #expect(try frame("a\r\n\r\nb\rc") == ["a", "", "b", "c"])
    }

    @Test func aFinalLineWithoutNewlineIsKept() throws {
        #expect(try frame("data: x") == ["data: x"])
    }

    @Test func overlongLineIsRejected() throws {
        var framer = SSELineFramer()
        #expect(throws: ModelError.streamLineTooLong) {
            for _ in 0...SSELineFramer.maximumLineBytes { _ = try framer.append(65) }
        }
    }

    @Test func dataFramerJoinsMultilineAndIgnoresOtherFields() {
        var framer = SSEDataFramer()
        #expect(framer.consume(line: "event: ping") == nil)
        #expect(framer.consume(line: "data: one") == nil)
        #expect(framer.consume(line: "data:two") == nil)
        #expect(framer.consume(line: "") == "one\ntwo")
        #expect(framer.flush() == nil)
    }
}

@Suite struct RequestComposerTests {
    @Test func sendsTheVerifiedHeaders() throws {
        let request = try RequestComposer.urlRequest(for: sampleRequest(), key: testKey)
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer sk-test-secret-value")
        #expect(request.value(forHTTPHeaderField: "anthropic-version") == "2026-10-21")
        #expect(request.value(forHTTPHeaderField: "x-api-key") == nil)
        #expect(request.url?.absoluteString == "https://api.anthropic.com/v1/messages")
        #expect(request.httpMethod == "POST")
    }

    @Test func aBlankKeyIsRefusedBeforeAnyRequest() {
        #expect(throws: ModelError.missingAPIKey) {
            _ = try RequestComposer.urlRequest(for: sampleRequest(), key: APIKey("  \n"))
        }
    }

    @Test func bodyHasNoSamplingAndSystemIsCached() {
        let body = RequestComposer.body(for: sampleRequest())
        #expect(body["temperature"] == nil)
        #expect(body["top_p"] == nil)
        #expect(body["top_k"] == nil)
        #expect(body["stream"] == true)
        let system = body["system"]?.arrayValue?.first
        #expect(system?["text"] == "You help.")
        #expect(system?["cache_control"]?["type"] == "ephemeral")
    }

    @Test func maxTokensRespectsTheDiscoveredCap() {
        var request = sampleRequest(model: sampleModel(maxOutput: 64_000))
        request.maxTokens = 128_000
        #expect(RequestComposer.body(for: request)["max_tokens"]?.intValue == 64_000)
        request.model = sampleModel(maxOutput: nil)
        #expect(RequestComposer.body(for: request)["max_tokens"]?.intValue == 128_000)
    }

    @Test func toolChoiceCannotBeForced() {
        var request = sampleRequest()
        request.tools = [ToolDefinition(name: "a", description: "d", inputSchema: Schema.object())]
        #expect(RequestComposer.body(for: request)["tool_choice"] == nil)
        request.toolChoice = .autoSingleCall
        #expect(RequestComposer.body(for: request)["tool_choice"]?["type"] == "auto")
        #expect(RequestComposer.body(for: request)["tool_choice"]?["disable_parallel_tool_use"] == true)
        request.toolChoice = .none
        #expect(RequestComposer.body(for: request)["tool_choice"]?["type"] == "none")
    }

    @Test func toolsAreSortedSoTheSameInputEncodesToTheSameBytes() throws {
        var first = sampleRequest()
        first.tools = [
            ToolDefinition(name: "zebra", description: "z", inputSchema: Schema.object()),
            ToolDefinition(name: "apple", description: "a", inputSchema: Schema.object()),
        ]
        var second = first
        second.tools.reverse()
        let firstBytes = try RequestComposer.body(for: first).encodedData()
        #expect(firstBytes == (try RequestComposer.body(for: second).encodedData()))
        #expect(RequestComposer.body(for: first)["tools"]?.arrayValue?.first?["name"] == "apple")
    }

    @Test func effortIsSentWhereSupportedAndFallsToTheNearestLowerLevel() {
        var request = sampleRequest()
        request.effort = .low
        #expect(RequestComposer.body(for: request)["output_config"]?["effort"] == "low")

        request.model = sampleModel(capabilities: ["effort": ["supported": false]])
        #expect(RequestComposer.body(for: request)["output_config"] == nil)

        request.effort = .max
        request.model = sampleModel(capabilities: ["effort": ["supported": true, "max": ["supported": false], "xhigh": ["supported": false], "high": ["supported": true]]])
        #expect(RequestComposer.body(for: request)["output_config"]?["effort"] == "high")
    }

    @Test func adaptiveThinkingDependsOnCapability() {
        var request = sampleRequest()
        #expect(RequestComposer.body(for: request)["thinking"]?["type"] == "adaptive")
        request.thinking = .adaptive(display: "summarized")
        #expect(RequestComposer.body(for: request)["thinking"]?["display"] == "summarized")
        request.model = sampleModel(capabilities: ["thinking": ["types": ["adaptive": ["supported": false]]]])
        #expect(RequestComposer.body(for: request)["thinking"] == nil)
    }

    // Choose versions by capability instead of hard-coding the basic type.
    @Test func webToolPrefersTheNewestVersionAndFallsBackPerCapabilityAndQuirk() {
        var request = sampleRequest()
        request.serverTools = [.webSearch(maxUses: 3), .webFetch(maxUses: nil)]
        var tools = RequestComposer.body(for: request)["tools"]?.arrayValue ?? []
        #expect(tools.first?["type"] == "web_search_20250305")
        #expect(tools.first?["name"] == "web_search")
        #expect(tools.first?["max_uses"]?.intValue == 3)
        #expect(tools.last?["type"] == "web_fetch_20250910")

        request.model = sampleModel(capabilities: ["server_tools": ["web_search": ["supported": true, "web_search_20250305": ["supported": false]]]])
        tools = RequestComposer.body(for: request)["tools"]?.arrayValue ?? []
        #expect(tools.first?["type"] == "web_search_20260209")

        request.model = sampleModel()
        var quirks = ModelQuirks()
        quirks.rejectedToolTypes = ["web_search_20250305", "web_fetch_20250910"]
        tools = RequestComposer.body(for: request, quirks: quirks)["tools"]?.arrayValue ?? []
        #expect(tools.map { $0["type"]?.stringValue } == ["web_search_20260209", "web_fetch_20260209"])

        quirks.rejectedToolTypes.formUnion(["web_search_20260209", "web_fetch_20260209"])
        #expect(RequestComposer.body(for: request, quirks: quirks)["tools"] == nil)

        request.model = sampleModel(capabilities: ["server_tools": ["web_search": ["supported": false]]])
        tools = RequestComposer.body(for: request)["tools"]?.arrayValue ?? []
        #expect(tools.map { $0["name"]?.stringValue } == ["web_fetch"])
    }

    @Test func toolCarriesStrictAndEagerFields() {
        var request = sampleRequest()
        request.tools = [
            ToolDefinition(name: "eager", description: "d", inputSchema: Schema.object()),
            ToolDefinition(name: "strict", description: "d", inputSchema: Schema.object(), strict: true),
        ]
        let tools = RequestComposer.body(for: request)["tools"]?.arrayValue ?? []
        #expect(tools[0]["eager_input_streaming"] == true)
        #expect(tools[0]["strict"] == nil)
        #expect(tools[1]["strict"] == true)
        #expect(tools[1]["eager_input_streaming"] == nil)

        request.model = sampleModel(capabilities: ["structured_outputs": ["supported": false]])
        #expect(RequestComposer.body(for: request)["tools"]?.arrayValue?[1]["strict"] == nil)

        var quirks = ModelQuirks()
        quirks.rejectsEagerInput = true
        #expect(RequestComposer.body(for: sampleRequestWithEagerTool(), quirks: quirks)["tools"]?.arrayValue?[0]["eager_input_streaming"] == nil)
    }

    private func sampleRequestWithEagerTool() -> ModelRequest {
        var request = sampleRequest()
        request.tools = [ToolDefinition(name: "eager", description: "d", inputSchema: Schema.object())]
        return request
    }

    @Test func structuredOutputGoesInOutputConfigWhenSupported() {
        var request = sampleRequest()
        request.outputSchema = Schema.object(["a": Schema.string()], required: ["a"])
        let format = RequestComposer.body(for: request)["output_config"]?["format"]
        #expect(format?["type"] == "json_schema")
        #expect(format?["schema"]?["type"] == "object")
        request.model = sampleModel(capabilities: ["structured_outputs": ["supported": false]])
        #expect(RequestComposer.body(for: request)["output_config"]?["format"] == nil)
    }

    @Test func serverFallbackOnlyForEligibleModelsAndNotWithBetweenTools() throws {
        var request = sampleRequest(model: ModelInfo(id: "claude-opus-5-5"))
        let urlRequest = try RequestComposer.urlRequest(for: request, key: testKey)
        #expect(urlRequest.value(forHTTPHeaderField: "anthropic-beta") == "server-side-fallback-2026-07-01")
        #expect(RequestComposer.body(for: request)["fallbacks"] == "default")

        request.thinking = .betweenTools
        #expect(RequestComposer.body(for: request)["fallbacks"] == nil)

        request = sampleRequest(model: ModelInfo(id: "claude-haiku-5-5"))
        #expect(RequestComposer.body(for: request)["fallbacks"] == nil)
        #expect(try RequestComposer.urlRequest(for: request, key: testKey).value(forHTTPHeaderField: "anthropic-beta") == nil)

        request = sampleRequest(model: ModelInfo(id: "claude-opus-5-5"))
        request.refusalFallback = .off
        #expect(RequestComposer.body(for: request)["fallbacks"] == nil)
    }

    @Test func threadTailBreakpointMarksOnlyTheNewestUserBlock() {
        var thread = ConversationThread()
        thread.appendUser(text: "one")
        thread.appendAssistant([ContentBlock.text("two")])
        thread.appendUser(text: "three")
        var request = sampleRequest(thread: thread)
        request.cachesThreadTail = true
        let messages = RequestComposer.body(for: request)["messages"]?.arrayValue ?? []
        #expect(messages[0]["content"]?.arrayValue?[0]["cache_control"] == nil)
        #expect(messages[2]["content"]?.arrayValue?[0]["cache_control"]?["type"] == "ephemeral")
    }
}

@Suite struct ConversationThreadTests {
    private func roles(_ messages: [JSONValue]) -> [String] {
        messages.compactMap { $0["role"]?.stringValue }
    }

    @Test func notesFollowTheirUserMessageAsSystemRole() {
        var thread = ConversationThread()
        thread.appendUser(text: "hi")
        thread.appendNote("[Language] English")
        thread.appendNote("[Your jobs] none")
        thread.appendAssistant([ContentBlock.text("hello")])
        let messages = thread.rendered()
        #expect(roles(messages) == ["user", "system", "assistant"])
        #expect(messages[1]["content"] == "[Language] English\n\n[Your jobs] none")
    }

    // A drive's tool results each carry a screenshot; only the newest few go to the model, the rest leaving in chunks
    // so the cached prefix moves rarely.
    @Test func aDriveKeepsOnlyItsNewestScreenshots() {
        var thread = ConversationThread()
        thread.appendUser(text: "[Take-over] drive")
        for step in 0..<9 {
            thread.appendAssistant([["type": "tool_use", "id": .string("t\(step)"), "name": "desktop_action", "input": ["actions": []]]])
            thread.appendToolResults([ContentBlock.toolResult(id: "t\(step)", blocks: [ContentBlock.image(base64: "img\(step)"), ContentBlock.text("{\"status\":\"completed\"}")])])
        }
        func images(_ messages: [JSONValue]) -> [String] {
            messages.flatMap { message -> [String] in
                (message["content"]?.arrayValue ?? []).flatMap { block -> [String] in
                    guard block["type"]?.stringValue == "tool_result" else { return [] }
                    return (block["content"]?.arrayValue ?? []).compactMap { $0["type"]?.stringValue == "image" ? $0["source"]?["data"]?.stringValue : nil }
                }
            }
        }
        // Nothing asked: every screenshot stays.
        #expect(images(thread.rendered()).count == 9)
        // Keep 3 of 9: 6 could go, and 6 is a whole number of chunks of 4? No: 6 - 6 % 4 = 4 leave, the newest 5 stay.
        let kept = thread.rendered(resultImagesKept: 3)
        #expect(images(kept) == ["img4", "img5", "img6", "img7", "img8"])
        let placeholders = kept.flatMap { ($0["content"]?.arrayValue ?? []).flatMap { ($0["content"]?.arrayValue ?? []) } }
            .filter { $0["text"]?.stringValue == ConversationThread.resultImagePlaceholder }
        #expect(placeholders.count == 4)
        // The thread itself is untouched; it only grows.
        #expect(images(thread.rendered()).count == 9)
        // With 11 results, 8 leave.
        for step in 9..<11 {
            thread.appendAssistant([["type": "tool_use", "id": .string("t\(step)"), "name": "desktop_action", "input": ["actions": []]]])
            thread.appendToolResults([ContentBlock.toolResult(id: "t\(step)", blocks: [ContentBlock.image(base64: "img\(step)"), ContentBlock.text("ok")])])
        }
        #expect(images(thread.rendered(resultImagesKept: 3)) == ["img8", "img9", "img10"])
        // Every voice-thread request carries the setting, drive or not, so the turn after a drive does not resend them
        // all and every render of the thread agrees. Job lanes have their own threads and send everything.
        #expect(LaneBuilder.configuration(for: .voice).request(model: ModelInfo(id: "m"), thread: thread).resultImagesKept == 3)
        #expect(LaneBuilder.configuration(for: .job).request(model: ModelInfo(id: "m"), thread: thread).resultImagesKept == nil)
    }

    /// A thinking block is bound to the history it was written after; replayed over a changed one the API answers 400
    /// (or drops it). Simulates a long drive: each step's request is rendered, then its reply (thinking + call) and its
    /// screenshot are appended. In the final render, every thinking block that is still sent must sit on exactly the
    /// messages its own request sent.
    @Test func replacedScreenshotsNeverLeaveAThinkingBlockOverAChangedHistory() {
        func thinking(_ id: String) -> JSONValue { ["type": "thinking", "thinking": "", "signature": .string("sig-\(id)")] }
        var thread = ConversationThread()
        var producedOver: [String: [JSONValue]] = [:]
        thread.appendUser(text: "earlier question")
        producedOver["early"] = thread.rendered(resultImagesKept: 3)
        thread.appendAssistant([thinking("early"), ContentBlock.text("an answer")])
        thread.appendUser(text: "[Take-over] drive")
        func sends(_ messages: [JSONValue], _ id: String) -> Bool { JSONValue.array(messages).compactString.contains("\"sig-\(id)\"") }
        for step in 0..<14 {
            producedOver["s\(step)"] = thread.rendered(resultImagesKept: 3)
            thread.appendAssistant([thinking("s\(step)"), ["type": "tool_use", "id": .string("t\(step)"), "name": "desktop_action", "input": ["actions": []]]])
            thread.appendToolResults([ContentBlock.toolResult(id: "t\(step)", blocks: [ContentBlock.image(base64: "img\(step)"), ContentBlock.text("ok")])])
            // At every point of the drive, not only the end.
            let now = thread.rendered(resultImagesKept: 3)
            for (id, prefix) in producedOver where sends(now, id) {
                #expect(Array(now.prefix(prefix.count)) == prefix, "thinking \(id) replayed over a changed history after step \(step)")
            }
        }
        // 14 screenshots: the oldest 8 are replaced. Thinking written before any screenshot (early, s0) and since the last replacement
        // (s11-s13, written over 8 replaced) goes back; s1-s10 were written over fewer replacements and are left out.
        let final = thread.rendered(resultImagesKept: 3)
        #expect(["early", "s0", "s11", "s12", "s13"].allSatisfy { sends(final, $0) })
        #expect((1...10).allSatisfy { !sends(final, "s\($0)") })
        // Calls and results all stay; only thinking goes.
        #expect((0..<14).allSatisfy { JSONValue.array(final).compactString.contains("\"t\($0)\"") })
        // Without retention nothing is touched.
        #expect(sends(thread.rendered(), "s3"))
    }

    // The API allows a system message only after a user message, last or before an assistant turn.
    @Test func aPostTurnNoteWaitsForTheNextUserMessage() {
        var thread = ConversationThread()
        thread.appendUser(text: "hi")
        thread.appendAssistant([ContentBlock.text("hello")])
        thread.appendNote("[App] cut off")
        #expect(roles(thread.rendered()) == ["user", "assistant"])

        thread.appendUser(text: "go on")
        let messages = thread.rendered()
        #expect(roles(messages) == ["user", "assistant", "user", "system"])
        #expect(messages[3]["content"] == "[App] cut off")
    }

    @Test func aNoteBeforeAnUnansweredUserMessageMovesAfterIt() {
        var thread = ConversationThread()
        thread.appendUser(text: "first")
        thread.appendNote("[App] note")
        thread.appendUser(text: "second")
        let messages = thread.rendered()
        #expect(roles(messages) == ["user", "system"])
        #expect(messages[0]["content"]?.arrayValue?.count == 2)
    }

    @Test func aNoteMayFollowPausedServerToolUse() {
        var thread = ConversationThread()
        thread.appendUser(text: "search")
        thread.appendAssistant([["type": "server_tool_use", "id": "srv", "name": "web_search", "input": [:]]])
        thread.appendNote("[App] wrap up")
        #expect(roles(thread.rendered()) == ["user", "assistant", "system"])
    }

    // Fall back to a text block on the documented 400. Never delete earlier ones.
    @Test func withoutSystemRoleNotesBecomeTextBlocksInTheUserMessage() {
        var thread = ConversationThread()
        thread.appendUser(text: "hi")
        thread.appendNote("[Language] English")
        thread.appendAssistant([ContentBlock.text("hello")])
        let messages = thread.rendered(systemRoleSupported: false)
        #expect(roles(messages) == ["user", "assistant"])
        let blocks = messages[0]["content"]?.arrayValue ?? []
        #expect(blocks.count == 2)
        #expect(blocks[1]["text"]?.stringValue?.contains("[Language] English") == true)
    }

    // History is append-only, so the cached prefix and thinking blocks stay valid.
    @Test func everyRenderingIsAPrefixOfTheNext() throws {
        var thread = ConversationThread()
        thread.appendScreens([ContentBlock.image(base64: "AAAA")])
        thread.appendUser(text: "hi")
        thread.appendNote("[Screen] Canvas")
        var earlier = thread.rendered()
        thread.appendAssistant([["type": "thinking", "thinking": "", "signature": "sig"], ContentBlock.text("hello")])
        var later = thread.rendered()
        #expect(Array(later.prefix(earlier.count)) == earlier)
        earlier = later
        thread.appendNote("[App] cut off")
        thread.appendUser(text: "more")
        thread.appendNote("[Language] English")
        later = thread.rendered()
        #expect(Array(later.prefix(earlier.count)) == earlier)
        #expect(later[2]["content"]?.arrayValue?.first?["signature"] == "sig")
    }

    @Test func toolResultsAndUserTextShareOneMessage() {
        var thread = ConversationThread()
        thread.appendUser(text: "do it")
        thread.appendAssistant([["type": "tool_use", "id": "a", "name": "t", "input": [:]], ["type": "tool_use", "id": "b", "name": "t", "input": [:]]])
        thread.appendToolResults([ContentBlock.toolResult(id: "a", content: "1"), ContentBlock.toolResult(id: "b", content: "2")])
        thread.appendUser(text: "steer")
        let messages = thread.rendered()
        #expect(roles(messages) == ["user", "assistant", "user"])
        #expect(messages[2]["content"]?.arrayValue?.count == 3)
    }

    @Test func unresolvedCallsGetClosedSoTheNextRequestIsValid() {
        var thread = ConversationThread()
        thread.appendUser(text: "do it")
        thread.appendAssistant([["type": "tool_use", "id": "a", "name": "t", "input": [:]], ["type": "tool_use", "id": "b", "name": "t", "input": [:]]])
        thread.appendToolResults([ContentBlock.toolResult(id: "a", content: "1")])
        #expect(thread.unresolvedToolUseIDs == ["b"])
        thread.closeUnresolvedToolCalls(result: ToolResults.cancelled)
        #expect(thread.unresolvedToolUseIDs.isEmpty)
        let last = thread.rendered().last?["content"]?.arrayValue?.last
        #expect(last?["tool_use_id"] == "b")
        #expect(last?["is_error"] == true)
    }

    @Test func keepingScreensInHistoryIsTheDefault() {
        var thread = ConversationThread()
        thread.appendScreens([ContentBlock.image(base64: "OLD")])
        thread.appendUser(text: "one")
        thread.appendAssistant([["type": "thinking", "thinking": "", "signature": "s"], ContentBlock.text("reply")])
        thread.appendScreens([ContentBlock.image(base64: "NEW")])
        thread.appendUser(text: "two")

        let kept = thread.rendered()
        #expect(kept[0]["content"]?.arrayValue?[0]["type"] == "image")
        #expect(kept[1]["content"]?.arrayValue?.count == 2)

        let dropped = thread.rendered(keepsPastScreens: false)
        #expect(dropped[0]["content"]?.arrayValue?[0]["type"] == "text")
        #expect(dropped[2]["content"]?.arrayValue?[0]["source"]?["data"] == "NEW")
        // An edited past would make the API reject replayed thinking.
        #expect(dropped[1]["content"]?.arrayValue?.count == 1)
        #expect(dropped[1]["content"]?.arrayValue?[0]["type"] == "text")
    }
}

@Suite struct ModelCatalogTests {
    private let page = #"""
    {"data":[{"id":"claude-opus-5-5","display_name":"Claude Opus 5.5","created_at":"2026-08-01T00:00:00Z","max_input_tokens":1000000,"max_tokens":128000,
    "capabilities":{"image_input":{"supported":true},"structured_outputs":{"supported":true},
    "thinking":{"supported":true,"types":{"adaptive":{"supported":true},"enabled":{"supported":false}}},
    "effort":{"supported":true,"low":{"supported":true},"max":{"supported":true}}}}],"has_more":true,"last_id":"claude-opus-5-5"}
    """#

    @Test func discoversAllPagesAndDecodesCapabilities() async throws {
        let transport = ScriptedTransport([
            .init(lines: [page]),
            .init(lines: [#"{"data":[{"id":"claude-haiku-5-5","display_name":"Claude Haiku 5.5"}],"has_more":false}"#]),
        ])
        let client = ModelClient(transport: transport, clock: ImmediateClock())
        let models = try await client.discoverModels(key: testKey)
        #expect(models.map(\.id) == ["claude-opus-5-5", "claude-haiku-5-5"])
        #expect(models[0].maxInputTokens == 1_000_000)
        #expect(models[0].maxOutputTokens == 128_000)
        #expect(models[0].capabilities?.imageInput == true)
        #expect(models[0].capabilities?.thinking("adaptive") == true)
        #expect(models[0].capabilities?.thinking("enabled") == false)
        #expect(models[0].capabilities?.effort(.low) == true)
        #expect(models[1].capabilities == nil)

        let requests = transport.requests
        #expect(requests[0].url?.query == "limit=100")
        #expect(requests[1].url?.query == "limit=100&after_id=claude-opus-5-5")
        #expect(requests[0].value(forHTTPHeaderField: "Authorization") == "Bearer sk-test-secret-value")
    }

    @Test func discoveryFailureBecomesAnAPIError() async {
        let transport = ScriptedTransport([.init(status: 401, lines: [#"{"error":{"type":"authentication_error","message":"invalid x-api-key"}}"#])])
        let client = ModelClient(transport: transport, clock: ImmediateClock())
        await #expect(throws: ModelError.api(APIFailure(status: 401, type: "authentication_error", message: "invalid x-api-key"))) {
            _ = try await client.discoverModels(key: testKey)
        }
    }

    @Test func rosterNeverAssumesAModel() throws {
        var roster = ModelRoster()
        #expect(throws: ModelError.missingModel) { _ = try roster.model(for: .voice) }

        roster.defaultModelID = "claude-sonnet-5-5"
        #expect(try roster.model(for: .voice).id == "claude-sonnet-5-5")
        #expect(try roster.model(for: .job).id == "claude-sonnet-5-5")

        roster.laneOverrides[.job] = "claude-opus-5-5"
        #expect(try roster.model(for: .job).id == "claude-opus-5-5")
        #expect(try roster.model(for: .voice).id == "claude-sonnet-5-5")
    }

    @Test func aCheapLaneOnlyUsesAModelDiscoveryReturned() throws {
        var roster = ModelRoster(discovered: [ModelInfo(id: "claude-opus-5-5")], defaultModelID: "claude-opus-5-5")
        let cheap = ModelPreference.cheapestDiscovered(family: "haiku")
        #expect(try roster.model(for: .labels, preference: cheap).id == "claude-opus-5-5")

        roster.discovered = [
            ModelInfo(id: "claude-haiku-4-5", createdAt: "2025-10-01"), ModelInfo(id: "claude-haiku-5-5", createdAt: "2026-06-01"), ModelInfo(id: "claude-opus-5-5"),
        ]
        #expect(try roster.model(for: .labels, preference: cheap).id == "claude-haiku-5-5")
    }

    @Test func capabilityTreeReadsUnknownAsNil() {
        let capabilities = ModelCapabilities(tree: ["image_input": ["supported": true]])
        #expect(capabilities.imageInput == true)
        #expect(capabilities.structuredOutputs == nil)
        #expect(capabilities.serverTool(named: "web_search", type: "web_search_20260209") == nil)
    }
}
