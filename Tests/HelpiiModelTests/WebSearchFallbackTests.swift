import Foundation
import Testing

@testable import HelpiiModel

/// A provider without hosted search still searches the web, through its own search tool, with the person's key.
@Suite struct WebSearchFallbackTests {
    private func request(serverTools: [ServerTool]) -> ModelRequest {
        var thread = ConversationThread()
        thread.appendUser(text: "what's new")
        return ModelRequest(
            model: ModelInfo(id: "m"), system: "sys", thread: thread,
            tools: [ToolDefinition(name: "capture_screen", description: "d", inputSchema: Schema.object())], serverTools: serverTools, maxTokens: 1000)
    }

    private func functionNames(_ body: JSONValue) -> [String] {
        (body["tools"]?.arrayValue ?? []).compactMap { $0["function"]?["name"]?.stringValue }
    }

    @Test func openAIOffersSearchAsAFunctionOnlyWhenSearchIsOn() {
        #expect(functionNames(OpenAIWire.body(for: request(serverTools: [.webSearch(maxUses: 3)]), quirks: ProviderQuirks())) == ["capture_screen", "web_search"])
        #expect(functionNames(OpenAIWire.body(for: request(serverTools: []), quirks: ProviderQuirks())) == ["capture_screen"])
    }

    @Test func geminiUsesGoogleSearchUntilItIsRefused() {
        let searching = request(serverTools: [.webSearch(maxUses: 3)])
        let plain = GeminiWire.body(for: searching, quirks: ProviderQuirks())
        let tools = plain["tools"]?.arrayValue ?? []
        #expect(tools.contains { $0["googleSearch"] != nil })
        let names = tools.flatMap { $0["functionDeclarations"]?.arrayValue ?? [] }.compactMap { $0["name"]?.stringValue }
        #expect(names == ["capture_screen"])

        let refused = GeminiWire.body(for: searching, quirks: ProviderQuirks(dropped: ["googleSearch"]))
        let after = refused["tools"]?.arrayValue ?? []
        #expect(!after.contains { $0["googleSearch"] != nil })
        #expect(after.flatMap { $0["functionDeclarations"]?.arrayValue ?? [] }.compactMap { $0["name"]?.stringValue } == ["capture_screen", "web_search"])
    }

    @Test func anthropicKeepsItsHostedSearch() {
        let body = RequestComposer.body(for: request(serverTools: [.webSearch(maxUses: 3)]))
        let tools = body["tools"]?.arrayValue ?? []
        #expect(tools.contains { $0["type"]?.stringValue?.hasPrefix("web_search_") == true })
        #expect(!tools.contains { $0["name"]?.stringValue == "web_search" && $0["input_schema"] != nil })
        #expect(!WebSearchFallback.offersFunction(provider: .anthropic, droppedGoogleSearch: true))
        #expect(WebSearchFallback.offersFunction(provider: .openai, droppedGoogleSearch: false))
        #expect(!WebSearchFallback.offersFunction(provider: .gemini, droppedGoogleSearch: false))
        #expect(WebSearchFallback.offersFunction(provider: .gemini, droppedGoogleSearch: true))
    }

    @Test func answersAndSourcesAreReadFromEachProvider() {
        let openAI: JSONValue = [
            "output": [
                ["type": "web_search_call", "status": "completed"],
                ["type": "message", "content": [[
                    "type": "output_text", "text": "Paris is the capital.",
                    "annotations": [
                        ["type": "url_citation", "url": "https://a.example/paris", "title": "Paris"],
                        ["type": "url_citation", "url": "https://a.example/paris", "title": "Paris"],
                    ],
                ]]],
            ]
        ]
        #expect(WebSearchFallback.openAIAnswer(from: openAI) == .init(text: "Paris is the capital.", hits: [WebSearchHit(url: "https://a.example/paris", title: "Paris")]))

        let gemini: JSONValue = [
            "candidates": [[
                "content": ["parts": [["text": "Paris "], ["text": "is the capital."]]],
                "groundingMetadata": ["groundingChunks": [["web": ["uri": "https://b.example/x", "title": "b.example"]]]],
            ]]
        ]
        #expect(WebSearchFallback.geminiAnswer(from: gemini) == .init(text: "Paris is the capital.", hits: [WebSearchHit(url: "https://b.example/x", title: "b.example")]))
        #expect(WebSearchFallback.openAIBody(query: "q", model: "gpt-x")["tools"]?.arrayValue?.first?["type"]?.stringValue == "web_search")
        #expect(WebSearchFallback.geminiBody(query: "q")["tools"]?.arrayValue?.first?["googleSearch"] != nil)
    }

    @Test func theVoiceSearchesTheWebOnEveryProvider() {
        var environment = LaneEnvironment()
        environment.webSearchEnabled = true
        let voice = LaneBuilder.configuration(for: .voice, environment: environment)
        #expect(voice.serverTools == [.webSearch(maxUses: LaneLimits.voiceSearchesPerRequest)])
        var thread = ConversationThread()
        thread.appendUser(text: "who won last night?")
        let request = ModelRequest(model: ModelInfo(id: "gpt-x"), system: voice.system, thread: thread, tools: voice.tools, serverTools: voice.serverTools, maxTokens: 1000)
        #expect(functionNames(OpenAIWire.body(for: request, quirks: ProviderQuirks())).contains("web_search"))
        #expect((RequestComposer.body(for: request)["tools"]?.arrayValue ?? []).contains { $0["type"]?.stringValue?.hasPrefix("web_search_") == true })
        #expect(voice.system.contains("Credit what you found with sources()"))
    }

    @Test func anOpenAIJobSearchesThroughTheResponsesAPIAndReportsItAsHostedSearch() async throws {
        let call: [JSONValue] = [
            ["choices": [["delta": ["role": "assistant", "tool_calls": [["index": 0, "id": "call_s", "function": ["name": "web_search", "arguments": "{\"query\":\"capital of France\"}"]]]]]]],
            ["choices": [["delta": [:], "finish_reason": "tool_calls"]]],
        ]
        let found: JSONValue = [
            "output": [["type": "message", "content": [[
                "type": "output_text", "text": "Paris.", "annotations": [["type": "url_citation", "url": "https://a.example/p", "title": "P"]],
            ]]]]
        ]
        let done: [JSONValue] = [["choices": [["delta": ["content": "It is Paris."], "finish_reason": "stop"]]]]
        let transport = ScriptedTransport([
            .init(lines: SSE.lines(call) + ["data: [DONE]", ""]), .init(lines: [found.compactString]), .init(lines: SSE.lines(done) + ["data: [DONE]", ""]),
        ])
        let events = EventLog()
        let hooks = TurnHooks(
            execute: { call in
                events.add("app ran \(call.name)")
                return ToolRunResult(content: ToolResults.status("ok"))
            },
            onEvent: { event in
                switch event {
                case .serverToolStarted(_, let name): events.add("started \(name)")
                case .webSearchResults(let hits): events.add("hits \(hits.map(\.url).joined())")
                case .serverToolFinished(_, let type, let isError): events.add("finished \(type) \(isError)")
                default: break
                }
            })
        var thread = ConversationThread()
        thread.appendUser(text: "what is the capital of France")
        let result = try await TurnRunner(client: ModelClient(transport: transport, clock: ImmediateClock()), clock: ImmediateClock()).run(
            configuration: LaneBuilder.configuration(for: .job), model: ModelInfo(id: "gpt-x"), key: APIKey("k", provider: .openai), thread: &thread, hooks: hooks)

        #expect(result.text == "It is Paris.")
        #expect(transport.requests.map { $0.url?.path ?? "" } == ["/v1/chat/completions", "/v1/responses", "/v1/chat/completions"])
        #expect(transport.requestBodies[1]["tools"]?.arrayValue?.first?["type"]?.stringValue == "web_search")
        #expect(transport.requestBodies[1]["input"]?.stringValue?.contains("capital of France") == true)
        #expect(events.all == ["started web_search", "hits https://a.example/p", "finished web_search_tool_result false"])
        let resultText = thread.items.map { "\($0)" }.joined()
        #expect(resultText.contains("Paris."))
        #expect(resultText.contains("https://a.example/p"))
    }

    @Test func aRequestsSearchesStopAtItsLimit() async {
        let counter = WebSearchFallbackCounter()
        await counter.beginRequest(limit: 2)
        #expect(await counter.admit())
        #expect(await counter.admit())
        #expect(!(await counter.admit()))
        await counter.beginRequest(limit: nil)
        #expect(!(await counter.admit()))
    }
}

private final class EventLog: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [String] = []
    func add(_ line: String) { lock.lock(); stored.append(line); lock.unlock() }
    var all: [String] { lock.lock(); defer { lock.unlock() }; return stored }
}
