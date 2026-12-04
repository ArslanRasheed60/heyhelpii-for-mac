import Testing

@testable import DrawingPacing

@Suite("Line ownership")
struct OwnershipTests {
    /// Example J: `step(1); L(100)`, `say('first line')`, `L(200)`, `step(2)`, `L(300)`, `step(3)`, `L(400)`,
    /// `say('third line')`.
    private static let exampleJ: [ProgramEvent] = [
        .step(1), .mark(TestMarks.L(100)), .say("first line"), .mark(TestMarks.L(200)), .step(2),
        .mark(TestMarks.L(300)), .step(3), .mark(TestMarks.L(400)), .say("third line"),
    ]

    @Test func exampleJPacerLinesAndBridgeBeatsDisagree() {
        var harness = Harness()
        harness.at(0) { $0.ingest(Self.exampleJ) }

        #expect(harness.session.ownerLine(ofMark: 0) == 0)
        #expect(harness.session.ownerLine(ofMark: 1) == 0)
        #expect(harness.session.ownerLine(ofMark: 2) == 0)
        #expect(harness.session.ownerLine(ofMark: 3) == 1)

        #expect(harness.session.beat(ofMark: 0) == 0)
        #expect(harness.session.beat(ofMark: 1) == 0)
        #expect(harness.session.beat(ofMark: 2) == 0)
        #expect(harness.session.beat(ofMark: 3) == 0)
    }

    @Test func exampleJFirstLineReleasesItsThreeMarksOnly() {
        var harness = Harness()
        harness.at(0) {
            $0.ingest(Self.exampleJ, done: true)
            $0.line(0)
        }
        harness.advance(to: 3)
        #expect(harness.releases.map(\.index) == [0, 1, 2])
        expectClose(harness.releases[0].pace, 0.306, tolerance: 0.0006)
        expectClose(harness.releases[0].releaseTime, 0.08)
        #expect(harness.session.pacer?.items[3].plannedTime == nil)

        harness.at(3) { $0.line(1) }
        harness.advance(to: 3.2)
        #expect(harness.releases.map(\.index) == [0, 1, 2, 3])
        expectClose(harness.release(3)?.releaseTime, 3.08)
    }

    @Test func ruleTable() {
        var ownership = LineOwnership()
        let stepOne = StepKey(step: 1, turn: nil)
        let stepTwo = StepKey(step: 2, turn: nil)

        // Before the first say of its step: that say, once it arrives.
        #expect(ownership.mark(0, step: stepOne).isEmpty)
        #expect(ownership.waiting == [0])
        #expect(ownership.say(line: 0, step: stepOne) == [.init(marks: [0], line: 0)])

        // After a say in the same step: that say.
        #expect(ownership.mark(1, step: stepOne) == [.init(marks: [1], line: 0)])

        // In a step with no say: the line before it, when the step closes.
        #expect(ownership.mark(2, step: stepTwo).isEmpty)
        #expect(ownership.mark(3, step: stepTwo).isEmpty)
        #expect(ownership.waiting == [2, 3])
        #expect(ownership.closeStep() == .init(marks: [2, 3], line: 0))
        #expect(ownership.closeStep() == nil)
    }

    @Test func noSayAnywhereMeansNoLine() {
        var ownership = LineOwnership()
        _ = ownership.mark(0, step: StepKey(step: 1, turn: nil))
        #expect(ownership.closeStep() == .init(marks: [0], line: DrawingPacer.noLine))
    }

    @Test func stepKeyIncludesTheTurn() {
        var ownership = LineOwnership()
        _ = ownership.say(line: 0, step: StepKey(step: 1, turn: nil))
        // Step 1 of turn 2 is a new step, even though the number is the same.
        #expect(ownership.mark(1, step: StepKey(step: 1, turn: 2)).isEmpty)
        #expect(ownership.waiting == [1])
    }

    /// The holding rule: a run of marks in a say-less step waits, even when its eventual line is already heard.
    @Test func saylessStepIsHeldUntilTheNextStepEvenWhenTheLineIsHeard() {
        var harness = Harness()
        harness.at(0) {
            $0.ingest([.step(1), .say(words(8)), .mark(TestMarks.L(100))])
            $0.line(0)
        }
        harness.advance(to: 0.5)
        #expect(harness.releases.map(\.index) == [0])

        harness.at(0.5) { $0.ingest([.step(2), .mark(TestMarks.L(200)), .mark(TestMarks.L(300))]) }
        harness.advance(to: 2)
        #expect(harness.releases.map(\.index) == [0], "unowned marks block everything after them")
        #expect(harness.session.pacer?.items[1].line == nil)

        harness.at(2) { $0.ingest([.step(3)]) }  // no mark yet: stepping alone closes nothing
        harness.advance(to: 2.5)
        #expect(harness.releases.map(\.index) == [0])

        harness.at(2.5) { $0.ingest([.mark(TestMarks.L(400))]) }  // the next step begins: the held run goes to line 0
        #expect(harness.session.ownerLine(ofMark: 1) == 0)
        #expect(harness.session.ownerLine(ofMark: 2) == 0)
        #expect(harness.session.ownerLine(ofMark: 3) == nil)
        harness.advance(to: 3.5)
        #expect(harness.releases.map(\.index) == [0, 1, 2], "the new step's own mark still waits for its say")
    }

    @Test func doneClosesAHeldStep() {
        var harness = Harness()
        harness.at(0) {
            $0.ingest([.step(1), .say(words(8)), .step(2), .mark(TestMarks.L(100))])
            $0.line(0)
        }
        harness.advance(to: 0.5)
        #expect(harness.releases.isEmpty)
        harness.at(0.5) { $0.ingest([], done: true) }
        #expect(harness.session.ownerLine(ofMark: 0) == 0)
        #expect(harness.releases.map(\.index) == [0])
    }

    /// Example I: marks with no say at `done` get line −1 and run at pace 1.
    @Test func marksWithNoSayAtDoneBecomeNoLine() {
        var harness = Harness()
        harness.at(0) {
            $0.ingest([.mark(TestMarks.L(100)), .mark(TestMarks.L(300)), .mark(TestMarks.dot(345, 500, 5))])
        }
        harness.advance(to: 1)
        #expect(harness.releases.isEmpty)
        #expect(harness.session.ownerLine(ofMark: 0) == nil)

        harness.at(1) { $0.ingest([], done: true) }
        #expect(harness.session.ownerLine(ofMark: 0) == DrawingPacer.noLine)
        harness.advance(to: 3)
        harness.expectRelease(0, rt: 1.0, p: 1, gap: 0.63)
        harness.expectRelease(1, rt: 1.63, p: 1, gap: 0.63)
        harness.expectRelease(2, rt: 2.26, p: 1, gap: 0.06)
    }

    @Test func aSayAtAMarksIndexGoesBeforeThatMark() {
        var harness = Harness()
        harness.at(0) { $0.ingest([.say("a"), .mark(TestMarks.L(100)), .say("b"), .mark(TestMarks.L(200))]) }
        #expect(harness.session.ownerLine(ofMark: 0) == 0)
        #expect(harness.session.ownerLine(ofMark: 1) == 1)
        // The first line closes when the next say arrives; the last stays open until done.
        #expect(harness.session.pacer?.closedThrough == 0)
    }

    @Test func beatRuleIgnoresSteps() {
        let says = [
            ProgramSay(text: "a", at: 0, step: 1), ProgramSay(text: "b", at: 2, step: 2),
            ProgramSay(text: "c", at: 5, step: 3),
        ]
        #expect(BeatRule.beat(ofMark: 0, says: says) == 0)
        #expect(BeatRule.beat(ofMark: 1, says: says) == 0)
        #expect(BeatRule.beat(ofMark: 2, says: says) == 1)
        #expect(BeatRule.beat(ofMark: 4, says: says) == 1)
        #expect(BeatRule.beat(ofMark: 5, says: says) == 2)
        #expect(BeatRule.beat(ofMark: 0, says: []) == 0)
        // A mark before the first say still counts as beat 0.
        #expect(BeatRule.beat(ofMark: 0, says: [ProgramSay(text: "a", at: 3, step: 1)]) == 0)
    }

    @Test func recorderCarriesStepAndTurn() throws {
        var recorder = ProgramRecorder()
        try recorder.record(.mark(TestMarks.L(100)))
        try recorder.record(.step(3))
        try recorder.record(.say("a"))
        try recorder.record(.mark(TestMarks.L(200)))
        #expect(recorder.output.marks[0].step == 1)
        #expect(recorder.output.marks[0].turn == nil)
        #expect(recorder.output.says[0] == ProgramSay(text: "a", at: 1, step: 3))
        #expect(recorder.output.marks[1].step == 3)

        try recorder.record(.turn(number: 2, keep: 1))
        #expect(recorder.currentStep == 1)
        #expect(recorder.currentTurn == 2)
        #expect(recorder.output.marks[2].isTurnMark)
        #expect(recorder.output.marks[2].editOperation?.keep == 1)
        #expect(recorder.output.marks[2].step == 1)
        #expect(recorder.output.marks[2].turn == 2)

        try recorder.record(.say("b"))
        #expect(recorder.output.says[1] == ProgramSay(text: "b", at: 3, step: 1, turn: 2))
        try recorder.record(.mark(TestMarks.L(300)))
        #expect(recorder.output.marks[3].turn == 2)
    }

    @Test func aMarkMayCarryItsOwnStep() throws {
        var recorder = ProgramRecorder()
        try recorder.record(.mark(TestMarks.line([(0, 0), (1, 1)], step: 9)))
        #expect(recorder.output.marks[0].step == 9)
    }

    @Test func theLimitIs2000Marks() throws {
        var recorder = ProgramRecorder()
        for _ in 0..<PacingConstants.markLimit { try recorder.record(.mark(TestMarks.L(1))) }
        #expect(throws: ProgramRecorderError.tooManyMarks) {
            try recorder.record(.mark(TestMarks.L(1)))
        }
        #expect(recorder.output.marks.count == 2000)
    }

    @Test func recorderWarningsAreUniqueAndCapped() {
        var recorder = ProgramRecorder()
        recorder.warn("a")
        recorder.warn("a")
        #expect(recorder.output.warnings == ["a"])
        for index in 0..<100 { recorder.warn("\(index)") }
        #expect(recorder.output.warnings.count == 40)
    }
}
