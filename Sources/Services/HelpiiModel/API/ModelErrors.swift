import Foundation
import os

/// The user's Anthropic key. It never appears in descriptions, mirrors or logs.
/// Which service a model key belongs to. Each speaks its own wire format; `ModelClient` translates the thread for it.
public enum LLMProvider: String, Sendable, Equatable, Codable, CaseIterable {
    case anthropic, openai, gemini
    /// Any server that speaks OpenAI's chat format, at an address the person
    /// saves (Ollama, LM Studio, OpenRouter, Groq and the like). Its key is optional, since a local server needs none.
    case custom

    public var displayName: String {
        switch self {
        case .anthropic: return "Anthropic"
        case .openai: return "OpenAI"
        case .gemini: return "Google Gemini"
        case .custom: return "Custom endpoint"
        }
    }
}

/// The address of a custom endpoint, as typed. The saved form is the API root: requests go to `<root>/chat/completions` and
/// `<root>/models`, which is how these servers publish their address (`http://localhost:11434/v1`, `https://openrouter.ai/api/v1`).
public enum CustomEndpoint {
    /// Nil for text that is no web address. A bare host gets `/v1`; a pasted `/chat/completions` or `/models` ending is taken off; a
    /// missing scheme is `http` for this Mac and `https` for anything else.
    public static func normalized(_ text: String) -> URL? {
        var trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains(" ") else { return nil }
        if !trimmed.contains("://") {
            let host = trimmed.split(separator: "/").first.map(String.init)?.split(separator: ":").first.map(String.init) ?? ""
            let local = host == "localhost" || host.hasSuffix(".local") || host.allSatisfy { $0.isNumber || $0 == "." }
            trimmed = (local ? "http://" : "https://") + trimmed
        }
        guard var parts = URLComponents(string: trimmed), let scheme = parts.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = parts.host, !host.isEmpty else { return nil }
        parts.scheme = scheme
        parts.query = nil
        parts.fragment = nil
        var path = parts.path
        while path.hasSuffix("/") { path.removeLast() }
        for ending in ["/chat/completions", "/models"] where path.hasSuffix(ending) { path.removeLast(ending.count) }
        if path.isEmpty { path = "/v1" }
        parts.path = path
        return parts.url
    }
}

public struct APIKey: Sendable, Equatable, CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    let raw: String
    public let provider: LLMProvider
    /// The API root of a custom endpoint. Nil for the named providers.
    public let endpoint: URL?

    public init(_ raw: String, provider: LLMProvider = .anthropic, endpoint: URL? = nil) {
        self.raw = raw
        self.provider = provider
        self.endpoint = endpoint
    }

    /// Tells keys apart for caches without holding the secret: the provider, a short hash, and a custom endpoint's address.
    public var fingerprint: String {
        var hash: UInt64 = 1_469_598_103_934_665_603
        for byte in raw.utf8 { hash = (hash ^ UInt64(byte)) &* 1_099_511_628_211 }
        return provider.rawValue + ":" + String(hash, radix: 16) + (endpoint.map { "@" + $0.absoluteString } ?? "")
    }

    public var isBlank: Bool {
        raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Nothing to send requests with: no key for a named provider, no address for a custom endpoint (whose key is optional).
    public var isMissing: Bool {
        provider == .custom ? endpoint == nil : isBlank
    }

    public var description: String { "<redacted>" }
    public var debugDescription: String { "<redacted>" }
    public var customMirror: Mirror { Mirror(self, children: [:]) }

    /// Server text can echo what it was sent. It is scrubbed before it reaches an error message.
    func redacting(_ text: String) -> String {
        isBlank ? text : text.replacingOccurrences(of: raw, with: "<redacted>")
    }
}

public struct APIFailure: Sendable, Equatable {
    public var status: Int?
    public var type: String?
    public var message: String
    public var requestID: String?
    public var retryAfter: TimeInterval?

    public init(status: Int?, type: String? = nil, message: String, requestID: String? = nil, retryAfter: TimeInterval? = nil) {
        self.status = status
        self.type = type
        self.message = message
        self.requestID = requestID
        self.retryAfter = retryAfter
    }

    /// Retried only before anything reached the caller, as the official SDKs do.
    public var isRetryable: Bool {
        guard let status else { return type == "overloaded_error" || type == "api_error" }
        return status == 408 || status == 409 || status == 429 || status >= 500
    }

    static func decoding(status: Int, body: Data, headers: [String: String], key: APIKey?) -> APIFailure {
        // Gemini's streaming endpoint wraps its error object in an array.
        let parsed = try? JSONValue.parse(body)
        let json = parsed?.arrayValue?.first ?? parsed
        let message = json?["error"]?["message"]?.stringValue ?? "\(key?.provider.displayName ?? "Model") request failed (HTTP \(status))."
        return APIFailure(
            status: status,
            type: json?["error"]?["type"]?.stringValue,
            message: key?.redacting(message) ?? message,
            requestID: json?["request_id"]?.stringValue ?? headers["request-id"],
            retryAfter: headers["retry-after"].flatMap(TimeInterval.init)
        )
    }
}

public enum ModelError: Error, Sendable, Equatable {
    case missingAPIKey
    case missingModel
    case invalidResponse
    case streamLineTooLong
    /// The connection ended before `message_stop`. What arrived is kept for the cut-off note.
    case streamEnded(partialText: String)
    case api(APIFailure)
    /// Nothing arrived in time, so a voice turn fails instead of hanging for the full request timeout.
    case firstTokenTimeout(seconds: TimeInterval)
    /// `code` is the `URLError` code, kept for the provider check.
    case network(String, code: Int? = nil)
}

extension ModelError: LocalizedError {
    public var errorDescription: String? {
        ModelFailureCopy(error: self).line
    }
}

/// Why the model stopped. Anything new from the API survives as `other`.
public enum StopReason: Sendable, Equatable, Hashable {
    case endTurn
    case maxTokens
    case stopSequence
    case toolUse
    case pauseTurn
    case refusal
    case modelContextWindowExceeded
    case other(String)

    public init(rawValue: String) {
        switch rawValue {
        case "end_turn": self = .endTurn
        case "max_tokens": self = .maxTokens
        case "stop_sequence": self = .stopSequence
        case "tool_use": self = .toolUse
        case "pause_turn": self = .pauseTurn
        case "refusal": self = .refusal
        case "model_context_window_exceeded": self = .modelContextWindowExceeded
        default: self = .other(rawValue)
        }
    }

    public var rawValue: String {
        switch self {
        case .endTurn: return "end_turn"
        case .maxTokens: return "max_tokens"
        case .stopSequence: return "stop_sequence"
        case .toolUse: return "tool_use"
        case .pauseTurn: return "pause_turn"
        case .refusal: return "refusal"
        case .modelContextWindowExceeded: return "model_context_window_exceeded"
        case .other(let value): return value
        }
    }
}

public enum ModelFailureKind: String, Sendable, Equatable {
    case creditsExhausted
    case keyNeedsAttention
    case permissionDenied
    case modelUnavailable
    case rateLimited
    case overloaded
    case network
    case requestTooLarge
    case firstTokenTimeout
    case refused
    case safetyFilter
    case contextWindowExceeded
    case outputLimit
    case cancelled
    case generic
}

public enum ModelFailureAction: String, Sendable, Equatable {
    case none
    /// Opens the provider section of Settings.
    case openProviderSettings
}

/// The provider of the last request, so failure lines name the right company. Set by `ModelClient` on every send.
public enum LastModelProvider {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var stored: LLMProvider = .anthropic

    public static var current: LLMProvider {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
    }
}

public struct ModelFailureCopy: Sendable, Equatable {
    public var kind: ModelFailureKind
    public var line: String
    public var action: ModelFailureAction

    /// `provider` defaults to the last request's; tests name it, since parallel tests send through other providers.
    public init(kind: ModelFailureKind, provider: LLMProvider = LastModelProvider.current) {
        self.kind = kind
        action = .none
        let isCustom = provider == .custom
        let company = isCustom ? "custom endpoint" : provider.displayName
        let family = provider == .anthropic ? "Claude" : provider == .openai ? "OpenAI" : "Gemini"
        switch kind {
        case .creditsExhausted:
            line = "Your \(company) credits have run out. Top up in your \(company) billing settings and I'll be right back."
            action = .openProviderSettings
        case .keyNeedsAttention:
            line = "Your \(company) API key needs attention. Check it in the provider settings."
            action = .openProviderSettings
        case .permissionDenied:
            line = "Your \(company) key isn't allowed to do that. Check its permissions in your \(company) account."
            action = .openProviderSettings
        case .modelUnavailable:
            line = isCustom ? "That model isn't available at your custom endpoint. Pick another one in the provider settings."
                : "That \(family) model isn't available to your key. Pick another one in the provider settings."
            action = .openProviderSettings
        case .rateLimited:
            line = "That's a lot of requests at once. Wait a minute and try again."
        case .overloaded:
            line = (isCustom ? "Your custom endpoint" : family) + " is overloaded just now. Try asking me again in a moment."
        case .network:
            line = isCustom ? "I can't reach your custom endpoint right now. Is it running?" : "I can't reach \(company) right now. Is your internet working?"
        case .requestTooLarge:
            line = "That was too much to send in one go. Try something smaller."
        case .firstTokenTimeout:
            line = "Sorry, no answer came through that time. Please ask me again."
        case .refused:
            line = "I can't help with that one."
        case .safetyFilter:
            line = SafetyFilterRefusal.spokenLine
        case .contextWindowExceeded:
            line = "This conversation has grown too long for me to continue. Start a fresh one and I'll pick it up."
        case .outputLimit:
            line = "My answer hit its length limit, so I stopped there. Ask me to continue."
        case .cancelled:
            line = "Stopped by you."
        case .generic:
            line = "Sorry, no answer came through that time. Please ask me again."
        }
    }

    public init(error: Error) {
        self.init(kind: ModelFailureCopy.classify(error))
        Self.log.error("\(Self.diagnostic(error), privacy: .public)")
    }

    private static let log = Logger(subsystem: "com.devfamz.helpii", category: "ModelFailure")

    /// What failed, for Console. The line the person sees can't tell a rejected request from a dropped one. Holds no key, prompt or reply text.
    static func diagnostic(_ error: Error) -> String {
        guard let modelError = error as? ModelError else { return "non-model error \(type(of: error))" }
        switch modelError {
        case .api(let failure):
            return "api status=\(failure.status.map(String.init) ?? "-") type=\(failure.type ?? "-") request=\(failure.requestID ?? "-") message=\(failure.message)"
        case .streamEnded(let partial): return "streamEnded partialCharacters=\(partial.count)"
        case .network(let reason, let code): return "network \(reason)" + (code.map { " code=\($0)" } ?? "")
        default: return "\(modelError)"
        }
    }

    public static func classify(_ error: Error) -> ModelFailureKind {
        if error is CancellationError { return .cancelled }
        if error is URLError {
            return (error as? URLError)?.code == .cancelled ? .cancelled : .network
        }
        guard let modelError = error as? ModelError else { return .generic }
        switch modelError {
        case .missingAPIKey: return .keyNeedsAttention
        case .missingModel: return .modelUnavailable
        case .invalidResponse, .streamLineTooLong, .streamEnded: return .generic
        case .firstTokenTimeout: return .firstTokenTimeout
        case .network: return .network
        case .api(let failure): return classify(failure)
        }
    }

    public static func classify(_ failure: APIFailure) -> ModelFailureKind {
        if SafetyFilterRefusal.matches(failure) { return .safetyFilter }
        // The text wins over the status: a 429 can be a spent quota rather than a burst.
        if CreditsClassifier.matches(failure.message) || failure.status == 402 || failure.type == "billing_error" {
            return .creditsExhausted
        }
        switch failure.status {
        case 401: return .keyNeedsAttention
        case 403: return .permissionDenied
        case 404: return .modelUnavailable
        case 413: return .requestTooLarge
        case 429: return .rateLimited
        case .some(let status) where status >= 500: return .overloaded
        default: break
        }
        switch failure.type {
        case "authentication_error": return .keyNeedsAttention
        case "permission_error": return .permissionDenied
        case "rate_limit_error": return .rateLimited
        case "overloaded_error", "api_error": return .overloaded
        default: return .generic
        }
    }
}

/// On Anthropic the same block is a refusal whose category names cyber.
public enum SafetyFilterRefusal {
    public static let spokenLine =
        "My AI provider's safety filter stopped this since it reads as hands-on security work. I'm happy to explain the ideas behind it, though."
    /// Goes to the next turn as an `[App]` note.
    public static let appNote =
        "This answer was refused by the provider's safety filter as hands-on security work, and the user has been told. If they ask why, say so plainly and offer to explain the underlying ideas."
    public static let logLine = "provider safety filter refused the turn (cyber_policy)"

    public static func isCyber(category: String?) -> Bool { category?.lowercased().contains("cyber") ?? false }

    public static func matches(_ failure: APIFailure) -> Bool {
        "\(failure.type ?? "") \(failure.message)".lowercased().contains("cyber_policy")
    }

    public static func matches(_ ending: TurnResult.Ending) -> Bool {
        if case .refused(let category, _) = ending { return isCyber(category: category) }
        return false
    }
}

/// Credits classifier: matches these substrings of the error text.
public enum CreditsClassifier {
    public static let substrings = [
        "out of credits", "all out of credits", "credit balance", "credit_balance", "insufficient credit",
        "insufficient credits", "insufficient balance", "quota exceeded", "insufficient_quota", "payment required", "billing",
    ]

    public static func matches(_ text: String) -> Bool {
        let lowered = text.lowercased()
        return substrings.contains { lowered.contains($0) }
    }
}
