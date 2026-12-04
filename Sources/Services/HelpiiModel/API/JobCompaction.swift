import Foundation
import os

/// Before each model step the thread's size is estimated; past the threshold, or when the model rejects the request as
/// too long, everything but the newest part is summarized on the job's own model and replaced by one user message
/// holding the summary. Voice folding (`ThreadFolding`) is a separate path.
public enum JobCompaction {
    /// Compaction starts above this estimate.
    public static let thresholdTokens = 160_000
    /// The newest part kept as it is.
    public static let keptTokens = 20_000
    /// An image counts as this many characters.
    public static let imageCharacters = 4_800
    public static let summaryMaxTokens = 13_107
    public static let turnPrefixMaxTokens = 8_192
    /// A tool result's text in the summarizer's transcript.
    public static let toolResultCharacters = 2_000

    public static let summaryOpening = "The conversation history before this point was compacted into the following summary:\n\n<summary>\n"
    public static let turnPrefixOpening = "The earlier steps of the request above were compacted into the following summary:\n\n<summary>\n"
    static let summaryClosing = "\n</summary>"

    public enum Reason: String, Sendable, Equatable {
        /// The estimate passed `thresholdTokens`.
        case threshold
        /// The model rejected the request as over its context window.
        case overflow
    }

    public struct Record: Sendable, Equatable {
        public var reason: Reason
        public var tokensBefore: Int
        public var tokensAfter: Int
    }

    public enum Failure: Error, Equatable, CustomStringConvertible {
        case incompleteSummary
        case emptySummary
        case nothingToCompact
        /// The thread changed while the summary was made.
        case threadChanged

        public var description: String {
            switch self {
            case .incompleteSummary: return "compaction: the summary ran into its token limit and was cut short"
            case .emptySummary: return "compaction: the summary came back empty"
            case .nothingToCompact: return "compaction: nothing to compact"
            case .threadChanged: return "compaction: the thread changed while it was summarized"
            }
        }
    }

    private static let log = Logger(subsystem: "com.devfamz.helpii", category: "Compaction")

    // MARK: Estimate

    /// ceil(characters / 4), an image counting as `imageCharacters`.
    public static func estimate(_ thread: ConversationThread) -> Int {
        estimate(thread.items[...])
    }

    public static func estimate(_ items: ArraySlice<ConversationThread.Item>) -> Int {
        let characters = items.reduce(0) { $0 + self.characters($1) }
        return (characters + 3) / 4
    }

    static func characters(_ item: ConversationThread.Item) -> Int {
        switch item {
        case .user(let blocks), .assistant(let blocks), .screens(let blocks): return blocks.reduce(0) { $0 + characters($1) }
        case .note(let text): return text.count
        }
    }

    static func characters(_ block: JSONValue) -> Int {
        switch block["type"]?.stringValue {
        case "text": return block["text"]?.stringValue?.count ?? 0
        case "image", "document": return imageCharacters
        case "thinking": return block["thinking"]?.stringValue?.count ?? 0
        case "redacted_thinking": return block["data"]?.stringValue?.count ?? 0
        case "tool_use": return (block["name"]?.stringValue?.count ?? 0) + (block["input"]?.compactString.count ?? 0)
        case "tool_result":
            if let text = block["content"]?.stringValue { return text.count }
            return (block["content"]?.arrayValue ?? []).reduce(0) { $0 + characters($1) }
        default:
            if let text = block.stringValue { return text.count }
            return block.compactString.count
        }
    }

    // MARK: Overflow

    static let overflowPattern = try! NSRegularExpression(
        pattern: #"context_length_exceeded|maximum context length|context window|too many (input )?tokens|input is too long|prompt is too long"#,
        options: [.caseInsensitive])

    public static func isOverflow(message: String) -> Bool {
        overflowPattern.firstMatch(in: message, range: NSRange(message.startIndex..., in: message)) != nil
    }

    public static func isOverflow(_ error: Error) -> Bool {
        guard let modelError = error as? ModelError, case .api(let failure) = modelError else { return false }
        return isOverflow(message: failure.message) || failure.type.map(isOverflow(message:)) == true
    }

    // MARK: Cut point

    /// What a compaction drops and keeps. Items before `turnStart` (or `keepFrom` for a clean cut) are summarized; a cut that lands
    /// mid-turn keeps the turn's opening message and summarizes the turn's steps between it and `keepFrom` on their own.
    public struct Plan: Equatable {
        public var keepFrom: Int
        /// The opening user message of the turn the cut lands in, when that is not `keepFrom` itself.
        public var pinned: Int?
        public var history: [ConversationThread.Item]
        public var previousSummary: String?
        public var turnPrefix: [ConversationThread.Item]
        public var previousTurnPrefixSummary: String?
    }

    /// Nil when the thread is too small or has no cut that keeps every tool call with its result.
    public static func plan(_ items: [ConversationThread.Item], keptTokens: Int = keptTokens) -> Plan? {
        // A cut at `index` is valid when every tool call before it has its result before it too.
        var valid = [Bool](repeating: false, count: items.count)
        var open = Set<String>()
        for (index, item) in items.enumerated() {
            valid[index] = index > 0 && open.isEmpty && !isToolResults(item)
            switch item {
            case .assistant(let blocks):
                for block in blocks where block["type"]?.stringValue == "tool_use" {
                    if let id = block["id"]?.stringValue { open.insert(id) }
                }
            case .user(let blocks):
                for block in blocks where block["type"]?.stringValue == "tool_result" {
                    if let id = block["tool_use_id"]?.stringValue { open.remove(id) }
                }
            case .note, .screens:
                break
            }
        }

        // The newest `keptTokens`, then the nearest valid cut at or after that point; failing that, the newest valid cut before it.
        var kept = 0
        var target: Int?
        for index in items.indices.reversed() {
            kept += characters(items[index])
            if kept >= keptTokens * 4 {
                target = index
                break
            }
        }
        guard let target else { return nil }
        guard let keepFrom = (target..<items.count).first(where: { valid[$0] }) ?? (0..<target).last(where: { valid[$0] }) else { return nil }

        let turnStart = (0...keepFrom).last { isTurnStart(items[$0]) }
        let pinned = turnStart.flatMap { $0 < keepFrom ? $0 : nil }
        var history = Array(items[..<(pinned ?? keepFrom)])
        var previousSummary: String?
        if let first = history.first, let summary = compactionSummary(first, opening: summaryOpening) {
            previousSummary = summary
            history.removeFirst()
        }
        var turnPrefix = pinned.map { Array(items[($0 + 1)..<keepFrom]) } ?? []
        var previousTurnPrefixSummary: String?
        if let first = turnPrefix.first, let summary = compactionSummary(first, opening: turnPrefixOpening) {
            previousTurnPrefixSummary = summary
            turnPrefix.removeFirst()
        }
        // Only the earlier summaries would be dropped: nothing new to fold.
        guard !history.isEmpty || !turnPrefix.isEmpty else { return nil }
        return Plan(
            keepFrom: keepFrom, pinned: pinned, history: history, previousSummary: previousSummary, turnPrefix: turnPrefix,
            previousTurnPrefixSummary: previousTurnPrefixSummary)
    }

    static func isToolResults(_ item: ConversationThread.Item) -> Bool {
        guard case .user(let blocks) = item else { return false }
        return blocks.contains { $0["type"]?.stringValue == "tool_result" }
    }

    /// A user message that is not tool results and not one compaction wrote.
    static func isTurnStart(_ item: ConversationThread.Item) -> Bool {
        guard case .user = item, !isToolResults(item) else { return false }
        return compactionSummary(item, opening: summaryOpening) == nil && compactionSummary(item, opening: turnPrefixOpening) == nil
    }

    static func compactionSummary(_ item: ConversationThread.Item, opening: String) -> String? {
        guard case .user(let blocks) = item, blocks.count == 1, let text = blocks[0]["text"]?.stringValue, text.hasPrefix(opening) else { return nil }
        var body = text.dropFirst(opening.count)
        if body.hasSuffix(summaryClosing) { body = body.dropLast(summaryClosing.count) }
        return String(body)
    }

    static func summaryMessage(_ summary: String, opening: String = summaryOpening) -> ConversationThread.Item {
        .user([ContentBlock.text(opening + summary + summaryClosing)])
    }

    // MARK: Transcript

    /// The `<conversation>` the summarizer reads. Thinking and images are left out; tool results are cut at `toolResultCharacters`.
    public static func transcript(_ items: [ConversationThread.Item], cap: Int? = nil) -> String {
        var lines: [String] = []
        for item in items {
            switch item {
            case .user(let blocks), .screens(let blocks):
                var texts: [String] = []
                for block in blocks {
                    switch block["type"]?.stringValue {
                    case "text": if let text = block["text"]?.stringValue { texts.append(text) }
                    case "image", "document": texts.append("(image)")
                    case "tool_result": lines.append("[Tool result]: " + truncated(toolResultText(block)))
                    default: break
                    }
                }
                if !texts.isEmpty { lines.append("[User]: " + texts.joined(separator: "\n")) }
            case .assistant(let blocks):
                let text = blocks.compactMap { $0["type"]?.stringValue == "text" ? $0["text"]?.stringValue : nil }.joined(separator: "\n")
                if !text.isEmpty { lines.append("[Assistant]: " + text) }
                let calls = blocks.filter { ["tool_use", "server_tool_use"].contains($0["type"]?.stringValue) }.map {
                    "\($0["name"]?.stringValue ?? "tool")(\($0["input"]?.compactString ?? "{}"))"
                }
                if !calls.isEmpty { lines.append("[Assistant tool calls]: " + calls.joined(separator: "; ")) }
            case .note(let text):
                lines.append("[Context note]: " + truncated(text))
            }
        }
        let text = lines.joined(separator: "\n\n")
        // A thread past the model's window is summarized from its newest part that fits.
        guard let cap, text.count > cap else { return text }
        return "[... earlier conversation omitted]\n\n" + String(text.suffix(cap))
    }

    static func toolResultText(_ block: JSONValue) -> String {
        if let text = block["content"]?.stringValue { return text }
        return (block["content"]?.arrayValue ?? []).map { part in
            part["type"]?.stringValue == "text" ? part["text"]?.stringValue ?? "" : "(\(part["type"]?.stringValue ?? "block"))"
        }.joined(separator: "\n")
    }

    static func truncated(_ text: String) -> String {
        guard text.count > toolResultCharacters else { return text }
        return String(text.prefix(toolResultCharacters)) + "\n[... \(text.count - toolResultCharacters) more characters truncated]"
    }

    // MARK: Prompts

    public static let system = """
        Your job is to summarize context. Given a conversation between a person and an AI agent, write a structured summary \
        that a fresh instance of the agent will pick up from. Do NOT carry on the conversation or answer anything in it. \
        Output ONLY the structured summary.
        """

    static let template = """
        ## Goal
        [What the person wants accomplished, in their terms]

        ## Constraints & Preferences
        - [Requirements, limits and preferences the person stated]

        ## Progress
        ### Done
        - [Completed work]
        ### In Progress
        - [Work underway when the history ends]
        ### Blocked
        - [Anything stuck, and on what]

        ## Key Decisions
        - [Choices made and why]

        ## Next Steps
        1. [What should happen next, in order]

        ## Critical Context
        - [Paths, names, identifiers, values and errors needed to continue]

        ## Deliverables Made
        - [Files, notes and other outputs, with their locations]

        ## Side Effects Done
        - [Actions with effects outside the conversation (commands run, messages sent, things changed) so none is repeated]

        ## User Answers & Approvals
        - [What the person answered or approved, quoted closely]
        """

    static let fresh = """
        The text above is the conversation to summarize. Write a structured summary with exactly these sections, keeping it \
        concise but complete enough that work can continue without the original messages:

        \(template)
        """

    static let update = """
        The text above is new conversation to merge into the previous summary. Write one updated summary with the same sections. \
        KEEP everything from the previous summary unless the new conversation shows it no longer holds; add \
        the new progress, decisions and context; move finished items from In Progress to Done. Never remove a side effect or a \
        user answer.

        \(template)
        """

    static let turnPrefix = """
        The text above is the first part of a single request that is still being worked on; its opening message is kept \
        separately and the newest steps follow after this summary. Summarize only what is needed to carry on, with exactly these \
        sections:

        ## Original Request
        [What the request asks for]

        ## Progress So Far
        - [Steps taken, results, side effects done]

        ## Context Needed to Continue
        - [Paths, values, findings and errors the next steps depend on]
        """

    static func prompt(conversation: String, previousSummary: String?, instruction: String) -> String {
        var text = "<conversation>\n\(conversation)\n</conversation>\n\n"
        if let previousSummary { text += "<previous-summary>\n\(previousSummary)\n</previous-summary>\n\n" }
        return text + instruction
    }

    // MARK: Compacting

    /// Summarizes and replaces the thread's older part on the job's model. Throws, leaving the thread as it was, when there is
    /// nothing to compact or a summary is cut off or empty.
    @discardableResult
    public static func compact(
        _ thread: inout ConversationThread, reason: Reason, client: ModelClient, model: ModelInfo, key: APIKey
    ) async throws -> Record {
        let before = estimate(thread)
        let items = thread.items
        guard let plan = plan(items) else { throw Failure.nothingToCompact }
        // The summarizer's input must itself fit, so it gets at most about three quarters of the window.
        let cap = max(40_000, ((model.maxInputTokens ?? 200_000) - summaryMaxTokens) * 3)

        var replacement: [ConversationThread.Item] = []
        if !plan.history.isEmpty {
            let instruction = plan.previousSummary == nil ? fresh : update
            let summary = try await summarize(
                prompt(conversation: transcript(plan.history, cap: cap), previousSummary: plan.previousSummary, instruction: instruction),
                maxTokens: summaryMaxTokens, client: client, model: model, key: key)
            replacement.append(summaryMessage(summary))
        } else if let previous = plan.previousSummary {
            replacement.append(summaryMessage(previous))
        }
        if let pinned = plan.pinned {
            replacement.append(items[pinned])
            if !plan.turnPrefix.isEmpty {
                let summary = try await summarize(
                    prompt(conversation: transcript(plan.turnPrefix, cap: cap), previousSummary: plan.previousTurnPrefixSummary, instruction: turnPrefix),
                    maxTokens: turnPrefixMaxTokens, client: client, model: model, key: key)
                replacement.append(summaryMessage(summary, opening: turnPrefixOpening))
            } else if let previous = plan.previousTurnPrefixSummary {
                replacement.append(summaryMessage(previous, opening: turnPrefixOpening))
            }
        }

        guard thread.compact(keepingFrom: plan.keepFrom, summarized: Array(items[..<plan.keepFrom]), replacement: replacement) else {
            throw Failure.threadChanged
        }
        let record = Record(reason: reason, tokensBefore: before, tokensAfter: estimate(thread))
        log.info("kind=compaction reason=\(record.reason.rawValue, privacy: .public) tokensBefore=\(record.tokensBefore) tokensAfter=\(record.tokensAfter)")
        return record
    }

    /// One request, low effort, no tools.
    static func summarize(_ prompt: String, maxTokens: Int, client: ModelClient, model: ModelInfo, key: APIKey) async throws -> String {
        var input = ConversationThread()
        input.appendUser(text: prompt)
        let request = ModelRequest(
            model: model, system: system, thread: input, maxTokens: min(maxTokens, model.maxOutputTokens ?? maxTokens), effort: .low,
            thinking: .adaptive(display: nil), requestTimeout: LaneLimits.jobRequestTimeout)
        let response = try await client.send(request, key: key)
        if case .truncated = response.outcome { throw Failure.incompleteSummary }
        let text = response.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw Failure.emptySummary }
        return text
    }
}

extension Lane {
    /// The lanes whose threads `TurnRunner` compacts.
    public var compactsJobThread: Bool {
        self == .job || self == .helpii || self == .routineRun
    }
}
