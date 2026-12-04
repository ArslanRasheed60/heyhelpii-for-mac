import Foundation

/// Finds files a shell command touched or a tool output names.
public enum ArtifactDiscovery {
    private static let creators = [
        JobText.regex("(?:>|>>)\\s*(/[^\\s;&|]+)"),
        JobText.regex("\\b(?:touch|mkdir)\\s+(?:-[^\\s]+\\s+)*(/[^\\s;&|]+)"),
        JobText.regex("\\b(?:mv|cp)\\s+(?:-[^\\s]+\\s+)*[^\\s;&|]+\\s+(/[^\\s;&|]+)"),
    ]
    private static let mentioned = JobText.regex("(?:\"(/[^\"<>]+\\.[A-Za-z0-9]+)\")|(?:'(/[^'<>]+\\.[A-Za-z0-9]+)')|(?:`(/[^`<>]+\\.[A-Za-z0-9]+)`)|(/[^\\s\"'`<>]+\\.[A-Za-z0-9]+)")
    /// Dot matches line separators.
    private static let forLoop = JobText.regex("for\\s+([A-Za-z_][A-Za-z0-9_]*)\\s+in\\s+([^;]+);\\s*do\\s+(.+?);\\s*done", options: .dotMatchesLineSeparators)
    private static let removerLine = JobText.regex("(?:^|[;&|]\\s*)(?:rm|trash)\\s+(?:-[^\\s]+\\s+)*(.+?)(?:\\s*(?:&&|\\|\\||;).*)?$")

    public static let displayExtensions: Set<String> = [
        "pdf", "html", "htm", "csv", "tsv", "xlsx", "xls", "numbers", "png", "jpg", "jpeg", "gif", "tiff", "heic", "webp", "svg",
        "mp4", "mov", "m4v", "webm", "mp3", "wav", "m4a", "aac", "flac", "key", "pages", "rtf", "doc", "docx", "ppt", "pptx", "md", "markdown",
    ]

    public static func isDisplayable(path: String) -> Bool {
        displayExtensions.contains((path as NSString).pathExtension.lowercased())
    }

    /// What a command's words do to a path: the creator regexes' targets are `auto` (changed when the file was there before, else
    /// created), rm/trash targets are `deleted`.
    public enum Use: Equatable, Sendable { case auto, deleted }

    /// (exact): `$HOME` and every `~` become the home directory, `\"` becomes `"`, then all `"` and `'` go.
    public static func normalize(_ text: String, home: String) -> String {
        text.replacingOccurrences(of: "$HOME", with: home).replacingOccurrences(of: "~", with: home)
            .replacingOccurrences(of: "\\\"", with: "\"").replacingOccurrences(of: "\"", with: "").replacingOccurrences(of: "'", with: "")
    }

    /// (exact): each `for` loop's body parsed once per item (`$v`, then `${v}`), results first; then the creator
    /// regexes on the whole text; then, line by line, the rm/trash regex. Every capture goes through the tokeniser.
    public static func parse(_ command: String, home: String) -> [(path: String, use: Use)] {
        let text = normalize(command, home: home)
        var found: [(path: String, use: Use)] = []
        let whole = NSRange(text.startIndex..., in: text)
        for match in forLoop.matches(in: text, range: whole) {
            guard let name = Range(match.range(at: 1), in: text), let list = Range(match.range(at: 2), in: text),
                  let body = Range(match.range(at: 3), in: text) else { continue }
            let variable = String(text[name])
            for item in text[list].split(whereSeparator: \.isWhitespace) {
                let expanded = String(text[body]).replacingOccurrences(of: "$\(variable)", with: String(item)).replacingOccurrences(of: "${\(variable)}", with: String(item))
                found += parse(expanded, home: home)
            }
        }
        for regex in creators {
            for capture in captures(regex, in: text) { found += tokens(capture).map { ($0, .auto) } }
        }
        for line in text.components(separatedBy: .newlines) {
            for capture in captures(removerLine, in: line) { found += tokens(capture).map { ($0, .deleted) } }
        }
        return found
    }

    /// (exact): trimmed, quotes, brackets and backticks trimmed off the ends, `\ ` a space, split on whitespace, only
    /// tokens starting with `/`, each brace-expanded.
    static func tokens(_ capture: String) -> [String] {
        let trimmed = capture.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "\"'`()"))
        return trimmed.replacingOccurrences(of: "\\ ", with: " ")
            .split(whereSeparator: \.isWhitespace).map(String.init)
            .filter { $0.hasPrefix("/") }
            .flatMap(braceExpanded)
    }

    /// (exact): quotes, backticks and commas trimmed; the first `{…}` expanded on its commas.
    static func braceExpanded(_ token: String) -> [String] {
        let token = token.trimmingCharacters(in: CharacterSet(charactersIn: "\"'`,"))
        guard let open = token.firstIndex(of: "{"), let close = token[open...].firstIndex(of: "}") else { return [token] }
        let parts = token[token.index(after: open)..<close].split(separator: ",", omittingEmptySubsequences: true)
        guard !parts.isEmpty else { return [token] }
        let prefix = token[..<open], suffix = token[token.index(after: close)...]
        return parts.map { String(prefix) + String($0) + String(suffix) }
    }

    private static func captures(_ regex: NSRegularExpression, in text: String) -> [String] {
        regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { match in
            for index in 1..<match.numberOfRanges {
                if let range = Range(match.range(at: index), in: text) { return String(text[range]) }
            }
            return nil
        }
    }

    private static func unique(_ values: [String]) -> [String] {
        var seen = Set<String>()
        return values.filter { seen.insert($0).inserted }
    }

    /// Paths the command writes (creator regexes), in order, once each.
    public static func writtenPaths(command: String, home: String) -> [String] {
        unique(parse(command, home: home).filter { $0.use == .auto }.map(\.path))
    }

    /// Paths the command removes (rm/trash), in order, once each.
    public static func removedPaths(command: String, home: String) -> [String] {
        unique(parse(command, home: home).filter { $0.use == .deleted }.map(\.path))
    }

    /// Absolute paths with an extension named in tool output or a reply.
    public static func mentionedPaths(in text: String) -> [String] {
        unique(captures(mentioned, in: text))
    }
}
