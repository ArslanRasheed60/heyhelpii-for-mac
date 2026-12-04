import Foundation

/// A client tool call whose input has fully arrived.
public struct StreamedToolCall: Sendable, Equatable {
    public var id: String
    public var name: String
    public var input: JSONValue
    /// The input as sent. With eager streaming it may not be valid JSON.
    public var rawInput: String
    public var inputIsMalformed: Bool

    public init(id: String, name: String, input: JSONValue, rawInput: String = "", inputIsMalformed: Bool = false) {
        self.id = id
        self.name = name
        self.input = input
        self.rawInput = rawInput
        self.inputIsMalformed = inputIsMalformed
    }
}

/// What the stream reveals, in order.
public struct WebSearchHit: Sendable, Equatable {
    public var url: String
    public var title: String

    public init(url: String, title: String) {
        self.url = url
        self.title = title
    }
}

public enum ModelStreamEvent: Sendable, Equatable {
    case messageStarted(id: String?, model: String?)
    case textDelta(String)
    /// Thinking text. Empty under the default display, but its arrival still counts as the first token.
    case thinkingDelta(String)
    case toolCallStarted(id: String, name: String)
    /// A fragment of a tool's input, for live previews. The input is unvalidated until `toolCallReady`.
    case toolInputDelta(id: String, name: String, partialJSON: String)
    case toolCallReady(StreamedToolCall)
    case serverToolStarted(id: String, name: String)
    case serverToolFinished(toolUseID: String?, type: String, isError: Bool)
    /// What one `web_search` returned. `save_researched_skill_draft` checks its citations against these.
    case webSearchResults([WebSearchHit])
    case citation(JSONValue)
    /// A policy decline moved the turn to another model.
    case fallback(from: String?, to: String?)
    case stopReason(StopReason)
}

public struct TokenUsage: Sendable, Equatable {
    public var inputTokens = 0
    public var outputTokens = 0
    public var cacheCreationInputTokens = 0
    public var cacheReadInputTokens = 0
    public var servedByFallback = false

    public init() {}

    mutating func merge(_ json: JSONValue?) {
        guard let json else { return }
        if let value = json["input_tokens"]?.intValue { inputTokens = value }
        if let value = json["output_tokens"]?.intValue { outputTokens = value }
        if let value = json["cache_creation_input_tokens"]?.intValue { cacheCreationInputTokens = value }
        if let value = json["cache_read_input_tokens"]?.intValue { cacheReadInputTokens = value }
        if json["iterations"]?.arrayValue?.contains(where: { $0["type"]?.stringValue == "fallback_message" }) == true {
            servedByFallback = true
        }
    }
}

public struct ModelTimings: Sendable, Equatable {
    public var requestStartedAt: Date?
    public var headersAt: Date?
    public var firstTokenAt: Date?
    public var firstTextAt: Date?
    public var finishedAt: Date?

    public init() {}

    private func milliseconds(from start: Date?, to end: Date?) -> Int? {
        guard let start, let end else { return nil }
        return Int((end.timeIntervalSince(start) * 1000).rounded())
    }

    public var requestToHeadersMilliseconds: Int? { milliseconds(from: requestStartedAt, to: headersAt) }
    public var headersToFirstTokenMilliseconds: Int? { milliseconds(from: headersAt, to: firstTokenAt) }
    public var requestToFirstTextMilliseconds: Int? { milliseconds(from: requestStartedAt, to: firstTextAt) }
}

/// One finished model response.
public struct ModelResponse: Sendable, Equatable {
    public enum Outcome: Sendable, Equatable {
        case finished
        case toolUse
        /// A server tool loop hit its limit. Resend the conversation unchanged and it continues.
        case pauseTurn
        /// Cut off at `max_tokens`. Tools of this turn must not run.
        case truncated
        /// Declined. Tools of this turn must not run.
        case refused(category: String?, explanation: String?)
        case contextWindowExceeded
    }

    public var id: String?
    public var model: String?
    public var text: String
    public var blocks: [JSONValue]
    public var toolCalls: [StreamedToolCall]
    public var stopReason: StopReason?
    public var stopDetails: JSONValue?
    public var usage: TokenUsage
    public var timings: ModelTimings

    public init(
        id: String? = nil, model: String? = nil, text: String = "", blocks: [JSONValue] = [], toolCalls: [StreamedToolCall] = [],
        stopReason: StopReason? = nil, stopDetails: JSONValue? = nil, usage: TokenUsage = TokenUsage(), timings: ModelTimings = ModelTimings()
    ) {
        self.id = id
        self.model = model
        self.text = text
        self.blocks = blocks
        self.toolCalls = toolCalls
        self.stopReason = stopReason
        self.stopDetails = stopDetails
        self.usage = usage
        self.timings = timings
    }

    public var outcome: Outcome {
        switch stopReason {
        case .pauseTurn: return .pauseTurn
        case .maxTokens: return .truncated
        case .refusal: return .refused(category: stopDetails?["category"]?.stringValue, explanation: stopDetails?["explanation"]?.stringValue)
        case .modelContextWindowExceeded: return .contextWindowExceeded
        default: return toolCalls.isEmpty ? .finished : .toolUse
        }
    }

    /// Check the stop reason before running anything: a truncated or declined turn can carry a tool call cut off mid-input.
    public var runnableToolCalls: [StreamedToolCall] {
        outcome == .toolUse ? toolCalls : []
    }

    /// The blocks to append to history, unchanged except where the API requires otherwise: incomplete calls from a cut-off
    /// turn would need results that will never exist, and after a mid-output fallback the declined attempt's model-internal
    /// blocks are omitted.
    public var blocksForHistory: [JSONValue] {
        var kept = blocks
        if outcome != .toolUse, outcome != .finished, outcome != .pauseTurn {
            kept.removeAll { $0["type"]?.stringValue == "tool_use" }
        }
        guard let boundary = kept.lastIndex(where: { $0["type"]?.stringValue == "fallback" }) else { return kept }

        let beforeBoundary = kept[..<boundary]
        let answered = Set(beforeBoundary.compactMap { $0["tool_use_id"]?.stringValue })
        let echoed = beforeBoundary.filter { block in
            switch block["type"]?.stringValue {
            case "text": return true
            case "server_tool_use": return block["id"]?.stringValue.map(answered.contains) ?? false
            case "web_search_tool_result", "web_fetch_tool_result": return true
            default: return false
            }
        }
        let afterBoundary = kept[kept.index(after: boundary)...]
        return Array(echoed) + Array(afterBoundary)
    }
}

/// Turns SSE payloads into events and a final response.
public struct ModelStreamAccumulator: Sendable {
    private var messageID: String?
    private var messageModel: String?
    private var blocks: [Int: JSONValue] = [:]
    private var partialInputs: [Int: String] = [:]
    private var malformedInputs: [Int: String] = [:]
    private var usage = TokenUsage()
    private var stopDetails: JSONValue?

    public private(set) var text = ""
    public private(set) var stopReason: StopReason?
    public private(set) var isStopped = false
    /// True once any content block has begun. Thinking counts, because the first visible word can take a while after it.
    public private(set) var hasFirstToken = false

    public init() {}

    @discardableResult
    public mutating func consume(data: String) throws -> [ModelStreamEvent] {
        let json: JSONValue
        do {
            json = try JSONValue.parse(data)
        } catch {
            throw ModelError.invalidResponse
        }
        let index = json["index"]?.intValue ?? 0

        switch json["type"]?.stringValue {
        case "message_start":
            messageID = json["message"]?["id"]?.stringValue
            messageModel = json["message"]?["model"]?.stringValue
            usage.merge(json["message"]?["usage"])
            return [.messageStarted(id: messageID, model: messageModel)]
        case "content_block_start":
            hasFirstToken = true
            return startBlock(json["content_block"] ?? [:], at: index)
        case "content_block_delta":
            hasFirstToken = true
            return applyDelta(json["delta"], at: index)
        case "content_block_stop":
            return stopBlock(at: index)
        case "message_delta":
            usage.merge(json["usage"])
            if let details = json["delta"]?["stop_details"] ?? json["stop_details"], !details.isNull { stopDetails = details }
            if let reason = json["delta"]?["stop_reason"]?.stringValue {
                let parsed = StopReason(rawValue: reason)
                stopReason = parsed
                return [.stopReason(parsed)]
            }
            return []
        case "message_stop":
            isStopped = true
            return []
        case "error":
            throw ModelError.api(
                APIFailure(
                    status: nil, type: json["error"]?["type"]?.stringValue,
                    message: json["error"]?["message"]?.stringValue ?? "Claude streaming request failed."
                )
            )
        default:
            return []
        }
    }

    public func response(timings: ModelTimings = ModelTimings()) throws -> ModelResponse {
        guard isStopped else { throw ModelError.streamEnded(partialText: text) }
        return partialResponse(timings: timings)
    }

    /// What has arrived so far, for a turn the user cut off.
    public func partialResponse(timings: ModelTimings = ModelTimings()) -> ModelResponse {
        let ordered = blocks.keys.sorted().compactMap { blocks[$0] }
        let calls = blocks.keys.sorted().compactMap { toolCall(at: $0) }
        return ModelResponse(
            id: messageID, model: messageModel, text: text, blocks: ordered, toolCalls: calls, stopReason: stopReason,
            stopDetails: stopDetails, usage: usage, timings: timings
        )
    }

    private mutating func startBlock(_ block: JSONValue, at index: Int) -> [ModelStreamEvent] {
        blocks[index] = block
        var events: [ModelStreamEvent] = []
        if let initial = block["text"]?.stringValue, !initial.isEmpty {
            text += initial
            events.append(.textDelta(initial))
        }
        switch block["type"]?.stringValue {
        case "tool_use":
            if let id = block["id"]?.stringValue, let name = block["name"]?.stringValue { events.append(.toolCallStarted(id: id, name: name)) }
        case "server_tool_use":
            if let id = block["id"]?.stringValue, let name = block["name"]?.stringValue { events.append(.serverToolStarted(id: id, name: name)) }
        case "web_search_tool_result", "web_fetch_tool_result":
            // Server tool errors arrive as a 200 with an error object where the result list would be.
            let content = block["content"]
            let isError = content?["error_code"] != nil || (content?["type"]?.stringValue?.hasSuffix("_error") ?? false)
            events.append(.serverToolFinished(toolUseID: block["tool_use_id"]?.stringValue, type: block["type"]?.stringValue ?? "", isError: isError))
            if block["type"]?.stringValue == "web_search_tool_result", let items = content?.arrayValue {
                let hits = items.compactMap { item -> WebSearchHit? in
                    guard item["type"]?.stringValue == "web_search_result", let url = item["url"]?.stringValue else { return nil }
                    return WebSearchHit(url: url, title: item["title"]?.stringValue ?? url)
                }
                if !hits.isEmpty { events.append(.webSearchResults(hits)) }
            }
        case "fallback":
            events.append(.fallback(from: block["from"]?["model"]?.stringValue, to: block["to"]?["model"]?.stringValue))
        default:
            break
        }
        return events
    }

    private mutating func applyDelta(_ delta: JSONValue?, at index: Int) -> [ModelStreamEvent] {
        guard let delta else { return [] }
        var block = blocks[index]?.objectValue ?? [:]
        var events: [ModelStreamEvent] = []

        if let citation = delta["citation"] {
            var citations = block["citations"]?.arrayValue ?? []
            citations.append(citation)
            block["citations"] = .array(citations)
            events.append(.citation(citation))
        }
        if let piece = delta["text"]?.stringValue {
            text += piece
            if block["type"] == nil { block["type"] = "text" }
            block["text"] = .string((block["text"]?.stringValue ?? "") + piece)
            events.append(.textDelta(piece))
        }
        if let partial = delta["partial_json"]?.stringValue {
            partialInputs[index, default: ""] += partial
            if block["type"]?.stringValue == "tool_use", let id = block["id"]?.stringValue, let name = block["name"]?.stringValue {
                events.append(.toolInputDelta(id: id, name: name, partialJSON: partial))
            }
        }
        // Thinking blocks and their signatures go back unchanged on the next request.
        if let thinking = delta["thinking"]?.stringValue {
            block["thinking"] = .string((block["thinking"]?.stringValue ?? "") + thinking)
            events.append(.thinkingDelta(thinking))
        }
        if let signature = delta["signature"]?.stringValue {
            block["signature"] = .string((block["signature"]?.stringValue ?? "") + signature)
        }
        blocks[index] = .object(block)
        return events
    }

    private mutating func stopBlock(at index: Int) -> [ModelStreamEvent] {
        guard var block = blocks[index]?.objectValue else { return [] }
        if let partial = partialInputs[index], !partial.isEmpty {
            do {
                block["input"] = try JSONValue.parse(partial)
            } catch {
                // Eager streaming can deliver invalid JSON. The block still has to be echoed with an object input, and
                // the turn answers it with an error result instead of running the tool.
                block["input"] = [:]
                malformedInputs[index] = partial
            }
            blocks[index] = .object(block)
        }
        if let call = toolCall(at: index) { return [.toolCallReady(call)] }
        return []
    }

    private func toolCall(at index: Int) -> StreamedToolCall? {
        guard let block = blocks[index], block["type"]?.stringValue == "tool_use", let id = block["id"]?.stringValue,
            let name = block["name"]?.stringValue
        else { return nil }
        return StreamedToolCall(
            id: id, name: name, input: block["input"] ?? [:], rawInput: partialInputs[index] ?? "", inputIsMalformed: malformedInputs[index] != nil
        )
    }
}
