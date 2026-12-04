import Foundation
import Testing

@testable import HelpiiModel

/// A custom endpoint is any server that speaks OpenAI's chat format, at an address the person saves. Its key is
/// optional.
@Suite struct CustomEndpointTests {
    private let root = URL(string: "http://localhost:11434/v1")!

    @Test func addressesAreNormalizedToTheAPIRoot() {
        #expect(CustomEndpoint.normalized(" http://localhost:11434/v1/ ")?.absoluteString == "http://localhost:11434/v1")
        #expect(CustomEndpoint.normalized("localhost:1234")?.absoluteString == "http://localhost:1234/v1")
        #expect(CustomEndpoint.normalized("192.168.1.20:8080/v1")?.absoluteString == "http://192.168.1.20:8080/v1")
        #expect(CustomEndpoint.normalized("openrouter.ai/api/v1")?.absoluteString == "https://openrouter.ai/api/v1")
        #expect(CustomEndpoint.normalized("https://api.groq.com/openai/v1/chat/completions")?.absoluteString == "https://api.groq.com/openai/v1")
        #expect(CustomEndpoint.normalized("https://example.com/v1/models?x=1")?.absoluteString == "https://example.com/v1")
        #expect(CustomEndpoint.normalized("https://example.com")?.absoluteString == "https://example.com/v1")
        #expect(CustomEndpoint.normalized("") == nil)
        #expect(CustomEndpoint.normalized("not an address") == nil)
        #expect(CustomEndpoint.normalized("ftp://example.com/v1") == nil)
    }

    @Test func aKeylessEndpointIsUsableAndANamedProviderWithoutAKeyIsNot() {
        #expect(!APIKey("", provider: .custom, endpoint: root).isMissing)
        #expect(APIKey("", provider: .custom).isMissing)
        #expect(APIKey("sk", provider: .custom).isMissing)
        #expect(APIKey("", provider: .openai).isMissing)
        #expect(!APIKey("sk", provider: .openai).isMissing)
        // Two endpoints with no key are different sources.
        #expect(APIKey("", provider: .custom, endpoint: root).fingerprint != APIKey("", provider: .custom, endpoint: URL(string: "http://localhost:1234/v1")!).fingerprint)
    }

    @Test func requestsGoToTheSavedRootAndCarryAKeyOnlyWhenThereIsOne() throws {
        let keyless = try OpenAIWire.authorized(path: "v1/chat/completions", method: "POST", key: APIKey("", provider: .custom, endpoint: root), baseURL: OpenAIWire.defaultBaseURL)
        #expect(keyless.url?.absoluteString == "http://localhost:11434/v1/chat/completions")
        #expect(keyless.value(forHTTPHeaderField: "Authorization") == nil)
        let keyed = try OpenAIWire.authorized(
            path: "v1/models", method: "GET", key: APIKey("or-key", provider: .custom, endpoint: URL(string: "https://openrouter.ai/api/v1")!), baseURL: OpenAIWire.defaultBaseURL)
        #expect(keyed.url?.absoluteString == "https://openrouter.ai/api/v1/models")
        #expect(keyed.value(forHTTPHeaderField: "Authorization") == "Bearer or-key")
        // OpenAI itself is unchanged.
        let openAI = try OpenAIWire.authorized(path: "v1/models", method: "GET", key: APIKey("sk", provider: .openai), baseURL: OpenAIWire.defaultBaseURL)
        #expect(openAI.url?.absoluteString == "https://api.openai.com/v1/models")
        #expect(throws: ModelError.missingAPIKey) {
            _ = try OpenAIWire.authorized(path: "v1/models", method: "GET", key: APIKey("", provider: .custom), baseURL: OpenAIWire.defaultBaseURL)
        }
    }

    @Test func everyListedModelIsOfferedInNameOrder() throws {
        let json = try JSONValue.parse(Data(#"{"data":[{"id":"qwen3:8b"},{"id":"Llama-4"},{"id":"gpt-oss:20b"},{"id":"qwen3:8b"}]}"#.utf8))
        #expect(OpenAIWire.customModels(from: json).map(\.id) == ["gpt-oss:20b", "Llama-4", "qwen3:8b"])
        // OpenAI's own filter would have dropped all but one of these.
        #expect(OpenAIWire.models(from: json).map(\.id) == ["gpt-oss:20b"])
    }

    @Test func discoveryAsksTheEndpointAndATurnSurvivesAServerThatListsNothing() async throws {
        let key = APIKey("", provider: .custom, endpoint: root)
        let listing = ScriptedTransport([.init(lines: [#"{"object":"list","data":[{"id":"llama4"}]}"#])])
        #expect(try await ModelClient(transport: listing, clock: ImmediateClock()).discoverModels(key: key).map(\.id) == ["llama4"])
        #expect(listing.requests[0].url?.absoluteString == "http://localhost:11434/v1/models")

        let failing = ScriptedTransport([.init(status: 404, lines: ["not found"]), .init(status: 404, lines: ["not found"])])
        let client = ModelClient(transport: failing, clock: ImmediateClock())
        #expect(try await client.modelsForTurn(key: key).isEmpty)
        await #expect(throws: (any Error).self) { _ = try await client.discoverModels(key: key) }
        // A named provider's failure is still thrown.
        let named = ModelClient(transport: ScriptedTransport([.init(status: 401, lines: [#"{"error":{"message":"bad key"}}"#])]), clock: ImmediateClock())
        await #expect(throws: (any Error).self) { _ = try await named.modelsForTurn(key: APIKey("sk", provider: .openai)) }
    }

    @Test func aTypedModelIsUsedThoughTheServerDidNotListIt() throws {
        let name = "custom-endpoint-tests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set("my-local-model", forKey: ModelDefaultsKeys.chosenModel(.custom))
        var roster = ModelRoster(discovered: [ModelInfo(id: "llama4")])
        roster.apply(defaults: defaults, provider: .custom)
        #expect(try roster.model(for: .voice).id == "my-local-model")
        // A named provider still ignores a chosen model its key cannot reach.
        defaults.set("gone", forKey: ModelDefaultsKeys.chosenModel(.openai))
        var openAI = ModelRoster(discovered: [ModelInfo(id: "gpt-x")])
        openAI.apply(defaults: defaults, provider: .openai)
        #expect(openAI.defaultModelID == nil)
    }

    @Test func noSearchFunctionAndNoEffortAreSentToACustomEndpoint() throws {
        let request = ModelRequest(model: ModelInfo(id: "m"), system: "s", thread: ConversationThread(), tools: [], serverTools: [.webSearch(maxUses: 3)], maxTokens: 100)
        let names = { (body: JSONValue) in (body["tools"]?.arrayValue ?? []).compactMap { $0["function"]?["name"]?.stringValue } }
        #expect(names(OpenAIWire.body(for: request, quirks: ProviderQuirks())).contains(WebSearchFallback.toolName))
        #expect(!names(OpenAIWire.body(for: request, quirks: ProviderQuirks(), offersSearch: false)).contains(WebSearchFallback.toolName))
        #expect(!WebSearchFallback.offersFunction(provider: .custom, droppedGoogleSearch: false))
        #expect(ModelInfo(id: "gpt-5").effortLevels(provider: .custom).isEmpty)
        #expect(ModelFailureCopy(kind: .network, provider: .custom).line == "I can't reach your custom endpoint right now. Is it running?")
    }
}
