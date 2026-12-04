import Testing

@testable import DrawingPacing

private func pen(_ length: Double) -> Double {
    PenProfile.screen.duration(forLength: length)
}

private func expectSteps(
    _ geometry: PaintedGeometry, _ steps: [(AnimationName, Double, Double)], returns duration: Double,
    sourceLocation: SourceLocation = #_sourceLocation
) {
    let plan = geometry.plan()
    #expect(plan.steps.count == steps.count, sourceLocation: sourceLocation)
    for (actual, expected) in zip(plan.steps, steps) {
        #expect(actual.name == expected.0, sourceLocation: sourceLocation)
        expectClose(actual.duration, expected.1, tolerance: 1e-9, "duration", sourceLocation: sourceLocation)
        expectClose(actual.offset, expected.2, tolerance: 1e-9, "offset", sourceLocation: sourceLocation)
    }
    expectClose(plan.duration, duration, tolerance: 1e-9, "returned D", sourceLocation: sourceLocation)
}

@Suite("Painted schedule")
struct PaintedScheduleTests {
    @Test func tableRows() {
        expectSteps(.line(.plain(length: 490)), [(.pen, 0.6, 0)], returns: 0.6)
        expectSteps(.line(.empty), [], returns: 0)

        let span = min(0.9, 0.2 + 450.0 / 900)
        expectSteps(
            .line(.dashed(length: 450, pieceLengths: [100, 100, 100])),
            [(.pen, pen(100), 0), (.pen, pen(100), span / 3), (.pen, pen(100), span * 2 / 3)],
            returns: span)

        expectSteps(.marqueeLine, [(.marquee, 0.55, 0)], returns: 0.55)

        expectSteps(
            .arrow(shaft: .plain(length: 700), headLength: 32),
            [(.pen, 0.75, 0), (.pen, 0.3, 0.75)],
            returns: 0.3)

        expectSteps(
            .shape(outline: .plain(length: 490), hasFill: true),
            [(.fadein, 0.35, 0.18), (.pen, 0.6, 0)],
            returns: 0.6)
        expectSteps(.shape(outline: .plain(length: 490), hasFill: false), [(.pen, 0.6, 0)], returns: 0.6)
        expectSteps(.shape(outline: nil, hasFill: true), [(.fadein, 0.35, 0)], returns: 0.3)
        expectSteps(.shape(outline: nil, hasFill: false), [], returns: 0.3)

        expectSteps(.marqueeTint, [(.marquee, 0.55, 0)], returns: 0.3)

        expectSteps(.dot, [(.pop, 0.25, 0)], returns: 0.12)
        expectSteps(.highlight, [(.swipe, 0.35, 0)], returns: 0.35)
        expectSteps(.text(characterCount: 11), [(.write, 0.565, 0)], returns: 0.482)
        expectSteps(.molecule, [(.fadein, 0.6, 0)], returns: 0.6)
        expectSteps(.image, [(.fadein, 0.5, 0)], returns: 0.5)
        expectSteps(.window, [(.fadein, 0.45, 0)], returns: 0.45)
        expectSteps(.stage3d, [(.fadein, 0.35, 0)], returns: 0.12)
        expectSteps(.part3d, [(.grow, 0.65, 0)], returns: 0.12)
        expectSteps(.instant, [(.set, 0.01, 0)], returns: 0)
    }

    @Test func pathRunsAtRawCumulativeOffsets() {
        expectSteps(
            .path(runs: [.stroke(.plain(length: 490)), .point, .stroke(.plain(length: 70))], hasFill: true),
            [(.fadein, 0.35, 0.18), (.pen, 0.6, 0), (.pop, 0.2, 0.6), (.pen, 0.3, 0.64)],
            returns: 0.94)
        expectSteps(.path(runs: [], hasFill: true), [(.fadein, 0.35, 0.18)], returns: 0.3)
        expectSteps(.path(runs: [.point], outline: false, hasFill: true), [(.fadein, 0.35, 0)], returns: 0.3)
    }

    @Test func capsCountsTheExpandedText() {
        #expect(PaintedGeometry.writtenText("abc") == .text(characterCount: 3))
        #expect(PaintedGeometry.writtenText("abc", caps: true) == .text(characterCount: 5))
        #expect(PaintedGeometry.writtenText("", caps: true) == .text(characterCount: 0))
    }

    @Test func arrowLabelFadesInAfterTheHead() {
        expectSteps(
            .arrow(shaft: .plain(length: 700), headLength: 32, hasLabel: true),
            [(.pen, 0.75, 0), (.pen, 0.3, 0.75), (.fadein, 0.3, 1.05)],
            returns: 0.3)
    }

    /// `s = max(p, 0.35)`. Elapsed-time offsets are not scaled by it.
    @Test func paceFloorScalesDurationsNotOffsets() {
        let plan = PaintedGeometry.arrow(shaft: .plain(length: 700), headLength: 32).plan()
        let slow = PaintedSchedule(plan: plan, start: 1, pace: 0.1, declaredAt: 1)
        #expect(slow.scale == 0.35)
        #expect(slow.animations[0].duration == 0.26)
        #expect(slow.animations[1].delay == 0.75)
        let fast = PaintedSchedule(plan: plan, start: 1, pace: 1.4, declaredAt: 1)
        #expect(fast.scale == 1.4)
        #expect(fast.animations[0].duration == 1.05)
        #expect(fast.animations[1].delay == 0.75)
    }

    /// Example M: an arrow at three paces. Each row is the declared numbers.
    @Test(arguments: [
        (6.0, 1.4, 1.05, 0.42),
        (1.2, 1.0989, 0.82, 0.33),
        (0.6, 0.4396, 0.33, 0.13),
    ] as [(Double, Double, Double, Double)])
    func exampleM(length: Double, pace: Double, shaftDuration: Double, headDuration: Double) {
        var harness = Harness()
        let points: [CanvasPoint?] = [CanvasPoint(100, 100), CanvasPoint(800, 100)]
        let arrow = PacedMark(.arrow(points: points), box: .enclosing(points))
        expectClose(NaturalTiming.sequential(arrow).dur, 0.91)
        expectClose(NaturalTiming.sequential(arrow).adv, 0.94)
        harness.at(0) {
            $0.ingest([.say("one"), .mark(arrow)], done: true)
            $0.line(0)
            $0.lineLength(0, length)
        }
        harness.advance(to: 1)
        guard let release = harness.release(0), let schedule = release.schedule else {
            Issue.record("arrow was not released")
            return
        }
        expectClose(release.pace, pace)
        expectClose(schedule.start - release.releaseTime, 0.47, tolerance: 1e-9)
        #expect(schedule.animations.count == 2)
        #expect(schedule.animations[0].name == .pen)
        #expect(schedule.animations[0].duration == shaftDuration)
        #expect(schedule.animations[0].delay == 0.47)
        #expect(schedule.animations[1].name == .pen)
        #expect(schedule.animations[1].duration == headDuration)
        #expect(schedule.animations[1].delay == 1.22)
    }

    /// `placed` for an arrow measures only the head's length from `st0`, so it understates the real end.
    @Test func placedUnderstatesArrows() {
        let plan = PaintedGeometry.arrow(shaft: .plain(length: 700), headLength: 32).plan()
        for pace in [0.1, 0.44, 1.0, 1.1, 1.4] {
            let schedule = PaintedSchedule(plan: plan, start: 2, pace: pace, declaredAt: 2)
            let scale = max(pace, 0.35)
            expectClose(schedule.placed.end, 2 + 0.3 * scale, tolerance: 0.00051)
            let realEnd = max(2 + 0.75 * scale, 2 + 0.75 + 0.3 * scale)
            expectClose(schedule.realEnd, realEnd, tolerance: 1e-9)
            #expect(schedule.realEnd > schedule.placed.end)
        }
    }

    @Test func aLongShaftAtHighPaceFinishesLast() {
        let plan = PaintedGeometry.arrow(shaft: .plain(length: 1610), headLength: 32).plan()
        let schedule = PaintedSchedule(plan: plan, start: 0, pace: 1.4, declaredAt: 0)
        expectClose(schedule.realEnd, 1.96, tolerance: 1e-9)  // shaft 1.4 × 1.4, head ends at 1.4 + 0.42
    }

    @Test func rounding() {
        #expect(JSNumeric.fixed(0.125, places: 2) == 0.13)
        #expect(JSNumeric.fixed(0.375, places: 2) == 0.38)
        #expect(JSNumeric.fixed(1.005, places: 2) == 1.0)
        #expect(JSNumeric.fixed(2.675, places: 2) == 2.67)
        #expect(JSNumeric.fixed(1.45, places: 1) == 1.4)
        #expect(JSNumeric.fixed(0.1 + 0.2, places: 2) == 0.3)
        #expect(JSNumeric.fixed(-0.125, places: 2) == -0.13)
        #expect(JSNumeric.fixed(0, places: 3) == 0)
        #expect(JSNumeric.fixed(3.0005, places: 3) == 3.001)
    }

    /// Durations and delays are declared to 2 decimals, `placed` to 3.
    @Test func declaredNumbersAreRounded() {
        let plan = PaintedGeometry.line(.plain(length: 100)).plan()
        let schedule = PaintedSchedule(plan: plan, start: 1.23456, pace: 1, declaredAt: 1)
        #expect(schedule.animations[0].duration == 0.32)
        #expect(schedule.animations[0].delay == 0.23)
        #expect(schedule.placed.start == 1.235)
        #expect(schedule.placed.end == 1.556)
        expectClose(schedule.start, 1.23456, tolerance: 1e-12)
    }

    @Test func curvePerAnimationName() {
        let plan = PaintPlan(
            steps: [
                PaintedStep(name: .pen, duration: 1, offset: 0), PaintedStep(name: .marquee, duration: 1, offset: 0),
                PaintedStep(name: .fadein, duration: 1, offset: 0), PaintedStep(name: .pop, duration: 1, offset: 0),
                PaintedStep(name: .swipe, duration: 1, offset: 0), PaintedStep(name: .write, duration: 1, offset: 0),
                PaintedStep(name: .grow, duration: 1, offset: 0), PaintedStep(name: .set, duration: 1, offset: 0),
            ], duration: 1)
        let animations = PaintedSchedule(plan: plan, start: 0, pace: 1, declaredAt: 0).animations
        #expect(animations[0].curve == AnimationCurve(0.35, 0.2, 0.55, 0.95))
        for animation in animations.dropFirst() {
            #expect(animation.curve == AnimationCurve(0, 0, 0.58, 1))
        }
        let unset = PaintedSchedule(plan: plan, start: 0, pace: 1, declaredAt: 0, pen: .engineDefault).animations
        #expect(unset[0].curve == AnimationCurve(0.4, 0.1, 0.3, 1))
    }

    /// `natural` reads raw points; the painter reads the real centreline. Keep both.
    @Test func paintedGeometryOverridesTheEstimate() {
        var mark = TestMarks.L(100)
        #expect(mark.resolvedPaintedGeometry() == .line(.plain(length: 490)))
        mark.painted = .line(.plain(length: 504))
        expectClose(mark.resolvedPaintedGeometry().plan().duration, 0.61, tolerance: 1e-9)
        expectClose(NaturalTiming.of(mark).dur, 0.6, tolerance: 1e-12)
    }

    @Test func resolvedGeometryFallbacks() {
        #expect(PacedMark(.line(points: [], dash: true, marquee: true)).resolvedPaintedGeometry() == .marqueeLine)
        #expect(PacedMark(.poly(points: [], marquee: true), outline: false).resolvedPaintedGeometry() == .marqueeTint)
        #expect(PacedMark(.dot(radius: 1)).resolvedPaintedGeometry() == .dot)
        #expect(PacedMark(.highlight).resolvedPaintedGeometry() == .highlight)
        #expect(PacedMark(.text("abc")).resolvedPaintedGeometry() == .text(characterCount: 3))
        #expect(PacedMark(.label3d("abc")).resolvedPaintedGeometry() == .text(characterCount: 3))
        #expect(PacedMark(.molecule).resolvedPaintedGeometry() == .molecule)
        #expect(PacedMark(.image).resolvedPaintedGeometry() == .image)
        #expect(PacedMark(.window).resolvedPaintedGeometry() == .window)
        #expect(PacedMark(.stage3d).resolvedPaintedGeometry() == .stage3d)
        #expect(PacedMark(.part3d()).resolvedPaintedGeometry() == .part3d)
        #expect(PacedMark(.tick3d).resolvedPaintedGeometry() == .instant)
        #expect(PacedMark(.motion3d).resolvedPaintedGeometry() == .instant)
        #expect(PacedMark(.camera3d).resolvedPaintedGeometry() == .instant)
        #expect(PacedMark(.other("wat")).resolvedPaintedGeometry() == .unpainted)
        #expect(
            PacedMark(.rect(width: 10, height: 20), hasFill: true).resolvedPaintedGeometry()
                == .shape(outline: .plain(length: 60), hasFill: true))
        #expect(
            PacedMark(.circle(radius: 5), outline: false, hasFill: true).resolvedPaintedGeometry()
                == .shape(outline: nil, hasFill: true))
    }

    /// `startsIn(i)` reads the rounded `placed` data, so it inherits the arrow understatement.
    @Test func startsInUsesPlaced() {
        var harness = Harness()
        harness.at(0) {
            $0.ingest([.say(words(8)), .mark(TestMarks.L(100))], done: true)
            $0.line(0)
        }
        harness.advance(to: 0.1)
        guard let when = harness.session.startsIn(0) else {
            Issue.record("mark 0 has not been placed")
            return
        }
        expectClose(when.delay, 0.55 - 0.1, tolerance: 1e-9)
        expectClose(when.duration, 0.84, tolerance: 1e-9)
        #expect(harness.session.startsIn(1) == nil)
    }

    /// A mark an earlier edit erased paints nothing, has no `placed`, and still reaches the bridge.
    @Test func skippedMarkPaintsNothingButStillCounts() {
        var harness = Harness()
        harness.at(0) {
            $0.ingest([.say(words(8)), .mark(TestMarks.L(100)), .mark(TestMarks.L(200))], done: true)
            $0.noteErased([0])
            $0.line(0)
        }
        harness.advance(to: 1)
        let skipped = harness.release(0)
        #expect(skipped?.schedule == nil)
        #expect(skipped?.flight == 0)
        #expect(harness.session.startsIn(0) == nil)
        expectClose(skipped?.soundDelay, 0.02, tolerance: 1e-12)
        expectClose(skipped?.soundDuration, 0.4, tolerance: 1e-12)
        // The next mark is the first that flies.
        harness.expectRelease(1, flight: 0.45)
    }

    /// An erase edit: duration `0.4·p` with no floor, staggered regardless of pace, in reverse order.
    @Test func programEraseRunsAtPace() {
        var harness = Harness()
        let erase = PacedMark(.edit(EditOperation(kind: .erase, touched: [0, 1])))
        harness.at(0) {
            $0.ingest(
                [.say(words(30)), .mark(TestMarks.L(100)), .mark(TestMarks.L(200)), .mark(erase)], done: true)
            $0.line(0)
            $0.lineLength(0, 30)
        }
        harness.advance(to: 3)
        guard let edit = harness.release(2)?.edit, let schedule = harness.release(2)?.schedule else {
            Issue.record("edit mark was not released")
            return
        }
        expectClose(edit.pace, 1.4)
        expectClose(edit.delay, 0.02, tolerance: 1e-9)
        expectClose(edit.took, 0.4 * 1.4 + 0.05, tolerance: 1e-9)
        expectClose(schedule.placed.length, edit.took, tolerance: 0.0011)
        #expect(schedule.animations.isEmpty)

        let motions = harness.eraseEvents.flatMap { $0 }
        #expect(motions.map(\.index) == [1, 0])
        expectClose(motions[0].delay, 0.02, tolerance: 1e-9)
        expectClose(motions[1].delay, 0.07, tolerance: 1e-9)
        expectClose(motions[0].duration, 0.56, tolerance: 1e-9)
        #expect(harness.session.visibleCount == 0)
    }

    @Test func eraseDurationHasNoPaceFloor() {
        expectClose(EditTiming.took(kind: .erase, count: 1, estimate: 0.4, pace: 0.1), 0.04, tolerance: 1e-12)
        expectClose(EditTiming.took(kind: .startOver, count: 11, estimate: 0.7, pace: 0.1), 0.04 + 0.3, tolerance: 1e-12)
        expectClose(EditTiming.took(kind: .move, count: 1, estimate: 0.5, pace: 0.8), 0.4, tolerance: 1e-12)
        expectClose(EditTiming.took(kind: .scale, count: nil, estimate: 0.5, pace: 1.4), 0.7, tolerance: 1e-12)
        #expect(EditTiming.took(kind: .erase, count: 0, estimate: 0.05, pace: 1) == 0)
        #expect(EditTiming.took(kind: .turn, count: nil, estimate: 0, pace: 1) == 0)
    }

    /// `startOver` takes everything so far, including what is still pending, which then never paints.
    @Test func startOverPlansOnArrivalAndErasesBrisk() {
        var harness = Harness()
        harness.at(0) {
            $0.ingest(
                [.say(words(30)), .mark(TestMarks.L(100)), .mark(TestMarks.L(200)),
                 .mark(PacedMark(.edit(EditOperation(kind: .startOver)))), .mark(TestMarks.L(300))],
                done: true)
            $0.line(0)
            $0.lineLength(0, 30)
        }
        // planMark at arrival: 2 touched marks, 0.43.
        expectClose(harness.session.pacer?.items[2].dur, 0.43, tolerance: 1e-9)
        expectClose(harness.session.pacer?.items[2].adv, 0.46, tolerance: 1e-9)
        harness.advance(to: 4)
        let motions = harness.eraseEvents.flatMap { $0 }
        #expect(motions.map(\.index) == [1, 0])
        expectClose(motions[1].delay - motions[0].delay, 0.03, tolerance: 1e-9)
        #expect(harness.session.visibleCount == 1)
    }

    @Test func editHookReplacesTheDefaultRun() {
        let hooks = DrawingSession.Hooks(
            planEdit: { _, _ in 0.9 },
            performEdit: { _, _, delay, pace in
                #expect(delay >= 0)
                #expect(pace > 0)
                return DrawingSession.EditOutcome(took: 0.25, erased: [0])
            })
        var harness = Harness(hooks: hooks)
        harness.at(0) {
            $0.ingest(
                [.say(words(30)), .mark(TestMarks.L(100)), .mark(PacedMark(.edit(EditOperation(kind: .recolor))))],
                done: true)
            $0.line(0)
            $0.lineLength(0, 30)
        }
        expectClose(harness.session.pacer?.items[1].dur, 0.9, tolerance: 1e-12)
        harness.advance(to: 3)
        expectClose(harness.release(1)?.edit?.took, 0.25, tolerance: 1e-12)
        #expect(harness.session.visibleCount == 0)
        #expect(harness.eraseEvents.isEmpty)
    }

    @Test func layoutHookNudgesBeforeNaturalReadsTheMark() {
        let hooks = DrawingSession.Hooks(layoutMark: { mark, _ in
            var moved = mark
            moved.box = CanvasBox(minX: 900, minY: 900, maxX: 910, maxY: 910)
            return moved
        })
        var harness = Harness(hooks: hooks)
        harness.at(0) {
            $0.ingest([.say(words(8)), .mark(TestMarks.L(100))], done: true)
            $0.line(0)
        }
        harness.advance(to: 1)
        #expect(harness.session.penFlights?.penAt == CanvasPoint(905, 905))
    }
}
