import Testing

@testable import DrawingPacing

/// Example Q's card: a ring on screen, a sticky with its words, a ring on the sticky, three loose lines, an unroled
/// arrow, a highlight; then an unheard line with a ring.
private func exampleQ() -> Harness {
    let paper = TestMarks.box(400, 100, 600, 300)
    var marks: [PacedMark] = [TestMarks.ring(centre: 100, 600)]
    marks += (0..<5).map { _ in TestMarks.fillLayer(box: paper, role: .paper, together: true) }
    marks.append(TestMarks.text("words on the sticky", box: TestMarks.box(420, 150, 580, 180)))
    marks.append(TestMarks.ring(centre: 500, 200))
    marks += [TestMarks.L(450), TestMarks.L(500), TestMarks.L(550)]
    let arrowPoints: [CanvasPoint?] = [CanvasPoint(700, 500), CanvasPoint(800, 500)]
    marks.append(PacedMark(.arrow(points: arrowPoints), box: .enclosing(arrowPoints)))
    marks.append(PacedMark(.highlight, box: TestMarks.box(900, 600, 1000, 620)))

    var harness = Harness()
    harness.at(0) {
        $0.ingest(
            [.say(words(12))] + marks.map { .mark($0) } + [.say(words(4)), .mark(TestMarks.ring(centre: 1100, 100))],
            done: true)
        $0.line(0)
        $0.lineLength(0, 12)
    }
    harness.advance(to: 11)
    return harness
}

@Suite("Screen change")
struct ScreenChangeTests {
    @Test func exampleQDropPointing() {
        var harness = exampleQ()
        #expect(harness.session.visibleCount == 13)
        #expect(harness.releases.count == 13)

        let result = harness.at(11) { $0.dropPointing() }
        #expect(result == DropPointingResult(dropped: 2, left: 11))
        // The on-screen ring and the highlight go, in reverse index order, staggered 0.03, 0.4 s each. The ring on
        // the sticky, the loose lines and the arrow stay.
        let motions = harness.eraseEvents.flatMap { $0 }
        #expect(motions.map(\.index) == [12, 0])
        expectClose(motions[0].delay, 0, tolerance: 1e-12)
        expectClose(motions[1].delay, 0.03, tolerance: 1e-12)
        for motion in motions { expectClose(motion.duration, 0.4, tolerance: 1e-12) }
        // The highlight fades. The ring's pen runs back.
        #expect(motions[0].fades && !motions[0].runsPenBack)
        #expect(motions[1].runsPenBack && !motions[1].fades)
        #expect(harness.session.visibleCount == 11)
        #expect(harness.session.isDropped(0))
        #expect(harness.session.isDropped(12))
    }

    @Test func exampleQPendingPointingMarkStillReleases() {
        var harness = exampleQ()
        harness.at(11) { $0.dropPointing() }
        #expect(harness.release(13) == nil)
        harness.at(12) { $0.line(1) }
        harness.advance(to: 13)
        #expect(harness.release(13) != nil)
        #expect(harness.session.visibleCount == 12)
    }

    @Test func exampleQKeepNotesOnly() {
        var harness = exampleQ()
        harness.at(11) { $0.dropPointing() }
        harness.at(12) { $0.line(1) }
        harness.advance(to: 13)
        let result = harness.at(13) { $0.keepNotesOnly() }
        #expect(result == KeepNotesResult(kept: 7, dropped: 5))
        // Sticky parts and the ring on it stay; loose lines, the arrow and the new ring go.
        #expect(harness.session.visibleCount == 7)
        #expect(harness.session.isDropped(13))
    }

    @Test func keepNotesOnlyWithNoCardErasesNothing() {
        var harness = Harness()
        harness.at(0) {
            $0.ingest([.say(words(8)), .mark(TestMarks.ring(centre: 100, 100)), .mark(TestMarks.L(450))], done: true)
            $0.line(0)
        }
        harness.advance(to: 3)
        #expect(harness.at(3) { $0.keepNotesOnly() } == KeepNotesResult(kept: 0, dropped: 0))
        #expect(harness.eraseEvents.isEmpty)
        #expect(harness.session.visibleCount == 2)
    }

    @Test func dropPointingWithNoCard() {
        var harness = Harness()
        harness.at(0) {
            $0.ingest([.say(words(8)), .mark(TestMarks.ring(centre: 100, 100)), .mark(TestMarks.L(450))], done: true)
            $0.line(0)
        }
        harness.advance(to: 3)
        #expect(harness.at(3) { $0.dropPointing() } == DropPointingResult(dropped: 1, left: 1))
    }

    /// Both work only on visible marks, so what has not been released is untouched.
    @Test func pendingMarksAreUnaffected() {
        var harness = Harness()
        harness.at(0) { $0.ingest([.say(words(8)), .mark(TestMarks.ring(centre: 100, 100))], done: true) }
        #expect(harness.at(0.1) { $0.dropPointing() } == DropPointingResult(dropped: 0, left: 0))
        #expect(harness.eraseEvents.isEmpty)
        harness.at(0.2) { $0.line(0) }
        harness.advance(to: 1)
        #expect(harness.release(0) != nil)
    }

    /// `role:'tie'` stays with the notes, but a tie that is not on a card is not a pointing mark either.
    @Test func keepNotesOnlyKeepsTies() {
        var harness = Harness()
        let tie = TestMarks.line([(1000, 700), (1100, 700)], role: .tie)
        harness.at(0) {
            $0.ingest(
                [.say(words(12)), .mark(TestMarks.fillLayer(box: TestMarks.box(0, 0, 100, 100), role: .paper)), .mark(tie),
                 .mark(TestMarks.L(450))],
                done: true)
            $0.line(0)
            $0.lineLength(0, 12)
        }
        harness.advance(to: 5)
        #expect(harness.at(5) { $0.keepNotesOnly() } == KeepNotesResult(kept: 2, dropped: 1))
    }

    @Test func pointingRoles() {
        let roles: [MarkRole] = [
            .point, .target, .hover, .type, .ring, .frame, .underline, .check, .cross, .strike, .scroll, .label, .num,
            .connect, .trace,
        ]
        for role in roles { #expect(PacedMark(.other("x"), role: role).pointsAtScreen, "\(role)") }
        #expect(PacedMark(.highlight).pointsAtScreen)
        #expect(!PacedMark(.line(points: [])).pointsAtScreen)
        #expect(!PacedMark(.line(points: []), role: .tie).pointsAtScreen)
        #expect(!PacedMark(.line(points: []), role: .paper).pointsAtScreen)
        #expect(!PacedMark(.other("x"), role: .copy).pointsAtScreen)
    }

    @Test func cardMarks() {
        #expect(PacedMark(.poly(points: []), role: .paper).isCardMark)
        #expect(PacedMark(.other("x"), role: .photo).isCardMark)
        #expect(PacedMark(.image).isCardMark)
        #expect(PacedMark(.image, role: .key).isCardMark)
        #expect(!PacedMark(.image, role: .source).isCardMark)
        #expect(PacedMark(.scene3d).isCardMark)
        #expect(PacedMark(.part3d()).isCardMark)
        #expect(PacedMark(.label3d("x")).isCardMark)
        #expect(PacedMark(.other("x"), hasStage: true).isCardMark)
        #expect(!PacedMark(.stage3d).isCardMark, "stage3d itself is not a card mark")
        #expect(!PacedMark(.line(points: [])).isCardMark)
    }

    @Test func onCardMeansTheCentreIsWithin12Units() {
        let test = ScreenClassification.onCardTest(cardBoxes: [TestMarks.box(100, 100, 200, 200)])
        #expect(test != nil)
        #expect(test?(TestMarks.box(120, 120, 130, 130)) == true)
        // The centre, not the box: this box sticks out, but its centre is in.
        #expect(test?(TestMarks.box(150, 90, 170, 110)) == true)
        #expect(test?(TestMarks.box(211, 150, 213, 150)) == true)
        #expect(test?(TestMarks.box(214, 150, 214, 150)) == false)
        #expect(test?(TestMarks.box(150, 86, 150, 90)) == true)
        #expect(test?(TestMarks.box(150, 87, 150, 87)) == false)
        #expect(ScreenClassification.onCardTest(cardBoxes: []) == nil)
    }

    /// The on-card test prefers where the painter says a mark really is.
    @Test func aDrawnBoxWinsOverTheMarksOwn() {
        var harness = Harness()
        harness.at(0) {
            $0.ingest(
                [.say(words(12)), .mark(TestMarks.fillLayer(box: TestMarks.box(0, 0, 100, 100), role: .paper)),
                 .mark(TestMarks.ring(centre: 50, 50))],
                done: true)
            $0.line(0)
            $0.lineLength(0, 12)
        }
        harness.advance(to: 3)
        harness.session.noteDrawnBox(1, box: TestMarks.box(600, 600, 700, 700))
        #expect(harness.at(3) { $0.dropPointing() } == DropPointingResult(dropped: 1, left: 1))
    }

    @Test func lineClassificationFollowsTheBeatRule() {
        let paper = TestMarks.fillLayer(box: TestMarks.box(0, 0, 100, 100), role: .paper)
        let marks = [
            TestMarks.ring(centre: 500, 500),  // beat 0, off the card: pointing
            paper,  // beat 1: a card
            TestMarks.ring(centre: 50, 50),  // beat 1, on the card: a card
            TestMarks.ring(centre: 500, 500),  // beat 2, off the card: pointing
            TestMarks.L(700),  // beat 3: neither
            TestMarks.ring(centre: 500, 500),  // beat 4: pointing
            PacedMark(.image, box: TestMarks.box(0, 0, 10, 10)),  // beat 4: a card as well
        ]
        let says = [
            ProgramSay(text: "a", at: 0, step: 1), ProgramSay(text: "b", at: 1, step: 2),
            ProgramSay(text: "c", at: 3, step: 3), ProgramSay(text: "d", at: 4, step: 4),
            ProgramSay(text: "e", at: 5, step: 5),
        ]
        let classes = ScreenClassification.lineClasses(marks: marks, says: says, turnFirstMark: 0)
        #expect(classes.pointing == [0, 2, 4])
        #expect(classes.cards == [1, 4])

        // A continued drawing classifies only this turn's marks, but earlier cards still count as cards.
        let later = ScreenClassification.lineClasses(marks: marks, says: says, turnFirstMark: 2)
        #expect(later.pointing == [2, 4])
        #expect(later.cards == [1, 4])
    }

    /// `pointingLines` and `cardLines` reach the host through `feed`. A mark before its step's first say is the
    /// previous beat here, though the pacer gives it to the next line.
    @Test func analysisReportsLineClassesWithBeatsNotPacerLines() {
        var harness = Harness()
        let analysis = harness.at(0) {
            $0.ingest([
                .step(1), .say("first"), .step(2), .mark(TestMarks.ring(centre: 500, 500)), .say("second"),
            ])
        }
        #expect(analysis?.pointingLines == [0], "bridge beat 0")
        harness.at(0.1) { $0.ingest([.mark(TestMarks.L(1))], done: true) }
        #expect(harness.session.ownerLine(ofMark: 0) == 1, "pacer line 1")
    }

    @Test func shouldReleaseTable() {
        let pointing: Set<Int> = [1]
        let cards: Set<Int> = [2]
        func release(_ k: Int, changed: Bool, pointedBefore: Bool) -> Bool {
            ScreenClassification.shouldReleaseLine(
                k, screenChanged: changed, pointedBeforeScreenChange: pointedBefore, pointingLines: pointing,
                cardLines: cards)
        }
        // No answer-screen-change reason: release.
        #expect(release(1, changed: false, pointedBefore: true))
        // A pointing line never releases after a change.
        #expect(!release(1, changed: true, pointedBefore: false))
        #expect(!release(1, changed: true, pointedBefore: true))
        // Otherwise, if the answer had not pointed before the change: release.
        #expect(release(3, changed: true, pointedBefore: false))
        // If it had: only card lines.
        #expect(release(2, changed: true, pointedBefore: true))
        #expect(!release(3, changed: true, pointedBefore: true))
    }

    /// A skipped line that owns marks blocks every later item.
    @Test func aSkippedPointingLineBlocksLaterCardLines() {
        var harness = Harness()
        harness.at(0) {
            $0.ingest(
                [.say("one"), .mark(TestMarks.ring(centre: 100, 100)), .say("two"),
                 .mark(TestMarks.fillLayer(box: TestMarks.box(0, 0, 10, 10), role: .paper))],
                done: true)
        }
        // The host skips line 0, a pointing line, and releases line 1, a card line.
        harness.at(1) { $0.line(1) }
        harness.advance(to: 10)
        #expect(harness.releases.isEmpty)
    }

    @Test func inkCountLeavesOutHostSpots() {
        var harness = Harness()
        harness.at(0) {
            $0.ingest(
                [.say(words(12)), .mark(TestMarks.hostSpot(1, 1, role: .type)), .mark(TestMarks.L(100))], done: true)
            $0.line(0)
        }
        harness.advance(to: 3)
        #expect(harness.session.visibleCount == 2)
        #expect(harness.session.inkCount == 1)
    }
}
