import Foundation

/// Web search for a provider whose chat API has no hosted search tool. Anthropic's Messages API and Gemini carry a
/// hosted search tool; OpenAI's Chat Completions does not, and Gemini can refuse its search next to function tools.
/// There the request offers `web_search(query)` as a function, and the turn runs each call as one request of its own to
/// the same provider with the same key: OpenAI's Responses API with its `web_search` tool, or Gemini with
/// `googleSearch` alone. The answer and its sources go back as the tool result, and the turn reports the search as a
/// hosted one would, so the "Searching the web" label and the sources chip work the same.
public enum WebSearchFallback {
    public static let toolName = "web_search"

    public static let tool = ToolDefinition(
        name: toolName,
        description: "Search the web for current or specific information you do not already know. Returns what was found, with its sources.",
        inputSchema: [
            "type": "object",
            "properties": ["query": ["type": "string", "description": "What to search for, as you would type it into a search engine."]],
            "required": ["query"],
        ],
        isReadOnly: true)

    public struct Answer: Sendable, Equatable {
        public var text: String
        public var hits: [WebSearchHit]

        public init(text: String, hits: [WebSearchHit]) {
            self.text = text
            self.hits = hits
        }
    }

    /// What the search request is asked.
    static func prompt(_ query: String) -> String {
        "Search the web for: \(query)\nReport what the results say, briefly and factually, with the source of each fact. Add nothing you did not find."
    }

    // MARK: OpenAI (Responses API)

    static func openAIBody(query: String, model: String) -> JSONValue {
        ["model": .string(model), "input": .string(prompt(query)), "tools": [["type": "web_search"]], "store": false]
    }

    static func openAIAnswer(from json: JSONValue) -> Answer {
        var text = ""
        var hits: [WebSearchHit] = []
        for item in json["output"]?.arrayValue ?? [] where item["type"]?.stringValue == "message" {
            for part in item["content"]?.arrayValue ?? [] where part["type"]?.stringValue == "output_text" {
                text += part["text"]?.stringValue ?? ""
                for note in part["annotations"]?.arrayValue ?? [] where note["type"]?.stringValue == "url_citation" {
                    guard let url = note["url"]?.stringValue else { continue }
                    hits.append(WebSearchHit(url: url, title: note["title"]?.stringValue ?? url))
                }
            }
        }
        return Answer(text: text.trimmingCharacters(in: .whitespacesAndNewlines), hits: unique(hits))
    }

    // MARK: Gemini (googleSearch alone)

    static func geminiBody(query: String) -> JSONValue {
        ["contents": [["role": "user", "parts": [["text": .string(prompt(query))]]]], "tools": [["googleSearch": [:]]]]
    }

    static func geminiAnswer(from json: JSONValue) -> Answer {
        let candidate = json["candidates"]?.arrayValue?.first
        let text = (candidate?["content"]?["parts"]?.arrayValue ?? []).compactMap { $0["text"]?.stringValue }.joined()
        let hits = (candidate?["groundingMetadata"]?["groundingChunks"]?.arrayValue ?? []).compactMap { chunk -> WebSearchHit? in
            guard let url = chunk["web"]?["uri"]?.stringValue else { return nil }
            return WebSearchHit(url: url, title: chunk["web"]?["title"]?.stringValue ?? url)
        }
        return Answer(text: text.trimmingCharacters(in: .whitespacesAndNewlines), hits: unique(hits))
    }

    private static func unique(_ hits: [WebSearchHit]) -> [WebSearchHit] {
        var seen = Set<String>()
        return hits.filter { seen.insert($0.url).inserted }
    }

    // MARK: Tool results

    static func result(query: String, answer: Answer) -> JSONValue {
        var fields: [String: JSONValue] = [
            "status": "ok", "query": .string(query), "answer": .string(answer.text),
            "sources": .array(answer.hits.map { ["title": .string($0.title), "url": .string($0.url)] }),
        ]
        if answer.text.isEmpty, answer.hits.isEmpty { fields["message"] = "The search found nothing." }
        return .object(fields)
    }

    /// The API's own message (decoded with the key redacted), else the app's line for the failure.
    static func reason(_ error: any Error) -> String {
        if case ModelError.api(let failure) = error { return failure.message.isEmpty ? (failure.status.map { "status \($0)" } ?? "no answer") : failure.message }
        return (error as? LocalizedError)?.errorDescription ?? "the search could not be reached"
    }

    static func failed(_ reason: String) -> JSONValue {
        ToolResults.status("error", message: "The web search failed: \(reason). Answer with what you know, and say you could not check it.")
    }

    static let limitReached = ToolResults.status("error", message: "No more web searches for this request. Use what you already found.")
    static let missingQuery = ToolResults.status("error", message: "web_search needs a query.")

    /// Whether a request to this provider offers the function instead of hosted search.
    static func offersFunction(provider: LLMProvider, droppedGoogleSearch: Bool) -> Bool {
        switch provider {
        case .anthropic: return false
        case .openai: return true
        case .gemini: return droppedGoogleSearch
        case .custom: return false  // No search service to run it with.
        }
    }
}

/// Searches the fallback ran in the current request, against that request's limit (`max_uses` of the hosted tool it stands in for).
actor WebSearchFallbackCounter {
    private var limit: Int?
    private(set) var admitted = 0

    func beginRequest(limit: Int?) {
        self.limit = limit
        admitted = 0
    }

    func admit() -> Bool {
        guard let limit, admitted < limit else { return false }
        admitted += 1
        return true
    }
}
