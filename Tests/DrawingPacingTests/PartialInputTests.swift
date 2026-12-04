import Foundation
import Testing

@testable import DrawingPacing

@Suite("Partial programs")
struct PartialInputTests {
    private static let p0 = "step(1); say('First look at this line here')\n"
    private static let p1 = "L(100)\n"
    private static let p2 = "line([[100,180],[590,180]])\n"
    private static let p3 = "step(2); say('Then press the button when ready')\n"
    private static let p4 = "L(600)\n"
    private static let p5 = "button(700,600,'Open docs',{open:'https://example.com'})\n"

    /// Example N, the whole streamed session.
    @Test func exampleN() {
        var harness = Harness(evaluator: ScriptEvaluator())

        // Say ran; P1 has no following character, so it did not run.
        let first = harness.at(0.10) { $0.feed(code: Self.p0 + Self.p1) }
        #expect(first?.lines.count == 1)
        #expect(first?.marks == 0)

        harness.at(0.25) { $0.line(0) }
        expectClose(harness.session.pacer?.window(ofLine: 0)?.end, 2.5577)

        harness.at(0.30) { $0.lineLength(0, 2.0) }
        expectClose(harness.session.pacer?.window(ofLine: 0)?.end, 2.25, tolerance: 1e-9)

        // i0 releases now (cursor 0.40 > 0.33). P4 did not run.
        let second = harness.at(0.40) { $0.feed(code: Self.p0 + Self.p1 + Self.p2 + Self.p3 + Self.p4) }
        #expect(second?.lines.count == 2)
        #expect(second?.marks == 2)
        harness.expectRelease(0, rt: 0.40, p: 1.4, gap: 0.7875, ink: 0.87, inkEnd: 1.71)

        harness.advance(to: 1.1875)
        harness.expectRelease(1, rt: 1.1875, p: 1.4, ink: 1.2075, inkEnd: 2.0475, flight: 0)

        // Length known, so line 0 is not ended. No buttons pending.
        harness.at(2.25) { $0.line(1) }
        expectClose(harness.session.pacer?.lines[0].end, 2.25, tolerance: 1e-9)
        #expect(harness.buttonEvents.isEmpty)

        harness.at(2.30) { $0.lineLength(1, 2.4) }
        expectClose(harness.session.pacer?.window(ofLine: 1)?.end, 4.65, tolerance: 1e-9)

        // P4 and P5 run. Far 420 gives a flight of 0.375.
        let all = Self.p0 + Self.p1 + Self.p2 + Self.p3 + Self.p4 + Self.p5
        let third = harness.at(2.60) { $0.feed(code: all, done: true) }
        #expect(third?.marks == 4)
        #expect(harness.session.programMarkCount == 4)
        harness.expectRelease(2, rt: 2.60, p: 1.4, ink: 2.995, inkEnd: 3.835, flight: 0.375)
        #expect(!harness.session.isFinished)

        // The button dot has no flight. Everything in the beat is drawn, so the button is ready 0.15 s after the
        // beat's painted end, and the program is done and empty.
        harness.advance(to: 3.3875)
        harness.expectRelease(3, rt: 3.3875, p: 1.4, flight: 0)
        #expect(harness.release(3)?.schedule?.placed == PlacedInterval(start: 3.408, end: 3.576))
        #expect(harness.buttonEvents.count == 1)
        #expect(harness.buttonEvents[0].mark == 3)
        expectClose(harness.buttonEvents[0].delay, 0.5975, tolerance: 0.0011)
        expectClose(harness.buttonEvents[0].time + harness.buttonEvents[0].delay, 3.985, tolerance: 0.0011)
        #expect(harness.session.isFinished)
        #expect(harness.session.state == .finished)

        // Length known, no lineEnd. No buttons left.
        harness.at(4.65) { $0.finish() }
        expectClose(harness.session.pacer?.lines[1].end, 4.65, tolerance: 1e-9)
        #expect(harness.buttonEvents.count == 1)

        #expect(harness.session.report?.errors == [])
    }

    @Test func nothingRunsBeforeAStatementIsComplete() {
        let journal = EvaluationJournal()
        var harness = Harness(evaluator: ScriptEvaluator(journal: journal))
        // The leading newline of the pieces join is not a statement, and neither is this half statement.
        let partial = harness.at(0) { $0.feed(code: "say('hel") }
        #expect(partial?.lines == [])
        #expect(partial?.marks == 0)
        #expect(harness.session.ranCode == "")
        let evaluated = journal.chunks.filter { !$0.isEmpty }
        #expect(evaluated == [], "no program text was evaluated")
    }

    @Test func theLastStatementWaitsForAFollowingCharacterOrDone() {
        var harness = Harness(evaluator: ScriptEvaluator())
        let start = "say('one two')\nL(100)\n"
        #expect(harness.at(0) { $0.feed(code: start) }?.marks == 0)
        // Spaces and tabs do not count as the following character.
        #expect(harness.at(0) { $0.feed(code: start + "  \t") }?.marks == 0)
        // Anything else does, even a bare newline.
        #expect(harness.at(0) { $0.feed(code: start + "\n") }?.marks == 1)
        #expect(harness.at(0) { $0.feed(code: start + "\nL(200)") }?.marks == 1)
        #expect(harness.at(0) { $0.feed(code: start + "\nL(200)", done: true) }?.marks == 2)
    }

    /// A trailing `} e` may become `} else`, so its boundary can retract, and `update` then ignores the text.
    @Test func aRetractedElseBoundaryIsIgnored() {
        var harness = Harness(evaluator: ScriptEvaluator())
        harness.at(0) { $0.feed(code: "if (a) { dot(1,2,3) } e") }
        #expect(harness.session.ranCode == "\nif (a) { dot(1,2,3) }")
        #expect(harness.session.markCount == 1)

        harness.at(0) { $0.feed(code: "if (a) { dot(1,2,3) } els") }
        #expect(harness.session.ranCode == "\nif (a) { dot(1,2,3) }", "same boundary, nothing new")

        // `else` retracts the boundary: the scanner now sees no statement end at all, so `upto` falls to 0 and the
        // stream ignores the update. What already ran stands, while the bridge's analysis reads an empty prefix.
        #expect(StatementScanner.statementEnds(in: "\nif (a) { dot(1,2,3) } else").isEmpty)
        let retracted = harness.at(0) { $0.feed(code: "if (a) { dot(1,2,3) } else") }
        #expect(harness.session.ranCode == "\nif (a) { dot(1,2,3) }")
        #expect(harness.session.markCount == 1)
        #expect(retracted?.marks == 0)
    }

    /// A syntax error before `done` runs nothing, so the delta grows and retries on the next update.
    @Test func aParseErrorBeforeDoneHasNoSideEffects() {
        var harness = Harness(evaluator: ScriptEvaluator())
        let bad = "say('one two')\nL(100)\nthis is not code\nz"
        harness.at(0) { $0.feed(code: bad) }
        #expect(harness.session.markCount == 0)
        #expect(harness.session.lineTexts.isEmpty)
        #expect(harness.session.report?.errors == [])
        #expect(harness.session.ranCode == "", "the code did not advance")
    }

    /// Nothing is emitted and the code does not advance, so the delta grows and retries on the next update.
    @Test func aSyntaxErrorRetriesWithTheGrownDelta() {
        let journal = EvaluationJournal()
        var runner = ProgramRunner(evaluator: ScriptEvaluator(journal: journal))
        #expect(runner.update("L(1)\n", done: false).marks.count == 1)
        #expect(runner.update("L(1)\nnot code\n", done: false) == ProgramDelta(mode: .incremental))
        #expect(runner.code == "L(1)\n")
        #expect(runner.mode == .incremental)
        #expect(runner.update("L(1)\nnot code\nL(2)\n", done: false) == ProgramDelta(mode: .incremental))
        #expect(journal.chunks == ["L(1)\n", "not code\n", "not code\nL(2)\n"])
        #expect(runner.mode == .incremental)
    }

    /// At `done` a syntax error switches to full mode and keeps the longest parsing run of complete statements.
    /// Example N.2, truncated tail.
    @Test func truncatedTailAtDone() {
        var harness = Harness(evaluator: ScriptEvaluator())
        let code = "say('one two')\nL(100)\nline([[1,2],"
        harness.at(0) { $0.line(0) }
        let analysis = harness.at(0.1) { $0.feed(code: code, done: true) }
        #expect(analysis?.marks == 1)
        #expect(analysis?.lines == ["one two"])
        #expect(analysis?.error?.hasPrefix("syntax error after line ") == true)
        #expect(analysis?.error?.hasSuffix("(kept the 1 marks before it)") == true)
        harness.advance(to: 1)
        #expect(harness.releases.map(\.index) == [0], "i0 still draws")
        #expect(harness.session.report?.errors.first?.hasPrefix("syntax error after line ") == true)
    }

    /// Example N.2, runtime error: the program stops at the failing statement for good.
    @Test func aRuntimeErrorStopsLaterMarksForGood() {
        var harness = Harness(evaluator: ScriptEvaluator())
        let code = "say('one two')\nL(100)\nnosuch(1)\nL(200)\nstep(2); say('second')\nL(300)\n"

        // The analysis shows the error at once, though the session holds its own until done.
        let analysis = harness.at(0) { $0.feed(code: code) }
        #expect(analysis?.lines == ["one two"])
        #expect(analysis?.marks == 1)
        #expect(analysis?.error?.hasPrefix("code stopped at line ") == true)
        #expect(analysis?.error?.hasSuffix("(kept the 1 marks before it)") == true)
        #expect(harness.session.report?.errors == [])
        #expect(harness.session.log?.mode == .full)

        harness.at(0.1) { $0.line(0) }
        harness.advance(to: 1)
        #expect(harness.session.markCount == 1)
        #expect(harness.session.lineTexts == ["one two"])

        // More text changes nothing: later statements and later says never appear.
        let later = harness.at(1) { $0.feed(code: code + "L(400)\nz") }
        #expect(later?.marks == 1)
        #expect(harness.session.markCount == 1)

        // `done` reports it.
        harness.at(1.1) { $0.feed(code: code + "L(400)\nz", done: true) }
        #expect(harness.session.report?.errors.count == 1)
        #expect(harness.session.report?.errors.first?.hasPrefix("code stopped at line ") == true)
    }

    @Test func aStatementRunsExactlyOnceInIncrementalMode() {
        let journal = EvaluationJournal()
        var runner = ProgramRunner(evaluator: ScriptEvaluator(journal: journal))
        _ = runner.update("L(100)\nL(200)\n", done: false)
        _ = runner.update("L(100)\nL(200)\nL(300)\n", done: false)
        #expect(journal.chunks == ["L(100)\nL(200)\n", "L(300)\n"])
        #expect(runner.mode == .incremental)
        #expect(runner.code == "L(100)\nL(200)\nL(300)\n")
    }

    @Test func statementStartsAreRelativeToTheDelta() {
        let journal = EvaluationJournal()
        var runner = ProgramRunner(evaluator: ScriptEvaluator(journal: journal))
        let first = "L(1)\n"
        let second = "L(2)\nL(3)\n"
        _ = runner.update(first, done: false, knownEnds: [5])
        _ = runner.update(first + second, done: false, knownEnds: [5, 10, 15, 20])
        #expect(journal.starts[0] == [0])
        #expect(journal.starts[1] == [0, 5])
    }

    /// If the new text does not start with what ran, the session resets. Nothing downstream de-duplicates.
    @Test func aNonAppendOnlyProgramResetsTheRunner() {
        var runner = ProgramRunner(evaluator: ScriptEvaluator())
        #expect(runner.update("L(1)\n", done: false).marks.count == 1)
        let again = runner.update("L(9)\nL(8)\n", done: false)
        #expect(again.marks.count == 2)
        #expect(runner.code == "L(9)\nL(8)\n")
    }

    /// In full mode each update re-runs the prefix and emits only marks beyond those already emitted.
    @Test func fullModeEmitsOnlyNewMarks() {
        var runner = ProgramRunner(evaluator: ScriptEvaluator())
        #expect(runner.update("L(1)\nnosuch(1)\n", done: false).marks.count == 1)
        #expect(runner.mode == .full)
        #expect(runner.fellBack?.contains("nosuch") == true)
        #expect(runner.update("L(1)\nnosuch(1)\nL(2)\n", done: false).marks.isEmpty)
        let done = runner.update("L(1)\nnosuch(1)\nL(2)\n", done: true)
        #expect(done.error?.hasPrefix("code stopped at line 2:") == true)
    }

    @Test func runWholeWithNothingParseable() {
        let runner = ProgramRunner(evaluator: ScriptEvaluator())
        let run = runner.runWhole("line([[1,2],")
        #expect(run.output.marks.isEmpty)
        #expect(run.error?.hasPrefix("syntax error: ") == true)
        #expect(run.error?.hasSuffix("(kept the 0 marks before it)") == true)
        #expect(runner.runWhole("L(1)\nL(2)\n").error == nil)
    }

    @Test func runnablePrefixIsTheLongestCleanRun() {
        let runner = ProgramRunner(evaluator: ScriptEvaluator())
        let clean = runner.runnablePrefix("L(1)\nL(2)\n")
        #expect(clean.code == "L(1)\nL(2)\n")
        #expect(clean.marks == 2)

        let failing = runner.runnablePrefix("L(1)\nL(2)\nnosuch(1)\nL(3)\n")
        #expect(failing.code == "L(1)\nL(2)\n")
        #expect(failing.marks == 2)

        let none = runner.runnablePrefix("nosuch(1)\nL(3)\n")
        #expect(none.code == "")
        #expect(none.marks == 0)
    }

    @Test func attributionMapsStatementsToMarks() {
        let runner = ProgramRunner(evaluator: ScriptEvaluator())
        let code = "step(1); say('a')\nL(1)\nL(2)\nL(3)"
        let statements = runner.attribute(code)
        #expect(statements.map(\.firstMark) == [0, 0, 0, 1, 2])
        #expect(statements.map(\.endMark) == [0, 0, 1, 2, 3])
        #expect(statements.first?.start == 0)
        #expect(statements.last?.end == code.utf16.count)
    }

    @Test func analysisIsCachedForTheSameCompleteProgram() {
        let journal = EvaluationJournal()
        var harness = Harness(evaluator: ScriptEvaluator(journal: journal))
        let code = "L(1)\nL(2)\n"
        let once = harness.at(0) { $0.feed(code: code) }
        let count = journal.chunks.count
        let twice = harness.at(0) { $0.feed(code: code + "  ") }
        #expect(once == twice)
        #expect(journal.chunks.count == count, "the complete prefix did not change, so nothing re-ran")
    }

    @Test func updatesAfterDoneAreIgnoredUntilReopened() {
        var harness = Harness(evaluator: ScriptEvaluator())
        harness.at(0) { $0.feed(code: "say('a')\nL(1)\n", done: true) }
        #expect(harness.session.markCount == 1)
        harness.at(0.1) { $0.feed(code: "say('a')\nL(1)\nL(2)\nz", done: true) }
        #expect(harness.session.markCount == 1)
    }

    /// The program's `W` and `H` come from the stream, so each stream gets its own evaluator.
    @Test func eachStreamMakesItsOwnEvaluator() {
        final class Sizes: @unchecked Sendable {
            private let lock = NSLock()
            private var stored: [Double] = []
            func add(_ width: Double) {
                lock.lock()
                stored.append(width)
                lock.unlock()
            }
            var all: [Double] {
                lock.lock()
                defer { lock.unlock() }
                return stored
            }
        }
        let sizes = Sizes()
        var session = DrawingSession(
            clock: ManualDrawingClock(),
            makeEvaluator: { options in
                sizes.add(options.w)
                return ScriptEvaluator()
            })
        session.beginStream(StreamOptions(w: 1280, h: 800, width: 1280))
        session.beginStream(StreamOptions(w: 900, h: 600, width: 1800))
        session.renderWhole(StreamOptions(w: 640, h: 480, width: 640), code: "L(1)\n")
        #expect(sizes.all == [1280, 900, 640])
    }

    @Test func feedWithoutAnEvaluatorReturnsNil() {
        var harness = Harness()
        #expect(harness.at(0) { $0.feed(code: "L(1)\n") } == nil)
    }

    @Test func analysisFieldsFromEvents() {
        var harness = Harness()
        var photo = PacedMark(.image, role: .photo, box: TestMarks.box(10, 10, 110, 110), at: CanvasPoint(10, 10))
        photo.action = PacedMark.HostAction(box: [10, 10, 100, 100], query: "a cat")
        var linked = PacedMark(.text("site"), at: CanvasPoint(5, 6))
        linked.action = PacedMark.HostAction(link: "https://example.com")
        var pointer = TestMarks.hostSpot(40, 50, role: .target)
        pointer.action = PacedMark.HostAction(ring: 12, box: [1, 2, 3, 4], label: "here", payload: "typed")
        let analysis = harness.at(0) {
            $0.ingest([.say("one"), .mark(photo), .say("two"), .mark(linked), .mark(pointer), .mark(TestMarks.L(1))])
        }
        #expect(analysis?.lines == ["one", "two"])
        #expect(analysis?.marks == 4)
        #expect(analysis?.inked == 3, "the host spot shows no ink")
        #expect(analysis?.picture == true)
        #expect(analysis?.firstLine == 0)
        #expect(analysis?.error == nil)
        #expect(
            analysis?.actions == [
                ProgramAction(
                    role: "photo", x: 10, y: 10, r: 0, box: [10, 10, 100, 100], label: nil, text: "a cat", line: 0, i: 0),
                ProgramAction(role: "link", x: 5, y: 6, r: 0, box: nil, label: nil, text: "https://example.com", line: 1, i: 1),
                ProgramAction(role: "target", x: 40, y: 50, r: 12, box: [1, 2, 3, 4], label: "here", text: "typed", line: 1, i: 2),
            ])
    }

    @Test func pictureRules() {
        func picture(_ marks: [PacedMark]) -> Bool {
            ProgramAnalysis(run: ProgramRun(output: ProgramOutput(marks: marks)), firstLine: 0, turnFirstMark: 0).picture
        }
        let loose = TestMarks.L(1)
        #expect(!picture([loose, loose]))
        #expect(picture([loose, loose, loose]), "a free sketch of a few strokes")
        #expect(!picture([TestMarks.ring(centre: 10, 10), TestMarks.ring(centre: 20, 20), TestMarks.ring(centre: 30, 30)]))
        #expect(!picture([PacedMark(.text("a")), PacedMark(.text("b")), PacedMark(.text("c"))]))
        #expect(!picture([PacedMark(.highlight), PacedMark(.highlight), PacedMark(.highlight)]))
        #expect(!picture(Array(repeating: TestMarks.hostSpot(1, 1, role: .type), count: 5)))
        #expect(picture([PacedMark(.image, role: .photo)]))
        #expect(!picture([PacedMark(.poly(points: []), role: .paper, isSourcePlate: true)]))
        #expect(picture([PacedMark(.poly(points: []), role: .paper)]))
    }

    @Test func tooManyMarksStopsTheProgramOnTheEventPath() {
        var harness = Harness()
        let marks = Array(repeating: ProgramEvent.mark(TestMarks.dot(1, 1, 3)), count: 2001)
        let analysis = harness.at(0) { $0.ingest([.say("a")] + marks) }
        #expect(analysis?.marks == 2000)
        #expect(analysis?.error?.contains("too many marks (the limit is 2000)") == true)
        #expect(analysis?.error?.hasSuffix("(kept the 2000 marks before it)") == true)
        #expect(harness.session.report?.errors == [], "the session holds its own error until done")
        harness.at(0) { $0.ingest([.mark(TestMarks.dot(2, 2, 3))], done: true) }
        #expect(harness.session.markCount == 2000)
        #expect(harness.session.report?.errors.count == 1)
    }

    @Test func nonASCIIProgramsSliceOnStatementEnds() {
        var harness = Harness(evaluator: ScriptEvaluator())
        let analysis = harness.at(0) { $0.feed(code: "say('naïve 😀 line')\nL(1)\nL(2)") }
        #expect(analysis?.lines == ["naïve 😀 line"])
        #expect(analysis?.marks == 1)
    }
}
