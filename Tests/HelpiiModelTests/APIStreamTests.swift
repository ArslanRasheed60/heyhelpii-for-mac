import Foundation
import Testing
@testable import HelpiiModel

@Suite struct StreamAccumulatorTests {
    private func accumulate(_ payloads: [JSONValue]) throws -> (ModelResponse, [ModelStreamEvent]) {
        var accumulator = ModelStreamAccumulator()
        var events: [ModelStreamEvent] = []
        for payload in payloads { events += try accumulator.consume(data: payload.compactString) }
        return (try accumulator.response(), events)
    }

    @Test func textStreamsAsDeltas() throws {
        let (response, events) = try accumulate([SSE.start] + SSE.textBlock(0, "Hello") + SSE.finish("end_turn"))
        #expect(response.text == "Hello")
        #expect(response.id == "msg_1")
        #expect(response.stopReason == .endTurn)
        #expect(response.outcome == .finished)
        #expect(events.contains(.textDelta("Hello")))
        #expect(events.contains(.stopReason(.endTurn)))
        #expect(response.usage.inputTokens == 10)
        #expect(response.usage.outputTokens == 5)
    }

    // Pass thinking blocks back unchanged.
    @Test func thinkingAndSignatureStayInTheBlocks() throws {
        let payloads: [JSONValue] = [
            SSE.start,
            ["type": "content_block_start", "index": 0, "content_block": ["type": "thinking", "thinking": "", "signature": ""]],
            ["type": "content_block_delta", "index": 0, "delta": ["type": "thinking_delta", "thinking": "hm"]],
            ["type": "content_block_delta", "index": 0, "delta": ["type": "signature_delta", "signature": "abc"]],
            ["type": "content_block_stop", "index": 0],
        ] + SSE.textBlock(1, "x") + SSE.finish("end_turn")
        let (response, _) = try accumulate(payloads)
        #expect(response.blocks[0]["thinking"] == "hm")
        #expect(response.blocks[0]["signature"] == "abc")
        #expect(response.blocksForHistory.count == 2)
    }

    @Test func toolInputDeltasStreamAndTheCallIsReadyAtBlockStop() throws {
        let payloads: [JSONValue] = [
            SSE.start,
            ["type": "content_block_start", "index": 0, "content_block": ["type": "tool_use", "id": "t1", "name": "write", "input": [:]]],
            ["type": "content_block_delta", "index": 0, "delta": ["type": "input_json_delta", "partial_json": #"{"path":"a"#]],
            ["type": "content_block_delta", "index": 0, "delta": ["type": "input_json_delta", "partial_json": #".txt"}"#]],
            ["type": "content_block_stop", "index": 0],
        ] + SSE.finish("tool_use")
        let (response, events) = try accumulate(payloads)
        #expect(events.contains(.toolCallStarted(id: "t1", name: "write")))
        #expect(events.contains(.toolInputDelta(id: "t1", name: "write", partialJSON: #"{"path":"a"#)))
        let ready = StreamedToolCall(id: "t1", name: "write", input: ["path": "a.txt"], rawInput: #"{"path":"a.txt"}"#)
        #expect(events.contains(.toolCallReady(ready)))
        #expect(response.toolCalls == [ready])
        #expect(response.runnableToolCalls == [ready])
        #expect(response.outcome == .toolUse)
        #expect(response.blocks[0]["input"]?["path"] == "a.txt")
    }

    // Eager streaming moves invalid JSON to the client. The block still echoes with an object input.
    @Test func malformedToolInputIsFlaggedNotRun() throws {
        let payloads = [SSE.start] + SSE.toolBlock(0, id: "t1", name: "write", input: #"{"path":"unterminated"#) + SSE.finish("tool_use")
        let (response, _) = try accumulate(payloads)
        #expect(response.toolCalls[0].inputIsMalformed)
        #expect(response.toolCalls[0].rawInput == #"{"path":"unterminated"#)
        #expect(response.blocks[0]["input"] == [:])
    }

    // Handle refusal and context window. Never run a cut-off turn's tools.
    @Test func refusalIsAnOutcomeAndItsToolsNeverRun() throws {
        var payloads = [SSE.start] + SSE.textBlock(0, "partial") + SSE.toolBlock(1, id: "t", name: "x", input: "{}")
        payloads += [["type": "message_delta", "delta": ["stop_reason": "refusal", "stop_details": ["type": "refusal", "category": "cyber", "explanation": "no"]]], ["type": "message_stop"]]
        let (response, _) = try accumulate(payloads)
        #expect(response.outcome == .refused(category: "cyber", explanation: "no"))
        #expect(response.runnableToolCalls.isEmpty)
        #expect(!response.blocksForHistory.contains { $0["type"] == "tool_use" })
    }

    @Test func refusalWithNoDetailsStillRefuses() throws {
        let (response, _) = try accumulate([SSE.start] + SSE.finish("refusal"))
        #expect(response.outcome == .refused(category: nil, explanation: nil))
    }

    @Test func maxTokensKeepsThePartialAndDropsTheCutOffCall() throws {
        let payloads = [SSE.start] + SSE.textBlock(0, "partial") + SSE.toolBlock(1, id: "t", name: "x", input: #"{"a":"#) + SSE.finish("max_tokens")
        let (response, _) = try accumulate(payloads)
        #expect(response.outcome == .truncated)
        #expect(response.text == "partial")
        #expect(response.runnableToolCalls.isEmpty)
        #expect(response.blocksForHistory.count == 1)
    }

    @Test func contextWindowAndPauseTurnAreOutcomes() throws {
        #expect(try accumulate([SSE.start] + SSE.finish("model_context_window_exceeded")).0.outcome == .contextWindowExceeded)
        #expect(try accumulate([SSE.start] + SSE.finish("pause_turn")).0.outcome == .pauseTurn)
        #expect(try accumulate([SSE.start] + SSE.finish("something_new")).0.stopReason == .other("something_new"))
    }

    @Test func citationsCollectOnTheirBlock() throws {
        let citation: JSONValue = ["type": "web_search_result_location", "url": "https://a.example"]
        let payloads: [JSONValue] = [
            SSE.start,
            ["type": "content_block_start", "index": 0, "content_block": ["type": "text", "text": ""]],
            ["type": "content_block_delta", "index": 0, "delta": ["type": "citations_delta", "citation": citation]],
            ["type": "content_block_stop", "index": 0],
        ] + SSE.finish("end_turn")
        let (response, events) = try accumulate(payloads)
        #expect(response.blocks[0]["citations"]?.arrayValue == [citation])
        #expect(events.contains(.citation(citation)))
    }

    // Server tool errors arrive as HTTP 200.
    @Test func serverToolProgressAndErrorsSurface() throws {
        let payloads: [JSONValue] = [
            SSE.start,
            ["type": "content_block_start", "index": 0, "content_block": ["type": "server_tool_use", "id": "s1", "name": "web_search", "input": [:]]],
            ["type": "content_block_delta", "index": 0, "delta": ["type": "input_json_delta", "partial_json": #"{"query":"x"}"#]],
            ["type": "content_block_stop", "index": 0],
            ["type": "content_block_start", "index": 1, "content_block": ["type": "web_search_tool_result", "tool_use_id": "s1", "content": ["type": "web_search_tool_result_error", "error_code": "max_uses_exceeded"]]],
            ["type": "content_block_stop", "index": 1],
        ] + SSE.finish("end_turn")
        let (response, events) = try accumulate(payloads)
        #expect(events.contains(.serverToolStarted(id: "s1", name: "web_search")))
        #expect(events.contains(.serverToolFinished(toolUseID: "s1", type: "web_search_tool_result", isError: true)))
        #expect(response.blocks[0]["input"]?["query"] == "x")
        #expect(response.toolCalls.isEmpty)
    }

    @Test func webSearchHitsSurface() throws {
        let payloads: [JSONValue] = [
            SSE.start,
            ["type": "content_block_start", "index": 0, "content_block": ["type": "web_search_tool_result", "tool_use_id": "s1", "content": [
                ["type": "web_search_result", "url": "https://a.example", "title": "A"],
                ["type": "web_search_result", "url": "https://b.example"],
            ]]],
            ["type": "content_block_stop", "index": 0],
        ] + SSE.finish("end_turn")
        let (_, events) = try accumulate(payloads)
        #expect(events.contains(.webSearchResults([WebSearchHit(url: "https://a.example", title: "A"), WebSearchHit(url: "https://b.example", title: "https://b.example")])))
    }

    @Test func aStreamWithoutMessageStopKeepsWhatArrived() throws {
        var accumulator = ModelStreamAccumulator()
        for payload in [SSE.start] + SSE.textBlock(0, "half") { try accumulator.consume(data: payload.compactString) }
        #expect(throws: ModelError.streamEnded(partialText: "half")) { try accumulator.response() }
        #expect(accumulator.partialResponse().text == "half")
    }

    @Test func anErrorEventBecomesAnAPIError() {
        var accumulator = ModelStreamAccumulator()
        let event: JSONValue = ["type": "error", "error": ["type": "overloaded_error", "message": "Overloaded"]]
        #expect(throws: ModelError.api(APIFailure(status: nil, type: "overloaded_error", message: "Overloaded"))) {
            try accumulator.consume(data: event.compactString)
        }
    }

    @Test func garbageIsAnInvalidResponse() {
        var accumulator = ModelStreamAccumulator()
        #expect(throws: ModelError.invalidResponse) { try accumulator.consume(data: "not json") }
    }

    // Server fallback: declined attempt's internal blocks are not echoed; text and paired server tools are.
    @Test func fallbackBoundaryControlsWhatGoesBackInHistory() throws {
        let payloads: [JSONValue] = [
            SSE.start,
            ["type": "content_block_start", "index": 0, "content_block": ["type": "thinking", "thinking": "", "signature": "s"]],
            ["type": "content_block_stop", "index": 0],
            ["type": "content_block_start", "index": 1, "content_block": ["type": "text", "text": "kept"]],
            ["type": "content_block_stop", "index": 1],
            ["type": "content_block_start", "index": 2, "content_block": ["type": "server_tool_use", "id": "lonely", "name": "web_search", "input": [:]]],
            ["type": "content_block_stop", "index": 2],
            ["type": "content_block_start", "index": 3, "content_block": ["type": "fallback", "from": ["model": "claude-opus-5-5"], "to": ["model": "claude-opus-5"]]],
            ["type": "content_block_stop", "index": 3],
        ] + SSE.textBlock(4, "after") + [
            ["type": "message_delta", "delta": ["stop_reason": "end_turn"], "usage": ["iterations": [["type": "message"], ["type": "fallback_message"]]]], ["type": "message_stop"],
        ]
        let (response, events) = try accumulate(payloads)
        #expect(events.contains(.fallback(from: "claude-opus-5-5", to: "claude-opus-5")))
        #expect(response.usage.servedByFallback)
        #expect(response.blocksForHistory.map { $0["text"]?.stringValue } == ["kept", "after"])
    }
}

@Suite struct ModelClientTests {
    @Test func sendDeliversEventsInOrderAndReturnsTheResponse() async throws {
        let transport = ScriptedTransport([SSE.text("Hi")])
        let client = ModelClient(transport: transport, clock: ImmediateClock())
        let recorder = EventRecorder()
        let response = try await client.send(sampleRequest(), key: testKey) { recorder.append($0) }
        #expect(response.text == "Hi")
        #expect(recorder.events.first == .messageStarted(id: "msg_1", model: "claude-test"))
        #expect(recorder.events.contains(.textDelta("Hi")))
        #expect(recorder.events.last == .stopReason(.endTurn))
        #expect(transport.requests.count == 1)
    }

    @Test func aBlankKeyOrModelNeverReachesTheNetwork() async {
        let transport = ScriptedTransport([])
        let client = ModelClient(transport: transport, clock: ImmediateClock())
        await #expect(throws: ModelError.missingAPIKey) { _ = try await client.send(sampleRequest(), key: APIKey("")) }
        await #expect(throws: ModelError.missingModel) { _ = try await client.send(sampleRequest(model: ModelInfo(id: "")), key: testKey) }
        #expect(transport.requests.isEmpty)
    }

    // `system` message 400 falls back.
    @Test func aModelThatRejectsSystemRoleGetsTextBlocksAndIsRemembered() async throws {
        let rejection = ScriptedTransport.Reply(status: 400, lines: [#"{"error":{"type":"invalid_request_error","message":"role 'system' is not supported on this model"}}"#])
        let transport = ScriptedTransport([rejection, SSE.text("ok"), SSE.text("again")])
        let client = ModelClient(transport: transport, clock: ImmediateClock())
        var thread = ConversationThread()
        thread.appendUser(text: "hi")
        thread.appendNote("[Language] English")

        _ = try await client.send(sampleRequest(thread: thread), key: testKey)
        let bodies = transport.requestBodies
        #expect(bodies.count == 2)
        #expect(bodies[0]["messages"]?.arrayValue?.contains { $0["role"] == "system" } == true)
        #expect(bodies[1]["messages"]?.arrayValue?.contains { $0["role"] == "system" } == false)
        #expect(await client.quirks.quirks(for: "claude-test").rejectsSystemRole)

        _ = try await client.send(sampleRequest(thread: thread), key: testKey)
        #expect(transport.requestBodies.count == 3)
        #expect(transport.requestBodies[2]["messages"]?.arrayValue?.contains { $0["role"] == "system" } == false)
    }

    // Unsupported web type falls back.
    @Test func anUnsupportedWebToolVersionFallsBackOnce() async throws {
        let rejection = ScriptedTransport.Reply(status: 400, lines: [#"{"error":{"type":"invalid_request_error","message":"tools.0: web_search_20250305 is not supported on this model"}}"#])
        let transport = ScriptedTransport([rejection, SSE.text("ok")])
        let client = ModelClient(transport: transport, clock: ImmediateClock())
        var request = sampleRequest()
        request.serverTools = [.webSearch(maxUses: 3)]
        _ = try await client.send(request, key: testKey)
        #expect(transport.requestBodies[0]["tools"]?.arrayValue?[0]["type"] == "web_search_20250305")
        #expect(transport.requestBodies[1]["tools"]?.arrayValue?[0]["type"] == "web_search_20260209")
    }

    @Test func aRejectedFallbackBetaIsDroppedAndRetried() async throws {
        let rejection = ScriptedTransport.Reply(status: 400, lines: [#"{"error":{"type":"invalid_request_error","message":"Unexpected value(s) `server-side-fallback-2026-07-01` for the `anthropic-beta` header."}}"#])
        let transport = ScriptedTransport([rejection, SSE.text("ok")])
        let client = ModelClient(transport: transport, clock: ImmediateClock())
        _ = try await client.send(sampleRequest(model: ModelInfo(id: "claude-opus-5-5")), key: testKey)
        #expect(transport.requests[0].value(forHTTPHeaderField: "anthropic-beta") != nil)
        #expect(transport.requests[1].value(forHTTPHeaderField: "anthropic-beta") == nil)
        #expect(transport.requestBodies[1]["fallbacks"] == nil)
    }

    @Test func anUnrelated400IsNotRetried() async {
        let rejection = ScriptedTransport.Reply(status: 400, lines: [#"{"error":{"type":"invalid_request_error","message":"messages: bad shape"}}"#])
        let transport = ScriptedTransport([rejection])
        let client = ModelClient(transport: transport, clock: ImmediateClock())
        await #expect(throws: ModelError.self) { _ = try await client.send(sampleRequest(), key: testKey) }
        #expect(transport.requests.count == 1)
    }

    @Test func transientFailuresRetryWithBackoffAndRetryAfter() async throws {
        let clock = RecordingClock()
        let transport = ScriptedTransport([
            .init(status: 429, headers: ["retry-after": "7"], lines: [#"{"error":{"type":"rate_limit_error","message":"slow"}}"#]),
            .init(status: 529, lines: [#"{"error":{"type":"overloaded_error","message":"busy"}}"#]),
            SSE.text("ok"),
        ])
        let client = ModelClient(transport: transport, clock: clock)
        let response = try await client.send(sampleRequest(), key: testKey)
        #expect(response.text == "ok")
        #expect(clock.sleeps == [7, 1])
    }

    @Test func retriesStopAtThePolicyLimit() async {
        let failure = ScriptedTransport.Reply(status: 500, lines: [#"{"error":{"type":"api_error","message":"boom"}}"#])
        let transport = ScriptedTransport([failure, failure, failure, failure])
        let client = ModelClient(transport: transport, clock: ImmediateClock())
        await #expect(throws: ModelError.self) { _ = try await client.send(sampleRequest(), key: testKey) }
        #expect(transport.requests.count == 3)
    }

    @Test func nothingIsRetriedOnceTextHasReachedTheCaller() async {
        let midStream: [JSONValue] = [SSE.start] + SSE.textBlock(0, "half") + [["type": "error", "error": ["type": "overloaded_error", "message": "busy"]]]
        let transport = ScriptedTransport([SSE.reply(Array(midStream.dropFirst())), SSE.text("second")])
        let client = ModelClient(transport: transport, clock: ImmediateClock())
        await #expect(throws: ModelError.self) { _ = try await client.send(sampleRequest(), key: testKey) }
        #expect(transport.requests.count == 1)
    }

    @Test func connectionFailuresRetryThenBecomeNetworkErrors() async {
        let transport = ScriptedTransport([
            .init(throwsError: URLError(.notConnectedToInternet)), .init(throwsError: URLError(.notConnectedToInternet)), .init(throwsError: URLError(.notConnectedToInternet)),
        ])
        let client = ModelClient(transport: transport, clock: ImmediateClock())
        do {
            _ = try await client.send(sampleRequest(), key: testKey)
            Issue.record("expected a failure")
        } catch {
            #expect(ModelFailureCopy.classify(error) == .network)
        }
        #expect(transport.requests.count == 3)
    }

    // anthropic-client-voice: a first-token watchdog, since the request timeout is far longer.
    @Test func firstTokenWatchdogEndsASilentRequest() async {
        let transport = ScriptedTransport([.init(hangs: true)])
        let client = ModelClient(transport: transport, clock: ImmediateClock())
        var request = sampleRequest()
        request.firstTokenTimeout = 90
        await #expect(throws: ModelError.firstTokenTimeout(seconds: 90)) { _ = try await client.send(request, key: testKey) }
    }

    @Test func thinkingCountsAsTheFirstToken() async throws {
        let payloads: [JSONValue] = [
            SSE.start, ["type": "content_block_start", "index": 0, "content_block": ["type": "thinking", "thinking": "", "signature": ""]],
            ["type": "content_block_stop", "index": 0],
        ] + SSE.textBlock(1, "late") + SSE.finish("end_turn")
        let transport = ScriptedTransport([.init(lines: SSE.lines(payloads))])
        let client = ModelClient(transport: transport, clock: NeverClock())
        var request = sampleRequest()
        request.firstTokenTimeout = 90
        let response = try await client.send(request, key: testKey)
        #expect(response.text == "late")
    }

    @Test func cancellationPropagates() async {
        let transport = ScriptedTransport([.init(hangs: true)])
        let client = ModelClient(transport: transport, clock: ImmediateClock())
        let task = Task { try await client.send(sampleRequest(), key: testKey) }
        try? await Task.sleep(nanoseconds: 10_000_000)
        task.cancel()
        let result = await task.result
        switch result {
        case .success: Issue.record("expected cancellation")
        case .failure(let error): #expect(error is CancellationError)
        }
    }
}

@Suite struct FailureCopyTests {
    @Test(arguments: [
        "out of credits", "You are all out of credits", "Your credit balance is too low", "credit_balance_too_low", "insufficient credit",
        "insufficient credits", "Insufficient Balance", "quota exceeded", "insufficient_quota", "Payment Required", "Check your billing details",
    ])
    func creditMessagesAreRecognized(message: String) {
        #expect(CreditsClassifier.matches(message))
        #expect(ModelFailureCopy.classify(APIFailure(status: 400, message: message)) == .creditsExhausted)
    }

    @Test func creditCopyNamesAnthropicBillingAndNoVendorContact() {
        let copy = ModelFailureCopy(kind: .creditsExhausted, provider: .anthropic)
        #expect(copy.line.contains("Anthropic billing"))
        #expect(!copy.line.contains("@"))
        #expect(copy.action == .openProviderSettings)
    }

    // A 401 says the key needs attention, and opens the provider section.
    @Test func a401SaysTheKeyNeedsAttentionAndOpensProviderSettings() {
        let copy = ModelFailureCopy(error: ModelError.api(APIFailure(status: 401, type: "authentication_error", message: "invalid x-api-key")))
        #expect(copy.kind == .keyNeedsAttention)
        #expect(copy.line.lowercased().contains("key"))
        #expect(copy.action == .openProviderSettings)
    }

    @Test func aSpentQuotaOn429IsCreditsNotARateLimit() {
        #expect(ModelFailureCopy.classify(APIFailure(status: 429, message: "insufficient_quota")) == .creditsExhausted)
        #expect(ModelFailureCopy.classify(APIFailure(status: 429, message: "slow down")) == .rateLimited)
        #expect(ModelFailureCopy.classify(APIFailure(status: 402, message: "nope")) == .creditsExhausted)
    }

    @Test func otherStatusesMapByMeaning() {
        #expect(ModelFailureCopy.classify(APIFailure(status: 403, message: "x")) == .permissionDenied)
        #expect(ModelFailureCopy.classify(APIFailure(status: 404, message: "x")) == .modelUnavailable)
        #expect(ModelFailureCopy.classify(APIFailure(status: 413, message: "x")) == .requestTooLarge)
        #expect(ModelFailureCopy.classify(APIFailure(status: 529, message: "x")) == .overloaded)
        #expect(ModelFailureCopy.classify(APIFailure(status: nil, type: "overloaded_error", message: "x")) == .overloaded)
        #expect(ModelFailureCopy.classify(ModelError.firstTokenTimeout(seconds: 1)) == .firstTokenTimeout)
        #expect(ModelFailureCopy.classify(URLError(.timedOut)) == .network)
        #expect(ModelFailureCopy.classify(CancellationError()) == .cancelled)
    }

    // The key stays out of logs.
    @Test func theKeyNeverAppearsInDescriptionsMirrorsOrErrors() {
        #expect("\(testKey)" == "<redacted>")
        #expect(String(reflecting: testKey) == "<redacted>")
        #expect(Mirror(reflecting: testKey).children.isEmpty)
        var dumped = ""
        dump(testKey, to: &dumped)
        #expect(!dumped.contains("sk-test-secret-value"))

        let body = Data(#"{"error":{"type":"authentication_error","message":"bad key sk-test-secret-value"}}"#.utf8)
        let failure = APIFailure.decoding(status: 401, body: body, headers: [:], key: testKey)
        #expect(!failure.message.contains("sk-test-secret-value"))
        #expect(failure.message.contains("<redacted>"))
    }

    @Test func requestIDAndRetryAfterAreKept() {
        let failure = APIFailure.decoding(status: 429, body: Data(#"{"error":{"message":"m"},"request_id":"req_1"}"#.utf8), headers: ["retry-after": "3"], key: nil)
        #expect(failure.requestID == "req_1")
        #expect(failure.retryAfter == 3)
        #expect(failure.isRetryable)
    }
}

/// The real URLSession path, against a URLProtocol that serves canned bytes. No request leaves the process.
final class CannedURLProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var bytes = Data()
    nonisolated(unsafe) static var status = 200
    nonisolated(unsafe) static var seenHeaders: [String: String] = [:]

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.seenHeaders = request.allHTTPHeaderFields ?? [:]
        let response = HTTPURLResponse(url: request.url!, statusCode: Self.status, httpVersion: "HTTP/1.1", headerFields: ["retry-after": "9"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Self.bytes)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

@Suite(.serialized) struct URLSessionTransportTests {
    private func session() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [CannedURLProtocol.self]
        return URLSession(configuration: configuration)
    }

    @Test func rawBytesFrameIntoEventsThroughTheRealSession() async throws {
        let payloads = [SSE.start] + SSE.textBlock(0, "Hello") + SSE.finish("end_turn")
        CannedURLProtocol.bytes = Data(payloads.map { "event: x\r\ndata: \($0.compactString)\r\n\r\n" }.joined().utf8)
        CannedURLProtocol.status = 200
        let client = ModelClient(transport: URLSessionModelTransport(session: session()), clock: ImmediateClock())
        let response = try await client.send(sampleRequest(), key: testKey)
        #expect(response.text == "Hello")
        #expect(CannedURLProtocol.seenHeaders["Authorization"] == "Bearer sk-test-secret-value")
        #expect(CannedURLProtocol.seenHeaders["anthropic-version"] == "2026-10-21")
    }

    @Test func httpErrorsBecomeAPIFailuresThroughTheRealSession() async throws {
        CannedURLProtocol.bytes = Data(#"{"error":{"type":"invalid_request_error","message":"bad"}}"#.utf8)
        CannedURLProtocol.status = 400
        let client = ModelClient(transport: URLSessionModelTransport(session: session()), clock: ImmediateClock())
        do {
            _ = try await client.send(sampleRequest(), key: testKey)
            Issue.record("expected a failure")
        } catch ModelError.api(let failure) {
            #expect(failure.status == 400)
            #expect(failure.message == "bad")
            #expect(failure.retryAfter == 9)
        }
    }

    @Test func discoveryWorksThroughTheRealSession() async throws {
        CannedURLProtocol.bytes = Data(#"{"data":[{"id":"claude-sonnet-5-5","display_name":"S"}],"has_more":false}"#.utf8)
        CannedURLProtocol.status = 200
        let client = ModelClient(transport: URLSessionModelTransport(session: session()), clock: ImmediateClock())
        #expect(try await client.discoverModels(key: testKey).map(\.id) == ["claude-sonnet-5-5"])
    }
}
