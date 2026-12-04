import Foundation

public enum InkInlineMarker {
    public static let boldOpen: Character = "\u{E001}"
    public static let boldClose: Character = "\u{E002}"
    public static let highlightOpen: Character = "\u{E003}"
    public static let highlightClose: Character = "\u{E004}"
    public static let linkOpen: Character = "\u{E005}"
    public static let linkClose: Character = "\u{E006}"

    /// The zero-width set: these cost no pen time.
    public static let all: Set<Character> = [boldOpen, boldClose, highlightOpen, highlightClose, linkOpen, linkClose]

    public static func strip(_ text: String) -> String {
        guard text.contains(where: { all.contains($0) }) else { return text }
        return String(text.filter { !all.contains($0) })
    }
}

/// One styled run decoded from marker text.
public struct InkInlineRun: Sendable, Equatable {
    public var text: String
    public var isBold: Bool
    public var isHighlighted: Bool
    public var isLink: Bool

    public init(text: String, isBold: Bool = false, isHighlighted: Bool = false, isLink: Bool = false) {
        self.text = text
        self.isBold = isBold
        self.isHighlighted = isHighlighted
        self.isLink = isLink
    }
}

public enum InkInline {
    // Inline patterns.
    private static let linkPattern = #"\[([^\]]+)\]\((https?://[^)\s]+)\)"#
    private static let adjacentLinksPattern = #"(\[[^\]]+\]\(https?://[^)\s]+\))[ \t]*(?=\[[^\]]+\]\(https?://)"#

    private static let linkRegex = try! NSRegularExpression(pattern: linkPattern)
    private static let adjacentLinksRegex = try! NSRegularExpression(pattern: adjacentLinksPattern)

    /// Token leftovers removed from clean text after styles convert.
    private static let strippedTokens = ["**", "__", "~~", "★ ", "==", "`"]

    /// The text a block or item stores. Inline links become link-run markers, bold and highlight become markers, every
    /// other raw token is dropped.
    public static func clean(_ raw: String) -> String {
        var text = extractingInlineLinks(raw).text.inkTrimmedWhitespace
        text = applyingStyles(text)
        for token in strippedTokens {
            text = text.replacingOccurrences(of: token, with: "")
        }
        return text
    }

    /// Rewrites `[label](url)` into marked label runs and reports the first URL. Adjacent links get ` · ` between them.
    public static func extractingInlineLinks(_ raw: String) -> (text: String, firstURL: String?) {
        guard raw.contains("](") else { return (raw, nil) }
        let separated = adjacentLinksRegex.stringByReplacingMatches(
            in: raw, range: raw.inkFullNSRange, withTemplate: "$1 · ")
        let firstURL = linkRegex.firstMatch(in: separated, range: separated.inkFullNSRange)
            .flatMap { Range($0.range(at: 2), in: separated) }
            .map { String(separated[$0]) }
        let template = "\(InkInlineMarker.linkOpen)$1\(InkInlineMarker.linkClose)"
        let replaced = linkRegex.stringByReplacingMatches(
            in: separated, range: separated.inkFullNSRange, withTemplate: template)
        return (replaced, firstURL)
    }

    /// `**x**` and `==x==` become marker pairs.
    public static func applyingStyles(_ text: String) -> String {
        guard text.contains("**") || text.contains("==") else { return text }
        var result = text
        let pairs: [(String, Character, Character)] = [
            ("**", InkInlineMarker.boldOpen, InkInlineMarker.boldClose),
            ("==", InkInlineMarker.highlightOpen, InkInlineMarker.highlightClose),
        ]
        for (token, open, close) in pairs {
            let escaped = NSRegularExpression.escapedPattern(for: token)
            guard let regex = try? NSRegularExpression(pattern: "\(escaped)(.+?)\(escaped)") else { continue }
            result = regex.stringByReplacingMatches(
                in: result, range: result.inkFullNSRange, withTemplate: "\(open)$1\(close)")
        }
        return result
    }

    /// Decodes marker text into runs for rendering.
    public static func runs(in text: String) -> [InkInlineRun] {
        var runs: [InkInlineRun] = []
        var current = ""
        var bold = false, highlight = false, link = false
        func flush() {
            guard !current.isEmpty else { return }
            runs.append(InkInlineRun(text: current, isBold: bold, isHighlighted: highlight, isLink: link))
            current = ""
        }
        for character in text {
            switch character {
            case InkInlineMarker.boldOpen: flush(); bold = true
            case InkInlineMarker.boldClose: flush(); bold = false
            case InkInlineMarker.highlightOpen: flush(); highlight = true
            case InkInlineMarker.highlightClose: flush(); highlight = false
            case InkInlineMarker.linkOpen: flush(); link = true
            case InkInlineMarker.linkClose: flush(); link = false
            default: current.append(character)
            }
        }
        flush()
        return runs
    }

    /// A line that is only `[label](url)` runs yields one link block each.
    public static func linkOnlyLine(_ line: String) -> [(label: String, url: String)]? {
        let trimmed = line.inkTrimmedWhitespace
        guard trimmed.hasPrefix("["), trimmed.contains("](") else { return nil }
        let matches = linkRegex.matches(in: trimmed, range: trimmed.inkFullNSRange)
        guard !matches.isEmpty else { return nil }
        let leftovers = linkRegex.stringByReplacingMatches(in: trimmed, range: trimmed.inkFullNSRange, withTemplate: "")
        let separators = CharacterSet(charactersIn: " \t·•,|-–—")
        guard leftovers.unicodeScalars.allSatisfy({ separators.contains($0) }) else { return nil }
        return matches.compactMap { match in
            guard let label = Range(match.range(at: 1), in: trimmed), let url = Range(match.range(at: 2), in: trimmed) else { return nil }
            return (String(trimmed[label]), String(trimmed[url]))
        }
    }
}

extension String {
    var inkFullNSRange: NSRange { NSRange(startIndex..., in: self) }

    /// `trimmingCharacters(in: .whitespaces)`: the parser's trim. Newlines never occur inside a line.
    public var inkTrimmedWhitespace: String { trimmingCharacters(in: .whitespaces) }
    public var inkTrimmedWhitespaceAndNewlines: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}
