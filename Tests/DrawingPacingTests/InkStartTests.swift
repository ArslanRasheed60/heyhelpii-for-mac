import Testing

@testable import DrawingPacing

@Suite("Ink start")
struct InkStartTests {
    @Test func flightFormula() {
        #expect(PenFlightTracker.flight(distance: 0) == 0)
        #expect(PenFlightTracker.flight(distance: 109.9) == 0)
        expectClose(PenFlightTracker.flight(distance: 110), 0.2458)
        expectClose(PenFlightTracker.flight(distance: 240), 0.30)
        expectClose(PenFlightTracker.flight(distance: 600), 0.45)
        expectClose(PenFlightTracker.flight(distance: 839), 0.5496)
        expectClose(PenFlightTracker.flight(distance: 840), 0.55)
        expectClose(PenFlightTracker.flight(distance: 5000), 0.55)
    }

    @Test func firstFlightIsFixedWhateverTheDistance() {
        var tracker = PenFlightTracker()
        #expect(tracker.flight(before: TestMarks.L(100)) == 0.45)
        #expect(tracker.penAt == CanvasPoint(345, 100))
    }

    @Test(arguments: [MarkRole.type, .copy, .open, .handoff])
    func exclusionsByRoleDoNotMoveThePen(role: MarkRole) {
        var tracker = PenFlightTracker()
        #expect(tracker.flight(before: TestMarks.line([(0, 0), (500, 500)], role: role)) == 0)
        #expect(tracker.penAt == nil)
    }

    @Test func aButtonDotIsExcludedButAButtonStrokeIsNot() {
        var tracker = PenFlightTracker()
        #expect(tracker.flight(before: TestMarks.dot(500, 500, 3, role: .button)) == 0)
        #expect(tracker.penAt == nil)
        #expect(tracker.flight(before: TestMarks.line([(0, 0), (10, 0)], role: .button)) == 0.45)
        #expect(tracker.penAt != nil)
    }

    @Test func radiusBelowOneIsExcluded() {
        var tracker = PenFlightTracker()
        #expect(tracker.flight(before: TestMarks.dot(500, 500, 0.5)) == 0)
        #expect(tracker.flight(before: TestMarks.hostSpot(500, 500, role: .target)) == 0)
        #expect(tracker.flight(before: TestMarks.hostSpot(500, 500, role: .hover)) == 0)
        #expect(tracker.flight(before: TestMarks.hostSpot(500, 500, role: .sfx)) == 0)
        #expect(tracker.penAt == nil)
    }

    @Test func dotRadiusZeroOrMissingCountsAsThree() {
        var tracker = PenFlightTracker()
        var missing = TestMarks.dot(10, 10, 0)
        #expect(tracker.flight(before: missing) == 0.45)
        missing.shape = .dot(radius: nil)
        tracker = PenFlightTracker()
        #expect(tracker.flight(before: missing) == 0.45)
    }

    @Test func noBoxMeansNoFlight() {
        var tracker = PenFlightTracker()
        #expect(tracker.flight(before: PacedMark(.edit(EditOperation(kind: .erase)))) == 0)
        #expect(tracker.flight(before: PacedMark(.part3d())) == 0)
        #expect(tracker.penAt == nil)
    }

    @Test func barrierWithoutAFlight() {
        var tracker = PenFlightTracker()
        let first = tracker.inkStart(for: TestMarks.L(100), releasedAt: 0.08)
        expectClose(first.start, 0.55)
        expectClose(first.flight, 0.45)
        expectClose(tracker.penLandsAt, 0.55)

        // A near mark released before the landing waits for it, with no flight of its own.
        let near = tracker.inkStart(for: TestMarks.L(120), releasedAt: 0.2)
        expectClose(near.start, 0.55)
        expectClose(near.flight, 0)

        // A flightless mark does not move the barrier, and stroke length does not extend it.
        let later = tracker.inkStart(for: TestMarks.L(130), releasedAt: 0.9)
        expectClose(later.start, 0.92)
        expectClose(tracker.penLandsAt, 0.55)
    }

    @Test func aFlightStartsOnlyAfterThePreviousOneLanded() {
        var tracker = PenFlightTracker()
        _ = tracker.inkStart(for: TestMarks.L(100), releasedAt: 0)
        let far = tracker.inkStart(for: TestMarks.L(400), releasedAt: 0.1)
        // Lands at 0.47, then flies for 300 units.
        expectClose(far.start, 0.47 + 0.325)
        expectClose(tracker.penLandsAt, 0.47 + 0.325)
    }

    /// Example A: closed line, spare time.
    @Test func exampleA() {
        var harness = Harness()
        harness.at(0) {
            $0.ingest([.say(words(8)), .mark(TestMarks.L(100)), .mark(TestMarks.L(200)), .mark(TestMarks.L(300))], done: true)
            $0.line(0)
        }
        harness.advance(to: 4)
        expectClose(harness.session.pacer?.window(ofLine: 0)?.end, 3.0769)
        harness.expectRelease(0, rt: 0.08, p: 1.4, gap: 0.7875, ink: 0.55, inkEnd: 1.39, flight: 0.45)
        harness.expectRelease(1, rt: 0.8675, p: 1.4, gap: 0.7875, ink: 0.8875, inkEnd: 1.7275, flight: 0)
        harness.expectRelease(2, rt: 1.655, p: 1.4, gap: 0.7875, ink: 1.675, inkEnd: 2.515, flight: 0)

        let first = harness.release(0)?.schedule?.animations[0]
        #expect(first?.name == .pen)
        #expect(first?.duration == 0.84)
        #expect(first?.delay == 0.47)
        #expect(harness.release(1)?.schedule?.animations[0].delay == 0.02)
        #expect(harness.release(2)?.schedule?.animations[0].delay == 0.02)
    }

    /// Example C: crowded. Marks 0, 1 and 2 all start at the first flight's landing.
    @Test func exampleC() {
        var harness = Harness()
        harness.at(0) {
            $0.ingest(
                [.say(words(3))] + stride(from: 100.0, through: 600, by: 100).map { .mark(TestMarks.L($0)) },
                done: true)
            $0.line(0)
            $0.lineLength(0, 1.5)
        }
        harness.advance(to: 3)
        let releases = [0.08, 0.2984, 0.5168, 0.7352, 0.9536, 1.172]
        let ink = [0.55, 0.55, 0.55, 0.755, 0.974, 1.192]
        #expect(harness.releases.count == 6)
        for index in 0..<6 {
            harness.expectRelease(index, rt: releases[index], p: 0.3467, gap: 0.2184)
            expectClose(harness.release(index)?.schedule?.start, ink[index], tolerance: 0.0006, "ink \(index)")
            // Painted length floors at 0.6 × 0.35.
            expectClose(harness.release(index)?.schedule?.placed.length, 0.21, tolerance: 0.0011)
        }
    }

    /// Example I: no say anywhere.
    @Test func exampleI() {
        var harness = Harness()
        harness.at(0) {
            $0.ingest([.mark(TestMarks.L(100)), .mark(TestMarks.L(300)), .mark(TestMarks.dot(345, 500, 5))])
        }
        harness.at(1) { $0.ingest([], done: true) }
        harness.advance(to: 3)
        harness.expectRelease(0, rt: 1, p: 1, ink: 1.47, inkEnd: 2.07, flight: 0.45)
        harness.expectRelease(1, rt: 1.63, p: 1, ink: 1.9333, inkEnd: 2.5333, flight: 0.2833)
        harness.expectRelease(2, rt: 2.26, p: 1, ink: 2.5633, inkEnd: 2.6833, flight: 0.2833)
    }

    /// Example L: flights versus pacing. A line finishes releasing long before its ink has started.
    @Test func exampleL() {
        var harness = Harness()
        let strokes: [(Double, Double)] = [(100, 100), (900, 100), (100, 700), (900, 700), (100, 100), (900, 100)]
        let events: [ProgramEvent] =
            [.say("one")] + strokes.map { .mark(TestMarks.short($0.0, $0.1)) }
            + [.say("two"), .mark(TestMarks.short(500, 400))]
        harness.at(0) {
            $0.ingest(events, done: true)
            $0.line(0)
            $0.lineLength(0, 1)
        }
        harness.at(1) {
            $0.line(1)
            $0.lineLength(1, 1.5)
        }
        harness.advance(to: 3)
        let expected: [(rt: Double, flight: Double, ink: Double, end: Double)] = [
            (0.08, 0.45, 0.55, 0.674), (0.2153, 0.5333, 1.0833, 1.207), (0.3505, 0.55, 1.6333, 1.757),
            (0.4858, 0.5333, 2.1667, 2.29), (0.621, 0.55, 2.7167, 2.84), (0.7563, 0.5333, 3.25, 3.374),
        ]
        for (index, row) in expected.enumerated() {
            harness.expectRelease(index, rt: row.rt, p: 0.3849, ink: row.ink, inkEnd: row.end, flight: row.flight)
        }
        harness.expectRelease(6, rt: 1.08, p: 1.4, ink: 3.6583, inkEnd: 4.108, flight: 0.4083)
    }

    /// Example L2: flight exclusions.
    @Test func exampleL2() {
        var harness = Harness()
        let marks: [PacedMark] = [
            TestMarks.hostSpot(40, 40, role: .copy),
            TestMarks.hostSpot(900, 700, role: .type),
            TestMarks.short(100, 100),
            TestMarks.hostSpot(40, 40, role: .open),
            TestMarks.dot(500, 500, 0.5),
            TestMarks.line([(120, 110), (220, 110)]),
            TestMarks.line([(400, 100), (500, 100)]),
            TestMarks.dot(500, 100, 2),
            TestMarks.hostSpot(40, 40, role: .handoff),
            TestMarks.line([(1100, 700), (1200, 700)]),
        ]
        harness.at(0) {
            $0.ingest([.say(words(8))] + marks.map { .mark($0) }, done: true)
            $0.line(0)
            $0.lineLength(0, 12)
        }
        harness.advance(to: 5)
        let expected: [(rt: Double, flight: Double, ink: Double)] = [
            (0.08, 0, 0.10), (0.155, 0, 0.175), (0.23, 0.45, 0.70), (0.6693, 0, 0.70), (0.7443, 0, 0.7643),
            (0.8193, 0, 0.8393), (1.2586, 0.3167, 1.5953), (1.6979, 0, 1.7179), (1.7729, 0, 1.7929),
            (1.8479, 0.55, 2.4179),
        ]
        for (index, row) in expected.enumerated() {
            harness.expectRelease(index, rt: row.rt, ink: row.ink, flight: row.flight)
        }
    }

    /// Example S: pacing never divides by the display scale.
    @Test func exampleSDisplayScaleChangesNothing() {
        func run(width: Double) -> [MarkRelease] {
            var harness = Harness(options: StreamOptions(w: 1280, h: 800, width: width, ink: "#3380FF"))
            harness.at(0) {
                $0.ingest(
                    [.say(words(8)), .mark(TestMarks.line([(0, 100), (100, 100)])),
                     .mark(TestMarks.line([(300, 100), (400, 100)]))],
                    done: true)
                $0.line(0)
            }
            harness.advance(to: 3)
            return harness.releases
        }
        let scaled = run(width: 1728)
        expectClose(NaturalTiming.of(scaled[0].mark).dur, 0.3214)
        expectClose(scaled[0].schedule?.start, 0.55)
        expectClose(scaled[1].flight, 0.325)
        expectClose(scaled[1].schedule?.start, 0.875)
        #expect(scaled == run(width: 1280))

        var harness = Harness(options: StreamOptions(w: 1280, h: 800, width: 1728))
        expectClose(harness.session.canvasUnitPoints, 1.35, tolerance: 1e-12)
        harness.session.beginStream(StreamOptions(w: 0, h: 0, width: 1728))
        #expect(harness.session.canvasUnitPoints == 1)
    }

    /// No ink ever starts before `max(rt + 0.02, landing) + flight`, over random programs through the whole session.
    @Test func inkNeverStartsEarlyOverRandomPrograms() {
        for seed in UInt64(1)...60 {
            var random = SplitMix64(seed: seed)
            var harness = Harness()
            var events: [ProgramEvent] = [.say(words(Int.random(in: 1...15, using: &random)))]
            for _ in 0..<Int.random(in: 1...25, using: &random) {
                let x = Double.random(in: 0...1200, using: &random)
                let y = Double.random(in: 0...800, using: &random)
                switch Int.random(in: 0..<5, using: &random) {
                case 0: events.append(.mark(TestMarks.dot(x, y, Double.random(in: 0.1...6, using: &random))))
                case 1: events.append(.mark(TestMarks.hostSpot(x, y, role: .target)))
                case 2: events.append(.say(words(Int.random(in: 1...15, using: &random))))
                default: events.append(.mark(TestMarks.line([(x, y), (x + 200, y)])))
                }
            }
            harness.at(0) { $0.ingest(events, done: true) }
            let lineCount = harness.session.lineTexts.count
            for k in 0..<lineCount {
                harness.at(Double(k) * Double.random(in: 0.2...1.2, using: &random)) { $0.line(k) }
            }
            harness.advance(to: 200)
            #expect(harness.session.isFinished, "seed \(seed)")

            var landing = 0.0
            var previousIndex = -1
            for release in harness.releases {
                #expect(release.index > previousIndex)
                previousIndex = release.index
                let start = release.schedule?.start ?? 0
                let earliest = max(release.releaseTime + 0.02, landing) + release.flight
                expectClose(start, earliest, tolerance: 1e-9, "seed \(seed) i\(release.index)")
                if release.flight > 0 { landing = start }
            }
        }
    }
}
