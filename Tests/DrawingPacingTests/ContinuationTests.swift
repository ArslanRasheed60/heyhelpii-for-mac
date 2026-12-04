import Testing

@testable import DrawingPacing

@Suite("Continuation")
struct ContinuationTests {
    private static let turnOne =
        "say('one two three four five six seven eight')\nL(100)\nL(200)\nL(300)\nsay('second')\nL(400)\nL(500)"

    /// Example O up to and including the new turn's first release.
    private func exampleO() -> (harness: Harness, continuation: ContinuationResult?) {
        var harness = Harness(evaluator: ScriptEvaluator())
        harness.at(0) {
            $0.feed(code: Self.turnOne)
            $0.line(0)
        }
        let result = harness.at(1.0) { $0.continueStream() }
        return (harness, result)
    }

    @Test func exampleOContinue() {
        let (harness, result) = exampleO()
        #expect(harness.releases.map(\.index) == [0, 1])
        #expect(result?.firstLine == 2)
        #expect(result?.marks == 2)
        #expect(result?.keep == 2)
        #expect(result?.turn == 2)
        #expect(result?.start == 4)
        #expect(result?.code.hasSuffix("L(400)\n__turn(2, 2);") == true)
        #expect(result?.code.contains("L(500)") == false, "L(500) is cut off")
        #expect(result?.releasedIndices == [0, 1])

        // Marks 2 and 3 are flagged dropped, and are not on the card.
        #expect(!harness.session.isDropped(0))
        #expect(!harness.session.isDropped(1))
        #expect(harness.session.isDropped(2))
        #expect(harness.session.isDropped(3))
        #expect(harness.session.log?.marks[2].dropped == true)

        // In-flight marks are unaffected: i1's ink still runs 0.8875 to 1.7275, and nothing was erased.
        harness.expectRelease(1, ink: 0.8875, inkEnd: 1.7275)
        #expect(harness.eraseEvents.isEmpty)
        #expect(harness.session.visibleCount == 2)
        #expect(harness.session.state == .open)
        #expect(harness.session.pacer?.items.map(\.index) == [0, 1])
    }

    @Test func exampleOFullSequence() {
        var (harness, _) = exampleO()
        let analysis = harness.at(1.5) {
            $0.feed(code: "step(1); say('new turn words')\nL(600)\n", done: true)
        }
        #expect(analysis?.lines.count == 3)
        #expect(analysis?.marks == 6)
        #expect(analysis?.firstLine == 2)

        let log = harness.session.log
        #expect(log?.marks[4].isTurn == true)
        #expect(log?.marks[4].dur == 0)
        #expect(log?.marks[4].adv == 0)
        #expect(log?.marks[5].i == 5)
        #expect(log?.marks[5].line == 2)
        #expect(harness.session.ownerLine(ofMark: 5) == 2)

        // The old frozen gap still holds back the new turn's first mark: 0.8675 + 0.7875.
        harness.at(1.5) { $0.line(2) }
        expectClose(harness.session.pacer?.items.last?.plannedTime, 1.655)

        harness.advance(to: 1.655)
        harness.expectRelease(5, rt: 1.655, p: 1.4, ink: 2.0417, inkEnd: 2.8817, flight: 0.3667)

        // Dropped marks never draw.
        harness.advance(to: 5)
        #expect(harness.releases.map(\.index) == [0, 1, 5])
        #expect(harness.session.isFinished)
    }

    /// O.2: an unfinished trailing statement is not part of what stays.
    @Test func exampleO2() {
        var harness = Harness(evaluator: ScriptEvaluator())
        harness.at(0) {
            $0.feed(code: "say('one two three four')\nL(100)\nL(200)\nline([[1,2],")
            $0.line(0)
        }
        harness.advance(to: 0.5)
        #expect(harness.releases.map(\.index) == [0])
        let result = harness.at(0.5) { $0.continueStream() }
        #expect(result?.code.hasSuffix("L(200)\n__turn(2, 1);") == true)
        #expect(result?.firstLine == 1)
        #expect(result?.marks == 1)
    }

    @Test func exampleO3Continuation() {
        var (harness, _) = exampleO()
        harness.at(1.5) {
            $0.feed(code: "step(1); say('new turn words')\nL(600)\n", done: true)
            $0.line(2)
        }
        harness.advance(to: 3)
        let result = harness.at(3) { $0.continueStream() }
        #expect(result?.firstLine == 3)
        #expect(result?.marks == 3)
        #expect(result?.keep == 2, "a dropped mark still reads as not released, so the old keep comes back")
        #expect(result?.turn == 3)
        #expect(result?.code.hasSuffix("__turn(3, 2);") == true)
        // Live, `dropRange` protects the released stroke. It stays on the card.
        #expect(harness.session.visibleCount == 3)
        #expect(!harness.session.isDropped(5))
        #expect(result?.releasedIndices == [0, 1, 5])
    }

    /// The released indices are kept.
    @Test func exampleO3Replay() {
        var (harness, _) = exampleO()
        harness.at(1.5) {
            $0.feed(code: "step(1); say('new turn words')\nL(600)\n", done: true)
            $0.line(2)
        }
        harness.advance(to: 3)
        let result = harness.at(3) { $0.continueStream() }
        guard let result else {
            Issue.record("continueStream returned nil")
            return
        }

        func painted(_ report: WholeCardReport?) -> [Double] {
            (report?.marks ?? []).compactMap { entry -> Double? in
                guard entry.schedule != nil, case .line(let points, _, _) = entry.mark.shape else { return nil }
                return points.first??.y
            }
        }

        var original = Harness(evaluator: ScriptEvaluator())
        let originalReport = original.at(0) {
            $0.renderWhole(Harness.canvas, code: result.code)
        }
        #expect(painted(originalReport) == [100, 200], "the earlier behaviour, evaluated in the contract")

        var decided = Harness(evaluator: ScriptEvaluator())
        let decidedReport = decided.at(0) {
            $0.renderWhole(Harness.canvas, code: result.code, releasedIndices: Set(result.releasedIndices))
        }
        #expect(painted(decidedReport) == [100, 200, 600], "the really-drawn stroke stays")
        #expect(decidedReport?.visibleCount == 3)
    }

    @Test func firstLineCountsLinesNeverHeard() {
        var harness = Harness()
        harness.at(0) {
            $0.ingest([.say("one"), .say("two"), .say("three")])
        }
        #expect(harness.at(0.1) { $0.continueStream() }?.firstLine == 3)
    }

    @Test func theTurnMarkUsesAnIndex() {
        var harness = Harness()
        harness.at(0) {
            $0.ingest([.say(words(8)), .mark(TestMarks.L(100))], done: true)
            $0.line(0)
        }
        harness.advance(to: 1)
        let result = harness.at(1) { $0.continueStream() }
        #expect(result?.start == 1)
        harness.at(1.1) { $0.ingest([.say(words(4)), .mark(TestMarks.L(200))], done: true) }
        #expect(harness.session.markCount == 3)
        #expect(harness.session.ownerLine(ofMark: 2) == 1)
        #expect(harness.session.log?.marks[1].isTurn == true)
        // Turn marks are not paced and never painted.
        #expect(harness.session.pacer?.items.map(\.index) == [0, 2])
        harness.at(1.2) { $0.line(1) }
        harness.advance(to: 3)
        #expect(harness.releases.map(\.index) == [0, 2])
    }

    @Test func eventPathMirrorsTheCodePath() {
        var harness = Harness()
        harness.at(0) {
            $0.ingest(
                [.say(words(8)), .mark(TestMarks.L(100)), .mark(TestMarks.L(200)), .mark(TestMarks.L(300)), .say("second"),
                 .mark(TestMarks.L(400))])
            $0.line(0)
        }
        let result = harness.at(1) { $0.continueStream() }
        #expect(result?.firstLine == 2)
        #expect(result?.marks == 2)
        #expect(result?.code == "__turn(2, 2);")
        let analysis = harness.at(1.5) {
            $0.ingest([.step(1), .say(words(3)), .mark(TestMarks.L(600))], done: true)
        }
        #expect(analysis?.marks == 6)
        #expect(analysis?.firstLine == 2)
        harness.at(1.5) { $0.line(2) }
        harness.advance(to: 2)
        harness.expectRelease(5, rt: 1.655, p: 1.4, flight: 0.3667)
    }

    /// The new turn's actions and lines only cover this turn's marks.
    @Test func analysisOnlyReportsThisTurnsMarks() {
        var harness = Harness()
        harness.at(0) {
            $0.ingest([.say(words(8)), .mark(TestMarks.hostSpot(1, 1, role: .target)), .mark(TestMarks.ring(centre: 100, 100))], done: true)
            $0.line(0)
        }
        harness.advance(to: 2)
        harness.at(2) { $0.continueStream() }
        let analysis = harness.at(2.1) {
            $0.ingest([.say(words(2)), .mark(TestMarks.hostSpot(2, 2, role: .hover))], done: true)
        }
        #expect(analysis?.actions.map(\.role) == ["hover"])
        #expect(analysis?.actions.first?.line == 1)
        #expect(analysis?.pointingLines == [1])
    }

    /// A failed program keeps its runnable prefix. Example N.2.
    @Test func aFailedProgramKeepsItsRunnablePrefix() {
        var harness = Harness(evaluator: ScriptEvaluator())
        let code = "say('one two three four')\nL(100)\nnosuch(1)\nL(200)\nstep(2); say('second')\nL(300)\n"
        harness.at(0) {
            $0.feed(code: code)
            $0.line(0)
        }
        harness.advance(to: 1)
        harness.expectRelease(0, rt: 0.08)
        let result = harness.at(1) { $0.continueStream() }
        #expect(result?.code.hasSuffix("L(100)\n__turn(2, 1);") == true)
        #expect(result?.code.contains("nosuch") == false)
        #expect(result?.keep == 1)
        #expect(result?.start == 1)
        #expect(harness.session.markCount == 1)

        // The session goes on, incrementally, from exactly what ran.
        let next = harness.at(1.1) { $0.feed(code: "say('again')\nL(500)\n", done: true) }
        #expect(next?.error == nil)
        #expect(next?.marks == 3)
        #expect(next?.lines == ["one two three four", "again"])
        #expect(harness.session.log?.mode == .incremental)
    }

    /// Marks a failed statement made before it threw are erased, since they are not part of what stays.
    @Test func marksFromTheFailedStatementAreErasedBriskly() {
        // A statement that pushes marks and then throws: only a custom evaluator can do it.
        struct Thrower: ProgramEvaluator {
            var recorder = ProgramRecorder()
            func makeFresh() -> any ProgramEvaluator { Thrower() }
            var output: ProgramOutput { recorder.output }
            func parseError(in code: String) -> String? { nil }
            mutating func evaluate(_ chunk: String, statementStarts: [Int]) -> ProgramFault? {
                for piece in chunk.split(separator: "\n") {
                    if piece == "boom()" {
                        try? recorder.record(.mark(TestMarks.dot(50, 50, 3)))
                        try? recorder.record(.mark(TestMarks.dot(60, 60, 3)))
                        return ProgramFault(kind: .runtime, message: "boom", line: 1)
                    }
                    if piece == "say()" { try? recorder.record(.say("words here")) }
                    if piece == "stroke()" { try? recorder.record(.mark(TestMarks.dot(10, 10, 3))) }
                }
                return nil
            }
        }
        var harness = Harness(evaluator: Thrower())
        harness.at(0) {
            $0.line(0)
            $0.lineLength(0, 10)
            $0.feed(code: "say()\nstroke()\nboom()\nz")
        }
        harness.advance(to: 1)
        #expect(harness.session.visibleCount == 3)

        let result = harness.at(1) { $0.continueStream() }
        #expect(result?.start == 1)
        #expect(result?.keep == 1)
        #expect(harness.session.markCount == 1)
        let motions = harness.eraseEvents.flatMap { $0 }
        #expect(motions.map(\.index) == [2, 1], "reverse order")
        expectClose(motions[1].delay - motions[0].delay, 0.03, tolerance: 1e-12)
    }

    /// A new turn's marks with no say go to the old turn's last line. If it is over, they rush.
    @Test func aNewTurnWithNoSayUsesTheOldLastLine() {
        var harness = Harness()
        harness.at(0) {
            $0.ingest([.say(words(2)), .mark(TestMarks.L(100))], done: true)
            $0.line(0)
        }
        harness.advance(to: 3)
        harness.at(3) { $0.continueStream() }
        harness.at(3.1) { $0.ingest([.mark(TestMarks.L(200)), .mark(TestMarks.L(300))], done: true) }
        #expect(harness.session.ownerLine(ofMark: 2) == 0)
        harness.advance(to: 4)
        harness.expectRelease(2, rt: 3.1, p: 0.1)
        harness.expectRelease(3, p: 0.1)
        #expect(harness.session.isFinished)
    }

    /// If that line was never heard, they are held forever and `isFinished` stays false.
    @Test func aNewTurnWithNoSayHeldByAnUnheardLine() {
        var harness = Harness()
        harness.at(0) { $0.ingest([.say(words(2))], done: true) }
        #expect(harness.session.isFinished)
        harness.at(1) { $0.continueStream() }
        #expect(!harness.session.isFinished)
        harness.at(1.1) { $0.ingest([.mark(TestMarks.L(200))], done: true) }
        harness.advance(to: 10)
        #expect(harness.releases.isEmpty)
        #expect(!harness.session.isFinished)
    }

    @Test func whatSurvivesAContinuation() {
        var harness = Harness()
        harness.at(0) {
            $0.ingest([.say(words(8)), .mark(TestMarks.L(100))], done: true)
            $0.line(0)
            $0.lineLength(0, 3)
        }
        harness.advance(to: 1)
        let penAt = harness.session.penFlights?.penAt
        let landsAt = harness.session.penFlights?.penLandsAt
        let released = harness.session.pacer?.releasedCount
        harness.at(1) { $0.continueStream() }
        #expect(harness.session.penFlights?.penAt == penAt)
        #expect(harness.session.penFlights?.penLandsAt == landsAt)
        #expect(harness.session.pacer?.releasedCount == released)
        #expect(harness.session.pacer?.lines.count == 1)
        #expect(harness.session.lineTexts.count == 1)
        #expect(harness.session.timeline()?.lines[0].start == 0)
        #expect(harness.session.timeline()?.lines[0].length == 3)
        #expect(harness.session.state == .open)
        #expect(harness.session.pacer?.programDone == false)
    }

    @Test func continueStreamCanRepeatWithoutANewTurnInBetween() {
        var harness = Harness()
        harness.at(0) {
            $0.ingest([.say(words(8)), .mark(TestMarks.L(100))], done: true)
            $0.line(0)
        }
        harness.advance(to: 1)
        harness.at(1) { $0.continueStream() }
        let second = harness.at(1.1) { $0.continueStream() }
        #expect(second?.turn == 2, "no new turn mark has run yet")
        harness.at(1.2) { $0.ingest([.say(words(2)), .mark(TestMarks.L(200))], done: true) }
        #expect(harness.session.markCount == 3)
        #expect(harness.session.log?.marks.filter(\.isTurn).count == 1)
    }

    @Test func turnsCountUp() {
        var harness = Harness()
        harness.at(0) {
            $0.ingest([.say(words(8)), .mark(TestMarks.L(100))], done: true)
            $0.line(0)
        }
        harness.advance(to: 1)
        #expect(harness.at(1) { $0.continueStream() }?.turn == 2)
        harness.at(1.1) { $0.ingest([.say(words(2)), .mark(TestMarks.L(200))], done: true) }
        #expect(harness.at(1.2) { $0.continueStream() }?.turn == 3)
    }

    @Test func aContinuationOnADoneProgramAcceptsNewLines() {
        var harness = Harness(evaluator: ScriptEvaluator())
        harness.at(0) {
            $0.feed(code: "say('one two')\nL(100)\n", done: true)
            $0.line(0)
        }
        harness.advance(to: 3)
        #expect(harness.session.isFinished)
        harness.at(3) { $0.continueStream() }
        #expect(!harness.session.isFinished)
        harness.at(3) {
            $0.feed(code: "step(1); say('three more words')\nL(200)\n", done: true)
            $0.line(1)
        }
        harness.advance(to: 5)
        #expect(harness.releases.map(\.index) == [0, 2])
        #expect(harness.session.isFinished)
    }

    @Test func continuationReadsAsFinishedForTheModel() {
        var harness = Harness()
        harness.at(0) {
            $0.ingest([.say(words(8)), .mark(TestMarks.L(100))], done: true)
            $0.line(0)
        }
        harness.advance(to: 1)
        #expect(harness.session.cardStateRequest == CardStateRequest(reportsFinished: false))
        harness.at(1) { $0.continueStream() }
        #expect(harness.session.cardStateRequest == CardStateRequest(reportsFinished: true))
    }

    @Test func piecesAreStrippedFromTheKeptProgram() {
        var harness = Harness(evaluator: ScriptEvaluator(), pieces: "// helpers")
        harness.at(0) {
            $0.feed(code: "say('a b')\nL(100)\n\n")
            $0.line(0)
        }
        harness.advance(to: 0.5)
        let result = harness.at(0.5) { $0.continueStream() }
        #expect(result?.code.hasPrefix("say('a b')") == true)
        #expect(result?.code.contains("helpers") == false)
    }
}
