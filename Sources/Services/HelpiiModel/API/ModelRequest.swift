import Foundation

public enum Effort: String, Sendable, Equatable, Codable, CaseIterable {
    case low, medium, high, xhigh, max
}

/// Thinking stays adaptive. `betweenTools` exists because Sonnet 5.5 offers it if voice latency demands it; it is not a
/// default anywhere.
public enum ThinkingMode: Sendable, Equatable {
    case unset
    case adaptive(display: String?)
    case betweenTools
}

/// Forced `tool_choice` returns a 400 on current Opus and Sonnet, so it cannot be expressed here. Use `auto`, instruct
/// in the prompt, check the result and retry.
public enum ToolChoice: Sendable, Equatable {
    case auto
    case autoSingleCall
    case none
}

/// A hosted tool. Versions are picked per model when the request is composed.
public enum ServerTool: Sendable, Equatable {
    case webSearch(maxUses: Int?)
    case webFetch(maxUses: Int?)

    public var name: String {
        switch self {
        case .webSearch: return "web_search"
        case .webFetch: return "web_fetch"
        }
    }

    var maxUses: Int? {
        switch self {
        case .webSearch(let value), .webFetch(let value): return value
        }
    }

    /// The basic variants first. The newer ones filter results by running code in Anthropic's container, and a live job then built its PDF
    /// there, so nothing reached the Mac. A job's work belongs in its own folder. The newer ones stay as the fallback for a model without the basic.
    var typeVariants: [String] {
        switch self {
        case .webSearch: return ["web_search_20250305", "web_search_20260209"]
        case .webFetch: return ["web_fetch_20250910", "web_fetch_20260209"]
        }
    }
}

/// How to retry a policy decline on another model. Server-side fallback carries the turn across on the same stream.
public enum RefusalFallback: Sendable, Equatable {
    case off
    /// `fallbacks: "default"`, used only where `ServerFallback` says the model takes it.
    case serverDefault
}

public enum ServerFallback {
    static let betaHeader = "server-side-fallback-2026-07-01"

    /// The models the API documents the `"default"` form for. This list decides eligibility and never selects a model.
    public static let eligibleModelIDs: Set<String> = ["claude-fable-5-1", "claude-opus-5-5", "claude-opus-5", "claude-sonnet-5-5"]
}

public struct RetryPolicy: Sendable, Equatable {
    public var maxRetries: Int
    public var baseDelay: TimeInterval
    public var maximumDelay: TimeInterval

    public init(maxRetries: Int = 2, baseDelay: TimeInterval = 0.5, maximumDelay: TimeInterval = 8) {
        self.maxRetries = maxRetries
        self.baseDelay = baseDelay
        self.maximumDelay = maximumDelay
    }

    func delay(attempt: Int, retryAfter: TimeInterval?) -> TimeInterval {
        if let retryAfter { return min(max(0, retryAfter), 60) }
        return min(maximumDelay, baseDelay * pow(2, Double(attempt)))
    }
}

/// Everything needed for one `POST /v1/messages`.
public struct ModelRequest: Sendable, Equatable {
    public var model: ModelInfo
    public var system: String
    public var thread: ConversationThread
    public var tools: [ToolDefinition]
    public var serverTools: [ServerTool]
    public var maxTokens: Int
    public var effort: Effort?
    public var thinking: ThinkingMode
    public var toolChoice: ToolChoice
    /// `output_config.format` schema for a structured answer.
    public var outputSchema: JSONValue?
    /// A second cache breakpoint on the newest user block, for long tool loops.
    public var cachesThreadTail: Bool
    public var keepsPastScreens: Bool
    public var refusalFallback: RefusalFallback
    public var requestTimeout: TimeInterval
    public var firstTokenTimeout: TimeInterval?
    public var retryPolicy: RetryPolicy
    /// How many screenshots in tool results go to the model, newest first. Nil sends every one. `ConversationThread.rendered`.
    public var resultImagesKept: Int? = nil

    public init(
        model: ModelInfo, system: String, thread: ConversationThread, tools: [ToolDefinition] = [], serverTools: [ServerTool] = [],
        maxTokens: Int, effort: Effort? = nil, thinking: ThinkingMode = .adaptive(display: nil), toolChoice: ToolChoice = .auto,
        outputSchema: JSONValue? = nil, cachesThreadTail: Bool = false, keepsPastScreens: Bool = true, refusalFallback: RefusalFallback = .serverDefault,
        requestTimeout: TimeInterval = 300, firstTokenTimeout: TimeInterval? = nil, retryPolicy: RetryPolicy = RetryPolicy()
    ) {
        self.model = model
        self.system = system
        self.thread = thread
        self.tools = tools
        self.serverTools = serverTools
        self.maxTokens = maxTokens
        self.effort = effort
        self.thinking = thinking
        self.toolChoice = toolChoice
        self.outputSchema = outputSchema
        self.cachesThreadTail = cachesThreadTail
        self.keepsPastScreens = keepsPastScreens
        self.refusalFallback = refusalFallback
        self.requestTimeout = requestTimeout
        self.firstTokenTimeout = firstTokenTimeout
        self.retryPolicy = retryPolicy
    }
}

/// What a model turned out to reject at runtime. A 400 teaches this once and the request is sent again without the
/// feature, so nothing about a model needs assuming in advance.
public struct ModelQuirks: Sendable, Equatable, Codable {
    public var rejectsSystemRole = false
    public var rejectsEffort = false
    public var rejectsOutputFormat = false
    public var rejectsThinking = false
    public var rejectsStrict = false
    public var rejectsEagerInput = false
    public var rejectsFallbacks = false
    public var rejectedToolTypes: Set<String> = []

    public init() {}

    /// Returns a changed copy when a 400 names something this request sent. Nil means the error is not ours to adapt to.
    func adapting(to failure: APIFailure, sent body: JSONValue) -> ModelQuirks? {
        guard failure.status == 400 else { return nil }
        let message = failure.message.lowercased()
        var next = self

        let sentFormat = body["output_config"]?["format"] != nil
        let sentEffort = body["output_config"]?["effort"] != nil
        let tools = body["tools"]?.arrayValue ?? []

        if message.contains("role 'system'") || message.contains("role \"system\"") || message.contains("role: 'system'") {
            next.rejectsSystemRole = true
        } else if let type = tools.compactMap({ $0["type"]?.stringValue }).first(where: { message.contains($0) }) {
            next.rejectedToolTypes.insert(type)
        } else if body["fallbacks"] != nil, message.contains("fallback") || message.contains("anthropic-beta") {
            next.rejectsFallbacks = true
        } else if message.contains("eager_input_streaming"), tools.contains(where: { $0["eager_input_streaming"] != nil }) {
            next.rejectsEagerInput = true
        } else if message.contains("strict"), tools.contains(where: { $0["strict"] != nil }) {
            next.rejectsStrict = true
        } else if sentEffort, message.contains("effort") {
            next.rejectsEffort = true
        } else if sentFormat, message.contains("output_config") || message.contains("format") || message.contains("structured") {
            next.rejectsOutputFormat = true
        } else if body["thinking"] != nil, message.contains("thinking") {
            next.rejectsThinking = true
        }
        return next == self ? nil : next
    }
}

/// Remembers quirks per model for the life of the client. The app can persist the value between launches.
public actor ModelQuirksStore {
    private var byModel: [String: ModelQuirks]

    public init(_ initial: [String: ModelQuirks] = [:]) {
        byModel = initial
    }

    public func quirks(for model: String) -> ModelQuirks {
        byModel[model] ?? ModelQuirks()
    }

    public func set(_ quirks: ModelQuirks, for model: String) {
        byModel[model] = quirks
    }

    public var snapshot: [String: ModelQuirks] { byModel }
}

/// How the key is sent.
public enum AuthScheme: Sendable, Equatable {
    case bearer
    case xAPIKey
}

public enum RequestComposer {
    public static let apiVersion = "2026-10-21"
    public static let defaultBaseURL = URL(string: "https://api.anthropic.com")!

    /// The JSON body. Sorted keys and sorted tools make the same input encode to the same bytes.
    public static func body(for request: ModelRequest, quirks: ModelQuirks = ModelQuirks()) -> JSONValue {
        let capabilities = request.model.capabilities
        let allowStrict = !quirks.rejectsStrict && capabilities?.structuredOutputs != false
        let cap = request.model.maxOutputTokens ?? Int.max

        var body: [String: JSONValue] = [
            "model": .string(request.model.id),
            "max_tokens": .number(Double(max(1, min(request.maxTokens, cap)))),
            "stream": true,
            "system": [["type": "text", "text": .string(request.system), "cache_control": ["type": "ephemeral"]]],
        ]

        // Fields another provider left on a block (`x_`) are not Anthropic's to see.
        var messages = ProviderBlockKeys.stripped(
            request.thread.rendered(systemRoleSupported: !quirks.rejectsSystemRole, keepsPastScreens: request.keepsPastScreens, resultImagesKept: request.resultImagesKept))
        if request.cachesThreadTail { markCacheBreakpoint(in: &messages) }
        body["messages"] = .array(messages)

        var tools = request.tools.sorted { $0.name < $1.name }.map {
            $0.json(allowStrict: allowStrict, allowEager: !quirks.rejectsEagerInput)
        }
        tools += request.serverTools.compactMap { serverToolJSON($0, capabilities: capabilities, quirks: quirks) }
        if !tools.isEmpty {
            body["tools"] = .array(tools)
            switch request.toolChoice {
            case .auto: break
            case .autoSingleCall: body["tool_choice"] = ["type": "auto", "disable_parallel_tool_use": true]
            case .none: body["tool_choice"] = ["type": "none"]
            }
        }

        var outputConfig: [String: JSONValue] = [:]
        if let effort = request.effort, !quirks.rejectsEffort, let level = supportedEffort(effort, capabilities: capabilities) {
            outputConfig["effort"] = .string(level.rawValue)
        }
        if let schema = request.outputSchema, !quirks.rejectsOutputFormat, capabilities?.structuredOutputs != false {
            outputConfig["format"] = ["type": "json_schema", "schema": schema]
        }
        if !outputConfig.isEmpty { body["output_config"] = .object(outputConfig) }

        if !quirks.rejectsThinking, let thinking = thinkingJSON(request.thinking, capabilities: capabilities) {
            body["thinking"] = thinking
        }
        if usesFallback(request, quirks: quirks) { body["fallbacks"] = "default" }
        return .object(body)
    }

    public static func urlRequest(
        for request: ModelRequest, key: APIKey, quirks: ModelQuirks = ModelQuirks(), baseURL: URL = defaultBaseURL, auth: AuthScheme = .bearer
    ) throws -> URLRequest {
        var urlRequest = try authorized(path: "v1/messages", method: "POST", key: key, baseURL: baseURL, auth: auth)
        urlRequest.timeoutInterval = request.requestTimeout
        urlRequest.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        if usesFallback(request, quirks: quirks) {
            urlRequest.setValue(ServerFallback.betaHeader, forHTTPHeaderField: "anthropic-beta")
        }
        urlRequest.httpBody = try body(for: request, quirks: quirks).encodedData()
        return urlRequest
    }

    static func authorized(path: String, method: String, key: APIKey, baseURL: URL, auth: AuthScheme) throws -> URLRequest {
        guard !key.isBlank else { throw ModelError.missingAPIKey }
        var request = URLRequest(url: baseURL.appendingPathComponent(path))
        request.httpMethod = method
        request.setValue(RequestComposer.apiVersion, forHTTPHeaderField: "anthropic-version")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        switch auth {
        case .bearer: request.setValue("Bearer \(key.raw)", forHTTPHeaderField: "Authorization")
        case .xAPIKey: request.setValue(key.raw, forHTTPHeaderField: "x-api-key")
        }
        return request
    }

    private static func usesFallback(_ request: ModelRequest, quirks: ModelQuirks) -> Bool {
        guard request.refusalFallback == .serverDefault, !quirks.rejectsFallbacks else { return false }
        // A retried `between_tools` request is not valid on the model it would fall back to.
        guard request.thinking != .betweenTools else { return false }
        return ServerFallback.eligibleModelIDs.contains(request.model.id)
    }

    private static func serverToolJSON(_ tool: ServerTool, capabilities: ModelCapabilities?, quirks: ModelQuirks) -> JSONValue? {
        let available = tool.typeVariants.filter { !quirks.rejectedToolTypes.contains($0) }
        guard let type = available.first(where: { capabilities?.serverTool(named: tool.name, type: $0) != false }) else { return nil }
        var fields: [String: JSONValue] = ["type": .string(type), "name": .string(tool.name)]
        if let maxUses = tool.maxUses { fields["max_uses"] = .number(Double(maxUses)) }
        return .object(fields)
    }

    private static func supportedEffort(_ effort: Effort, capabilities: ModelCapabilities?) -> Effort? {
        guard capabilities?.effort != false else { return nil }
        guard let capabilities else { return effort }
        // A model that lacks a level takes the nearest lower one.
        let order = Effort.allCases
        guard let start = order.firstIndex(of: effort) else { return effort }
        for index in stride(from: start, through: 0, by: -1) where capabilities.effort(order[index]) != false {
            return order[index]
        }
        return nil
    }

    private static func thinkingJSON(_ mode: ThinkingMode, capabilities: ModelCapabilities?) -> JSONValue? {
        switch mode {
        case .unset:
            return nil
        case .adaptive(let display):
            guard capabilities?.thinking("adaptive") != false else { return nil }
            var fields: [String: JSONValue] = ["type": "adaptive"]
            if let display { fields["display"] = .string(display) }
            return .object(fields)
        case .betweenTools:
            guard capabilities?.thinking("between_tools") == true else { return nil }
            return ["type": "between_tools"]
        }
    }

    private static func markCacheBreakpoint(in messages: inout [JSONValue]) {
        guard let index = messages.lastIndex(where: { $0["role"]?.stringValue == "user" }),
            case .object(var message) = messages[index], case .array(var blocks)? = message["content"],
            let last = blocks.indices.last, case .object(var block) = blocks[last]
        else { return }
        block["cache_control"] = ["type": "ephemeral"]
        blocks[last] = .object(block)
        message["content"] = .array(blocks)
        messages[index] = .object(message)
    }
}
