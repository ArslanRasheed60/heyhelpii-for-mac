import Foundation

/// What the chat shows of a stored assistant message. A last line that is only an action note, `(Drew …)` or `(called
/// a, b)`, is taken off, and every pointing tag the model wrote for the app, `[POINT:…]`, `[TYPE…]`, `[TARGET…]`,
/// `[HOVER…]` or `[CLICK…]`, is removed before the text is trimmed.
public enum ChatHistoryDisplay {
    public static let tagPattern = #"\[(?:POINT|TYPE|TARGET|HOVER|CLICK)[^\]]*\]"#
    private static let tags = try? NSRegularExpression(pattern: tagPattern, options: [])

    /// The shown text and, when the last line was an action note, what stood between its brackets.
    public static func clean(_ text: String) -> (text: String, actionNote: String?) {
        var lines = text.components(separatedBy: "\n")
        var note: String?
        if let last = lines.last?.trimmingCharacters(in: .whitespaces), last.hasPrefix("("), last.hasSuffix(")"),
           last.hasPrefix("(Drew ") || last.hasPrefix("(called ") {
            note = String(last.dropFirst().dropLast())
            lines.removeLast()
        }
        var shown = lines.joined(separator: "\n")
        if let tags {
            shown = tags.stringByReplacingMatches(in: shown, options: [], range: NSRange(location: 0, length: (shown as NSString).length), withTemplate: "")
        }
        return (shown.trimmingCharacters(in: .whitespacesAndNewlines), note)
    }

    public static func text(_ text: String) -> String { clean(text).text }
}
