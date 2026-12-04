import Foundation

/// String helpers shared by the job domain.
enum JobText {
    static func trimmed(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func capped(_ text: String, _ limit: Int) -> String {
        String(text.prefix(limit))
    }

    /// nil when `text` is nil or empty after trimming.
    static func nonEmpty(_ text: String?) -> String? {
        guard let text else { return nil }
        let value = trimmed(text)
        return value.isEmpty ? nil : value
    }

    /// Collapse whitespace to single spaces; when over `limit`, keep `limit - 1` characters, trim and add an ellipsis.
    static func collapsed(_ text: String, limit: Int) -> String {
        let collapsed = trimmed(text.split(whereSeparator: \.isWhitespace).joined(separator: " "))
        guard collapsed.count > limit else { return collapsed }
        let cut = String(collapsed.prefix(max(0, limit - 1)))
        return cut.trimmingCharacters(in: .whitespaces) + "…"
    }

    static func regex(_ pattern: String, options: NSRegularExpression.Options = []) -> NSRegularExpression {
        // Patterns are compile-time literals in this package.
        // swiftlint:disable:next force_try
        try! NSRegularExpression(pattern: pattern, options: options)
    }

    static func replacing(_ regex: NSRegularExpression, in text: String, with template: String) -> String {
        regex.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: template)
    }

    static func matches(_ regex: NSRegularExpression, _ text: String) -> Bool {
        regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }

    static func jsonObject(_ text: String) -> Any? {
        guard let data = text.data(using: .utf8) else { return nil }
        return try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
    }

    /// Standardized path without touching the file system.
    static func standardized(_ path: String) -> String {
        (path as NSString).standardizingPath
    }

    static func parent(_ path: String) -> String {
        (path as NSString).deletingLastPathComponent
    }

    static func last(_ path: String) -> String {
        (path as NSString).lastPathComponent
    }

    static func join(_ base: String, _ component: String) -> String {
        (base as NSString).appendingPathComponent(component)
    }
}
