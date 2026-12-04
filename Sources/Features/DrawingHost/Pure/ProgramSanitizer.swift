import Foundation

public enum ProgramSanitizer {
    private static let linkPattern = try! NSRegularExpression(
        pattern: #"\(?\[[^\]\n]{1,200}\]\(https?://[^\s)]{1,2000}\)\)?"#)
    private static let codeCharacters = CharacterSet(charactersIn: "(){}[]=;`")

    /// Inside a literal the engine's `linkedText` consumes `[label](url)` and the mark keeps its link.
    public static func stripLinks(_ code: String) -> String {
        guard code.contains("](http") else { return code }
        var text = code as NSString
        let literals = stringLiteralRanges(code)
        let matches = linkPattern.matches(in: code, range: NSRange(location: 0, length: text.length))
        for match in matches.reversed() where !literals.contains(where: { NSLocationInRange(match.range.location, $0) }) {
            text = text.replacingCharacters(in: match.range, with: "") as NSString
        }
        return text as String
    }

    /// Over UTF-16: skips `//` (unless after a colon, so `http://` is no comment) and `/* */`, then records each quote
    /// or backtick literal. A backslash skips one unit; a newline ends a quote but not a backtick.
    static func stringLiteralRanges(_ code: String) -> [NSRange] {
        let units = Array(code.utf16)
        let (slash, star, back, newline, colon): (UInt16, UInt16, UInt16, UInt16, UInt16) = (0x2F, 0x2A, 0x5C, 0x0A, 0x3A)
        let (single, double, tick): (UInt16, UInt16, UInt16) = (0x27, 0x22, 0x60)
        var ranges: [NSRange] = []
        var i = 0
        while i < units.count {
            let unit = units[i]
            if unit == slash, i + 1 < units.count, units[i + 1] == slash, i == 0 || units[i - 1] != colon {
                while i < units.count, units[i] != newline { i += 1 }
            } else if unit == slash, i + 1 < units.count, units[i + 1] == star {
                i += 2
                while i + 1 < units.count, !(units[i] == star && units[i + 1] == slash) { i += 1 }
                i += 2
            } else if unit == single || unit == double || unit == tick {
                let start = i
                i += 1
                while i < units.count, units[i] != unit, unit == tick || units[i] != newline {
                    i += units[i] == back ? 2 : 1
                }
                i = min(i + 1, units.count)
                ranges.append(NSRange(location: start, length: i - start))
            } else {
                i += 1
            }
        }
        return ranges
    }

    /// Drops leading blank and prose lines; the first code line starts the program. All dropped gives empty.
    public static func stripLeadingProse(_ code: String) -> String {
        var rest = Substring(code)
        while !rest.isEmpty {
            let lineEnd = rest.firstIndex(of: "\n") ?? rest.endIndex
            let trimmed = rest[..<lineEnd].trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty, isCodeLine(trimmed) { return String(rest) }
            rest = lineEnd == rest.endIndex ? "" : rest[rest.index(after: lineEnd)...]
        }
        return ""
    }

    private static func isCodeLine(_ trimmed: String) -> Bool {
        trimmed.hasPrefix("//") || trimmed.hasPrefix("/*") || trimmed.rangeOfCharacter(from: codeCharacters) != nil
    }

    public static func sanitize(_ code: String) -> String { stripLeadingProse(stripLinks(code)) }
}
