import Foundation
import Testing
@testable import HelpiiModel

/// The model check's one tiny request, per provider: the chosen model, the smallest output limit, the key in the auth
/// header and nowhere else. Answered by `ScriptedTransport`; nothing leaves the process.
@Suite struct ModelCheckRequestTests {
    private let secret = "check-secret-0123456789abcdef"

    /// The secret appears in no header but `allowed`, and not in the address or the body.
    private func keyOnlyIn(_ allowed: String, _ request: URLRequest) -> Bool {
        let headers = request.allHTTPHeaderFields ?? [:]
        let elsewhere = headers.filter { $0.key.lowercased() != allowed.lowercased() }.values.contains { $0.contains(secret) }
        let body = request.httpBody.map { String(decoding: $0, as: UTF8.self) } ?? ""
        return !elsewhere && !(request.url?.absoluteString.contains(secret) ?? true) && !body.contains(secret)
            && (headers.first { $0.key.lowercased() == allowed.lowercased() }?.value.contains(secret) ?? false)
    }

    private func check(_ provider: LLMProvider, model: String, endpoint: URL? = nil, auth: AuthScheme = .bearer, reply: ScriptedTransport.Reply = .init(lines: ["{}"]))
        async throws -> (ModelCheckReply, URLRequest, JSONValue)
    {
        let transport = ScriptedTransport([reply])
        let client = ModelClient(transport: transport, auth: auth)
        let answer = try await client.checkModel(id: model, key: APIKey(secret, provider: provider, endpoint: endpoint))
        let request = try #require(transport.requests.first)
        let body = try #require(transport.requestBodies.first)
        #expect(transport.requests.count == 1)
        return (answer, request, body)
    }

    @Test func anthropicAsksTheChosenModelForEightTokens() async throws {
        let (reply, request, body) = try await check(.anthropic, model: "claude-test-1", auth: .xAPIKey)
        #expect(reply.status == 200)
        #expect(request.url?.absoluteString == "https://api.anthropic.com/v1/messages")
        #expect(request.httpMethod == "POST" && request.timeoutInterval == 15)
        #expect(body["model"]?.stringValue == "claude-test-1")
        #expect(body["max_tokens"]?.intValue == 8)
        #expect(body["messages"]?.arrayValue?.first?["content"]?.stringValue == "Reply with OK.")
        #expect(body["stream"] == nil && body["system"] == nil && body["tools"] == nil)
        #expect(keyOnlyIn("x-api-key", request))
    }

    @Test func openAIUsesMaxCompletionTokens() async throws {
        let (_, request, body) = try await check(.openai, model: "gpt-test")
        #expect(request.url?.absoluteString == "https://api.openai.com/v1/chat/completions")
        #expect(body["model"]?.stringValue == "gpt-test")
        #expect(body["max_completion_tokens"]?.intValue == 16 && body["max_tokens"] == nil)
        #expect(body["messages"]?.arrayValue?.count == 1 && body["stream"] == nil)
        #expect(keyOnlyIn("Authorization", request))
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer \(secret)")
    }

    @Test func aCustomEndpointGetsItsAddressAndMaxTokens() async throws {
        let (_, request, body) = try await check(.custom, model: "llama-test", endpoint: URL(string: "http://localhost:11434/v1")!)
        #expect(request.url?.absoluteString == "http://localhost:11434/v1/chat/completions")
        #expect(body["max_tokens"]?.intValue == 16 && body["max_completion_tokens"] == nil)
        #expect(keyOnlyIn("Authorization", request))
    }

    @Test func aCustomEndpointWithoutAKeySendsNoAuthHeader() async throws {
        let transport = ScriptedTransport([.init(lines: ["{}"])])
        _ = try await ModelClient(transport: transport).checkModel(id: "llama", key: APIKey("", provider: .custom, endpoint: URL(string: "http://localhost:1234/v1")!))
        #expect(transport.requests.first?.value(forHTTPHeaderField: "Authorization") == nil)
    }

    @Test func geminiAsksForSixteenTokensWithThinkingAsLowAsAllowed() async throws {
        let (_, request, body) = try await check(.gemini, model: "gemini-3-flash")
        #expect(request.url?.absoluteString == "https://generativelanguage.googleapis.com/v1beta/models/gemini-3-flash:generateContent")
        #expect(body["generationConfig"]?["maxOutputTokens"]?.intValue == 16)
        #expect(body["generationConfig"]?["thinkingConfig"]?["thinkingLevel"]?.stringValue == "low")
        #expect(body["contents"]?.arrayValue?.first?["parts"]?.arrayValue?.first?["text"]?.stringValue == "Reply with OK.")
        #expect(keyOnlyIn("x-goog-api-key", request))

        let (_, _, flash) = try await check(.gemini, model: "gemini-2.5-flash")
        #expect(flash["generationConfig"]?["thinkingConfig"]?["thinkingBudget"]?.intValue == 0)
        let (_, _, pro) = try await check(.gemini, model: "gemini-2.5-pro")
        #expect(pro["generationConfig"]?["thinkingConfig"] == nil)
    }

    /// A refusal is an answer, not an error: its status and body come back, with the key scrubbed out.
    @Test func aRefusalComesBackWithTheKeyScrubbed() async throws {
        let refusal = ScriptedTransport.Reply(status: 401, lines: [#"{"error":{"message":"Incorrect API key provided: \#(secret)"}}"#])
        let (reply, _, _) = try await check(.openai, model: "gpt-test", reply: refusal)
        #expect(reply.status == 401)
        #expect(reply.body.contains("Incorrect API key provided") && !reply.body.contains(secret))
    }

    @Test func noAnswerThrows() async {
        let transport = ScriptedTransport([.init(throwsError: URLError(.notConnectedToInternet))])
        await #expect(throws: URLError.self) {
            _ = try await ModelClient(transport: transport).checkModel(id: "m", key: APIKey(secret, provider: .anthropic))
        }
    }
}
