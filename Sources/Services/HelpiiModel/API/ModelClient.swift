import Foundation

/// Talks to Anthropic with the user's key: discovers models and streams messages. It adapts once to anything a model
/// rejects, retries transient failures before anything has arrived, and never logs or echoes the key.
public final class ModelClient: Sendable {
    private let transport: any ModelTransport
    private let baseURL: URL
    private let clock: any ModelClock
    private let auth: AuthScheme
    private let openAIBaseURL: URL
    private let geminiBaseURL: URL
    public let quirks: ModelQuirksStore
    private let providerQuirks = ProviderQuirksStore()

    public init(
        transport: any ModelTransport = URLSessionModelTransport(), baseURL: URL = RequestComposer.defaultBaseURL,
        clock: any ModelClock = SystemModelClock(), auth: AuthScheme = .bearer, quirks: ModelQuirksStore = ModelQuirksStore(),
        openAIBaseURL: URL = OpenAIWire.defaultBaseURL, geminiBaseURL: URL = GeminiWire.defaultBaseURL
    ) {
        self.transport = transport
        self.baseURL = baseURL
        self.clock = clock
        self.auth = auth
        self.quirks = quirks
        self.openAIBaseURL = openAIBaseURL
        self.geminiBaseURL = geminiBaseURL
    }

    /// Every model the key can use, across all pages. Never assume a model exists; ask this. For OpenAI and Gemini, chat models
    /// only, best first.
    public func discoverModels(key: APIKey) async throws -> [ModelInfo] {
        switch key.provider {
        case .anthropic: return try await discoverAnthropicModels(key: key)
        case .openai:
            var request = try OpenAIWire.authorized(path: "v1/models", method: "GET", key: key, baseURL: openAIBaseURL)
            request.timeoutInterval = 60
            return OpenAIWire.models(from: try await fetchJSON(request, key: key))
        case .custom:
            var request = try OpenAIWire.authorized(path: "v1/models", method: "GET", key: key, baseURL: openAIBaseURL)
            request.timeoutInterval = 20
            return OpenAIWire.customModels(from: try await fetchJSON(request, key: key))
        case .gemini:
            var models: [JSONValue] = []
            var token: String?
            for _ in 0..<20 {
                let query = [URLQueryItem(name: "pageSize", value: "1000")] + (token.map { [URLQueryItem(name: "pageToken", value: $0)] } ?? [])
                var request = try GeminiWire.authorized(path: "v1beta/models", method: "GET", key: key, baseURL: geminiBaseURL, query: query)
                request.timeoutInterval = 60
                let page = try await fetchJSON(request, key: key)
                models += page["models"]?.arrayValue ?? []
                guard let next = page["nextPageToken"]?.stringValue, !next.isEmpty, next != token else { break }
                token = next
            }
            return GeminiWire.models(from: ["models": .array(models)])
        }
    }

    /// The list a turn works from. A custom endpoint that cannot list its models gives none, and the turn runs on the model name the
    /// person typed; a named provider's failure is thrown as before.
    public func modelsForTurn(key: APIKey) async throws -> [ModelInfo] {
        guard key.provider == .custom else { return try await discoverModels(key: key) }
        do {
            return try await discoverModels(key: key)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            return []
        }
    }

    /// One tiny request to `id` with the key (`ModelCheckRequest`). A refusal comes back as its status and body, the key
    /// scrubbed from it; only a request that got no answer throws.
    public func checkModel(id: String, key: APIKey) async throws -> ModelCheckReply {
        let request = try ModelCheckRequest.urlRequest(
            modelID: id, key: key, anthropicBaseURL: baseURL, auth: auth, openAIBaseURL: openAIBaseURL, geminiBaseURL: geminiBaseURL)
        let (data, response) = try await transport.response(for: request)
        let body = String(decoding: data.prefix(ModelCheckRequest.bodyLimit), as: UTF8.self)
        return ModelCheckReply(status: response.statusCode, body: key.redacting(body))
    }

    /// One web search with the provider's own search tool, for a request that offered `web_search` as a function
    /// (`WebSearchFallback`). Anthropic searches inside its own requests and never comes here.
    public func searchWeb(query: String, key: APIKey, model: ModelInfo) async throws -> WebSearchFallback.Answer {
        switch key.provider {
        case .openai:
            var request = try OpenAIWire.authorized(path: "v1/responses", method: "POST", key: key, baseURL: openAIBaseURL)
            request.timeoutInterval = 120
            request.httpBody = try WebSearchFallback.openAIBody(query: query, model: model.id).encodedData()
            return WebSearchFallback.openAIAnswer(from: try await fetchJSON(request, key: key))
        case .gemini:
            var request = try GeminiWire.authorized(path: "v1beta/models/\(model.id):generateContent", method: "POST", key: key, baseURL: geminiBaseURL)
            request.timeoutInterval = 120
            request.httpBody = try WebSearchFallback.geminiBody(query: query).encodedData()
            return WebSearchFallback.geminiAnswer(from: try await fetchJSON(request, key: key))
        case .anthropic, .custom:
            throw ModelError.invalidResponse
        }
    }

    /// Whether requests for this model offer `web_search` as a function rather than the provider's hosted search.
    public func offersSearchFunction(key: APIKey, model: ModelInfo) async -> Bool {
        let quirks = await providerQuirks.quirks(for: key.provider.rawValue + "/" + model.id)
        return WebSearchFallback.offersFunction(provider: key.provider, droppedGoogleSearch: quirks.dropped.contains("googleSearch"))
    }

    private func fetchJSON(_ request: URLRequest, key: APIKey) async throws -> JSONValue {
        let (data, response) = try await transport.response(for: request)
        guard (200..<300).contains(response.statusCode) else {
            throw ModelError.api(APIFailure.decoding(status: response.statusCode, body: data, headers: Self.headers(of: response), key: key))
        }
        do {
            return try JSONValue.parse(data)
        } catch {
            throw ModelError.invalidResponse
        }
    }

    private func discoverAnthropicModels(key: APIKey) async throws -> [ModelInfo] {
        var result: [ModelInfo] = []
        var after: String?
        for _ in 0..<20 {
            var request = try RequestComposer.authorized(path: "v1/models", method: "GET", key: key, baseURL: baseURL, auth: auth)
            request.timeoutInterval = 60
            var components = URLComponents(url: try unwrapURL(request), resolvingAgainstBaseURL: false)
            components?.queryItems = [URLQueryItem(name: "limit", value: "100")] + (after.map { [URLQueryItem(name: "after_id", value: $0)] } ?? [])
            request.url = components?.url
            let (data, response) = try await transport.response(for: request)
            guard (200..<300).contains(response.statusCode) else {
                throw ModelError.api(APIFailure.decoding(status: response.statusCode, body: data, headers: Self.headers(of: response), key: key))
            }
            let page: ModelsPage
            do {
                page = try JSONDecoder().decode(ModelsPage.self, from: data)
            } catch {
                throw ModelError.invalidResponse
            }
            result += page.data
            guard page.hasMore == true, let last = page.lastID, last != after else { return result }
            after = last
        }
        return result
    }

    /// Streams one request. `onEvent` runs in stream order and is awaited, so a slow consumer applies back-pressure.
    public func send(
        _ request: ModelRequest, key: APIKey, onEvent: @escaping @Sendable (ModelStreamEvent) async -> Void = { _ in }
    ) async throws -> ModelResponse {
        guard !key.isMissing else { throw ModelError.missingAPIKey }
        guard !request.model.id.isEmpty else { throw ModelError.missingModel }
        LastModelProvider.current = key.provider
        if key.provider != .anthropic { return try await sendToProvider(request, key: key, onEvent: onEvent) }

        var retries = 0
        while true {
            try Task.checkCancellation()
            let current = await quirks.quirks(for: request.model.id)
            let urlRequest = try RequestComposer.urlRequest(for: request, key: key, quirks: current, baseURL: baseURL, auth: auth)
            let progress = StreamProgress()
            do {
                return try await attempt(urlRequest, request: request, key: key, progress: progress, onEvent: onEvent)
            } catch ModelError.api(let failure) {
                let sent = RequestComposer.body(for: request, quirks: current)
                if let adapted = current.adapting(to: failure, sent: sent) {
                    await quirks.set(adapted, for: request.model.id)
                    continue
                }
                let delivered = await progress.hasDelivered
                guard failure.isRetryable, !delivered, retries < request.retryPolicy.maxRetries else { throw ModelError.api(failure) }
                try await clock.sleep(seconds: request.retryPolicy.delay(attempt: retries, retryAfter: failure.retryAfter))
                retries += 1
            } catch let error as URLError where error.code != .cancelled {
                let delivered = await progress.hasDelivered
                guard !delivered, retries < request.retryPolicy.maxRetries else { throw ModelError.network(error.localizedDescription, code: error.code.rawValue) }
                try await clock.sleep(seconds: request.retryPolicy.delay(attempt: retries, retryAfter: nil))
                retries += 1
            }
        }
    }

    /// OpenAI and Gemini: the same retry, adapt-once and first-token rules as Anthropic, with that provider's wire format.
    private func sendToProvider(
        _ request: ModelRequest, key: APIKey, onEvent: @escaping @Sendable (ModelStreamEvent) async -> Void
    ) async throws -> ModelResponse {
        var retries = 0
        while true {
            try Task.checkCancellation()
            let current = await providerQuirks.quirks(for: key.provider.rawValue + "/" + request.model.id)
            let urlRequest: URLRequest
            switch key.provider {
            case .openai, .custom: urlRequest = try OpenAIWire.urlRequest(for: request, key: key, quirks: current, baseURL: openAIBaseURL)
            case .gemini, .anthropic: urlRequest = try GeminiWire.urlRequest(for: request, key: key, quirks: current, baseURL: geminiBaseURL)
            }
            let progress = StreamProgress()
            do {
                return try await attempt(urlRequest, request: request, key: key, progress: progress, onEvent: onEvent)
            } catch ModelError.api(let failure) {
                if let adapted = current.adapting(to: failure, sentMaxTokens: request.maxTokens) {
                    await providerQuirks.set(adapted, for: key.provider.rawValue + "/" + request.model.id)
                    continue
                }
                let delivered = await progress.hasDelivered
                guard failure.isRetryable, !delivered, retries < request.retryPolicy.maxRetries else { throw ModelError.api(failure) }
                try await clock.sleep(seconds: request.retryPolicy.delay(attempt: retries, retryAfter: failure.retryAfter))
                retries += 1
            } catch let error as URLError where error.code != .cancelled {
                let delivered = await progress.hasDelivered
                guard !delivered, retries < request.retryPolicy.maxRetries else { throw ModelError.network(error.localizedDescription, code: error.code.rawValue) }
                try await clock.sleep(seconds: request.retryPolicy.delay(attempt: retries, retryAfter: nil))
                retries += 1
            }
        }
    }

    private func attempt(
        _ urlRequest: URLRequest, request: ModelRequest, key: APIKey, progress: StreamProgress,
        onEvent: @escaping @Sendable (ModelStreamEvent) async -> Void
    ) async throws -> ModelResponse {
        guard let timeout = request.firstTokenTimeout else {
            return try await consume(urlRequest, key: key, progress: progress, onEvent: onEvent)
        }
        return try await withThrowingTaskGroup(of: ModelResponse?.self) { group in
            group.addTask {
                try await self.consume(urlRequest, key: key, progress: progress, onEvent: onEvent)
            }
            group.addTask {
                try await self.clock.sleep(seconds: timeout)
                if await progress.hasFirstToken { return nil }
                throw ModelError.firstTokenTimeout(seconds: timeout)
            }
            while let finished = try await group.next() {
                if let response = finished {
                    group.cancelAll()
                    return response
                }
            }
            throw ModelError.invalidResponse
        }
    }

    private func consume(
        _ urlRequest: URLRequest, key: APIKey, progress: StreamProgress, onEvent: @escaping @Sendable (ModelStreamEvent) async -> Void
    ) async throws -> ModelResponse {
        var timings = ModelTimings()
        timings.requestStartedAt = clock.now()
        let stream = try await transport.stream(for: urlRequest)
        timings.headersAt = clock.now()

        guard (200..<300).contains(stream.statusCode) else {
            var body = ""
            for try await line in stream.lines {
                body += line
                if body.utf8.count > 65_536 { break }
            }
            throw ModelError.api(APIFailure.decoding(status: stream.statusCode, body: Data(body.utf8), headers: stream.headers, key: key))
        }

        var accumulator = AnyStreamAccumulator(provider: key.provider)
        var framer = SSEDataFramer()

        func handle(_ payload: String) async throws {
            let events = try accumulator.consume(data: payload)
            if accumulator.hasFirstToken, timings.firstTokenAt == nil {
                timings.firstTokenAt = clock.now()
                await progress.markFirstToken()
            }
            for event in events {
                if case .textDelta = event, timings.firstTextAt == nil { timings.firstTextAt = clock.now() }
                if case .messageStarted = event {} else { await progress.markDelivered() }
                await onEvent(event)
            }
        }

        for try await line in stream.lines {
            try Task.checkCancellation()
            if let payload = framer.consume(line: line) { try await handle(payload) }
        }
        try Task.checkCancellation()
        if let payload = framer.flush() { try await handle(payload) }
        accumulator.streamEnded()

        timings.finishedAt = clock.now()
        return try accumulator.response(timings: timings)
    }

    private func unwrapURL(_ request: URLRequest) throws -> URL {
        guard let url = request.url else { throw ModelError.invalidResponse }
        return url
    }

    private static func headers(of response: HTTPURLResponse) -> [String: String] {
        var headers: [String: String] = [:]
        for (key, value) in response.allHeaderFields {
            if let key = key as? String, let value = value as? String { headers[key.lowercased()] = value }
        }
        return headers
    }
}

/// One stream, in whichever provider's format.
private struct AnyStreamAccumulator {
    private var anthropic = ModelStreamAccumulator()
    private var openAI = OpenAIWire.Accumulator()
    private var gemini = GeminiWire.Accumulator()
    let provider: LLMProvider

    init(provider: LLMProvider) {
        self.provider = provider
    }

    var hasFirstToken: Bool {
        switch provider {
        case .anthropic: return anthropic.hasFirstToken
        case .openai, .custom: return openAI.hasFirstToken
        case .gemini: return gemini.hasFirstToken
        }
    }

    mutating func consume(data: String) throws -> [ModelStreamEvent] {
        switch provider {
        case .anthropic: return try anthropic.consume(data: data)
        case .openai, .custom: return try openAI.consume(data: data)
        case .gemini: return try gemini.consume(data: data)
        }
    }

    mutating func streamEnded() {
        if provider == .openai || provider == .custom { openAI.streamEnded() }
    }

    func response(timings: ModelTimings) throws -> ModelResponse {
        switch provider {
        case .anthropic: return try anthropic.response(timings: timings)
        case .openai, .custom: return try openAI.response(timings: timings)
        case .gemini: return try gemini.response(timings: timings)
        }
    }
}

private actor ProviderQuirksStore {
    private var byModel: [String: ProviderQuirks] = [:]

    func quirks(for model: String) -> ProviderQuirks { byModel[model] ?? ProviderQuirks() }
    func set(_ quirks: ProviderQuirks, for model: String) { byModel[model] = quirks }
}

private actor StreamProgress {
    private(set) var hasFirstToken = false
    private(set) var hasDelivered = false

    func markFirstToken() { hasFirstToken = true }
    func markDelivered() { hasDelivered = true }
}
