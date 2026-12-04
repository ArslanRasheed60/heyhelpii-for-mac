import Foundation

/// Finds where complete statements end. The default follows. The drawing engine has its own copy of the rule, and the
/// app can pass that one in so both agree on one implementation.
public protocol StatementBoundaryScanning: Sendable {
    /// Offsets in UTF-16 units, each just past a complete statement.
    mutating func statementEnds(in code: String) -> [Int]
}

/// A statement needs one more non-blank character after its terminator before it counts as complete.
public struct ProgramStatementScanner: StatementBoundaryScanning {
    public init() {}

    public mutating func statementEnds(in code: String) -> [Int] {
        Self.ends(in: Array(code.utf16))
    }

    private static let continuesAfter = Set(".?:+-*/&|,)]".utf16)
    private static let continuesBefore = Set("=+-*/&|,([{:?".utf16)
    private static let elseKeyword = Array("else".utf16)

    private static func unit(_ character: Unicode.Scalar) -> UInt16 { UInt16(character.value) }

    static func ends(in code: [UInt16]) -> [Int] {
        var ends: [Int] = []
        var statementStart = 0
        var depth = 0
        var index = 0
        let quotes: Set<UInt16> = [unit("'"), unit("\""), unit("`")]
        let openers = Set("([{".utf16)
        let closers = Set(")]}".utf16)

        while index < code.count {
            let current = code[index]
            if current == unit("/"), index + 1 < code.count, code[index + 1] == unit("/") {
                index = code[index...].firstIndex(of: unit("\n")) ?? code.count
                continue
            }
            if current == unit("/"), index + 1 < code.count, code[index + 1] == unit("*") {
                index = commentEnd(in: code, from: index + 2) ?? code.count
                continue
            }
            if quotes.contains(current) {
                var cursor = index + 1
                while cursor < code.count, code[cursor] != current {
                    cursor += code[cursor] == unit("\\") ? 2 : 1
                }
                if cursor >= code.count { return ends }  // no closing quote: scanning stops for good
                index = cursor + 1
                continue
            }
            if openers.contains(current) { depth += 1 }
            if closers.contains(current) { depth -= 1 }
            if depth == 0, current == unit(";") || current == unit("\n") || current == unit("}"),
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
        while next < code.count, code[next] == unit(" ") || code[next] == unit("\t") { next += 1 }
        guard next < code.count else { return false }

        var start = statementStart
        var end = candidate + 1
        while start < end, isSpace(code[start]) { start += 1 }
        while end > start, isSpace(code[end - 1]) { end -= 1 }
        guard end > start else { return false }

        if continuesAfter.contains(code[next]) { return false }

        var last = end
        if code[last - 1] == unit(";") { last -= 1 }
        while last > start, isSpace(code[last - 1]) { last -= 1 }
        if last > start, continuesBefore.contains(code[last - 1]) { return false }

        if code[candidate] == unit("}"), code[next...].starts(with: elseKeyword) { return false }
        return true
    }

    private static func isSpace(_ value: UInt16) -> Bool {
        value == 32 || value == 9 || value == 10 || value == 13 || value == 0xA0 || value == 0xFEFF || (0x2000...0x200A).contains(value) || value == 0x2028 || value == 0x2029
    }

    private static func commentEnd(in code: [UInt16], from start: Int) -> Int? {
        var index = start
        while index + 1 < code.count {
            if code[index] == unit("*"), code[index + 1] == unit("/") { return index + 2 }
            index += 1
        }
        return nil
    }
}

/// Pulls the drawing program out of the model's streamed text. From the host's extraction: each fence becomes a piece
/// ended by `\n;` so its last statement completes at once, any language tag is ignored, and text outside fences counts
/// only if it contains `say(`.
public enum ProgramExtractor {
    private static let fence = "```"
    private static let pieceTerminator = "\n;"

    /// The whole program so far. Nil while nothing has arrived. When done with no program, the empty string, which is
    /// the "no drawing program" outcome.
    public static func program(in text: String, done: Bool) -> String? {
        let unescaped = text.replacingOccurrences(of: "\\`", with: "`")
        var pieces: [String] = []
        var sawFence = false
        var rest = Substring(unescaped)

        while let open = rest.range(of: fence) {
            acceptProse(rest[..<open.lowerBound], terminated: true, done: done, into: &pieces)
            let afterOpen = rest[open.upperBound...]
            guard let newline = afterOpen.firstIndex(of: "\n") else {
                rest = rest[rest.endIndex...]
                break
            }
            sawFence = true
            let body = afterOpen[afterOpen.index(after: newline)...]
            guard let close = body.range(of: fence) else {
                pieces.append(body.trimmingCharacters(in: .newlines))
                rest = rest[rest.endIndex...]
                break
            }
            let code = body[..<close.lowerBound].trimmingCharacters(in: .newlines)
            if !code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                pieces.append(code + pieceTerminator)
            }
            rest = body[close.upperBound...]
        }
        acceptProse(rest, terminated: false, done: done, into: &pieces)

        let joined = pieces.joined(separator: "\n")
        guard done else { return joined.isEmpty ? nil : joined }
        if joined.isEmpty, !sawFence { return unfencedProgram(in: unescaped) }
        return joined.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func acceptProse(_ chunk: Substring, terminated: Bool, done: Bool, into pieces: inout [String]) {
        var text = chunk.trimmingCharacters(in: .whitespacesAndNewlines)
        if !done {
            // A fence may be arriving one backtick at a time.
            while text.hasSuffix("`") { text.removeLast() }
            text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if text.contains("say(") { pieces.append(terminated ? text + pieceTerminator : text) }
    }

    /// The reply ended with no complete fence. Plain `step(` or `say(` still runs, and a fence with no newline counts.
    private static func unfencedProgram(in text: String) -> String {
        if let open = text.range(of: fence) {
            let body = text[open.upperBound...]
            // With no newline and no closing fence, all that arrived is the fence's language tag.
            guard let close = body.range(of: fence) else { return "" }
            return body[..<close.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard text.contains("step(") || text.contains("say(") else { return "" }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// The program as of one chunk. `code` is append-only and goes to the engine whole; `completePrefix` is what may run now.
public struct ProgramUpdate: Sendable, Equatable {
    public var code: String
    /// Text up to the last statement end, or everything when done.
    public var completePrefix: String
    public var isDone: Bool
}

/// Turns text deltas into program updates. A partial statement waits.
public struct ProgramStreamParser: Sendable {
    public private(set) var text = ""
    private var lastCompleteLength = 0
    private var lastCode: String?
    private var scanner: any StatementBoundaryScanning

    public init(scanner: any StatementBoundaryScanning = ProgramStatementScanner()) {
        self.scanner = scanner
    }

    /// Nil when this delta changed nothing the engine would run. The first beat can therefore start while the response is
    /// still streaming.
    public mutating func append(_ delta: String) -> ProgramUpdate? {
        text += delta
        guard let code = ProgramExtractor.program(in: text, done: false), code != lastCode else { return nil }
        lastCode = code
        let ends = scanner.statementEnds(in: code)
        let upTo = ends.last ?? 0
        guard upTo > lastCompleteLength else { return nil }
        lastCompleteLength = upTo
        return ProgramUpdate(code: code, completePrefix: Self.prefix(of: code, utf16Length: upTo), isDone: false)
    }

    /// At the end everything runs, including a truncated tail.
    public mutating func finish() -> ProgramUpdate {
        let code = ProgramExtractor.program(in: text, done: true) ?? ""
        return ProgramUpdate(code: code, completePrefix: code, isDone: true)
    }

    /// What the extraction would produce right now, complete or not.
    public var currentProgram: String? {
        ProgramExtractor.program(in: text, done: false)
    }

    private static func prefix(of code: String, utf16Length: Int) -> String {
        let utf16 = code.utf16
        guard let end = utf16.index(utf16.startIndex, offsetBy: utf16Length, limitedBy: utf16.endIndex), let scalarEnd = end.samePosition(in: code) else {
            return code
        }
        return String(code[..<scalarEnd])
    }
}

/// Facts the host reads from program text directly.
public enum ProgramScans {
    public enum Display: Sendable, Equatable {
        case undecided
        case index(Int)
    }

    public enum Continuation: Sendable, Equatable {
        case undecided
        case buildOn
        case startOver
    }

    public static func spokenLines(in code: String) -> [String] {
        matches(of: #"say\(\s*("(?:[^"\\]|\\.)*")"#, in: code).compactMap { literal in
            (try? JSONDecoder().decode(String.self, from: Data(literal.utf8)))
        }
    }

    public static func taskLabels(in code: String) -> [String] {
        matches(of: #"\btask\(\s*["'`]([^"'`]{1,120})["'`]"#, in: code)
    }

    public static func waitsForUser(_ code: String) -> Bool {
        !matches(of: #"\b(waitForUser)\s*\("#, in: code).isEmpty
    }

    /// `lessonTitle`, `noted` and `seen` take one string.
    public static func stringArguments(of function: String, in code: String) -> [String] {
        matches(of: #"\b\#(function)\(\s*"((?:[^"\\]|\\.)*)""#, in: code).map { $0.replacingOccurrences(of: #"\""#, with: "\"") }
    }

    /// The start of the first statement: blanks, `;` and comments skipped, cut to 24 characters. An unterminated comment
    /// gives the empty string.
    public static func firstStatementHead(of code: String) -> String {
        var rest = Substring(code)
        while true {
            rest = rest.drop { $0.isWhitespace || $0 == ";" }
            if rest.hasPrefix("//") {
                guard let newline = rest.firstIndex(of: "\n") else { return "" }
                rest = rest[rest.index(after: newline)...]
            } else if rest.hasPrefix("/*") {
                guard let close = rest.range(of: "*/") else { return "" }
                rest = rest[close.upperBound...]
            } else {
                break
            }
        }
        return String(rest.prefix(24)).replacingOccurrences(of: "\n", with: " ")
    }

    /// Which display the program draws on, from its first statement.
    public static func display(of code: String, done: Bool, displayCount: Int) -> Display {
        let head = firstStatementHead(of: code)
        let call = "onScreen("
        if head.hasPrefix(call) {
            guard let close = head.firstIndex(of: ")") else { return done ? .index(0) : .undecided }
            let number = Int(head[head.index(head.startIndex, offsetBy: call.count)..<close].trimmingCharacters(in: .whitespaces)) ?? 1
            return .index((1...max(1, displayCount)).contains(number) ? number - 1 : 0)
        }
        if !done, call.hasPrefix(head) { return .undecided }
        return .index(0)
    }

    /// Whether a continued drawing is cleared first.
    public static func continuation(of code: String, done: Bool) -> Continuation {
        let head = firstStatementHead(of: code)
        let call = "startOver("
        if head.hasPrefix(call) { return .startOver }
        if !done, call.hasPrefix(head) { return .undecided }
        return .buildOn
    }

    /// Reports the first capture group, or the whole match when there is none.
    private static func matches(of pattern: String, in text: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let source = text as NSString
        return regex.matches(in: text, range: NSRange(location: 0, length: source.length)).map { match in
            source.substring(with: match.numberOfRanges > 1 ? match.range(at: 1) : match.range)
        }
    }
}
