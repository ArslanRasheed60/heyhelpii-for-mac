import Foundation

public enum ThreadFolding {
    /// Nothing below the floor; the first fold at 75,000 input tokens, later ones 45,000 past the last fold.
    public static func shouldFold(inputTokens: Int, lastFoldAt: Int, floor: Int = 0) -> Bool {
        if inputTokens < floor { return false }
        if lastFoldAt < 1 { return inputTokens > 74_999 }
        return inputTokens - lastFoldAt > 44_999
    }

    /// Turns kept whole after a fold.
    public static let keptTurns = 4
    public static let notePrefix = "[Earlier in this conversation, summarized]"

    /// The first item to keep: the start of the `keptTurns`-th newest turn, where a turn starts at a user message that is not only
    /// tool results (with the screens just before it). Nil when there is too little to fold.
    public static func keepFromIndex(_ items: [ConversationThread.Item], keptTurns: Int = keptTurns) -> Int? {
        var starts: [Int] = []
        for (index, item) in items.enumerated() {
            guard case .user(let blocks) = item, blocks.contains(where: { $0["type"]?.stringValue != "tool_result" }) else { continue }
            var start = index
            if start > 0, case .screens = items[start - 1] { start -= 1 }
            starts.append(start)
        }
        guard starts.count > keptTurns else { return nil }
        let index = starts[starts.count - keptTurns]
        return index > 1 ? index : nil
    }

    /// Plain text of the items to fold, for the summary request. Images and thinking are left out; tool calls keep their name and input.
    public static func transcript(_ items: ArraySlice<ConversationThread.Item>, cap: Int = 120_000) -> String {
        var lines: [String] = []
        for item in items {
            switch item {
            case .user(let blocks):
                for block in blocks {
                    if let text = block["text"]?.stringValue { lines.append("User: \(text)") }
                    if block["type"]?.stringValue == "tool_result" {
                        let content = block["content"]?.stringValue ?? block["content"]?.compactString ?? ""
                        lines.append("Tool result: \(content.prefix(2_000))")
                    }
                }
            case .assistant(let blocks):
                for block in blocks {
                    if block["type"]?.stringValue == "text", let text = block["text"]?.stringValue { lines.append("Assistant: \(text)") }
                    if block["type"]?.stringValue == "tool_use" {
                        lines.append("Assistant called \(block["name"]?.stringValue ?? "a tool"): \((block["input"]?.compactString ?? "").prefix(1_000))")
                    }
                }
            case .note(let text):
                lines.append("Note: \(text.prefix(4_000))")
            case .screens:
                lines.append("(screenshots)")
            }
        }
        let text = lines.joined(separator: "\n")
        return text.count > cap ? String(text.suffix(cap)) : text
    }
}
