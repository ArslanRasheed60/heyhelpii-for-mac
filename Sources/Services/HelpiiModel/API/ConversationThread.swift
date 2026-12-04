import Foundation

/// Builders for the content blocks a request sends. The response side keeps the API's own blocks as JSON.
public enum ContentBlock {
    public static func text(_ text: String) -> JSONValue {
        ["type": "text", "text": .string(text)]
    }

    public static func image(base64 data: String, mediaType: String = "image/jpeg") -> JSONValue {
        ["type": "image", "source": ["type": "base64", "media_type": .string(mediaType), "data": .string(data)]]
    }

    public static func toolResult(id: String, content: String, isError: Bool = false) -> JSONValue {
        var fields: [String: JSONValue] = ["type": "tool_result", "tool_use_id": .string(id), "content": .string(content)]
        if isError { fields["is_error"] = true }
        return .object(fields)
    }

    /// A result carrying images or other blocks, such as a fresh screenshot from `capture_screen`.
    public static func toolResult(id: String, blocks: [JSONValue], isError: Bool = false) -> JSONValue {
        var fields: [String: JSONValue] = ["type": "tool_result", "tool_use_id": .string(id), "content": .array(blocks)]
        if isError { fields["is_error"] = true }
        return .object(fields)
    }
}

/// A conversation that only grows. Nothing is edited or removed, which keeps the prompt cache and thinking blocks
/// valid. Notes keep their place in the sequence and are rendered as `role: "system"` messages where the API allows
/// them, or as text blocks on a model that rejects that role.
public struct ConversationThread: Sendable, Equatable, Codable {
    public enum Item: Sendable, Equatable, Codable {
        case user([JSONValue])
        case assistant([JSONValue])
        case note(String)
        /// Screenshots of a voice turn. They render as part of the user message that follows.
        case screens([JSONValue])
    }

    public private(set) var items: [Item]
    /// How many times a job turn compacted this thread (`JobCompaction`). The job lane reads it to re-send standing context.
    public private(set) var compactions: Int

    public init(items: [Item] = [], compactions: Int = 0) {
        self.items = items
        self.compactions = compactions
    }

    private enum CodingKeys: String, CodingKey { case items, compactions }

    /// Threads saved before compaction existed have no count.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        items = try container.decode([Item].self, forKey: .items)
        compactions = try container.decodeIfPresent(Int.self, forKey: .compactions) ?? 0
    }

    public mutating func appendUser(text: String, attachments: [JSONValue] = []) {
        appendUser(attachments + [ContentBlock.text(text)])
    }

    public mutating func appendUser(_ blocks: [JSONValue]) {
        guard !blocks.isEmpty else { return }
        items.append(.user(blocks))
    }

    public mutating func appendScreens(_ blocks: [JSONValue]) {
        guard !blocks.isEmpty else { return }
        items.append(.screens(blocks))
    }

    public mutating func appendAssistant(_ blocks: [JSONValue]) {
        items.append(.assistant(blocks))
    }

    /// All results of one step go back in one message. Splitting them discourages parallel calls.
    public mutating func appendToolResults(_ blocks: [JSONValue]) {
        appendUser(blocks)
    }

    public mutating func appendNote(_ note: ContextNote) {
        appendNote(note.text)
    }

    public mutating func appendNote(_ text: String) {
        guard !text.isEmpty else { return }
        items.append(.note(text))
    }

    /// A standing note that replaces its earlier self: appended only when the newest note with this prefix says
    /// something else. The thread only grows, so an unchanged roster is not repeated on every turn.
    public mutating func appendNoteIfChanged(_ note: ContextNote) {
        let latest = items.reversed().lazy.compactMap { item -> String? in
            if case .note(let text) = item, text.hasPrefix(note.prefix) { return text }
            return nil
        }.first
        if latest != note.text { appendNote(note) }
    }

    /// Tool calls in the last assistant turn with no result yet.
    public var unresolvedToolUseIDs: [String] {
        var unresolved: [String] = []
        for item in items {
            switch item {
            case .assistant(let blocks):
                unresolved = blocks.compactMap { $0["type"]?.stringValue == "tool_use" ? $0["id"]?.stringValue : nil }
            case .user(let blocks):
                let answered = Set(blocks.compactMap { $0["type"]?.stringValue == "tool_result" ? $0["tool_use_id"]?.stringValue : nil })
                unresolved.removeAll { answered.contains($0) }
            case .note, .screens:
                break
            }
        }
        return unresolved
    }

    /// A cancelled or failed turn still owes results, or the next request is a 400.
    public mutating func closeUnresolvedToolCalls(result: JSONValue) {
        let open = unresolvedToolUseIDs
        guard !open.isEmpty else { return }
        appendToolResults(open.map { ContentBlock.toolResult(id: $0, content: result.compactString, isError: true) })
    }

    /// The `messages` array. A rendering is a prefix of every later rendering as long as turns alternate normally.
    ///
    /// `keepsPastScreens` is `HelpiiOneBrainKeepsScreensInHistory`, default true. Turned off, earlier screenshots
    /// become a placeholder. That edits past turns, so their thinking blocks are left out too: the API rejects thinking
    /// replayed over an edited history.
    ///
    /// `resultImagesKept` keeps only that many screenshots in tool results, newest first; the rest become
    /// `resultImagePlaceholder`. Replacing a screenshot edits an earlier turn, and a thinking block is bound to the
    /// history it was written after: replayed over a changed history the API rejects it (400) or drops it. So a block
    /// is left out exactly when a screenshot before it has been replaced since it was written
    /// (`assistantItemsWithChangedPrefix`); every other block goes back unchanged. Every request of the thread must
    /// pass the same value, or the renders disagree.
    public func rendered(systemRoleSupported: Bool = true, keepsPastScreens: Bool = true, resultImagesKept: Int? = nil) -> [JSONValue] {
        let items = resultImagesKept.map { Self.pruningOldResultImages(self.items, keep: $0, chunk: Self.resultImagePruneChunk) } ?? self.items
        let changedPrefix = resultImagesKept.map { Self.assistantItemsWithChangedPrefix(self.items, keep: $0, chunk: Self.resultImagePruneChunk) } ?? []
        var messages: [RenderedMessage] = []
        var held: [String] = []
        let latestScreens = items.lastIndex { if case .screens = $0 { return true } else { return false } }

        func canPlaceNote() -> Bool {
            guard let last = messages.last else { return false }
            if last.role == .user { return true }
            // The API also allows a system message after an assistant turn ending in server tool use (pause_turn).
            return last.role == .assistant && last.blocks.last?["type"]?.stringValue == "server_tool_use"
        }

        func flushHeld() {
            guard !held.isEmpty, canPlaceNote() else { return }
            messages.append(RenderedMessage(role: .system, blocks: [], note: held.joined(separator: "\n\n")))
            held.removeAll()
        }

        func appendUserBlocks(_ blocks: [JSONValue]) {
            // A note may not sit before a user message, so it moves after this one. Only a turn that got no answer
            // reaches this with notes held behind a user message.
            if messages.last?.role == .user {
                messages[messages.count - 1].blocks += blocks
            } else {
                messages.append(RenderedMessage(role: .user, blocks: blocks))
            }
        }

        for (index, item) in items.enumerated() {
            switch item {
            case .note(let text):
                held.append(text)
            case .assistant(let blocks):
                flushHeld()
                let isPast = latestScreens.map { index < $0 } ?? false
                let dropsThinking = (!keepsPastScreens && isPast) || changedPrefix.contains(index)
                let kept = dropsThinking ? blocks.filter { !Self.isThinking($0) } : blocks
                if messages.last?.role == .assistant {
                    messages[messages.count - 1].blocks += kept
                } else {
                    messages.append(RenderedMessage(role: .assistant, blocks: kept))
                }
            case .user(let blocks):
                appendUserBlocks(blocks)
            case .screens(let blocks):
                if keepsPastScreens || index == latestScreens {
                    appendUserBlocks(blocks)
                } else {
                    appendUserBlocks([ContentBlock.text("(an earlier screenshot, no longer kept)")])
                }
            }
        }
        flushHeld()

        return systemRoleSupported ? messages.map(\.json) : Self.foldingNotesIntoUserText(messages)
    }

    public static let resultImagePlaceholder = "(an earlier screenshot, no longer kept)"
    /// Old screenshots leave in multiples of this, so the edited point of the thread, and with it the prompt cache's prefix, moves
    /// every few steps rather than on each one.
    public static let resultImagePruneChunk = 4

    /// How many of `images` tool-result screenshots, oldest first, are replaced when `keep` stay: whole chunks only.
    static func replacedCount(images: Int, keep: Int, chunk: Int) -> Int {
        let removable = max(0, images - max(0, keep))
        return removable - removable % max(1, chunk)
    }

    /// The screenshots inside one item's tool results.
    static func resultImageCount(in item: Item) -> Int {
        guard case .user(let blocks) = item else { return 0 }
        return blocks.reduce(0) { count, block in
            guard block["type"]?.stringValue == "tool_result", let content = block["content"]?.arrayValue else { return count }
            return count + content.filter { $0["type"]?.stringValue == "image" }.count
        }
    }

    /// Assistant items whose thinking was written over a history that has changed since. An assistant item was produced by a request
    /// that rendered every item before it with the same rule, so it saw `replacedCount(images before it)` screenshots replaced; now
    /// `min(replacedCount(all images), images before it)` of those are. Where the two differ, its thinking no longer matches.
    static func assistantItemsWithChangedPrefix(_ items: [Item], keep: Int, chunk: Int) -> Set<Int> {
        let total = items.reduce(0) { $0 + resultImageCount(in: $1) }
        let replacedNow = replacedCount(images: total, keep: keep, chunk: chunk)
        guard replacedNow > 0 else { return [] }
        var before = 0
        var changed: Set<Int> = []
        for (index, item) in items.enumerated() {
            if case .assistant = item, min(replacedNow, before) != replacedCount(images: before, keep: keep, chunk: chunk) { changed.insert(index) }
            before += resultImageCount(in: item)
        }
        return changed
    }

    /// Images inside tool results, oldest first: all but the newest `keep` become the placeholder, `chunk` at a time.
    static func pruningOldResultImages(_ items: [Item], keep: Int, chunk: Int) -> [Item] {
        var positions: [(item: Int, block: Int, inner: Int)] = []
        for (itemIndex, item) in items.enumerated() {
            guard case .user(let blocks) = item else { continue }
            for (blockIndex, block) in blocks.enumerated() where block["type"]?.stringValue == "tool_result" {
                guard let content = block["content"]?.arrayValue else { continue }
                for (innerIndex, inner) in content.enumerated() where inner["type"]?.stringValue == "image" {
                    positions.append((itemIndex, blockIndex, innerIndex))
                }
            }
        }
        let removing = replacedCount(images: positions.count, keep: keep, chunk: chunk)
        guard removing > 0 else { return items }
        var result = items
        for position in positions.prefix(removing) {
            guard case .user(var blocks) = result[position.item], case .object(var fields) = blocks[position.block],
                var content = fields["content"]?.arrayValue
            else { continue }
            content[position.inner] = ContentBlock.text(resultImagePlaceholder)
            fields["content"] = .array(content)
            blocks[position.block] = .object(fields)
            result[position.item] = .user(blocks)
        }
        return result
    }

    private static func isThinking(_ block: JSONValue) -> Bool {
        let type = block["type"]?.stringValue
        return type == "thinking" || type == "redacted_thinking"
    }

    private static func foldingNotesIntoUserText(_ messages: [RenderedMessage]) -> [JSONValue] {
        var result: [RenderedMessage] = []
        for message in messages {
            if message.role == .system, let note = message.note {
                // No text block may follow in an assistant turn, so a note after paused server tool use waits for nothing:
                // the only placeable spot left is a user message.
                let block = ContentBlock.text("<system-reminder>\n\(note)\n</system-reminder>")
                if let index = result.lastIndex(where: { $0.role == .user }) { result[index].blocks.append(block) }
            } else {
                result.append(message)
            }
        }
        return result.map(\.json)
    }
}

private struct RenderedMessage {
    enum Role: String {
        case user, assistant, system
    }

    var role: Role
    var blocks: [JSONValue]
    var note: String?

    var json: JSONValue {
        if role == .system { return ["role": "system", "content": .string(note ?? "")] }
        return ["role": .string(role.rawValue), "content": .array(blocks)]
    }
}

extension ConversationThread {
    /// Replaces the items before `index` with one note. Applied only when the first `index` items are still the ones
    /// summarized: a result that came back after the thread moved on is dropped.
    @discardableResult
    public mutating func fold(keepingFrom index: Int, summarized: [Item], summary: String) -> Bool {
        guard index > 0, index <= items.count, Array(items[..<index]) == summarized else { return false }
        items = [.note(ThreadFolding.notePrefix + "\n" + summary)] + items[index...]
        return true
    }
}

extension ConversationThread {
    /// Replaces the items before `index` with `replacement` (`JobCompaction`). Applied only when the thread still starts with the
    /// items the summary was made from; a thread that changed meanwhile is left alone.
    @discardableResult
    mutating func compact(keepingFrom index: Int, summarized: [Item], replacement: [Item]) -> Bool {
        guard index > 0, index <= items.count, Array(items[..<index]) == summarized else { return false }
        items = replacement + items[index...]
        compactions += 1
        return true
    }
}
