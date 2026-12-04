import Foundation
@testable import HelpiiModel

/// A scripted server. Nothing here touches the network.
final class ScriptedTransport: ModelTransport, @unchecked Sendable {
    struct Reply {
        var status: Int = 200
        var headers: [String: String] = [:]
        var lines: [String] = []
        /// Stream never ends until cancelled.
        var hangs = false
        var throwsError: Error?
    }

    private let lock = NSLock()
    private var replies: [Reply]
    private var recorded: [URLRequest] = []

    init(_ replies: [Reply]) {
        self.replies = replies
    }

    var requests: [URLRequest] {
        lock.lock()
        defer { lock.unlock() }
        return recorded
    }

    var requestBodies: [JSONValue] {
        requests.compactMap { $0.httpBody.flatMap { try? JSONValue.parse($0) } }
    }

    private func nextReply(for request: URLRequest) -> Reply {
        lock.lock()
        defer { lock.unlock() }
        recorded.append(request)
        return replies.isEmpty ? Reply(status: 500, lines: [#"{"error":{"type":"api_error","message":"no more replies scripted"}}"#]) : replies.removeFirst()
    }

    func response(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let reply = nextReply(for: request)
        if let error = reply.throwsError { throw error }
        let http = HTTPURLResponse(url: request.url!, statusCode: reply.status, httpVersion: nil, headerFields: reply.headers)!
        return (Data(reply.lines.joined(separator: "\n").utf8), http)
    }

    func stream(for request: URLRequest) async throws -> ModelEventStream {
        let reply = nextReply(for: request)
        if let error = reply.throwsError { throw error }
        let lines = AsyncThrowingStream<String, Error> { continuation in
            for line in reply.lines { continuation.yield(line) }
            if !reply.hangs { continuation.finish() }
        }
        return ModelEventStream(statusCode: reply.status, headers: reply.headers, lines: lines)
    }
}

/// Builds the SSE a real response would carry.
enum SSE {
    static func lines(_ payloads: [JSONValue]) -> [String] {
        payloads.flatMap { ["data: \($0.compactString)", ""] }
    }

    static let start: JSONValue = ["type": "message_start", "message": ["id": "msg_1", "model": "claude-test", "usage": ["input_tokens": 10, "output_tokens": 1]]]

    static func textBlock(_ index: Int, _ text: String) -> [JSONValue] {
        [
            ["type": "content_block_start", "index": .number(Double(index)), "content_block": ["type": "text", "text": ""]],
            ["type": "content_block_delta", "index": .number(Double(index)), "delta": ["type": "text_delta", "text": .string(text)]],
            ["type": "content_block_stop", "index": .number(Double(index))],
        ]
    }

    static func toolBlock(_ index: Int, id: String, name: String, input: String) -> [JSONValue] {
        [
            ["type": "content_block_start", "index": .number(Double(index)), "content_block": ["type": "tool_use", "id": .string(id), "name": .string(name), "input": [:]]],
            ["type": "content_block_delta", "index": .number(Double(index)), "delta": ["type": "input_json_delta", "partial_json": .string(input)]],
            ["type": "content_block_stop", "index": .number(Double(index))],
        ]
    }

    static func finish(_ reason: String) -> [JSONValue] {
        [["type": "message_delta", "delta": ["stop_reason": .string(reason)], "usage": ["output_tokens": 5]], ["type": "message_stop"]]
    }

    static func reply(_ payloads: [JSONValue]) -> ScriptedTransport.Reply {
        ScriptedTransport.Reply(lines: lines([start] + payloads))
    }

    static func text(_ text: String, stop: String = "end_turn") -> ScriptedTransport.Reply {
        reply(textBlock(0, text) + finish(stop))
    }
}

/// Sleeps return at once, so backoff and watchdogs can be tested with no real delay.
struct ImmediateClock: ModelClock {
    var fixedNow = Date(timeIntervalSince1970: 1_000_000)
    func now() -> Date { fixedNow }
    func sleep(seconds: TimeInterval) async throws { try Task.checkCancellation() }
}

/// Records sleeps. Time only moves when asked.
final class RecordingClock: ModelClock, @unchecked Sendable {
    private let lock = NSLock()
    private var current = Date(timeIntervalSince1970: 1_000_000)
    private var slept: [TimeInterval] = []

    func now() -> Date {
        lock.lock()
        defer { lock.unlock() }
        return current
    }

    func advance(_ seconds: TimeInterval) {
        lock.lock()
        current = current.addingTimeInterval(seconds)
        lock.unlock()
    }

    func sleep(seconds: TimeInterval) async throws {
        lock.lock()
        slept.append(seconds)
        lock.unlock()
        try Task.checkCancellation()
    }

    var sleeps: [TimeInterval] {
        lock.lock()
        defer { lock.unlock() }
        return slept
    }
}

/// A clock whose sleep only ends by cancellation. Used where a watchdog must not fire.
struct NeverClock: ModelClock {
    func now() -> Date { Date(timeIntervalSince1970: 1_000_000) }
    func sleep(seconds: TimeInterval) async throws {
        try await Task.sleep(nanoseconds: 3_600_000_000_000)
    }
}

final class EventRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [ModelStreamEvent] = []

    func append(_ event: ModelStreamEvent) {
        lock.lock()
        recorded.append(event)
        lock.unlock()
    }

    var events: [ModelStreamEvent] {
        lock.lock()
        defer { lock.unlock() }
        return recorded
    }
}

let testKey = APIKey("sk-test-secret-value")

func sampleModel(id: String = "claude-test", maxOutput: Int? = nil, capabilities: JSONValue? = nil) -> ModelInfo {
    ModelInfo(id: id, maxOutputTokens: maxOutput, capabilities: capabilities.map(ModelCapabilities.init(tree:)))
}

func sampleRequest(model: ModelInfo = sampleModel(), thread: ConversationThread? = nil) -> ModelRequest {
    var conversation = ConversationThread()
    conversation.appendUser(text: "hello")
    return ModelRequest(model: model, system: "You help.", thread: thread ?? conversation, maxTokens: 1000)
}
