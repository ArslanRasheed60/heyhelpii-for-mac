import Foundation

/// What a tiny test request said about a saved key with the chosen model or voice.
public enum KeyCheckStatus: Equatable, Sendable {
    /// The request is on its way.
    case checking
    case working
    /// 401 or 403: the provider refused the key itself.
    case keyRefused
    /// 404, or words saying the model (or voice) doesn't exist or the key may not use it.
    case modelUnavailable
    case noCredit
    /// 429 for a key that works: the provider asks to slow down.
    case rateLimited
    /// No answer: offline, timed out, or the provider's own servers failed.
    case unreachable
    /// Nothing to say: no check for this provider, or an answer that tells nothing about the key.
    case unknown

    /// The first-run pages hold Continue only for these: the key or the model will not work as they are.
    public var blocksSetup: Bool { self == .keyRefused || self == .modelUnavailable }
}

public struct KeyCheckResult: Equatable, Sendable {
    public var status: KeyCheckStatus
    /// The provider's own short words, sanitized. Never the key.
    public var detail: String?

    public init(status: KeyCheckStatus, detail: String? = nil) {
        self.status = status
        self.detail = detail
    }
}

/// What one check asks: `id` names the provider, key revision and model or voice, so an answer is kept for that
/// combination alone. `run` sends the request; it reads the secret only then.
public struct KeyCheckJob {
    public var id: String
    /// The provider's id, as the key cards use it.
    public var provider: String
    /// For "Couldn't reach …".
    public var providerName: String
    public var run: @MainActor () async -> KeyCheckResult

    public init(id: String, provider: String, providerName: String, run: @escaping @MainActor () async -> KeyCheckResult) {
        self.id = id
        self.provider = provider
        self.providerName = providerName
        self.run = run
    }
}

/// Whether a check is about a chat model or a voice: only the wording differs.
public enum KeyCheckKind: Sendable {
    case model
    case voice
}

public enum KeyCheckCopy {
    public static let checking = "Checking…"
    public static let working = "Working"
    public static let keyRefused = "Key not accepted"
    public static let modelUnavailable = "This key can't use this model"
    public static let voiceUnavailable = "This key can't use this voice"
    public static let noCredit = "No credit left on this key"
    public static let rateLimited = "Working, but rate-limited right now"
    public static func unreachable(_ provider: String) -> String { "Couldn't reach \(provider)" }
    public static let retry = "Retry"
    public static let modelCost = "A tiny test request, a few tokens."
    public static let voiceCost = "A tiny test request, two characters."

    /// The status line. Nil when there is nothing to show.
    public static func line(_ status: KeyCheckStatus, kind: KeyCheckKind, provider: String) -> String? {
        switch status {
        case .checking: return checking
        case .working: return working
        case .keyRefused: return keyRefused
        case .modelUnavailable: return kind == .model ? modelUnavailable : voiceUnavailable
        case .noCredit: return noCredit
        case .rateLimited: return rateLimited
        case .unreachable: return unreachable(provider)
        case .unknown: return nil
        }
    }

    /// Behind the line's info button: what the check costs, then the provider's own words when it gave any.
    public static func info(kind: KeyCheckKind, detail: String?) -> String {
        let cost = kind == .model ? modelCost : voiceCost
        guard let detail, !detail.isEmpty else { return cost }
        return cost + "\n\n" + detail
    }
}

/// Reads a provider's answer to a check. Pure: status and body in, status and a short reason out.
public enum KeyCheckClassifier {
    /// Words that mean the account has no money or quota left, whatever the status.
    static let creditWords = [
        "insufficient_quota", "quota_exceeded", "credit balance", "insufficient balance", "insufficient_balance",
        "insufficient credit", "payment required", "out of credit",
    ]
    /// Words that blame the key itself, for a provider that answers 400 to a bad key (Gemini does).
    static let keyWords = [
        "api key not valid", "api_key_invalid", "invalid api key", "invalid_api_key", "incorrect api key", "invalid x-api-key",
        "invalid authentication", "invalid credentials", "invalid_auth", "authentication_error", "api key not found", "api key expired",
    ]
    /// Words that blame the model or voice.
    static let modelWords = [
        "model_not_found", "model not found", "does not exist", "not found", "do not have access", "does not have access", "no access",
        "not supported", "unsupported model", "unknown model", "invalid model", "is not available", "voice_not_found",
    ]

    public static func status(httpStatus: Int, body: String) -> KeyCheckStatus {
        let text = body.lowercased()
        func says(_ words: [String]) -> Bool { words.contains { text.contains($0) } }
        if (200..<300).contains(httpStatus) { return .working }
        if httpStatus == 402 { return .noCredit }
        if httpStatus == 429 {
            // Gemini's free tier says "quota" and "billing" when it only means slow down.
            if text.contains("resource_exhausted") { return .rateLimited }
            return says(creditWords) || text.contains("billing") ? .noCredit : .rateLimited
        }
        if (400..<500).contains(httpStatus), says(creditWords) { return .noCredit }
        if httpStatus == 401 { return .keyRefused }
        if [400, 403].contains(httpStatus), says(keyWords) { return .keyRefused }
        if httpStatus == 404 { return .modelUnavailable }
        if [400, 403, 422].contains(httpStatus), says(modelWords) { return .modelUnavailable }
        if httpStatus == 403 { return .keyRefused }
        if httpStatus == 408 || (500..<600).contains(httpStatus) { return .unreachable }
        return .unknown
    }

    /// Whether a refusal's body blames the key itself.
    public static func blamesKey(_ body: String) -> Bool {
        let text = body.lowercased()
        return keyWords.contains { text.contains($0) }
    }

    /// The status, and the provider's message for the info button. `secret` is scrubbed from the message as well.
    public static func result(httpStatus: Int, body: String, secret: String? = nil) -> KeyCheckResult {
        let status = status(httpStatus: httpStatus, body: body)
        return KeyCheckResult(status: status, detail: status == .working ? nil : detail(from: body, secret: secret))
    }

    /// The message in a provider's error body: `error.message` (Anthropic, OpenAI, Gemini), `detail.message`
    /// (ElevenLabs), `err_msg` (Deepgram), `message` or `detail`. Plain text is used as it is; a web page is not.
    public static func detail(from body: String, secret: String? = nil) -> String? {
        let trimmed = body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let data = trimmed.data(using: .utf8), let parsed = try? JSONSerialization.jsonObject(with: data) {
            let object = (parsed as? [Any])?.first ?? parsed
            guard let fields = object as? [String: Any] else { return nil }
            let error = fields["error"] as? [String: Any]
            let detail = fields["detail"] as? [String: Any]
            let message = error?["message"] ?? detail?["message"] ?? fields["err_msg"] ?? fields["message"] ?? fields["detail"] ?? fields["error"]
            return (message as? String).flatMap { sanitized($0, secret: secret) }
        }
        guard !trimmed.hasPrefix("<") else { return nil }
        return sanitized(trimmed, secret: secret)
    }

    public static let detailLimit = 160

    /// One short line with no secret in it: `secret` removed, anything that looks like a key or token masked, white
    /// space collapsed, and cut to `detailLimit` characters.
    public static func sanitized(_ text: String, secret: String? = nil) -> String? {
        var text = text
        if let secret, !secret.isEmpty { text = text.replacingOccurrences(of: secret, with: "…") }
        let words = text.split(whereSeparator: \.isWhitespace).map { word -> String in
            looksLikeSecret(word) ? "…" : String(word)
        }
        var line = words.joined(separator: " ")
        guard !line.isEmpty else { return nil }
        if line.count > detailLimit { line = String(line.prefix(detailLimit - 1)) + "…" }
        return line
    }

    /// A key, a masked key or a token: "sk-…", stars, or a long run of letters mixed with digits.
    static func looksLikeSecret(_ word: Substring) -> Bool {
        if word.contains("**") || word.lowercased().hasPrefix("sk-") || word.lowercased().hasPrefix("sk_") { return true }
        let core = word.trimmingCharacters(in: .punctuationCharacters)
        guard core.count >= 20 else { return false }
        let letters = core.contains { $0.isLetter }
        let digits = core.contains { $0.isNumber }
        let spaced = core.contains("/") || core.contains(".")
        return letters && digits && !spaced
    }
}

/// The status line of one check: started a moment after what it checks settles, stopped when that changes, and kept
/// per job id for the app session, so opening a page again spends nothing. While the wait runs the line is empty;
/// "Checking…" shows once the request goes.
@MainActor
public final class KeyCheckModel: ObservableObject {
    public let kind: KeyCheckKind
    @Published public private(set) var status: KeyCheckStatus? {
        willSet { willChange?() }
    }
    @Published public private(set) var detail: String?
    @Published public private(set) var providerName = ""
    /// How long what is checked must stay unchanged before the request goes.
    public var debounceNanoseconds: UInt64
    /// The longest a check may take; after it the provider counts as unreachable.
    public var timeoutSeconds: Double
    /// Requests started, Retry included. For tests.
    public private(set) var requestCount = 0
    /// Called before the status changes, so a model holding this one can tell its views (Continue reads it).
    var willChange: (() -> Void)?

    private var job: KeyCheckJob?
    private var task: Task<Void, Never>?
    private var answers: [String: KeyCheckResult] = [:]

    public init(kind: KeyCheckKind, debounceNanoseconds: UInt64 = 600_000_000, timeoutSeconds: Double = 15) {
        self.kind = kind
        self.debounceNanoseconds = debounceNanoseconds
        self.timeoutSeconds = timeoutSeconds
    }

    /// The line to show, nil for none.
    public var line: String? { status.flatMap { KeyCheckCopy.line($0, kind: kind, provider: providerName) } }
    public var info: String { KeyCheckCopy.info(kind: kind, detail: detail) }
    public var blocksSetup: Bool { status?.blocksSetup ?? false }
    /// Retry is offered only when the provider could not be reached.
    public var offersRetry: Bool { status == .unreachable }

    /// What is checked now. The same id again changes nothing; another one stops the check under way and starts its
    /// own, or shows the answer kept for it; nil hides the line.
    public func update(_ next: KeyCheckJob?) {
        if let next, next.id == job?.id {
            job = next
            return
        }
        task?.cancel()
        task = nil
        job = next
        guard let next else {
            show(nil)
            return
        }
        providerName = next.providerName
        if let known = answers[next.id] {
            show(known)
            return
        }
        // "Checking…" shows at once, through the short wait too, so nothing reads as settled before the answer.
        show(KeyCheckResult(status: .checking))
        start(next, after: debounceNanoseconds)
    }

    /// Asks again at once, whatever was kept.
    public func retry() {
        guard let job else { return }
        task?.cancel()
        answers[job.id] = nil
        start(job, after: 0)
    }

    /// For tests: the check under way, if any.
    public func settled() async { await task?.value }

    private func start(_ job: KeyCheckJob, after wait: UInt64) {
        let timeout = timeoutSeconds
        task = Task { @MainActor [weak self] in
            if wait > 0 { try? await Task.sleep(nanoseconds: wait) }
            guard let self, !Task.isCancelled else { return }
            self.requestCount += 1
            self.show(KeyCheckResult(status: .checking))
            let result = await Self.run(job, timeout: timeout)
            guard !Task.isCancelled, self.job?.id == job.id else { return }
            // No answer is not kept: the next look asks again.
            if result.status != .unreachable { self.answers[job.id] = result }
            self.show(result)
        }
    }

    private func show(_ result: KeyCheckResult?) {
        if status != result?.status { status = result?.status }
        if detail != result?.detail { detail = result?.detail }
    }

    private final class Flag {
        var raised = false
    }

    /// The job's answer, or unreachable once `timeout` passes; a cancelled check stops its request.
    static func run(_ job: KeyCheckJob, timeout: Double) async -> KeyCheckResult {
        let work = Task { @MainActor in await job.run() }
        let timedOut = Flag()
        let timer = Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(max(0, timeout) * 1_000_000_000))
            guard !Task.isCancelled else { return }
            timedOut.raised = true
            work.cancel()
        }
        let result = await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
        timer.cancel()
        return timedOut.raised ? KeyCheckResult(status: .unreachable) : result
    }
}
