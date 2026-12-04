/// Finds where complete statements end in a growing program.
///
/// Offsets are UTF-16 units so they line up with what a JavaScript evaluator sees.
public struct StatementScanner: Sendable {
    private var previous: [UInt16] = []
    private var ends: [Int] = []

    public init() {}

    /// Keeps the boundaries of a string this one extends, but rescans the last of them, because a trailing `} e` may
    /// still become `} else`. A boundary can therefore retract.
    public mutating func scan(_ code: String) -> [Int] {
        let units = Array(code.utf16)
        if units == previous { return ends }
        let keep = units.starts(with: previous) ? max(0, ends.count - 1) : 0
        let start = keep > 0 ? ends[keep - 1] : 0
        ends = Array(ends.prefix(keep)) + Self.statementEnds(in: units, from: start)
        previous = units
        return ends
    }

    public static func statementEnds(in code: String, from start: Int = 0) -> [Int] {
        statementEnds(in: Array(code.utf16), from: start)
    }

    private static func statementEnds(in code: [UInt16], from start: Int) -> [Int] {
        var ends: [Int] = []
        var statementStart = start
        var depth = 0
        var index = start
        let count = code.count

        scanning: while index < count {
            let unit = code[index]

            if unit == Code.slash, index + 1 < count, code[index + 1] == Code.slash {
                index = code[index...].firstIndex(of: Code.newline) ?? count
                continue
            }
            if unit == Code.slash, index + 1 < count, code[index + 1] == Code.star {
                index = commentEnd(in: code, from: index + 2) ?? count
                continue
            }
            if unit == Code.singleQuote || unit == Code.doubleQuote || unit == Code.backtick {
                var cursor = index + 1
                while cursor < count, code[cursor] != unit {
                    cursor += code[cursor] == Code.backslash ? 2 : 1
                }
                if cursor >= count { break scanning }  // no closing quote: scanning stops for good
                index = cursor + 1
                continue
            }

            if Code.openers.contains(unit) {
                depth += 1
            } else if Code.closers.contains(unit) {
                depth -= 1
            }

            if depth == 0, unit == Code.semicolon || unit == Code.newline || unit == Code.closeBrace,
                accepts(code, candidate: index, statementStart: statementStart)
            {
                ends.append(index + 1)
                statementStart = index + 1
            }
            index += 1
        }
        return ends
    }

    private static func accepts(_ code: [UInt16], candidate: Int, statementStart: Int) -> Bool {
        var next = candidate + 1
        while next < code.count, code[next] == Code.space || code[next] == Code.tab { next += 1 }
        guard next < code.count else { return false }

        var bodyStart = statementStart
        var bodyEnd = candidate + 1
        while bodyStart < bodyEnd, JSText.isWhitespace(code[bodyStart]) { bodyStart += 1 }
        while bodyEnd > bodyStart, JSText.isWhitespace(code[bodyEnd - 1]) { bodyEnd -= 1 }
        guard bodyEnd > bodyStart else { return false }

        if Code.continuesAfter.contains(code[next]) { return false }

        var trimmedEnd = bodyEnd
        if code[trimmedEnd - 1] == Code.semicolon { trimmedEnd -= 1 }
        while trimmedEnd > bodyStart, JSText.isWhitespace(code[trimmedEnd - 1]) { trimmedEnd -= 1 }
        if trimmedEnd > bodyStart, Code.continuesBefore.contains(code[trimmedEnd - 1]) { return false }

        if code[candidate] == Code.closeBrace, code[next...].starts(with: Code.elseKeyword) { return false }
        return true
    }

    private static func commentEnd(in code: [UInt16], from start: Int) -> Int? {
        var index = start
        while index + 1 < code.count {
            if code[index] == Code.star, code[index + 1] == Code.slash { return index + 2 }
            index += 1
        }
        return nil
    }

    private enum Code {
        static let slash = unit("/")
        static let star = unit("*")
        static let newline = unit("\n")
        static let space = unit(" ")
        static let tab = unit("\t")
        static let backslash = unit("\\")
        static let semicolon = unit(";")
        static let singleQuote = unit("'")
        static let doubleQuote = unit("\"")
        static let backtick = unit("`")
        static let closeBrace = unit("}")
        static let openers = Set("([{".utf16)
        static let closers = Set(")]}".utf16)
        static let continuesAfter = Set(".?:+-*/&|,)]".utf16)  // The character at `next`
        static let continuesBefore = Set("=+-*/&|,([{:?".utf16)  // The end of `body`
        static let elseKeyword = Array("else".utf16)

        private static func unit(_ scalar: Unicode.Scalar) -> UInt16 { UInt16(scalar.value) }
    }
}
