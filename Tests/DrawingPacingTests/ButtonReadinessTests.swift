import Testing

@testable import DrawingPacing

/// The five stacked fills and the words of a `num` badge, at one spot.
private func badgeMarks(at x: Double, _ y: Double) -> [PacedMark] {
    let box = TestMarks.box(x - 10, y - 10, x + 10, y + 10)
    var marks = (0..<5).map { _ in TestMarks.fillLayer(box: box, role: .num, together: true) }
    marks.append(TestMarks.fillLayer(box: box, role: .num))
    marks.append(TestMarks.text("1", box: box, role: .num))
    return marks
}

@Suite("Button readiness")
struct ButtonReadinessTests {
    /// Example P.1. This program has the marks it describes, and an underline 200 units long and 200 units away
    /// reproduces them.
    @Test func exampleP1() {
        var harness = Harness()
        let firstLine = Array(repeating: ProgramEvent.mark(TestMarks.dot(100, 100, 3)), count: 17)
        let secondLine: [PacedMark] =
            [TestMarks.hostSpot(100, 100, role: .target)] + badgeMarks(at: 100, 100)
            + [TestMarks.line([(200, 100), (400, 100)], role: .underline), TestMarks.button(700, 600)]
        harness.at(0) {
            $0.ingest([.say(words(8))] + firstLine + [.say(words(8))] + secondLine.map { .mark($0) }, done: true)
            $0.line(0)
            $0.lineLength(0, 3)
        }
        harness.at(3) {
            $0.line(1)
            $0.lineLength(1, 3)
        }
        harness.advance(to: 5.5)

        #expect(harness.release(25)?.mark.role == .underline)
        expectClose(harness.release(25)?.schedule?.placed.end, 4.827, tolerance: 1e-9)
        harness.expectRelease(26, rt: 4.5023)
        #expect(harness.buttonEvents.count == 1)
        #expect(harness.buttonEvents[0].mark == 26)
        expectClose(harness.buttonEvents[0].delay, 0.4747)
        expectClose(harness.buttonEvents[0].time + harness.buttonEvents[0].delay, 4.977)
    }

    /// Example P.2: a button's final beat has no end until `done`, so it is held.
    @Test func exampleP2() {
        var harness = Harness()
        let lineZero = (1...6).map { ProgramEvent.mark(TestMarks.L(Double($0) * 100)) }
        harness.at(0) {
            $0.ingest([.say(words(8))] + lineZero + [.say(words(8)), .mark(TestMarks.button(700, 600))])
            $0.line(0)
            $0.lineLength(0, 2.5)
        }
        harness.at(2.5) { $0.line(1) }
        harness.advance(to: 2.9)
        harness.expectRelease(6, rt: 2.58)
        #expect(harness.buttonEvents.isEmpty, "the last beat has no end yet")
        #expect(harness.session.pendingButtons == [6])

        harness.at(2.9) { $0.ingest([.mark(TestMarks.L(600 - 470.4))], done: true) }
        harness.expectRelease(7, rt: 2.9)
        expectClose(harness.release(7)?.schedule?.placed.end, 4.156, tolerance: 1e-9)
        #expect(harness.session.programMarkCount == 8)
        #expect(harness.buttonEvents.count == 1)
        #expect(harness.buttonEvents[0].mark == 6)
        expectClose(harness.buttonEvents[0].delay, 1.406, tolerance: 1e-6)
        expectClose(harness.buttonEvents[0].time + harness.buttonEvents[0].delay, 4.306, tolerance: 1e-6)
    }

    private func turnTwoWithButton(quirks: DrawingSession.Quirks) -> Harness {
        var harness = Harness(quirks: quirks)
        harness.at(0) {
            $0.ingest([.say(words(4)), .mark(TestMarks.L(100))], done: true)
            $0.line(0)
        }
        #expect(harness.session.programMarkCount == 1)
        harness.at(1.0) { $0.continueStream() }
        harness.at(1.1) {
            $0.ingest([.say(words(8)), .mark(TestMarks.button(700, 600)), .mark(TestMarks.L(300)), .mark(TestMarks.L(400))])
        }
        harness.at(1.2) { $0.line(1) }
        return harness
    }

    @Test func exampleP3WithTheDefaultStaleCount() {
        var harness = turnTwoWithButton(quirks: DrawingSession.Quirks(staleProgramMarkCount: true))
        harness.advance(to: 1.28)
        harness.expectRelease(2, rt: 1.28, p: 1.3)
        #expect(harness.buttonEvents.count == 1)
        #expect(harness.buttonEvents[0].mark == 2)
        expectClose(harness.buttonEvents[0].delay, 0.326, tolerance: 1e-6)
        #expect(harness.release(3) == nil, "before its beat's strokes i3 and i4")
    }

    /// The button waits for its beat like any other final beat.
    @Test func exampleP3AsDecided() {
        var harness = turnTwoWithButton(quirks: DrawingSession.Quirks())
        #expect(harness.session.programMarkCount == nil)
        harness.advance(to: 1.28)
        harness.expectRelease(2, rt: 1.28, p: 1.3)
        #expect(harness.buttonEvents.isEmpty)
        #expect(harness.session.pendingButtons == [2])

        harness.advance(to: 3)
        #expect(harness.release(4) != nil)
        #expect(harness.buttonEvents.isEmpty, "the program is not done, so the range still has no end")

        harness.at(3) { $0.ingest([], done: true) }
        #expect(harness.session.programMarkCount == 5)
        #expect(harness.buttonEvents.map(\.mark) == [2])
    }

    @Test func buttonOfAnEarlierBeatGoesOnNextLineEvenUndrawn() {
        var harness = Harness()
        harness.at(0) {
            $0.ingest(
                [.say(words(30)), .mark(TestMarks.button(700, 600)), .mark(TestMarks.L(100)), .mark(TestMarks.L(200)),
                 .say(words(8)), .mark(TestMarks.L(300))],
                done: true)
            $0.line(0)
        }
        harness.advance(to: 0.1)
        harness.expectRelease(0, rt: 0.08)
        #expect(harness.session.pendingButtons == [0], "strokes of its beat are still to come")

        // i1 and i2 are undrawn. `line(1)` lets the button go anyway, and it also ends line 0 first.
        harness.at(0.2) { $0.line(1) }
        #expect(harness.buttonEvents.map(\.mark) == [0])
        #expect(harness.session.pendingButtons.isEmpty)
    }

    @Test func finishLetsEverythingGo() {
        var harness = Harness()
        harness.at(0) {
            $0.ingest([.say(words(30)), .mark(TestMarks.button(700, 600)), .mark(TestMarks.L(100))])
            $0.line(0)
        }
        harness.advance(to: 0.1)
        #expect(harness.session.pendingButtons == [0])
        harness.at(0.2) { $0.finish() }
        #expect(harness.buttonEvents.map(\.mark) == [0])
    }

    @Test func linkedTextIsAButtonToo() {
        var linked = PacedMark(.text("site"), box: TestMarks.box(0, 0, 10, 10))
        linked.action = PacedMark.HostAction(link: "https://example.com")
        var harness = Harness()
        harness.at(0) {
            $0.ingest([.say(words(30)), .mark(linked)], done: true)
            $0.line(0)
        }
        harness.advance(to: 0.1)
        #expect(harness.buttonEvents.map(\.mark) == [0])
        // Text has no link: not a button.
        #expect(!PacedMark(.text("site")).isButtonMark)
        #expect(TestMarks.button(1, 1).isButtonMark)
    }

    /// A button comes up 0.15 s after the painted end of its beat's latest-ending mark, not its own.
    @Test func delayFollowsTheBeatsLatestPaintedEnd() {
        var harness = Harness()
        harness.at(0) {
            $0.ingest(
                [.say(words(30)), .mark(TestMarks.L(100)), .mark(TestMarks.button(700, 600))], done: true)
            $0.line(0)
        }
        harness.advance(to: 2)
        let strokeEnd = harness.release(0)?.schedule?.placed.end ?? 0
        let ready = harness.buttonEvents[0]
        expectClose(ready.time + ready.delay, strokeEnd + 0.15, tolerance: 1e-9)
    }

    /// Once its beat's marks have all been painted long ago, the delay is the bare settle time.
    @Test func delayNeverGoesBelowSettle() {
        var harness = Harness()
        harness.at(0) { $0.ingest([.say(words(30)), .mark(TestMarks.dot(1, 1, 3)), .mark(TestMarks.button(2, 2))]) }
        harness.at(0.01) { $0.line(0) }
        harness.advance(to: 0.5)
        #expect(harness.session.pendingButtons == [1])
        harness.at(10) { $0.finish() }
        expectClose(harness.buttonEvents[0].delay, 0.15, tolerance: 1e-12)
    }

    /// Marks released while ingesting read the says of the previous update, because the bridge updates its says after
    /// the stream has run. A button of a line heard before its say arrived is therefore filed under the older beat, and
    /// it follows that beat's painted end rather than its own.
    @Test func aMarkReleasedWhileIngestingReadsTheOldSays() {
        var harness = Harness()
        harness.at(0) {
            $0.ingest([.say(words(4)), .mark(TestMarks.L(100))], done: false)
            $0.line(0)
        }
        harness.at(0.5) { $0.line(1) }
        harness.at(1.5) {
            $0.ingest([.say(words(20)), .mark(TestMarks.button(700, 600)), .mark(TestMarks.L(500))])
        }
        harness.expectRelease(1, rt: 1.5)
        #expect(harness.session.beat(ofMark: 1) == 1, "its beat now reads 1")
        #expect(harness.session.pendingButtons == [1], "filed under beat 0, whose range was still open")
        let buttonEnd = harness.release(1)?.schedule?.placed.end ?? 0

        // The next release is what lets it go: beat 0's range has closed, and all of it is drawn.
        harness.advance(to: 1.7)
        #expect(harness.release(2) != nil)
        #expect(harness.buttonEvents.map(\.mark) == [1])
        let ready = harness.buttonEvents[0]
        expectClose(ready.time + ready.delay, buttonEnd + 0.15, tolerance: 1e-9)
        #expect(
            ready.time + ready.delay < (harness.release(2)?.schedule?.placed.end ?? 0),
            "it comes up before its real beat's stroke has finished")
    }

    /// A dropped mark never reaches `drawn`, so a button of that beat waits for a later `line(k)` or `finish()`.
    @Test func droppedMarksKeepTheirBeatsButtonWaiting() {
        var harness = Harness()
        harness.at(0) {
            $0.ingest(
                [.say(words(30)), .mark(TestMarks.button(700, 600)), .mark(TestMarks.L(100)), .mark(TestMarks.L(200)),
                 .say(words(8))],
                done: true)
            $0.line(0)
            $0.lineLength(0, 11)
        }
        harness.advance(to: 0.1)
        #expect(harness.session.pendingButtons == [0])
        harness.at(0.2) { $0.continueStream() }
        harness.advance(to: 5)
        #expect(harness.session.pendingButtons == [0])
        harness.at(5) { $0.finish() }
        #expect(harness.buttonEvents.map(\.mark) == [0])
    }

    /// `__turn` sits in the previous beat's range and never reaches `drawn`.
    @Test func aTurnMarkKeepsThePreviousBeatOpen() {
        var harness = Harness()
        harness.at(0) {
            $0.ingest([.say(words(30)), .mark(TestMarks.button(700, 600))])
            $0.line(0)
        }
        harness.advance(to: 0.1)
        harness.at(0.2) { $0.continueStream() }
        harness.at(0.3) { $0.ingest([.say(words(8)), .mark(TestMarks.L(100))], done: true) }
        // Beat 0's range is [0, 2): the button at 0 and the turn mark at 1.
        #expect(harness.session.says.map(\.at) == [0, 2])
        #expect(harness.session.pendingButtons == [0])
        harness.at(0.4) { $0.line(1) }
        #expect(harness.buttonEvents.map(\.mark) == [0])
    }

    @Test func soundTimingFollowsPlacedAndFallsBackForNothingPainted() {
        var harness = Harness()
        let edit = PacedMark(.edit(EditOperation(kind: .move, touched: [0])))
        harness.at(0) {
            $0.ingest([.say(words(30)), .mark(TestMarks.L(100)), .mark(edit)], done: true)
            $0.line(0)
        }
        harness.advance(to: 2)
        expectClose(harness.release(0)?.soundDelay, 0.47, tolerance: 1e-9)
        expectClose(harness.release(0)?.soundDuration, 0.84, tolerance: 1e-9)
        // Measured against the rounded `placed` data.
        expectClose(harness.release(1)?.soundDelay, 0.02, tolerance: 0.0006)
        expectClose(harness.release(1)?.soundDuration, 0.7, tolerance: 0.0011)
    }
}
