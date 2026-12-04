/// One `say()` as the program ran it. `at` is the index the next mark will get.
public struct ProgramSay: Sendable, Equatable {
    public var text: String
    public var at: Int
    public var step: Int
    public var turn: Int?

    public init(text: String, at: Int, step: Int, turn: Int? = nil) {
        self.text = text
        self.at = at
        self.step = step
        self.turn = turn
    }

    var stepKey: StepKey { StepKey(step: step, turn: turn) }
}

/// What a drawing program does, in the order it does it.
public enum ProgramEvent: Sendable, Equatable {
    case step(Int)
    case say(String)
    case mark(PacedMark)
    /// `__turn(n, keep)`: written by the canvas at the start of a continued turn, never by the model.
    case turn(number: Int, keep: Int?)
}

/// Everything a program has produced so far.
public struct ProgramOutput: Sendable, Equatable {
    public var marks: [PacedMark] = []
    public var says: [ProgramSay] = []
    public var warnings: [String] = []

    public init(marks: [PacedMark] = [], says: [ProgramSay] = [], warnings: [String] = []) {
        self.marks = marks
        self.says = says
        self.warnings = warnings
    }
}

public enum ProgramRecorderError: Error, Equatable {
    /// The 2001st push.
    case tooManyMarks

    public var message: String { "too many marks (the limit is \(PacingConstants.markLimit))" }
}

/// The program API's bookkeeping: turns events into marks and says carrying their step and turn. An evaluator can use
/// one as its sink.
public struct ProgramRecorder: Sendable, Equatable {
    public private(set) var output = ProgramOutput()
    public private(set) var currentStep = 1
    public private(set) var currentTurn = 0

    public init() {}

    public mutating func record(_ event: ProgramEvent) throws {
        switch event {
        case .step(let step):
            currentStep = step
        case .say(let text):
            output.says.append(
                ProgramSay(
                    text: text, at: output.marks.count, step: currentStep,
                    turn: currentTurn != 0 ? currentTurn : nil))
        case .mark(let mark):
            try push(mark)
        case .turn(let number, let keep):
            currentTurn = number != 0 ? number : currentTurn + 1
            currentStep = 1
            try push(PacedMark(.edit(EditOperation(kind: .turn, turn: currentTurn, keep: keep))))
        }
    }

    public mutating func warn(_ warning: String) {
        guard output.warnings.count < PacingConstants.recordedWarningLimit, !output.warnings.contains(warning) else {
            return
        }
        output.warnings.append(warning)
    }

    private mutating func push(_ mark: PacedMark) throws {
        guard output.marks.count < PacingConstants.markLimit else { throw ProgramRecorderError.tooManyMarks }
        var mark = mark
        if mark.step == nil { mark.step = currentStep }
        if currentTurn != 0, mark.turn == nil { mark.turn = currentTurn }
        output.marks.append(mark)
    }
}

/// Which line owns which mark, as the pacer sees it.
///
/// An item with no owner yet blocks itself and everything after it, so a run of marks in a say-less step is held until
/// the next step begins or the program is done, even when its eventual line is already heard. `BeatRule` is the other
/// rule, and the two disagree on purpose.
public struct LineOwnership: Sendable, Equatable {
    public struct Assignment: Sendable, Equatable {
        public var marks: [Int]
        public var line: Int
    }

    public private(set) var currentLine: Int?
    public private(set) var lastLine = DrawingPacer.noLine
    public private(set) var waiting: [Int] = []
    private var currentStep: StepKey?

    public init() {}

    /// Every waiting mark goes to the line before it, or to no line at all when nothing was said yet.
    public mutating func closeStep() -> Assignment? {
        guard !waiting.isEmpty else { return nil }
        defer { waiting = [] }
        return Assignment(marks: waiting, line: lastLine)
    }

    public mutating func say(line k: Int, step: StepKey) -> [Assignment] {
        var assignments: [Assignment] = []
        if step != currentStep {
            if let closed = closeStep() { assignments.append(closed) }
            currentStep = step
        }
        if !waiting.isEmpty {
            assignments.append(Assignment(marks: waiting, line: k))
            waiting = []
        }
        currentLine = k
        lastLine = k
        return assignments
    }

    public mutating func mark(_ index: Int, step: StepKey) -> [Assignment] {
        var assignments: [Assignment] = []
        if step != currentStep {
            if let closed = closeStep() { assignments.append(closed) }
            currentStep = step
            currentLine = nil
        }
        if let currentLine {
            assignments.append(Assignment(marks: [index], line: currentLine))
        } else {
            waiting.append(index)
        }
        return assignments
    }

    public mutating func turn(step: StepKey) -> Assignment? {
        let closed = closeStep()
        currentStep = step
        currentLine = nil
        return closed
    }
}

/// The bridge's rule: `beat(i) = max(0, (says with at ≤ i) − 1)`. It ignores steps, so a mark before its step's first
/// say counts for the previous beat while the pacer gives it to the next line. Button readiness, action lines,
/// `pointingLines`, `cardLines` and subtitle chips use this one.
public enum BeatRule {
    public static func beat(ofMark index: Int, says: [ProgramSay]) -> Int {
        max(0, says.lazy.filter { $0.at <= index }.count - 1)
    }
}
