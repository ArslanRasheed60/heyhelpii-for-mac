/// Why a chunk of program stopped.
public struct ProgramFault: Sendable, Equatable, Error {
    public enum Kind: Sendable, Equatable {
        /// Nothing in the chunk ran.
        case syntax
        /// Statements before the failing one ran and their marks stand.
        case runtime
    }

    public var kind: Kind
    public var message: String
    public var line: Int?

    public init(kind: Kind, message: String, line: Int? = nil) {
        self.kind = kind
        self.message = message
        self.line = line
    }
}

/// Runs program text. The real conformer lives with the JavaScriptCore API; this package only holds the rules around
/// it.
public protocol ProgramEvaluator: Sendable {
    /// An evaluator with an empty scope and the deterministic seed.
    func makeFresh() -> any ProgramEvaluator
    /// Runs `chunk` in this evaluator's persistent scope. `statementStarts` are offsets of the statements inside it, for
    /// rewrites that need them. On a syntax fault nothing runs; on a runtime fault what ran before it stays.
    mutating func evaluate(_ chunk: String, statementStarts: [Int]) -> ProgramFault?
    /// Everything this scope has produced so far.
    var output: ProgramOutput { get }
    /// The syntax error message, or `nil` when `code` parses.
    func parseError(in code: String) -> String?
}

/// One whole-program run in a fresh scope (`runCode`).
public struct ProgramRun: Sendable, Equatable {
    public var output: ProgramOutput
    public var error: String?

    public init(output: ProgramOutput = ProgramOutput(), error: String? = nil) {
        self.output = output
        self.error = error
    }
}

/// What one update adds.
public struct ProgramDelta: Sendable, Equatable {
    public var marks: [PacedMark] = []
    public var says: [ProgramSay] = []
    public var warnings: [String] = []
    /// Held until `done`.
    public var error: String?
    public var mode: ProgramRunner.Mode?

    public init(
        marks: [PacedMark] = [], says: [ProgramSay] = [], warnings: [String] = [], error: String? = nil,
        mode: ProgramRunner.Mode? = nil
    ) {
        self.marks = marks
        self.says = says
        self.warnings = warnings
        self.error = error
        self.mode = mode
    }
}

/// `{s, e, n0, n1}`: a top-level statement's character span and the marks it drew.
public struct StatementAttribution: Sendable, Equatable {
    public var start: Int
    public var end: Int
    public var firstMark: Int
    public var endMark: Int

    public init(start: Int, end: Int, firstMark: Int, endMark: Int) {
        self.start = start
        self.end = end
        self.firstMark = firstMark
        self.endMark = endMark
    }
}

/// The incremental program session: each statement runs once, in one persistent scope.
///
/// Any fault other than a syntax error before `done` switches for good to re-running the whole prefix, so a runtime
/// error stops the program at the failing statement and later statements and later `say()` lines never appear.
public struct ProgramRunner: Sendable {
    public enum Mode: String, Sendable, Equatable {
        case incremental = "inc"
        case full
    }

    private let template: any ProgramEvaluator
    private var evaluator: any ProgramEvaluator
    private var sink = ProgramOutput()
    private var emittedMarks = 0
    private var emittedSays = 0
    private var emittedWarnings = 0
    public private(set) var mode = Mode.incremental
    /// The program this session has run so far. A continued turn appends to exactly this.
    public private(set) var code = ""
    public private(set) var fellBack: String?

    public init(evaluator: any ProgramEvaluator) {
        template = evaluator
        self.evaluator = evaluator.makeFresh()
    }

    /// The same evaluator with nothing run yet.
    public func restarted() -> ProgramRunner {
        ProgramRunner(evaluator: template)
    }

    private mutating func reset() {
        evaluator = template.makeFresh()
        sink = ProgramOutput()
        emittedMarks = 0
        emittedSays = 0
        emittedWarnings = 0
        mode = .incremental
        code = ""
    }

    /// `full` must extend what already ran. If it does not, the session restarts; nothing downstream de-duplicates, so
    /// the host keeps its text append-only.
    public mutating func update(_ full: String, done: Bool, knownEnds: [Int]? = nil) -> ProgramDelta {
        if !JSText.hasPrefix(full, code) { reset() }
        let base = code.utf16.count
        let delta = JSText.suffix(full, afterUTF16: base)

        if mode == .incremental, !JSText.isBlank(delta) {
            let fullLength = full.utf16.count
            let ends = knownEnds ?? StatementScanner.statementEnds(in: full + "\n;")
            let starts = [0] + ends.filter { $0 > base && $0 < fullLength }.map { $0 - base }
            if let fault = evaluator.evaluate(delta, statementStarts: starts) {
                if fault.kind == .syntax, !done {
                    return ProgramDelta(mode: mode)  // parse errors have no side effects: wait for more code
                }
                mode = .full
                fellBack = fault.message
            }
        }

        code = full
        var error: String?
        if mode == .full {
            let run = runWhole(code)
            sink = run.output
            error = run.error
        } else {
            sink = evaluator.output
        }

        let out = ProgramDelta(
            marks: Array(sink.marks.dropFirst(emittedMarks)),
            says: Array(sink.says.dropFirst(emittedSays)),
            warnings: Array(sink.warnings.dropFirst(emittedWarnings)),
            error: done ? error : nil,
            mode: mode
        )
        emittedMarks = max(emittedMarks, sink.marks.count)
        emittedSays = max(emittedSays, sink.says.count)
        emittedWarnings = max(emittedWarnings, sink.warnings.count)
        return out
    }

    /// A throwaway run in a fresh scope. On a syntax error it keeps the longest run of complete statements that parses.
    /// The error text ends with how many marks were kept.
    public func runWhole(_ code: String, knownEnds: [Int]? = nil) -> ProgramRun {
        var scope = template.makeFresh()
        var runnable: String? = code
        var error: String?

        if let syntaxError = scope.parseError(in: code) {
            runnable = nil
            for end in StatementScanner.statementEnds(in: code + "\n").reversed() {
                let prefix = JSText.prefix(code, utf16: end)
                if scope.parseError(in: prefix) == nil {
                    runnable = prefix
                    let lines = prefix.utf16.lazy.filter { $0 == 0x0A }.count + 1
                    error = "syntax error after line \(lines): \(syntaxError)"
                    break
                }
            }
            if runnable == nil { error = "syntax error: \(syntaxError)" }
        }

        if let runnable {
            let length = runnable.utf16.count
            let ends = knownEnds ?? StatementScanner.statementEnds(in: runnable + "\n;")
            let starts = [0] + ends.filter { $0 < length }
            if let fault = scope.evaluate(runnable, statementStarts: starts) {
                let place = fault.line.map { " at line \($0)" } ?? ""
                error = "code stopped\(place): \(fault.message)"
            }
        }

        let output = scope.output
        if let stated = error {
            error = "\(stated) (kept the \(output.marks.count) marks before it)"
        }
        return ProgramRun(output: output, error: error)
    }

    /// The longest run of complete statements that runs without an error.
    public func runnablePrefix(_ code: String) -> (code: String, marks: Int) {
        let whole = runWhole(code)
        if whole.error == nil { return (code, whole.output.marks.count) }

        let length = code.utf16.count
        let ends = StatementScanner.statementEnds(in: code + "\n;").filter { $0 <= length }
        var low = 0
        var high = ends.count - 1
        var best = (code: "", marks: 0)
        while low <= high {
            let middle = (low + high) / 2
            let candidate = JSText.prefix(code, utf16: ends[middle])
            let run = runWhole(candidate)
            if run.error == nil {
                best = (candidate, run.output.marks.count)
                low = middle + 1
            } else {
                high = middle - 1
            }
        }
        return best
    }

    public func attribute(_ code: String) -> [StatementAttribution] {
        var session = ProgramRunner(evaluator: template)
        let allEnds = StatementScanner.statementEnds(in: code + "\n;")
        var attributions: [StatementAttribution] = []
        var markCount = 0
        var previous = 0
        for end in StatementScanner.statementEnds(in: code) {
            let delta = session.update(JSText.prefix(code, utf16: end), done: false, knownEnds: allEnds)
            attributions.append(
                StatementAttribution(
                    start: previous, end: end, firstMark: markCount, endMark: markCount + delta.marks.count))
            markCount += delta.marks.count
            previous = end
        }
        let length = code.utf16.count
        if previous < length {
            let delta = session.update(code, done: true)
            attributions.append(
                StatementAttribution(
                    start: previous, end: length, firstMark: markCount, endMark: markCount + delta.marks.count))
        }
        return attributions
    }
}
