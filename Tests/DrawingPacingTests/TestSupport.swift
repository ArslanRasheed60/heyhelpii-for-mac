import Foundation
import Testing

@testable import DrawingPacing

func expectClose(
    _ actual: Double?, _ expected: Double, tolerance: Double = 0.00006, _ label: String = "",
    sourceLocation: SourceLocation = #_sourceLocation
) {
    guard let actual else {
        Issue.record("\(label): nil, expected \(expected)", sourceLocation: sourceLocation)
        return
    }
    #expect(
        abs(actual - expected) <= tolerance, "\(label): got \(actual), expected \(expected)",
        sourceLocation: sourceLocation)
}

/// A say of exactly `count` words.
func words(_ count: Int) -> String {
    Array(repeating: "word", count: count).joined(separator: " ")
}

enum TestMarks {
    /// `line(points)` with its box, as the marks package would map it.
    static func line(_ points: [(Double, Double)], role: MarkRole? = nil, step: Int? = nil) -> PacedMark {
        let mapped: [CanvasPoint?] = points.map { CanvasPoint($0.0, $0.1) }
        return PacedMark(.line(points: mapped), role: role, box: .enclosing(mapped), step: step)
    }

    static func L(_ y: Double) -> PacedMark {
        line([(100, y), (590, y)])
    }

    /// A 100-unit stroke starting at (x, y).
    static func short(_ x: Double, _ y: Double) -> PacedMark {
        line([(x, y), (x + 100, y)])
    }

    static func dot(_ x: Double, _ y: Double, _ r: Double, role: MarkRole? = nil) -> PacedMark {
        PacedMark(
            .dot(radius: r), role: role,
            box: CanvasBox(minX: x - r, minY: y - r, maxX: x + r, maxY: y + r),
            at: CanvasPoint(x, y))
    }

    /// The invisible dot helpers leave where the app acts: r = 0.1, no fill, no outline.
    static func hostSpot(_ x: Double, _ y: Double, role: MarkRole) -> PacedMark {
        var mark = dot(x, y, 0.1, role: role)
        mark.outline = false
        mark.fillAlpha = 0
        return mark
    }

    static func button(_ x: Double, _ y: Double) -> PacedMark {
        hostSpot(x, y, role: .button)
    }

    /// A filled, outline-less layer: a gel pill's or a sticky's stacked fills.
    static func fillLayer(
        box: CanvasBox, role: MarkRole? = nil, together: Bool = false
    ) -> PacedMark {
        PacedMark(.poly(points: []), role: role, outline: false, together: together, hasFill: true, box: box)
    }

    static func text(_ string: String, box: CanvasBox? = nil, role: MarkRole? = nil) -> PacedMark {
        PacedMark(.text(string), role: role, box: box)
    }

    static func ring(centre x: Double, _ y: Double) -> PacedMark {
        line([(x - 30, y), (x + 30, y)], role: .ring)
    }

    static func box(_ minX: Double, _ minY: Double, _ maxX: Double, _ maxY: Double) -> CanvasBox {
        CanvasBox(minX: minX, minY: minY, maxX: maxX, maxY: maxY)
    }
}

/// Drives a session on a virtual clock. The clock starts away from zero to prove the session reads relative time.
struct Harness {
    struct Entry {
        var time: Double
        var effect: DrawingSessionEffect
    }

    static let origin = 1000.0
    static let canvas = StreamOptions(w: 1280, h: 800, width: 1280, ink: "#3380FF")

    let clock = ManualDrawingClock(origin)
    var session: DrawingSession
    private(set) var log: [Entry] = []
    private(set) var time = 0.0

    init(
        evaluator: (any ProgramEvaluator)? = nil,
        pieces: String? = nil,
        hooks: DrawingSession.Hooks = .init(),
        quirks: DrawingSession.Quirks = .init(),
        options: StreamOptions? = Harness.canvas
    ) {
        session = DrawingSession(clock: clock, makeEvaluator: evaluator.map { made in { _ in made } }, hooks: hooks, quirks: quirks)
        if let pieces { session.setPieces(pieces) }
        if let options {
            session.beginStream(options)
            collect()
        }
    }

    mutating func collect() {
        for effect in session.drainEffects() { log.append(Entry(time: time, effect: effect)) }
    }

    /// Fires every timer due up to `target`, each exactly on its deadline. `target` is on the harness's clock, which a
    /// new stream does not reset.
    mutating func advance(to target: Double) {
        while let delay = session.tickDelay, time + delay <= target + 1e-9 {
            set(time + delay)
            session.tick()
            collect()
        }
        if target > time { set(target) }
    }

    private mutating func set(_ newTime: Double) {
        time = newTime
        clock.set(Harness.origin + newTime)
    }

    /// Advance to `t`, run `body` against the session, and record what it caused.
    @discardableResult
    mutating func at<T>(_ t: Double, _ body: (inout DrawingSession) -> T) -> T {
        advance(to: t)
        let result = body(&session)
        collect()
        return result
    }

    var releases: [MarkRelease] { session.releases }

    func release(_ index: Int) -> MarkRelease? {
        session.releases.last { $0.index == index }
    }

    var buttonEvents: [(time: Double, mark: Int, delay: Double)] {
        log.compactMap { entry in
            if case .buttonReady(let mark, let delay) = entry.effect { return (entry.time, mark, delay) }
            return nil
        }
    }

    var eraseEvents: [[EraseMotion]] {
        log.compactMap { entry in
            if case .erase(let motions) = entry.effect { return motions }
            return nil
        }
    }

    func expectRelease(
        _ index: Int, rt: Double? = nil, p: Double? = nil, gap: Double? = nil, ink: Double? = nil, inkEnd: Double? = nil,
        flight: Double? = nil, sourceLocation: SourceLocation = #_sourceLocation
    ) {
        guard let release = release(index) else {
            Issue.record("mark \(index) was not released", sourceLocation: sourceLocation)
            return
        }
        if let rt { expectClose(release.releaseTime, rt, "i\(index) rt", sourceLocation: sourceLocation) }
        if let p { expectClose(release.pace, p, "i\(index) p", sourceLocation: sourceLocation) }
        if let gap { expectClose(release.gap, gap, "i\(index) gap", sourceLocation: sourceLocation) }
        if let flight { expectClose(release.flight, flight, "i\(index) flight", sourceLocation: sourceLocation) }
        if let ink { expectClose(release.schedule?.start, ink, "i\(index) ink", sourceLocation: sourceLocation) }
        if let inkEnd {
            expectClose(
                release.schedule.map { $0.start + $0.placedDuration }, inkEnd, tolerance: 0.0006,
                "i\(index) ink end", sourceLocation: sourceLocation)
        }
    }
}

/// A deterministic random source for the property tests.
struct SplitMix64: RandomNumberGenerator {
    var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

/// Records how a `ScriptEvaluator` was called. Shared across the copies a runner makes.
final class EvaluationJournal: @unchecked Sendable {
    private let lock = NSLock()
    private var storedChunks: [String] = []
    private var storedStarts: [[Int]] = []

    func note(_ chunk: String, starts: [Int]) {
        lock.lock()
        defer { lock.unlock() }
        storedChunks.append(chunk)
        storedStarts.append(starts)
    }

    var chunks: [String] {
        lock.lock()
        defer { lock.unlock() }
        return storedChunks
    }

    var starts: [[Int]] {
        lock.lock()
        defer { lock.unlock() }
        return storedStarts
    }
}

/// A tiny stand-in for the JavaScriptCore evaluator. A chunk that does not parse runs nothing. An unknown function
/// stops the chunk at that statement and what ran before it stands.
struct ScriptEvaluator: ProgramEvaluator {
    private var recorder = ProgramRecorder()
    private let journal: EvaluationJournal?

    init(journal: EvaluationJournal? = nil) {
        self.journal = journal
    }

    func makeFresh() -> any ProgramEvaluator {
        ScriptEvaluator(journal: journal)
    }

    var output: ProgramOutput { recorder.output }

    func parseError(in code: String) -> String? {
        switch Self.parse(code) {
        case .success: return nil
        case .failure(let fault): return fault.message
        }
    }

    mutating func evaluate(_ chunk: String, statementStarts: [Int]) -> ProgramFault? {
        journal?.note(chunk, starts: statementStarts)
        switch Self.parse(chunk) {
        case .failure(let fault):
            return fault
        case .success(let statements):
            for statement in statements {
                if let fault = run(statement) { return fault }
            }
            return nil
        }
    }

    private struct Statement {
        var text: String
        var line: Int
    }

    private static func parse(_ code: String) -> Result<[Statement], ProgramFault> {
        let characters = Array(code)
        var statements: [Statement] = []
        var current = ""
        var depth = 0
        var line = 1
        var startLine = 1
        var index = 0
        func flush() {
            let text = current.trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty { statements.append(Statement(text: text, line: startLine)) }
            current = ""
            startLine = line
        }
        while index < characters.count {
            let character = characters[index]
            if character == "/", index + 1 < characters.count, characters[index + 1] == "/" {
                while index < characters.count, characters[index] != "\n" { index += 1 }
                continue
            }
            if character == "'" || character == "\"" || character == "`" {
                current.append(character)
                index += 1
                while index < characters.count, characters[index] != character {
                    current.append(characters[index])
                    index += 1
                }
                guard index < characters.count else {
                    return .failure(ProgramFault(kind: .syntax, message: "Unexpected EOF"))
                }
                current.append(character)
                index += 1
                continue
            }
            if "([{".contains(character) { depth += 1 }
            if ")]}".contains(character) { depth -= 1 }
            if depth < 0 { return .failure(ProgramFault(kind: .syntax, message: "Unexpected token")) }
            if depth == 0, character == ";" || character == "\n" || character == "}" {
                if character == "}" { current.append(character) }
                if character == "\n" { line += 1 }
                flush()
                index += 1
                continue
            }
            if character == "\n" { line += 1 }
            current.append(character)
            index += 1
        }
        if depth != 0 { return .failure(ProgramFault(kind: .syntax, message: "Unexpected EOF")) }
        flush()
        for statement in statements where !isWellFormed(statement.text) {
            return .failure(ProgramFault(kind: .syntax, message: "Unexpected identifier", line: statement.line))
        }
        return .success(statements)
    }

    private static func isWellFormed(_ text: String) -> Bool {
        if text.hasPrefix("if") { return text.hasSuffix("}") }
        guard let open = text.firstIndex(of: "("), text.hasSuffix(")") else { return false }
        return text[..<open].allSatisfy { $0.isLetter || $0.isNumber || $0 == "_" }
    }

    private mutating func run(_ statement: Statement) -> ProgramFault? {
        let text = statement.text
        if text.hasPrefix("if") {
            guard let open = text.firstIndex(of: "{") else { return nil }
            let body = String(text[text.index(after: open)...].dropLast())
            if case .success(let inner) = Self.parse(body) {
                for nested in inner {
                    if let fault = run(nested) { return fault }
                }
            }
            return nil
        }
        guard let open = text.firstIndex(of: "(") else { return nil }
        let name = String(text[..<open])
        let arguments = String(text[text.index(after: open)...].dropLast())
        do {
            switch name {
            case "step":
                try recorder.record(.step(Int(arguments) ?? 1))
            case "say":
                try recorder.record(.say(String(arguments.dropFirst().dropLast())))
            case "L":
                try recorder.record(.mark(TestMarks.L(Double(arguments) ?? 0)))
            case "line":
                let numbers = NaturalTiming.pathNumbers(arguments)
                var points: [(Double, Double)] = []
                var position = 0
                while position + 1 < numbers.count {
                    points.append((numbers[position], numbers[position + 1]))
                    position += 2
                }
                try recorder.record(.mark(TestMarks.line(points)))
            case "dot":
                let numbers = NaturalTiming.pathNumbers(arguments)
                try recorder.record(.mark(TestMarks.dot(numbers[0], numbers[1], numbers[2])))
            case "button":
                let numbers = NaturalTiming.pathNumbers(arguments)
                try recorder.record(.mark(TestMarks.button(numbers[0], numbers[1])))
            case "__turn":
                let numbers = NaturalTiming.pathNumbers(arguments)
                try recorder.record(.turn(number: Int(numbers[0]), keep: Int(numbers[1])))
            default:
                return ProgramFault(kind: .runtime, message: "Can't find variable: \(name)", line: statement.line)
            }
        } catch {
            return ProgramFault(kind: .runtime, message: "\(error)", line: statement.line)
        }
        return nil
    }
}
