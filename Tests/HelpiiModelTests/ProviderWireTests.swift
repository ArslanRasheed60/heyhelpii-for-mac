import Foundation
import Testing

@testable import HelpiiModel

@Suite struct ProviderWireTests {
    private func threadWithToolRound() -> ConversationThread {
        var thread = ConversationThread()
        thread.appendUser(text: "look", attachments: [ContentBlock.image(base64: "AAAA")])
        thread.appendAssistant([
            ContentBlock.text("Checking."),
            ["type": "tool_use", "id": "t1", "name": "capture_screen", "input": ["display": 1]],
        ])
        thread.appendToolResults([ContentBlock.toolResult(id: "t1", blocks: [ContentBlock.text("shot"), ContentBlock.image(base64: "BBBB")])])
        thread.appendNote("a note")
        return thread
    }

    private func request(_ thread: ConversationThread) -> ModelRequest {
        ModelRequest(
            model: ModelInfo(id: "m"), system: "sys", thread: thread,
            tools: [ToolDefinition(name: "capture_screen", description: "d", inputSchema: Schema.object())], maxTokens: 1000, effort: .low)
    }

    @Test func openAIBodyPutsToolResultsAfterTheCallAndImagesInAUserMessage() throws {
        let messages = try #require(OpenAIWire.body(for: request(threadWithToolRound()), quirks: ProviderQuirks())["messages"]?.arrayValue)
        let roles = messages.compactMap { $0["role"]?.stringValue }
        #expect(roles == ["system", "user", "assistant", "tool", "user", "system"])
        #expect(messages[2]["tool_calls"]?.arrayValue?.first?["function"]?["name"]?.stringValue == "capture_screen")
        #expect(messages[3]["tool_call_id"]?.stringValue == "t1")
        let imagePart = messages[4]["content"]?.arrayValue?.last
        #expect(imagePart?["image_url"]?["url"]?.stringValue == "data:image/jpeg;base64,BBBB")
    }

    @Test func geminiBodyNamesFunctionResponsesAndReplaysSignatures() throws {
        var thread = threadWithToolRound()
        thread.appendAssistant([["type": "tool_use", "id": "t2", "name": "capture_screen", "input": [:], "x_thought_signature": "sig"]])
        let body = GeminiWire.body(for: request(thread), quirks: ProviderQuirks())
        let contents = try #require(body["contents"]?.arrayValue)
        #expect(contents.compactMap { $0["role"]?.stringValue } == ["user", "model", "user", "model"])
        let response = contents[2]["parts"]?.arrayValue?.first?["functionResponse"]
        #expect(response?["name"]?.stringValue == "capture_screen")
        #expect(contents[1]["parts"]?.arrayValue?.last?["thoughtSignature"]?.stringValue == ProviderBlockKeys.skipSignature)
        #expect(contents[3]["parts"]?.arrayValue?.first?["thoughtSignature"]?.stringValue == "sig")
        #expect(body["tools"]?.arrayValue?.first?["functionDeclarations"] != nil)
    }

    @Test func anthropicBodyDropsOtherProvidersFields() {
        var thread = ConversationThread()
        thread.appendUser(text: "hi")
        thread.appendAssistant([["type": "tool_use", "id": "t", "name": "n", "input": [:], "x_thought_signature": "sig"]])
        let body = RequestComposer.body(for: request(thread))
        let assistant = body["messages"]?.arrayValue?.last?["content"]?.arrayValue?.first
        #expect(assistant?["x_thought_signature"] == nil)
        #expect(assistant?["id"]?.stringValue == "t")
    }

    @Test func openAIStreamBecomesTextAndToolBlocks() async throws {
        let chunks: [JSONValue] = [
            ["id": "c1", "model": "gpt-x", "choices": [["delta": ["role": "assistant", "content": "Hi"]]]],
            ["choices": [["delta": ["tool_calls": [["index": 0, "id": "call_1", "function": ["name": "capture_screen", "arguments": "{\"di"]]]]]]],
            ["choices": [["delta": ["tool_calls": [["index": 0, "function": ["arguments": "splay\":1}"]]]], "finish_reason": "tool_calls"]]],
            ["choices": [], "usage": ["prompt_tokens": 50, "completion_tokens": 5, "prompt_tokens_details": ["cached_tokens": 20]]],
        ]
        let transport = ScriptedTransport([.init(lines: SSE.lines(chunks) + ["data: [DONE]", ""])])
        let client = ModelClient(transport: transport)
        let response = try await client.send(request(ConversationThread()), key: APIKey("k", provider: .openai))
        #expect(response.text == "Hi")
        #expect(response.outcome == .toolUse)
        #expect(response.toolCalls.first?.input["display"]?.intValue == 1)
        #expect(response.blocks.last?["type"]?.stringValue == "tool_use")
        #expect(response.usage.inputTokens == 30)
        #expect(response.usage.cacheReadInputTokens == 20)
        #expect(transport.requests.first?.url?.path == "/v1/chat/completions")
    }

    @Test func geminiStreamKeepsTheSignatureOnTheCall() async throws {
        let chunks: [JSONValue] = [
            ["candidates": [["content": ["role": "model", "parts": [["text": "On it."]]]]]],
            [
                "candidates": [["content": ["parts": [["functionCall": ["name": "capture_screen", "args": ["display": 2]], "thoughtSignature": "sig"]]], "finishReason": "STOP"]],
                "usageMetadata": ["promptTokenCount": 40, "candidatesTokenCount": 4],
            ],
        ]
        let transport = ScriptedTransport([.init(lines: SSE.lines(chunks))])
        let response = try await ModelClient(transport: transport).send(request(ConversationThread()), key: APIKey("k", provider: .gemini))
        #expect(response.outcome == .toolUse)
        #expect(response.blocks.last?["x_thought_signature"]?.stringValue == "sig")
        #expect(response.toolCalls.first?.input["display"]?.intValue == 2)
        #expect(transport.requests.first?.value(forHTTPHeaderField: "x-goog-api-key") == "k")
        #expect(transport.requests.first?.url?.path == "/v1beta/models/m:streamGenerateContent")
    }

    @Test func aRejectedFieldIsDroppedOnceAndSentAgain() async throws {
        let error = #"{"error":{"message":"Unsupported parameter: 'reasoning_effort' is not supported with this model.","type":"invalid_request_error"}}"#
        let ok: [JSONValue] = [["choices": [["delta": ["content": "ok"], "finish_reason": "stop"]]]]
        let transport = ScriptedTransport([.init(status: 400, lines: [error]), .init(lines: SSE.lines(ok) + ["data: [DONE]", ""])])
        let response = try await ModelClient(transport: transport).send(request(ConversationThread()), key: APIKey("k", provider: .openai))
        #expect(response.text == "ok")
        #expect(transport.requestBodies.first?["reasoning_effort"] != nil)
        #expect(transport.requestBodies.last?["reasoning_effort"] == nil)
    }

    @Test func discoveryKeepsChatModelsBestFirst() {
        let openAI = OpenAIWire.models(from: [
            "data": [
                ["id": "gpt-5-mini", "created": 300], ["id": "gpt-5", "created": 200], ["id": "text-embedding-3", "created": 400],
                ["id": "gpt-4o-realtime", "created": 500], ["id": "gpt-4o", "created": 100],
            ]
        ])
        #expect(openAI.map(\.id) == ["gpt-5", "gpt-4o", "gpt-5-mini"])
        let gemini = GeminiWire.models(from: [
            "models": [
                ["name": "models/gemini-2.5-flash", "supportedGenerationMethods": ["generateContent"]],
                ["name": "models/gemini-3-pro-preview", "supportedGenerationMethods": ["generateContent"], "outputTokenLimit": 65536],
                ["name": "models/gemini-2.5-flash-preview-tts", "supportedGenerationMethods": ["generateContent"]],
                ["name": "models/text-embedding-004", "supportedGenerationMethods": ["embedContent"]],
            ]
        ])
        #expect(gemini.map(\.id) == ["gemini-3-pro-preview", "gemini-2.5-flash"])
        #expect(gemini.first?.maxOutputTokens == 65536)
    }

    @Test func theChosenModelIsTheDefaultForItsProvider() throws {
        let defaults = try #require(UserDefaults(suiteName: "provider-roster-\(UUID().uuidString)"))
        defaults.set("gpt-5", forKey: ModelDefaultsKeys.chosenModel(.openai))
        defaults.set("claude-opus-5-5", forKey: ModelDefaultsKeys.oneBrainModel)
        var roster = ModelRoster(discovered: [ModelInfo(id: "gpt-4o"), ModelInfo(id: "gpt-5")])
        roster.apply(defaults: defaults, provider: .openai)
        roster.applyDefaultWhenNothingChosen()
        #expect(try roster.model(for: .voice).id == "gpt-5")
        var gone = ModelRoster(discovered: [ModelInfo(id: "gpt-4o")])
        gone.apply(defaults: defaults, provider: .openai)
        gone.applyDefaultWhenNothingChosen()
        #expect(try gone.model(for: .job).id == "gpt-4o")
    }
}

@Suite struct ModelsPageTests {
    @Test func aGroupModelAndEffortReplaceTheDefaultsForItsLanesOnly() throws {
        let defaults = try #require(UserDefaults(suiteName: "models-page-\(UUID().uuidString)"))
        defaults.set("gpt-5-mini", forKey: ModelDefaultsKeys.groupModel(.openai, .background))
        defaults.set("high", forKey: ModelDefaultsKeys.groupEffort(.agents))
        var roster = ModelRoster(discovered: [ModelInfo(id: "gpt-5"), ModelInfo(id: "gpt-5-mini")])
        roster.apply(defaults: defaults, provider: .openai)
        roster.applyDefaultWhenNothingChosen()
        #expect(try roster.model(for: .labels).id == "gpt-5-mini")
        #expect(try roster.model(for: .voice).id == "gpt-5")
        var environment = LaneEnvironment()
        environment.apply(defaults: defaults)
        #expect(LaneBuilder.configuration(for: .job, environment: environment).effort == .high)
        #expect(LaneBuilder.configuration(for: .voice, environment: environment).effort == LaneGroup.voice.recommendedEffort)
    }

    @Test func effortLevelsFollowTheModel() {
        #expect(ModelInfo(id: "gpt-4o").effortLevels(provider: .openai).isEmpty)
        #expect(ModelInfo(id: "o3").effortLevels(provider: .openai) == [.low, .medium, .high])
        #expect(ModelInfo(id: "gemini-2.5-flash").effortLevels(provider: .gemini).isEmpty)
        #expect(ModelInfo(id: "gemini-3-pro-preview").effortLevels(provider: .gemini) == [.low, .high])
        #expect(ModelInfo(id: "claude-sonnet-5-5").effortLevels(provider: .anthropic) == Effort.allCases)
    }
}
