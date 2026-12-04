import Foundation

/// The debug report of a drawing. `first` and `end` use release time plus the natural estimate, not ink.
public struct DrawingTimeline: Sendable, Equatable, Codable {
    public struct Line: Sendable, Equatable, Codable {
        public var k: Int
        public var text: String
        /// The bridge's recorded values. `nil` means never heard or no length known.
        public var start: Double?
        public var length: Double?
    }

    public enum StatementState: String, Sendable, Equatable, Codable {
        case waiting, drawing, done
    }

    public struct Statement: Sendable, Equatable, Codable {
        public var label: String
        public var line: Int
        public var state: StatementState
        public var first: Double?
        public var end: Double?
        public var drawnMarks: Int
        public var marks: Int
    }

    public var lines: [Line]
    public var statements: [Statement]
    public var frames: [Double]?
}

/// The debug subtitle while a line is heard.
public struct SubtitleCaption: Sendable, Equatable, Codable {
    public struct Chip: Sendable, Equatable, Codable {
        public var label: String
        public var state: DrawingTimeline.StatementState
        public var late: Bool
    }

    public var header: String
    public var text: String
    public var chips: [Chip]
}

/// A top-level statement that drew something, with its label for the report.
struct StatementRecord: Sendable, Equatable {
    var label: String
    var firstMark: Int
    var endMark: Int
    var line: Int
}

/// `drawn[i]`: release time and the natural estimate. Only the timeline, subtitles and buttons read this.
struct DrawnEntry: Sendable, Equatable {
    var time: Double
    var pen: Double
}

enum StatementLabel {
    private static let maxQuoted = 34
    private static let maxPlain = 24
    private static let call = try? NSRegularExpression(
        pattern: #"^\s*(?:const\s+[A-Za-z0-9_]+\s*=\s*)?([A-Za-z_$][A-Za-z0-9_$]*)\s*\("#)
    private static let quoted = try? NSRegularExpression(pattern: #""([^"]+)"|'([^']+)'"#)
    private static let forLoop = try? NSRegularExpression(pattern: #"^\s*for\b"#)

    /// `for loop`, or the call's name with its first quoted text, or the first few characters.
    static func short(_ text: String) -> String {
        let whole = NSRange(text.startIndex..., in: text)
        if forLoop?.firstMatch(in: text, range: whole) != nil { return "for loop" }

        let name = call?.firstMatch(in: text, range: whole).flatMap { Range($0.range(at: 1), in: text) }.map { String(text[$0]) }

        var words: String?
        if let match = quoted?.firstMatch(in: text, range: whole) {
            let group = Range(match.range(at: 1), in: text) ?? Range(match.range(at: 2), in: text)
            if let group {
                let found = String(text[group])
                words = found.utf16.count > maxQuoted ? JSText.prefix(found, utf16: maxQuoted - 1) + "…" : found
            }
        }

        if let name { return words.map { "\(name) \"\($0)\"" } ?? name }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return JSText.prefix(trimmed, utf16: maxPlain)
    }

    /// Drops leading whitespace and semicolons before a statement's text.
    static func withoutLeadIn(_ text: String) -> String {
        var units = Substring(text).utf16
        while let first = units.first, JSText.isWhitespace(first) || first == 0x3B {
            units = units.dropFirst()
        }
        return String(Substring(units))
    }
}

func formattedSeconds(_ seconds: Double) -> String {
    String(format: "%.1f", JSNumeric.fixed(seconds, places: 1))
}
