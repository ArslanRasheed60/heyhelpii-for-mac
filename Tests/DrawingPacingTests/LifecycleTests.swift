import Testing

@testable import DrawingPacing

@Suite("Lifecycle")
struct LifecycleTests {
    private func idle() -> Harness {
        Harness(evaluator: ScriptEvaluator(), options: nil)
    }

    private func open() -> Harness {
        var harness = Harness(evaluator: ScriptEvaluator())
        harness.at(0) { $0.feed(code: "say('one two')\nL(100)\n\n") }
        return harness
    }

    private func programDone() -> Harness {
        var harness = Harness(evaluator: ScriptEvaluator())
        harness.at(0) { $0.feed(code: "say('one two')\nL(100)\n", done: true) }
        return harness
    }

    private func finished() -> Harness {
        var harness = Harness(evaluator: ScriptEvaluator())
        harness.at(0) { $0.feed(code: "say('one two')\nL(100)\n", done: true) }
        harness.at(0) { $0.line(0) }
        harness.advance(to: 1)
        return harness
    }

    private func wholeCard() -> Harness {
        var harness = Harness(evaluator: ScriptEvaluator())
        harness.at(0) { $0.renderWhole(Harness.canvas, code: "L(100)\n") }
        return harness
    }

    @Test func statesInOrder() {
        #expect(idle().session.state == .idle)
        #expect(open().session.state == .open)
        #expect(programDone().session.state == .programDone)
        #expect(finished().session.state == .finished)
        #expect(wholeCard().session.state == .wholeCard)
    }

    @Test func allCallsOnIdle() {
        var session = idle().session
        #expect(session.setPieces("x") == true)
        #expect(session.feed(code: "L(100)\n") == nil)
        #expect(session.ingest([.say("a")]) == nil)
        #expect(session.line(0) == false)
        #expect(session.lineLength(0, 1) == false)
        #expect(session.finish() == false)
        #expect(session.now() == 0)
        #expect(session.isFinished == true)
        #expect(session.timeline() == nil)
        #expect(session.continueStream() == nil)
        #expect(session.keepNotesOnly() == nil)
        #expect(session.dropPointing() == nil)
        #expect(session.cardStateRequest == nil)
        #expect(session.clear() == true)
        #expect(session.tickDeadline == nil)
        #expect(session.state == .idle)
    }

    @Test func wholeCardBehavesLikeIdleExceptForItsState() {
        var session = wholeCard().session
        #expect(session.feed(code: "L(100)\n") == nil)
        #expect(session.line(0) == false)
        #expect(session.isFinished == true)
        #expect(session.keepNotesOnly() == nil)
        #expect(session.cardStateRequest == CardStateRequest(reportsFinished: false))
        #expect(session.visibleCount == 1)
    }

    @Test func callsInOpenState() {
        var harness = open()
        #expect(harness.session.line(0) == true)
        #expect(harness.session.lineLength(0, 1) == true)
        #expect(harness.session.lineLength(0, -1) == false)
        #expect(harness.session.finish() == true)
        #expect(harness.session.isFinished == false)
        #expect(harness.session.timeline() != nil)
    }

    @Test func clearFromEveryState() {
        for (name, make) in [
            ("idle", idle), ("open", open), ("programDone", programDone), ("finished", finished), ("wholeCard", wholeCard),
        ] {
            var harness = make()
            let wasIdle = name == "idle"
            #expect(harness.at(1) { $0.clear() } == true, "\(name)")
            #expect(harness.session.state == .idle, "\(name)")
            #expect(harness.session.isFinished, "\(name)")
            #expect(harness.session.now() == 0, "\(name)")
            #expect(harness.session.markCount == 0, "\(name)")
            #expect(harness.session.lineTexts.isEmpty, "\(name)")
            #expect(harness.session.tickDeadline == nil, "\(name)")
            #expect(harness.session.releases.isEmpty, "\(name)")
            #expect(harness.session.earlierCode == "", "\(name)")
            let effects = harness.log.map(\.effect)
            #expect(effects.last == .caption(nil), "\(name)")
            #expect(effects.contains(.clearCanvas) == !wasIdle, "\(name)")
        }
    }

    /// There is no erase animation on clear.
    @Test func clearErasesNothing() {
        var harness = finished()
        harness.at(2) { $0.clear() }
        #expect(harness.eraseEvents.isEmpty)
    }

    /// A pending timer dies with the session.
    @Test func clearCancelsTheTimer() {
        var harness = Harness()
        harness.at(0) {
            $0.ingest([.say(words(8)), .mark(TestMarks.L(100))])
            $0.line(0)
        }
        #expect(harness.session.tickDeadline != nil)
        harness.at(0.01) { $0.clear() }
        #expect(harness.session.tickDeadline == nil)
        harness.session.tick()
        #expect(harness.session.releases.isEmpty)
    }

    @Test func beginStreamClearsWhatIsOpen() {
        var harness = Harness()
        harness.at(0) {
            $0.ingest([.say(words(8)), .mark(TestMarks.L(100))], done: true)
            $0.line(0)
        }
        harness.advance(to: 1)
        #expect(harness.session.markCount == 1)
        harness.at(1) { $0.beginStream(Harness.canvas) }
        #expect(harness.session.markCount == 0)
        #expect(harness.session.state == .open)
        #expect(harness.session.now() == 0)
        #expect(harness.session.penFlights?.penAt == nil)
        // Line state is gone: a line 0 is new again, and flights start over.
        harness.at(1) {
            $0.ingest([.say(words(8)), .mark(TestMarks.L(100))], done: true)
            $0.line(0)
        }
        harness.advance(to: 2)
        harness.expectRelease(0, flight: 0.45)
    }

    @Test func nowIsRelativeToTheStreamStart() {
        var harness = Harness()
        harness.advance(to: 2.5)
        expectClose(harness.session.now(), 2.5, tolerance: 1e-9)
        harness.at(2.5) { $0.beginStream(Harness.canvas) }
        expectClose(harness.session.now(), 0, tolerance: 1e-9)
        harness.advance(to: 3)
        expectClose(harness.session.now(), 0.5, tolerance: 1e-9)
    }

    @Test func inkIsValidated() {
        #expect(DrawingSession.validatedInk("#a1b2c3") == "#A1B2C3")
        #expect(DrawingSession.validatedInk("#A1B2C3") == "#A1B2C3")
        #expect(DrawingSession.validatedInk(nil) == "#3380FF")
        #expect(DrawingSession.validatedInk("") == "#3380FF")
        #expect(DrawingSession.validatedInk("#12345") == "#3380FF")
        #expect(DrawingSession.validatedInk("#1234567") == "#3380FF")
        #expect(DrawingSession.validatedInk("red") == "#3380FF")
        #expect(DrawingSession.validatedInk("#GGGGGG") == "#3380FF")

        var harness = Harness(options: StreamOptions(w: 1280, h: 800, width: 1280, ink: "#00ff00"))
        #expect(harness.session.ink == "#00FF00")
        harness.session.beginStream(StreamOptions(w: 1280, h: 800, width: 1280, ink: "nope"))
        #expect(harness.session.ink == "#3380FF")
    }

    // MARK: isFinished

    @Test func isFinishedSayOnly() {
        var harness = Harness()
        harness.at(0) { $0.ingest([.say("just words")], done: true) }
        #expect(harness.session.isFinished, "true at once, even though nothing has been heard")
        #expect(harness.log.map(\.effect).contains(.finished))
    }

    @Test func isFinishedDoneWithNoMarksOrSays() {
        var harness = Harness()
        harness.at(0) { $0.ingest([], done: true) }
        #expect(harness.session.isFinished)
    }

    @Test func isFinishedStaysFalseWhenALineIsNeverHeard() {
        var harness = Harness()
        harness.at(0) { $0.ingest([.say("one"), .mark(TestMarks.L(1))], done: true) }
        harness.advance(to: 100)
        #expect(!harness.session.isFinished)
        #expect(harness.session.state == .programDone)
    }

    @Test func isFinishedSaysNothingAboutInkStillAnimating() {
        var harness = Harness()
        harness.at(0) {
            $0.ingest([.say(words(8)), .mark(TestMarks.L(100))], done: true)
            $0.line(0)
        }
        harness.advance(to: 0.08)
        #expect(harness.session.isFinished)
        #expect((harness.release(0)?.schedule?.start ?? 0) > 0.08, "ink has not even started")
    }

    @Test func isFinishedIsSeenAtATick() {
        var harness = Harness()
        harness.at(0) { $0.ingest([.say(words(8)), .mark(TestMarks.L(100)), .mark(TestMarks.L(200))], done: true) }
        harness.at(0) { $0.line(0) }
        harness.advance(to: 0.08)
        #expect(!harness.session.isFinished)
        harness.advance(to: 1)
        #expect(harness.session.isFinished)
        // Exactly one finished signal.
        #expect(harness.log.filter { $0.effect == .finished }.count == 1)
    }

    @Test func finishUpFillsTheLog() {
        var harness = Harness()
        harness.at(0) {
            $0.ingest([.say(words(8)), .mark(TestMarks.L(100))], done: true)
            $0.line(0)
            $0.lineLength(0, 3)
        }
        harness.advance(to: 1)
        let log = harness.session.log
        #expect(log?.lines[0].start == 0)
        #expect(log?.lines[0].end == 3)
        expectClose(log?.marks[0].releaseTime, 0.08)
        expectClose(log?.marks[0].pace, 1.4)
        #expect(log?.marks[0].line == 0)
    }

    // MARK: Timeline

    @Test func timelineWithStatements() {
        var harness = Harness(evaluator: ScriptEvaluator(), pieces: "// helpers")
        harness.at(0) {
            $0.feed(
                code: "step(1); say('First look')\nL(100)\nline([[100,180],[590,180]])\nstep(2); say('Then press')\n"
                    + "button(700,600,'Open docs',{open:'https://example.com'})\nL(600)\n",
                done: true)
            $0.line(0)
            $0.lineLength(0, 2)
        }

        var timeline = harness.session.timeline()
        #expect(timeline?.lines.map(\.text) == ["First look", "Then press"])
        #expect(timeline?.lines[0].start == 0)
        #expect(timeline?.lines[0].length == 2)
        #expect(timeline?.lines[1].start == nil)
        #expect(timeline?.lines[1].length == nil)
        #expect(timeline?.frames == nil)

        // Says draw nothing, so they are left out, and so are the pieces.
        let labels = timeline?.statements.map(\.label)
        #expect(labels == ["L", "line", "button \"Open docs\"", "L"])
        #expect(timeline?.statements.map(\.line) == [0, 0, 1, 1])
        #expect(timeline?.statements.map(\.marks) == [1, 1, 1, 1])
        #expect(timeline?.statements.map(\.state) == [.waiting, .waiting, .waiting, .waiting])

        harness.advance(to: 0.5)
        timeline = harness.session.timeline()
        #expect(timeline?.statements[0].state == .drawing)
        expectClose(timeline?.statements[0].first, 0.08)
        #expect(timeline?.statements[0].drawnMarks == 1)

        harness.advance(to: 2)
        timeline = harness.session.timeline()
        #expect(timeline?.statements[0].state == .done)
        #expect(timeline?.statements[1].state == .done)
        #expect(timeline?.statements[2].state == .waiting)
    }

    /// `first` and `end` use release time plus the natural estimate, not ink.
    @Test func timelineUsesReleaseTimeNotInk() {
        var harness = Harness(evaluator: ScriptEvaluator())
        harness.at(0) {
            $0.feed(code: "say('one two three four five six seven eight')\nL(100)\n", done: true)
            $0.line(0)
        }
        harness.advance(to: 3)
        let statement = harness.session.timeline()?.statements[0]
        expectClose(statement?.first, 0.08)
        expectClose(statement?.end, 0.08 + 0.6 * 1.4)
    }

    @Test func timelineLeavesOutTheTurnStatement() {
        var harness = Harness(evaluator: ScriptEvaluator())
        harness.at(0) {
            $0.feed(code: "say('a b')\nL(100)\n", done: true)
            $0.line(0)
        }
        harness.advance(to: 1)
        harness.at(1) { $0.continueStream() }
        harness.at(1) { $0.feed(code: "say('c d')\nL(200)\n", done: true) }
        let labels = harness.session.timeline()?.statements.map(\.label)
        #expect(labels == ["L", "L"])
    }

    @Test func shortStatementLabels() {
        #expect(StatementLabel.short("for (const a of b) { c() }") == "for loop")
        #expect(StatementLabel.short("const p = sticky(1, 2, 'hello there')") == "sticky \"hello there\"")
        #expect(StatementLabel.short("ring(1, 2, 3)") == "ring")
        #expect(StatementLabel.short("label(\"quoted\")") == "label \"quoted\"")
        #expect(StatementLabel.short("  let x = 123456789012345678901234567890") == "let x = 1234567890123456")
        let long = "note('" + String(repeating: "a", count: 40) + "')"
        #expect(StatementLabel.short(long) == "note \"" + String(repeating: "a", count: 33) + "…\"")
        #expect(StatementLabel.withoutLeadIn(" ;\n ; ring(1)") == "ring(1)")
    }

    // MARK: Subtitles

    @Test func subtitles() {
        var harness = Harness(
            evaluator: ScriptEvaluator(),
            options: StreamOptions(w: 1280, h: 800, width: 1280, subtitles: true, ink: nil))
        harness.at(0) {
            $0.feed(
                code: "step(1); say('First look')\nL(100)\nstep(2); say('Then press')\nL(600)\n", done: true)
        }
        #expect(harness.session.subtitleRefreshInterval == nil)

        harness.at(0.5) { $0.line(0) }
        #expect(harness.session.subtitleRefreshInterval == 0.12)
        var caption = lastCaption(harness)
        #expect(caption?.header == "beat 1 of 2 · 0.0s")
        #expect(caption?.text == "First look")
        #expect(caption?.chips.map(\.label) == ["L"])
        #expect(caption?.chips.first?.late == false)

        harness.at(0.75) {
            $0.lineLength(0, 0.2)
            $0.refreshSubtitle()
        }
        caption = lastCaption(harness)
        #expect(caption?.header == "beat 1 of 2 · 0.3s / 0.2s")
        #expect(caption?.chips.first?.state == .drawing)

        // Earlier statements not yet done still show, marked late.
        harness.at(0.8) { $0.line(1) }
        caption = lastCaption(harness)
        #expect(caption?.header == "beat 2 of 2 · 0.0s")
        #expect(caption?.text == "Then press")
        #expect(caption?.chips.map(\.late) == [true, false])

        harness.advance(to: 6)
        harness.at(6) { $0.refreshSubtitle() }
        caption = lastCaption(harness)
        #expect(caption?.chips.map(\.late) == [false], "done earlier statements leave")

        harness.at(6) { $0.clear() }
        #expect(harness.session.subtitleRefreshInterval == nil)
    }

    private func lastCaption(_ harness: Harness) -> SubtitleCaption? {
        for entry in harness.log.reversed() {
            if case .caption(let caption) = entry.effect { return caption }
        }
        return nil
    }

    @Test func subtitlesOffShowNothing() {
        var harness = Harness(evaluator: ScriptEvaluator())
        harness.at(0) {
            $0.feed(code: "say('a')\nL(100)\n", done: true)
            $0.line(0)
        }
        #expect(harness.session.subtitleRefreshInterval == nil)
        harness.at(0.1) { $0.refreshSubtitle() }
        #expect(lastCaption(harness) == nil)
    }

    @Test func continueCanTurnSubtitlesOn() {
        var harness = Harness()
        harness.at(0) {
            $0.ingest([.say("a"), .mark(TestMarks.L(100))], done: true)
            $0.line(0)
        }
        harness.at(0.1) { $0.continueStream(subtitles: true) }
        harness.at(0.2) { $0.line(1) }
        #expect(harness.session.subtitleRefreshInterval == 0.12)
    }

    // MARK: Whole card

    /// `L(100), L(200), dot, step(2) text` gives animation delays 0.15, 0.57, 0.99, 1.35.
    @Test func renderWholeDelays() {
        var harness = Harness(options: nil)
        let report = harness.at(0) {
            $0.renderWhole(
                Harness.canvas,
                events: [
                    .mark(TestMarks.L(100)), .mark(TestMarks.L(200)), .mark(TestMarks.dot(100, 100, 5)), .step(2),
                    .mark(TestMarks.text("hello")),
                ])
        }
        let delays = report.marks.compactMap { $0.schedule?.animations.first?.delay }
        #expect(delays == [0.15, 0.57, 0.99, 1.35])
        #expect(report.visibleCount == 4)
        #expect(harness.session.state == .wholeCard)
        #expect(harness.session.visibleCount == 4)
    }

    /// pace = min(1, 2.6 / stepTotal), with no flights and no release delay.
    @Test func renderWholeScalesCrowdedSteps() {
        var harness = Harness(options: nil)
        let marks = (0..<20).map { ProgramEvent.mark(TestMarks.L(Double($0) * 10)) }
        let report = harness.at(0) { $0.renderWhole(Harness.canvas, events: marks) }
        let total = 20 * 0.3
        let pace = 2.6 / total
        expectClose(report.marks[0].pace, pace, tolerance: 1e-9)
        expectClose(report.marks[0].schedule?.start, 0.15, tolerance: 1e-9)
        expectClose(report.marks[1].schedule?.start, 0.15 + 0.6 * 0.7 * pace, tolerance: 1e-9)
    }

    @Test func wholeCardEstimateTable() {
        #expect(WholeCardReport.estimate(PacedMark(.dot(radius: 3))) == 0.05)
        expectClose(WholeCardReport.estimate(PacedMark(.text("hello"))), 0.35, tolerance: 1e-12)
        expectClose(WholeCardReport.estimate(PacedMark(.label3d("hello"))), 0.35, tolerance: 1e-12)
        #expect(WholeCardReport.estimate(PacedMark(.molecule)) == 0.6)
        #expect(WholeCardReport.estimate(PacedMark(.part3d())) == 0.12)
        #expect(WholeCardReport.estimate(PacedMark(.stage3d)) == 0.12)
        #expect(WholeCardReport.estimate(PacedMark(.motion3d)) == 0)
        #expect(WholeCardReport.estimate(PacedMark(.camera3d)) == 0)
        #expect(WholeCardReport.estimate(PacedMark(.tick3d)) == 0)
        #expect(WholeCardReport.estimate(PacedMark(.edit(EditOperation(kind: .turn)))) == 0.3)
        #expect(WholeCardReport.estimate(PacedMark(.edit(EditOperation(kind: .erase)), editEstimate: 0.9)) == 0.9)
        #expect(WholeCardReport.estimate(TestMarks.L(1)) == 0.3)
    }

    @Test func renderWholeClearsWhatWasOpen() {
        var harness = Harness()
        harness.at(0) {
            $0.ingest([.say(words(8)), .mark(TestMarks.L(100))], done: true)
            $0.line(0)
        }
        harness.at(0.5) { $0.renderWhole(Harness.canvas, events: [.mark(TestMarks.L(200))]) }
        #expect(harness.session.state == .wholeCard)
        #expect(harness.session.tickDeadline == nil)
        #expect(harness.log.map(\.effect).contains(.clearCanvas))
        harness.at(0.5) { $0.clear() }
        #expect(harness.session.state == .idle)
        #expect(harness.session.wholeCardReport == nil)
    }

    @Test func renderWholeWithoutAnEvaluatorNeedsEvents() {
        var harness = Harness()
        #expect(harness.at(0) { $0.renderWhole(Harness.canvas, code: "L(1)\n") } == nil)
    }

    @Test func renderWholeReportsTheProgramError() {
        var harness = Harness(evaluator: ScriptEvaluator())
        let report = harness.at(0) { $0.renderWhole(Harness.canvas, code: "L(1)\nnosuch(1)\nL(2)\n") }
        #expect(report?.marks.count == 1)
        #expect(report?.errors.first?.hasPrefix("code stopped at line ") == true)
    }

    @Test func eventPathHasNoStatementsButKeepsLines() {
        var harness = Harness()
        harness.at(0) { $0.ingest([.say("a"), .mark(TestMarks.L(1))]) }
        let timeline = harness.session.timeline()
        #expect(timeline?.lines.map(\.text) == ["a"])
        #expect(timeline?.statements == [])
    }

    @Test func manualClockIsSettable() {
        let clock = ManualDrawingClock(5)
        #expect(clock.now() == 5)
        clock.set(6.5)
        #expect(clock.now() == 6.5)
    }
}
