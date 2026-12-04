import Foundation

/// What a tiny test request came back with: the HTTP status, and the start of the body with the key scrubbed out.
public struct ModelCheckReply: Sendable, Equatable {
    public var status: Int
    public var body: String

    public init(status: Int, body: String) {
        self.status = status
        self.body = body
    }
}

/// One small request that asks whether a key can use a model: a one-line prompt and the smallest output limit each
/// provider takes without complaint. Not streamed, no tools, no system text. The key goes only in the auth header.
public enum ModelCheckRequest {
    public static let prompt = "Reply with OK."
    public static let anthropicMaxTokens = 8
    /// OpenAI's reasoning models spend part of the limit before answering; 16 still answers or stops at once.
    public static let openAIMaxTokens = 16
    public static let geminiMaxOutputTokens = 16
    public static let timeout: TimeInterval = 15
    /// How much of a refusal's body is kept to read its reason.
    public static let bodyLimit = 4_096

    static func urlRequest(
        modelID: String, key: APIKey, anthropicBaseURL: URL, auth: AuthScheme, openAIBaseURL: URL, geminiBaseURL: URL
    ) throws -> URLRequest {
        var request: URLRequest
        switch key.provider {
        case .anthropic: request = try RequestComposer.authorized(path: "v1/messages", method: "POST", key: key, baseURL: anthropicBaseURL, auth: auth)
        case .openai, .custom: request = try OpenAIWire.authorized(path: "v1/chat/completions", method: "POST", key: key, baseURL: openAIBaseURL)
        case .gemini: request = try GeminiWire.authorized(path: "v1beta/models/\(modelID):generateContent", method: "POST", key: key, baseURL: geminiBaseURL)
        }
        request.timeoutInterval = timeout
        request.httpBody = try body(modelID: modelID, provider: key.provider).encodedData()
        return request
    }

    static func body(modelID: String, provider: LLMProvider) -> JSONValue {
        let message: JSONValue = ["role": "user", "content": .string(prompt)]
        switch provider {
        case .anthropic:
            return ["model": .string(modelID), "max_tokens": .number(Double(anthropicMaxTokens)), "messages": [message]]
        case .openai:
            return ["model": .string(modelID), "max_completion_tokens": .number(Double(openAIMaxTokens)), "messages": [message]]
        case .custom:
            // Servers that copy OpenAI's format know the older name; not all know the newer one.
            return ["model": .string(modelID), "max_tokens": .number(Double(openAIMaxTokens)), "messages": [message]]
        case .gemini:
            var generation: [String: JSONValue] = ["maxOutputTokens": .number(Double(geminiMaxOutputTokens))]
            if let thinking = geminiThinking(modelID: modelID) { generation["thinkingConfig"] = thinking }
            return [
                "contents": [["role": "user", "parts": [["text": .string(prompt)]]]],
                "generationConfig": .object(generation),
            ]
        }
    }

    /// Thinking as low as the model allows. Gemini 3 takes a level; 2.5 Flash can turn it off; 2.5 Pro and older
    /// models get nothing, and the output limit keeps their thinking short.
    static func geminiThinking(modelID: String) -> JSONValue? {
        if modelID.hasPrefix("gemini-3") { return ["thinkingLevel": "low"] }
        if modelID.hasPrefix("gemini-2.5-flash") { return ["thinkingBudget": 0] }
        return nil
    }
}
