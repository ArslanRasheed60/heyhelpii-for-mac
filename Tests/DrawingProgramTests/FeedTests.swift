import DrawingMarks
import DrawingPacing
import Foundation
import Testing
@testable import DrawingProgram

private let pieces = "function L(y) { line([[100, y], [590, y]]) }"

/// A reference, so `#expect` can hold a mutating `feed` in its closure.
private final class Live {
    var program: DrawingProgramSession
    var session: DrawingSession {
        get { program.session }
        set { program.session = newValue }
    }
    var ledger: ProgramLedger { program.ledger }

    init(_ clock: ManualDrawingClock) {
        program = DrawingProgramSession(clock: clock)
        program.session.setPieces(pieces)
        program.beginStream(streamOptions())
    }

    func feed(code: String, done: Bool = false) -> DrawingPacing.ProgramAnalysis? { program.feed(code: code, done: done) }
    func mark(at index: Int) -> Mark? { program.mark(at: index) }
    func continued() -> ContinuationResult? { program.session.continueStream() }
}

private func session(_ clock: ManualDrawingClock) -> Live { Live(clock) }

@Suite struct CompletePrefix {
    private let p0 = "step(1); say('First look at this line here')\n"
    private let p1 = "L(100)\n"
    private let p2 = "line([[100,180],[590,180]])\n"
    private let p3 = "step(2); say('Then press the button when ready')\n"
    private let p4 = "L(600)\n"
    private let p5 = "button(700,600,'Open docs',{open:'https://example.com'})\n"

    /// pacing Example N, through real JavaScript.
    @Test func exampleNStreamedSession() throws {
        let clock = ManualDrawingClock(0)
        let s = session(clock)

        clock.set(0.10)
        var analysis = try #require(s.feed(code: p0 + p1))
        #expect(analysis.lines.count == 1)
        #expect(analysis.marks == 0)  // P1 has no following character, so it did not run

        clock.set(0.25)
        s.session.line(0)
        clock.set(0.30)
        s.session.lineLength(0, 2.0)

        clock.set(0.40)
        analysis = try #require(s.feed(code: p0 + p1 + p2 + p3 + p4))
        #expect(analysis.lines.count == 2)
        #expect(analysis.marks == 2)  // P4 did not run
        var released = releases(s.session.drainEffects())
        #expect(released.map(\.index) == [0])
        #expect(released.first?.pace == 1.4)

        clock.set(1.1875)
        s.session.tick()
        released = releases(s.session.drainEffects())
        #expect(released.map(\.index) == [1])

        clock.set(2.25)
        s.session.line(1)
        clock.set(2.30)
        s.session.lineLength(1, 2.4)

        clock.set(2.60)
        analysis = try #require(s.feed(code: p0 + p1 + p2 + p3 + p4 + p5, done: true))
        #expect(analysis.marks == 4)
        #expect(analysis.error == nil)
        released = releases(s.session.drainEffects())
        #expect(released.map(\.index) == [2])
        #expect(released.first?.pace == 1.4)
        #expect(!s.session.isFinished)

        clock.set(3.3875)
        s.session.tick()
        let effects = s.session.drainEffects()
        #expect(releases(effects).map(\.index) == [3])
        #expect(s.session.isFinished)

        // The painter gets the real mark behind each release.
        #expect(s.mark(at: 2)?.pts?.first == CGPoint(x: 100, y: 600))
        #expect(s.mark(at: 3)?.role == DrawingMarks.MarkRole.button)
        #expect(s.mark(at: 3)?.payload != nil)
        #expect(analysis.actions.map(\.role) == ["button"])
    }

    @Test func nothingRunsBeforeAStatementIsComplete() throws {
        let clock = ManualDrawingClock(0)
        let s = session(clock)
        for prefix in ["li", "line([[1,2],", "line([[1,2],[3,4]])", "line([[1,2],[3,4]]);", "line([[1,2],[3,4]]);  "] {
            #expect(s.feed(code: prefix)?.marks == 0, "ran early at \(prefix)")
        }
        #expect(s.feed(code: "line([[1,2],[3,4]]);  \n")?.marks == 1)  // A newline is the character after `;`
        #expect(s.feed(code: "line([[1,2],[3,4]]);  \ndot(1,1,1)\n")?.marks == 1)  // a final newline has nothing after it
        #expect(s.feed(code: "line([[1,2],[3,4]]);  \ndot(1,1,1)\n\n")?.marks == 2)
    }

    @Test func aMultilineStatementWaitsForItsEnd() throws {
        let clock = ManualDrawingClock(0)
        let s = session(clock)
        #expect(s.feed(code: "for (let i = 0; i < 2; i++) {\n dot(i, 0, 1)\n")?.marks == 0)
        #expect(s.feed(code: "for (let i = 0; i < 2; i++) {\n dot(i, 0, 1)\n}")?.marks == 0)
        #expect(s.feed(code: "for (let i = 0; i < 2; i++) {\n dot(i, 0, 1)\n}\n\n")?.marks == 2)
    }

    @Test func aRetractedElseBoundaryDoesNotRunTwice() throws {
        let clock = ManualDrawingClock(0)
        let s = session(clock)
        var code = "if (W > 1) { dot(1, 0, 1) } e"
        _ = s.feed(code: code)
        code = "if (W > 1) { dot(1, 0, 1) } else { dot(2, 0, 1) }\n\n"
        let analysis = try #require(s.feed(code: code, done: true))
        #expect(analysis.marks == 1)
        #expect(s.mark(at: 0)?.at?.x == 1)
    }

    @Test func declarationsSurviveBetweenChunksAndEachStatementRunsOnce() throws {
        let clock = ManualDrawingClock(0)
        let s = session(clock)
        _ = s.feed(code: "const y = 5\nlet n = 0\n\n")
        _ = s.feed(code: "const y = 5\nlet n = 0\n\nn++\ndot(n, y, 1)\n\n")
        let analysis = try #require(s.feed(code: "const y = 5\nlet n = 0\n\nn++\ndot(n, y, 1)\n\nn++\ndot(n, y, 1)\n", done: true))
        #expect(analysis.marks == 2)
        #expect(analysis.error == nil)
        #expect(s.mark(at: 0)?.at == CGPoint(x: 1, y: 5))
        #expect(s.mark(at: 1)?.at == CGPoint(x: 2, y: 5))
    }

    @Test func randomStaysInStepWithAWholeRun() throws {
        let code = "dot(random(), 0, 1)\ndot(Math.random(), 0, 1)\ndot(random(), 0, 1)\n"
        let clock = ManualDrawingClock(0)
        let s = session(clock)
        var partial = ""
        for line in code.split(separator: "\n") {
            partial += line + "\n"
            _ = s.feed(code: partial + "\n")
        }
        _ = s.feed(code: partial + "\n", done: true)
        let whole = run(code)
        #expect(s.ledger.marks.map(\.at) == whole.marks.map(\.at))
    }

    /// Chopping a program anywhere must draw what the whole program draws.
    @Test func anyChunkingDrawsTheSameMarksAsAWholeRun() throws {
        let program = """
        step(1); say('one')
        const a = paper(100, 100, 400, 300, {title: 'Notes'})
        // a comment line
        for (let i = 0; i < 3; i++) { line([[a.x, a.y + i * 10], [a.x + 50, a.y + i * 10]]) }
        function tick(x) { return x + 1 }
        if (W > 2) { dot(tick(1), 1, 2) } else { dot(9, 9, 9) }
        step(2); say('two "quoted" \\n')
        const p = photo(600, 100, 200, 150, 'some real thing')
        tie([500, 500], p)
        text(1, 2, `a template
        over two lines`)

        """
        let whole = run(program)
        #expect(whole.error == nil)
        for stride in [1, 3, 7, 19, 64] {
            let clock = ManualDrawingClock(0)
            let s = session(clock)
            let characters = Array(program)
            var index = 0
            while index < characters.count {
                index = min(characters.count, index + stride)
                _ = s.feed(code: String(characters[0..<index]))
            }
            let final = try #require(s.feed(code: program, done: true))
            #expect(final.error == nil, "stride \(stride)")
            #expect(final.marks == whole.marks.count, "stride \(stride)")
            #expect(s.ledger.marks == whole.marks, "stride \(stride)")
        }
    }
}

@Suite struct Errors {
    /// pacing Example N.2
    @Test func aTruncatedTailKeepsTheCompleteStatements() throws {
        let clock = ManualDrawingClock(0)
        let s = session(clock)
        let analysis = try #require(s.feed(code: "step(1); say('a')\nL(100)\nline([[1,2],", done: true))
        #expect(analysis.marks == 1)
        #expect(analysis.error?.hasPrefix("syntax error after line") == true)
        #expect(analysis.error?.hasSuffix("(kept the 1 marks before it)") == true)
    }

    /// pacing Example N.2
    @Test func aRuntimeErrorStopsLaterMarksAndLines() throws {
        let clock = ManualDrawingClock(0)
        let s = session(clock)
        s.session.line(0)
        let code = "step(1); say('first')\nL(100)\nnosuch(1)\nL(200)\nstep(2); say('second')\nL(300)\n\n"
        let early = try #require(s.feed(code: code))
        #expect(early.lines == ["first"])
        #expect(early.marks == 1)
        #expect(early.error?.hasPrefix("code stopped at line") == true)
        #expect(early.error?.contains("nosuch") == true)
        let final = try #require(s.feed(code: code, done: true))
        #expect(final.marks == 1)
        #expect(final.lines == ["first"])

        clock.set(0.5)
        s.session.tick()
        let continued = try #require(s.continued())
        #expect(continued.code.hasSuffix("L(100)\n__turn(2, 1);"))
    }

    @Test func aSyntaxErrorBeforeDoneHasNoSideEffectsAndRetries() {
        var evaluator = JSProgramEvaluator(environment: JSProgramEvaluator.Environment(config: canvas)).makeFresh()
        let fault = evaluator.evaluate("dot(1,1,1)\ndot(", statementStarts: [0, 11])
        #expect(fault?.kind == .syntax)
        #expect(evaluator.output.marks.isEmpty)
        let retried = evaluator.evaluate("dot(1,1,1)\ndot(2,2,2)", statementStarts: [0, 11])
        #expect(retried == nil)
        #expect(evaluator.output.marks.count == 2)
    }

    @Test func aRuntimeFaultReportsItsLineAndKeepsWhatRan() {
        var evaluator = JSProgramEvaluator(environment: JSProgramEvaluator.Environment(config: canvas)).makeFresh()
        let fault = evaluator.evaluate("dot(1,1,1)\n\nnosuch()\ndot(2,2,2)", statementStarts: [0, 11])
        #expect(fault?.kind == .runtime)
        #expect(fault?.line == 3)
        #expect(evaluator.output.marks.count == 1)
    }

    @Test func parseErrorsAgreeWithTheRewrite() {
        let evaluator = JSProgramEvaluator(environment: JSProgramEvaluator.Environment(config: canvas))
        #expect(evaluator.parseError(in: "const a = 1\nconst a = 2\n") == nil)
        #expect(evaluator.parseError(in: "line(") != nil)
    }
}

@Suite struct Turns {
    @Test func aContinuedTurnStartsNewMarksPastTheTurnMark() throws {
        let clock = ManualDrawingClock(0)
        let s = session(clock)
        s.session.line(0)
        _ = s.feed(code: "step(1); say('first')\nL(100)\n", done: true)
        clock.set(0.5)
        s.session.tick()
        let continued = try #require(s.continued())
        #expect(continued.marks == 1)
        #expect(continued.code.hasSuffix("__turn(2, 1);"))

        let analysis = try #require(s.feed(code: "step(1); say('second')\nL(200)\n", done: true))
        #expect(analysis.lines == ["first", "second"])
        #expect(analysis.marks == 3)  // the turn mark takes an index
        #expect(analysis.firstLine == 1)
        #expect(s.mark(at: 1)?.op?.kind == .turn)
        #expect(s.mark(at: 1)?.op?.keep == 1)
        #expect(s.mark(at: 2)?.turn == 2)
        #expect(s.mark(at: 2)?.pts?.first?.y == 200)
    }

    @Test func turnResetsTheStepAndClearsTheCue() {
        let r = run("step(4); say('never drawn on')\n__turn(3, null)\ndot(1,1,1)\n")
        #expect(r.marks[0].op?.turn == 3)
        #expect(r.marks[0].op?.keep == nil)
        #expect(r.marks[1].step == 1)
        #expect(r.marks[1].turn == 3)
        #expect(r.marks[1].say == nil)
        #expect(r.paced.marks[0].isTurnMark)
    }
}

/// A Library card's program sets `globalThis.__helpiiCardType = true` before it draws; the ledger carries it to the
/// board. As the engine's `=== true`, only a boolean true counts.
@Suite struct CardTypeFlag {
    @Test func aProgramThatSetsTheFlagIsACard() throws {
        let s = session(ManualDrawingClock(0))
        _ = s.feed(code: "globalThis.__helpiiCardType = true;\nwrite(100, 100, 'Chapter one')\n", done: true)
        #expect(s.ledger.usesCardType)
    }

    @Test func otherProgramsAndOtherValuesAreNot() throws {
        let plain = session(ManualDrawingClock(0))
        _ = plain.feed(code: "write(100, 100, 'Hi')\n", done: true)
        #expect(!plain.ledger.usesCardType)
        let truthy = session(ManualDrawingClock(0))
        _ = truthy.feed(code: "globalThis.__helpiiCardType = 1;\nwrite(100, 100, 'Hi')\n", done: true)
        #expect(!truthy.ledger.usesCardType)
        truthy.ledger.reset()
        #expect(!truthy.ledger.usesCardType)
    }
}
