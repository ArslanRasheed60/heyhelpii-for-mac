import Foundation

/// The thread stays in Anthropic's block format everywhere; these translate it on the way out and translate each stream
/// back into Anthropic-shaped `text` and `tool_use` blocks, so turns, tools, history and folding run unchanged on every
/// provider. Fields a provider needs back on the next request ride on the block under an `x_` key, and the Anthropic
/// composer strips them.
enum ProviderBlockKeys {
    /// Gemini's `thoughtSignature`, which Gemini 3 requires on every replayed function call.
    static let thoughtSignature = "x_thought_signature"

    /// Gemini documents this value for a function call that has no signature of its own, such as one another provider made.
    static let skipSignature = "skip_thought_signature_validator"

    /// Removes every `x_` field from the rendered messages, for a provider that rejects unknown fields.
    static func stripped(_ messages: [JSONValue]) -> [JSONValue] {
        messages.map { message in
            guard case .object(var fields) = message, case .array(let blocks)? = fields["content"] else { return message }
            fields["content"] = .array(blocks.map(strip))
            return .object(fields)
        }
    }

    private static func strip(_ block: JSONValue) -> JSONValue {
        guard case .object(let fields) = block else { return block }
        return .object(fields.filter { !$0.key.hasPrefix("x_") })
    }
}

/// What an OpenAI or Gemini model turned out to reject. A 400 naming a field drops it and the request is sent again, as `ModelQuirks`.
struct ProviderQuirks: Sendable, Equatable {
    var dropped: Set<String> = []
    var outputCap: Int?

    /// Fields each composer may drop, by the name the error message uses.
    static let droppable = [
        "reasoning_effort", "response_format", "parallel_tool_calls", "stream_options", "thinkingConfig", "thinkingLevel", "responseJsonSchema",
        "responseMimeType", "googleSearch", "parametersJsonSchema", "max_completion_tokens",
    ]

    func adapting(to failure: APIFailure, sentMaxTokens: Int) -> ProviderQuirks? {
        guard failure.status == 400 else { return nil }
        var next = self
        let message = failure.message
        let lower = message.lowercased()
        if lower.contains("max_tokens") || lower.contains("max_completion_tokens") || lower.contains("maxoutputtokens"),
            let cap = Self.cap(in: message, below: sentMaxTokens)
        {
            next.outputCap = cap
        } else if let field = Self.droppable.first(where: { Self.squashed(lower).contains(Self.squashed($0.lowercased())) && !dropped.contains($0) }) {
            next.dropped.insert(field)
            if field == "thinkingLevel" { next.dropped.insert("thinkingConfig") }
        } else if lower.contains("thought_signature") || lower.contains("thought signature") {
            next.dropped.insert("thinkingConfig")
        }
        return next == self ? nil : next
    }

    /// Errors name fields in either case style (`thinking_level`, `thinkingLevel`).
    private static func squashed(_ text: String) -> String { text.replacingOccurrences(of: "_", with: "") }

    /// The largest number in the message below what was sent, which is how both APIs state an output limit.
    private static func cap(in message: String, below sent: Int) -> Int? {
        let numbers = message.split { !$0.isNumber }.compactMap { Int($0) }
        return numbers.filter { $0 > 0 && $0 < sent }.max()
    }
}

// MARK: - OpenAI

public enum OpenAIWire {
    public static let defaultBaseURL = URL(string: "https://api.openai.com")!

    /// A custom endpoint's saved address is already the API root, so the `v1/` of OpenAI's own paths is left off; its key is sent
    /// only when there is one.
    static func authorized(path: String, method: String, key: APIKey, baseURL: URL) throws -> URLRequest {
        guard !key.isMissing else { throw ModelError.missingAPIKey }
        var url = baseURL.appendingPathComponent(path)
        if key.provider == .custom, let root = key.endpoint {
            url = root.appendingPathComponent(path.hasPrefix("v1/") ? String(path.dropFirst(3)) : path)
        }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if !key.isBlank { request.setValue("Bearer \(key.raw)", forHTTPHeaderField: "Authorization") }
        return request
    }

    /// A custom endpoint's models: every id it lists, in name order. Nothing is filtered, since the names follow no pattern.
    static func customModels(from json: JSONValue) -> [ModelInfo] {
        let items = json["data"]?.arrayValue ?? json["models"]?.arrayValue ?? []
        let ids = items.compactMap { $0["id"]?.stringValue ?? $0["name"]?.stringValue }.filter { !$0.isEmpty }
        return Array(Set(ids)).sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }.map { ModelInfo(id: $0, displayName: $0) }
    }

    static func offersSearch(_ request: ModelRequest) -> Bool {
        request.serverTools.contains { $0.name == WebSearchFallback.toolName } && !request.tools.contains { $0.name == WebSearchFallback.toolName }
    }

    static func urlRequest(for request: ModelRequest, key: APIKey, quirks: ProviderQuirks, baseURL: URL) throws -> URLRequest {
        var urlRequest = try authorized(path: "v1/chat/completions", method: "POST", key: key, baseURL: baseURL)
        urlRequest.timeoutInterval = request.requestTimeout
        urlRequest.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        // A custom endpoint has no search service behind it, so the search function is not offered there.
        urlRequest.httpBody = try body(for: request, quirks: quirks, offersSearch: key.provider != .custom).encodedData()
        return urlRequest
    }

    static func body(for request: ModelRequest, quirks: ProviderQuirks, offersSearch: Bool = true) -> JSONValue {
        let limit = min(request.maxTokens, request.model.maxOutputTokens ?? Int.max, quirks.outputCap ?? Int.max)
        var body: [String: JSONValue] = [
            "model": .string(request.model.id),
            "stream": true,
            "messages": .array(messages(for: request)),
        ]
        body[quirks.dropped.contains("max_completion_tokens") ? "max_tokens" : "max_completion_tokens"] = .number(Double(max(1, limit)))
        if !quirks.dropped.contains("stream_options") { body["stream_options"] = ["include_usage": true] }

        // Chat Completions has no hosted search, so `web_search` is offered as a function the turn runs
        // (`WebSearchFallback`).
        let offered = request.tools + (offersSearch && Self.offersSearch(request) ? [WebSearchFallback.tool] : [])
        let tools = offered.sorted { $0.name < $1.name }.map { tool -> JSONValue in
            ["type": "function", "function": ["name": .string(tool.name), "description": .string(tool.description), "parameters": tool.inputSchema]]
        }
        if !tools.isEmpty {
            body["tools"] = .array(tools)
            switch request.toolChoice {
            case .auto: break
            case .autoSingleCall: if !quirks.dropped.contains("parallel_tool_calls") { body["parallel_tool_calls"] = false }
            case .none: body["tool_choice"] = "none"
            }
        }
        if let effort = request.effort, !quirks.dropped.contains("reasoning_effort") {
            switch effort {
            case .low: body["reasoning_effort"] = "low"
            case .medium: body["reasoning_effort"] = "medium"
            case .high, .xhigh, .max: body["reasoning_effort"] = "high"
            }
        }
        if let schema = request.outputSchema, !quirks.dropped.contains("response_format") {
            body["response_format"] = ["type": "json_schema", "json_schema": ["name": "answer", "schema": schema, "strict": false]]
        }
        return .object(body)
    }

    /// Notes stay system messages, which OpenAI allows anywhere. Tool results become `tool` messages right after the call; images
    /// they carry follow in a user message, since a tool message holds text only.
    static func messages(for request: ModelRequest) -> [JSONValue] {
        var result: [JSONValue] = [["role": "system", "content": .string(request.system)]]
        let rendered = request.thread.rendered(systemRoleSupported: true, keepsPastScreens: request.keepsPastScreens, resultImagesKept: request.resultImagesKept)
        for message in rendered {
            let role = message["role"]?.stringValue
            if role == "system" {
                result.append(["role": "system", "content": message["content"] ?? ""])
                continue
            }
            let blocks = message["content"]?.arrayValue ?? []
            if role == "assistant" {
                if let assistant = assistantMessage(blocks) { result.append(assistant) }
                continue
            }
            var parts: [JSONValue] = []
            for block in blocks {
                if block["type"]?.stringValue == "tool_result" {
                    let (text, images) = flatten(block["content"])
                    let isError = block["is_error"]?.boolValue == true
                    result.append([
                        "role": "tool", "tool_call_id": .string(block["tool_use_id"]?.stringValue ?? ""),
                        "content": .string(isError ? "Error: " + text : (text.isEmpty ? "(done)" : text)),
                    ])
                    if !images.isEmpty {
                        parts.append(["type": "text", "text": "(the image the tool above returned)"])
                        parts += images
                    }
                } else if let part = userPart(block) {
                    parts.append(part)
                }
            }
            if !parts.isEmpty { result.append(["role": "user", "content": .array(parts)]) }
        }
        return result
    }

    private static func assistantMessage(_ blocks: [JSONValue]) -> JSONValue? {
        let text = blocks.filter { $0["type"]?.stringValue == "text" }.compactMap { $0["text"]?.stringValue }.joined()
        let calls = blocks.filter { $0["type"]?.stringValue == "tool_use" }.map { block -> JSONValue in
            let arguments = (try? (block["input"] ?? [:]).encodedString()) ?? "{}"
            return [
                "id": .string(block["id"]?.stringValue ?? ""), "type": "function",
                "function": ["name": .string(block["name"]?.stringValue ?? ""), "arguments": .string(arguments)],
            ]
        }
        guard !text.isEmpty || !calls.isEmpty else { return nil }
        var message: [String: JSONValue] = ["role": "assistant", "content": text.isEmpty ? .null : .string(text)]
        if !calls.isEmpty { message["tool_calls"] = .array(calls) }
        return .object(message)
    }

    private static func userPart(_ block: JSONValue) -> JSONValue? {
        switch block["type"]?.stringValue {
        case "text":
            return ["type": "text", "text": block["text"] ?? ""]
        case "image":
            guard let data = block["source"]?["data"]?.stringValue else { return nil }
            let mediaType = block["source"]?["media_type"]?.stringValue ?? "image/jpeg"
            return ["type": "image_url", "image_url": ["url": .string("data:\(mediaType);base64,\(data)")]]
        case "document":
            if let text = block["source"]?["data"]?.stringValue, block["source"]?["type"]?.stringValue == "text" {
                return ["type": "text", "text": .string(text)]
            }
            return ["type": "text", "text": "(a document that only Claude models can read)"]
        default:
            return nil
        }
    }

    /// A tool result's content as text plus image parts.
    static func flatten(_ content: JSONValue?) -> (String, [JSONValue]) {
        if let text = content?.stringValue { return (text, []) }
        var texts: [String] = []
        var images: [JSONValue] = []
        for block in content?.arrayValue ?? [] {
            if let text = block["text"]?.stringValue { texts.append(text) }
            if block["type"]?.stringValue == "image", let part = userPart(block) { images.append(part) }
        }
        return (texts.joined(separator: "\n"), images)
    }

    /// Chat models only, newest first and full models before mini and nano, so the first is a sensible default.
    static func models(from json: JSONValue) -> [ModelInfo] {
        let excluded = [
            "audio", "realtime", "transcribe", "tts", "image", "search", "embedding", "moderation", "instruct", "dall-e", "whisper", "codex", "-pro",
            "davinci", "babbage", "computer-use", "deep-research",
        ]
        let entries = (json["data"]?.arrayValue ?? []).compactMap { item -> (ModelInfo, Double)? in
            guard let id = item["id"]?.stringValue else { return nil }
            let lower = id.lowercased()
            guard ["gpt-", "o1", "o3", "o4", "o5", "chatgpt-"].contains(where: lower.hasPrefix), !excluded.contains(where: lower.contains) else { return nil }
            let created = item["created"]?.doubleValue ?? 0
            let stamp = ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: created))
            return (ModelInfo(id: id, displayName: id, createdAt: stamp), created)
        }
        func isSmall(_ id: String) -> Bool { id.contains("mini") || id.contains("nano") }
        return entries.sorted { lhs, rhs in
            if isSmall(lhs.0.id) != isSmall(rhs.0.id) { return !isSmall(lhs.0.id) }
            return lhs.1 > rhs.1
        }.map(\.0)
    }

    /// Chat Completions chunks into Anthropic-shaped events and blocks.
    struct Accumulator: Sendable {
        private var id: String?
        private var model: String?
        private var started = false
        private var calls: [Int: (id: String, name: String, arguments: String)] = [:]
        private var usage = TokenUsage()
        private var finish: String?
        private(set) var text = ""
        private(set) var hasFirstToken = false
        private(set) var isStopped = false

        mutating func consume(data: String) throws -> [ModelStreamEvent] {
            if data.trimmingCharacters(in: .whitespaces) == "[DONE]" {
                isStopped = finish != nil
                return []
            }
            let json: JSONValue
            do { json = try JSONValue.parse(data) } catch { throw ModelError.invalidResponse }
            if let error = json["error"], !error.isNull {
                throw ModelError.api(APIFailure(status: nil, type: error["type"]?.stringValue, message: error["message"]?.stringValue ?? "OpenAI request failed."))
            }
            var events: [ModelStreamEvent] = []
            if !started {
                started = true
                id = json["id"]?.stringValue
                model = json["model"]?.stringValue
                events.append(.messageStarted(id: id, model: model))
            }
            if let usageJSON = json["usage"], !usageJSON.isNull {
                let cached = usageJSON["prompt_tokens_details"]?["cached_tokens"]?.intValue ?? 0
                usage.inputTokens = max(0, (usageJSON["prompt_tokens"]?.intValue ?? 0) - cached)
                usage.cacheReadInputTokens = cached
                usage.outputTokens = usageJSON["completion_tokens"]?.intValue ?? 0
            }
            guard let choice = json["choices"]?.arrayValue?.first else { return events }
            let delta = choice["delta"]
            if delta != nil { hasFirstToken = true }
            if let reasoning = delta?["reasoning_content"]?.stringValue ?? delta?["reasoning"]?.stringValue, !reasoning.isEmpty {
                events.append(.thinkingDelta(reasoning))
            }
            if let piece = delta?["content"]?.stringValue, !piece.isEmpty {
                text += piece
                events.append(.textDelta(piece))
            }
            for call in delta?["tool_calls"]?.arrayValue ?? [] {
                let index = call["index"]?.intValue ?? 0
                var entry = calls[index] ?? (id: "", name: "", arguments: "")
                let wasNamed = !entry.name.isEmpty
                if let callID = call["id"]?.stringValue, !callID.isEmpty { entry.id = callID }
                if let name = call["function"]?["name"]?.stringValue, !name.isEmpty { entry.name += name }
                if entry.id.isEmpty { entry.id = "call_\(index)_\(UUID().uuidString.prefix(8))" }
                if !wasNamed, !entry.name.isEmpty { events.append(.toolCallStarted(id: entry.id, name: entry.name)) }
                if let piece = call["function"]?["arguments"]?.stringValue, !piece.isEmpty {
                    entry.arguments += piece
                    if !entry.name.isEmpty { events.append(.toolInputDelta(id: entry.id, name: entry.name, partialJSON: piece)) }
                }
                calls[index] = entry
            }
            if let reason = choice["finish_reason"]?.stringValue {
                finish = reason
                for call in readyCalls() { events.append(.toolCallReady(call)) }
                events.append(.stopReason(stopReason))
            }
            return events
        }

        /// The last chunk can be the usage one, after `finish_reason`, and some servers end without `[DONE]`.
        mutating func streamEnded() {
            if finish != nil { isStopped = true }
        }

        private var stopReason: StopReason {
            switch finish {
            case "length": return .maxTokens
            case "content_filter": return .refusal
            case "tool_calls", "function_call": return .toolUse
            case "stop": return calls.isEmpty ? .endTurn : .toolUse
            default: return calls.isEmpty ? .other(finish ?? "") : .toolUse
            }
        }

        private func readyCalls() -> [StreamedToolCall] {
            calls.keys.sorted().compactMap { index in
                guard let entry = calls[index], !entry.name.isEmpty else { return nil }
                let raw = entry.arguments.isEmpty ? "{}" : entry.arguments
                let parsed = try? JSONValue.parse(raw)
                return StreamedToolCall(id: entry.id, name: entry.name, input: parsed ?? [:], rawInput: raw, inputIsMalformed: parsed == nil)
            }
        }

        func response(timings: ModelTimings) throws -> ModelResponse {
            guard isStopped else { throw ModelError.streamEnded(partialText: text) }
            let ready = readyCalls()
            var blocks: [JSONValue] = []
            if !text.isEmpty { blocks.append(ContentBlock.text(text)) }
            blocks += ready.map { ["type": "tool_use", "id": .string($0.id), "name": .string($0.name), "input": $0.input] }
            return ModelResponse(id: id, model: model, text: text, blocks: blocks, toolCalls: ready, stopReason: stopReason, usage: usage, timings: timings)
        }
    }
}

// MARK: - Gemini

public enum GeminiWire {
    public static let defaultBaseURL = URL(string: "https://generativelanguage.googleapis.com")!

    static func authorized(path: String, method: String, key: APIKey, baseURL: URL, query: [URLQueryItem] = []) throws -> URLRequest {
        guard !key.isBlank else { throw ModelError.missingAPIKey }
        var components = URLComponents(url: baseURL.appendingPathComponent(path), resolvingAgainstBaseURL: false)
        if !query.isEmpty { components?.queryItems = query }
        guard let url = components?.url else { throw ModelError.invalidResponse }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(key.raw, forHTTPHeaderField: "x-goog-api-key")
        return request
    }

    static func urlRequest(for request: ModelRequest, key: APIKey, quirks: ProviderQuirks, baseURL: URL) throws -> URLRequest {
        let path = "v1beta/models/\(request.model.id):streamGenerateContent"
        var urlRequest = try authorized(path: path, method: "POST", key: key, baseURL: baseURL, query: [URLQueryItem(name: "alt", value: "sse")])
        urlRequest.timeoutInterval = request.requestTimeout
        urlRequest.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        urlRequest.httpBody = try body(for: request, quirks: quirks).encodedData()
        return urlRequest
    }

    static func body(for request: ModelRequest, quirks: ProviderQuirks) -> JSONValue {
        let limit = min(request.maxTokens, request.model.maxOutputTokens ?? Int.max, quirks.outputCap ?? Int.max)
        var generation: [String: JSONValue] = ["maxOutputTokens": .number(Double(max(1, limit)))]
        if let schema = request.outputSchema, !quirks.dropped.contains("responseMimeType") {
            generation["responseMimeType"] = "application/json"
            if !quirks.dropped.contains("responseJsonSchema") { generation["responseJsonSchema"] = schema }
        }
        if let effort = request.effort, !quirks.dropped.contains("thinkingConfig") {
            generation["thinkingConfig"] = ["thinkingLevel": effort == .low || effort == .medium ? "low" : "high"]
        }
        var body: [String: JSONValue] = [
            "systemInstruction": ["parts": [["text": .string(request.system)]]],
            "contents": .array(contents(for: request)),
            "generationConfig": .object(generation),
        ]

        var tools: [JSONValue] = []
        let usesJSONSchema = !quirks.dropped.contains("parametersJsonSchema")
        // Once Gemini has refused `googleSearch` next to functions, `web_search` is offered as a function the turn
        // runs.
        let searchesByFunction = request.serverTools.contains { $0.name == WebSearchFallback.toolName } && quirks.dropped.contains("googleSearch")
            && !request.tools.contains { $0.name == WebSearchFallback.toolName }
        let declarations = (request.tools + (searchesByFunction ? [WebSearchFallback.tool] : [])).sorted { $0.name < $1.name }.map { tool -> JSONValue in
            var fields: [String: JSONValue] = ["name": .string(tool.name), "description": .string(tool.description)]
            if usesJSONSchema { fields["parametersJsonSchema"] = tool.inputSchema } else { fields["parameters"] = openAPISchema(tool.inputSchema) }
            return .object(fields)
        }
        if !declarations.isEmpty { tools.append(["functionDeclarations": .array(declarations)]) }
        if request.serverTools.contains(where: { $0.name == "web_search" }), !quirks.dropped.contains("googleSearch") {
            tools.append(["googleSearch": [:]])
        }
        if !tools.isEmpty { body["tools"] = .array(tools) }
        if request.toolChoice == .none, !declarations.isEmpty { body["toolConfig"] = ["functionCallingConfig": ["mode": "NONE"]] }
        return .object(body)
    }

    /// Gemini has no system turns, so notes fold into user text as for a Claude model that rejects them. Same-role turns merge.
    static func contents(for request: ModelRequest) -> [JSONValue] {
        let rendered = request.thread.rendered(systemRoleSupported: false, keepsPastScreens: request.keepsPastScreens, resultImagesKept: request.resultImagesKept)
        var names: [String: String] = [:]
        var result: [(role: String, parts: [JSONValue])] = []
        for message in rendered {
            let isModel = message["role"]?.stringValue == "assistant"
            var parts: [JSONValue] = []
            var trailing: [JSONValue] = []
            for block in message["content"]?.arrayValue ?? [] {
                switch block["type"]?.stringValue {
                case "text":
                    guard let text = block["text"]?.stringValue, !text.isEmpty else { continue }
                    var part: [String: JSONValue] = ["text": .string(text)]
                    if isModel, let signature = block[ProviderBlockKeys.thoughtSignature] { part["thoughtSignature"] = signature }
                    parts.append(.object(part))
                case "image":
                    if let part = inlinePart(block) { parts.append(part) }
                case "document":
                    if block["source"]?["type"]?.stringValue == "text", let text = block["source"]?["data"]?.stringValue {
                        parts.append(["text": .string(text)])
                    } else if let data = block["source"]?["data"]?.stringValue {
                        parts.append(["inlineData": ["mimeType": .string(block["source"]?["media_type"]?.stringValue ?? "application/pdf"), "data": .string(data)]])
                    }
                case "tool_use":
                    guard isModel, let id = block["id"]?.stringValue, let name = block["name"]?.stringValue else { continue }
                    names[id] = name
                    parts.append([
                        "functionCall": ["name": .string(name), "args": block["input"] ?? [:]],
                        "thoughtSignature": block[ProviderBlockKeys.thoughtSignature] ?? .string(ProviderBlockKeys.skipSignature),
                    ])
                case "tool_result":
                    let id = block["tool_use_id"]?.stringValue ?? ""
                    let (text, _) = OpenAIWire.flatten(block["content"])
                    let key = block["is_error"]?.boolValue == true ? "error" : "result"
                    parts.append(["functionResponse": ["name": .string(names[id] ?? "tool"), "response": [key: .string(text.isEmpty ? "(done)" : text)]]])
                    for image in (block["content"]?.arrayValue ?? []) where image["type"]?.stringValue == "image" {
                        if let part = inlinePart(image) { trailing.append(part) }
                    }
                default:
                    continue
                }
            }
            parts += trailing
            guard !parts.isEmpty else { continue }
            let role = isModel ? "model" : "user"
            if result.last?.role == role {
                result[result.count - 1].parts += parts
            } else {
                result.append((role, parts))
            }
        }
        return result.map { ["role": .string($0.role), "parts": .array($0.parts)] }
    }

    private static func inlinePart(_ block: JSONValue) -> JSONValue? {
        guard let data = block["source"]?["data"]?.stringValue else { return nil }
        return ["inlineData": ["mimeType": .string(block["source"]?["media_type"]?.stringValue ?? "image/jpeg"), "data": .string(data)]]
    }

    /// The older `parameters` field takes an OpenAPI subset, for a model that rejects `parametersJsonSchema`.
    static func openAPISchema(_ schema: JSONValue) -> JSONValue {
        switch schema {
        case .object(let fields):
            var kept: [String: JSONValue] = [:]
            for (key, value) in fields where !["additionalProperties", "$schema", "strict", "default", "examples", "$defs", "const"].contains(key) {
                if key == "properties", case .object(let properties) = value {
                    kept[key] = .object(properties.mapValues(openAPISchema))
                } else if key == "type", case .array(let types) = value {
                    kept[key] = types.first { $0.stringValue != "null" } ?? "string"
                    if types.contains(where: { $0.stringValue == "null" }) { kept["nullable"] = true }
                } else {
                    kept[key] = openAPISchema(value)
                }
            }
            return .object(kept)
        case .array(let items):
            return .array(items.map(openAPISchema))
        default:
            return schema
        }
    }

    /// Text models that stream, newest family first.
    static func models(from json: JSONValue) -> [ModelInfo] {
        let excluded = ["tts", "image", "embedding", "live", "native-audio", "robotics", "computer-use", "aqa", "learnlm", "imagen", "veo", "gemma"]
        return (json["models"]?.arrayValue ?? []).compactMap { item -> ModelInfo? in
            guard let name = item["name"]?.stringValue, name.contains("gemini"),
                (item["supportedGenerationMethods"]?.arrayValue ?? []).contains(where: { $0.stringValue == "generateContent" })
            else { return nil }
            let id = name.hasPrefix("models/") ? String(name.dropFirst(7)) : name
            guard !excluded.contains(where: id.lowercased().contains) else { return nil }
            return ModelInfo(
                id: id, displayName: item["displayName"]?.stringValue ?? id, maxInputTokens: item["inputTokenLimit"]?.intValue,
                maxOutputTokens: item["outputTokenLimit"]?.intValue)
        }
        .sorted { lhs, rhs in
            let left = version(lhs.id), right = version(rhs.id)
            if left != right { return left > right }
            return rank(lhs.id) < rank(rhs.id)
        }
    }

    private static func version(_ id: String) -> Double {
        let parts = id.split(separator: "-")
        guard parts.count > 1 else { return 0 }
        return Double(parts[1]) ?? 0
    }

    /// Within a version: pro, then flash, then lite; stable before preview.
    private static func rank(_ id: String) -> Int {
        var score = id.contains("pro") ? 0 : id.contains("lite") ? 20 : 10
        if id.contains("preview") || id.contains("exp") { score += 5 }
        if id.contains("latest") { score += 3 }
        return score
    }

    /// `GenerateContentResponse` chunks into Anthropic-shaped events and blocks. Function calls arrive whole.
    struct Accumulator: Sendable {
        private var started = false
        private var model: String?
        private var id: String?
        private var blocks: [JSONValue] = []
        private var calls: [StreamedToolCall] = []
        private var usage = TokenUsage()
        private var finish: String?
        private var blocked: String?
        private(set) var text = ""
        private(set) var hasFirstToken = false
        private(set) var isStopped = false

        mutating func consume(data: String) throws -> [ModelStreamEvent] {
            let json: JSONValue
            do { json = try JSONValue.parse(data) } catch { throw ModelError.invalidResponse }
            if let error = json["error"], !error.isNull {
                throw ModelError.api(APIFailure(status: error["code"]?.intValue, type: error["status"]?.stringValue, message: error["message"]?.stringValue ?? "Gemini request failed."))
            }
            var events: [ModelStreamEvent] = []
            if !started {
                started = true
                id = json["responseId"]?.stringValue
                model = json["modelVersion"]?.stringValue
                events.append(.messageStarted(id: id, model: model))
            }
            if let meta = json["usageMetadata"] {
                let cached = meta["cachedContentTokenCount"]?.intValue ?? 0
                usage.inputTokens = max(0, (meta["promptTokenCount"]?.intValue ?? 0) - cached)
                usage.cacheReadInputTokens = cached
                usage.outputTokens = (meta["candidatesTokenCount"]?.intValue ?? 0) + (meta["thoughtsTokenCount"]?.intValue ?? 0)
            }
            if let reason = json["promptFeedback"]?["blockReason"]?.stringValue {
                blocked = reason
                finish = "SAFETY"
                isStopped = true
                events.append(.stopReason(.refusal))
                return events
            }
            guard let candidate = json["candidates"]?.arrayValue?.first else { return events }
            for part in candidate["content"]?["parts"]?.arrayValue ?? [] {
                hasFirstToken = true
                let signature = part["thoughtSignature"]
                if part["thought"]?.boolValue == true {
                    events.append(.thinkingDelta(part["text"]?.stringValue ?? ""))
                    continue
                }
                if let call = part["functionCall"], let name = call["name"]?.stringValue {
                    let callID = "gemini_\(calls.count)_\(UUID().uuidString.prefix(8))"
                    let input = call["args"] ?? [:]
                    let raw = (try? input.encodedString()) ?? "{}"
                    var block: [String: JSONValue] = ["type": "tool_use", "id": .string(callID), "name": .string(name), "input": input]
                    if let signature { block[ProviderBlockKeys.thoughtSignature] = signature }
                    blocks.append(.object(block))
                    let ready = StreamedToolCall(id: callID, name: name, input: input, rawInput: raw)
                    calls.append(ready)
                    events += [.toolCallStarted(id: callID, name: name), .toolInputDelta(id: callID, name: name, partialJSON: raw), .toolCallReady(ready)]
                    continue
                }
                if let piece = part["text"]?.stringValue {
                    text += piece
                    if !piece.isEmpty { events.append(.textDelta(piece)) }
                    if case .object(var last)? = blocks.last, last["type"]?.stringValue == "text" {
                        last["text"] = .string((last["text"]?.stringValue ?? "") + piece)
                        if let signature { last[ProviderBlockKeys.thoughtSignature] = signature }
                        blocks[blocks.count - 1] = .object(last)
                    } else if !piece.isEmpty || signature != nil {
                        var block: [String: JSONValue] = ["type": "text", "text": .string(piece)]
                        if let signature { block[ProviderBlockKeys.thoughtSignature] = signature }
                        blocks.append(.object(block))
                    }
                }
            }
            if let reason = candidate["finishReason"]?.stringValue, reason != "FINISH_REASON_UNSPECIFIED" {
                finish = reason
                isStopped = true
                events.append(.stopReason(stopReason))
            }
            return events
        }

        private var stopReason: StopReason {
            switch finish {
            case "MAX_TOKENS": return .maxTokens
            case "SAFETY", "RECITATION", "PROHIBITED_CONTENT", "BLOCKLIST", "SPII", "IMAGE_SAFETY": return .refusal
            case "STOP": return calls.isEmpty ? .endTurn : .toolUse
            default: return calls.isEmpty ? .other((finish ?? "").lowercased()) : .toolUse
            }
        }

        func response(timings: ModelTimings) throws -> ModelResponse {
            guard isStopped else { throw ModelError.streamEnded(partialText: text) }
            let details: JSONValue? = blocked.map { ["category": .string($0.lowercased())] }
            let kept = blocks.filter { $0["type"]?.stringValue != "text" || !($0["text"]?.stringValue ?? "").isEmpty }
            return ModelResponse(
                id: id, model: model, text: text, blocks: kept, toolCalls: calls, stopReason: stopReason, stopDetails: details, usage: usage, timings: timings)
        }
    }
}
