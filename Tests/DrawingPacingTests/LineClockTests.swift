import Testing

@testable import DrawingPacing

private func Ls(_ ys: Double...) -> [ProgramEvent] {
    ys.map { .mark(TestMarks.L($0)) }
}

@Suite("Line clock")
struct LineClockTests {
    /// Example D: next line starts early, previous length unknown.
    @Test func exampleD() {
        var harness = Harness()
        harness.at(0) {
            $0.ingest(
                [.say(words(20))] + Ls(100, 200, 300, 400, 500) + [.say(words(3))] + Ls(650), done: true)
            $0.line(0)
        }
        harness.advance(to: 1.0)
        harness.expectRelease(0, rt: 0.08, p: 1.4, gap: 0.7875, ink: 0.55, inkEnd: 1.39)
        harness.expectRelease(1, rt: 0.8675, p: 1.4, gap: 0.7875, ink: 0.8875, inkEnd: 1.7275)

        harness.at(1.0) { $0.line(1) }
        // Line 0 ended now, line 1 has its window, and the frozen gap still holds the next stroke to 1.655.
        expectClose(harness.session.pacer?.window(ofLine: 0)?.end, 1)
        expectClose(harness.session.pacer?.window(ofLine: 1)?.start, 1)
        expectClose(harness.session.pacer?.window(ofLine: 1)?.end, 2.1538)
        #expect(harness.session.pacer?.items[2].plannedTime.map { abs($0 - 1.655) < 0.0001 } == true)
        expectClose(harness.session.pacer?.items[2].pace, 0.1)

        harness.advance(to: 3)
        harness.expectRelease(2, rt: 1.655, p: 0.1, gap: 0.063, ink: 1.675, inkEnd: 1.885)
        harness.expectRelease(3, rt: 1.718, p: 0.1, gap: 0.063, ink: 1.738, inkEnd: 1.948)
        harness.expectRelease(4, rt: 1.781, p: 0.1, gap: 0.063, ink: 1.801, inkEnd: 2.011)
        // Far 150, so a flight of 0.2625. Its ink starts 1.05 s after the ideal 1.08.
        harness.expectRelease(5, rt: 1.844, p: 0.3164, gap: 0.1993, ink: 2.1265, inkEnd: 2.3365, flight: 0.2625)
        #expect(harness.release(5)?.line == 1)
    }

    /// Example E: a length that arrives late changes the plan at once.
    @Test func exampleE() {
        var harness = Harness()
        harness.at(0) {
            $0.ingest([.say(words(20))] + Ls(100, 200, 300, 400), done: true)
            $0.line(0)
        }
        harness.at(0.5) { $0.lineLength(0, 1.2) }
        harness.advance(to: 3)
        harness.expectRelease(0, rt: 0.08, p: 1.4, gap: 0.7875, ink: 0.55, inkEnd: 1.39)
        harness.expectRelease(1, rt: 0.8675, p: 0.1142, gap: 0.072, ink: 0.8875, inkEnd: 1.0975)
        harness.expectRelease(2, rt: 0.9395, p: 0.1142, gap: 0.072, ink: 0.9595, inkEnd: 1.1695)
        harness.expectRelease(3, rt: 1.0115, p: 0.1142, gap: 0.072, ink: 1.0315, inkEnd: 1.2415)
    }

    /// Example F: an open line, then closed.
    @Test func exampleF() {
        var harness = Harness()
        harness.at(0) {
            $0.ingest([.say(words(13))] + Ls(100))
            $0.line(0)
        }
        harness.advance(to: 0.5)
        harness.expectRelease(0, rt: 0.08, p: 1.3, gap: 0.7875)

        harness.at(0.5) { $0.ingest(Ls(200)) }
        expectClose(harness.session.pacer?.items[1].plannedTime, 0.8675)
        expectClose(harness.session.pacer?.items[1].pace, 1.3)

        harness.at(0.7) { $0.ingest(Ls(300, 400)) }
        expectClose(harness.session.pacer?.items[1].plannedTime, 0.8675)
        expectClose(harness.session.pacer?.items[1].pace, 1.3)

        harness.advance(to: 1.0)
        harness.expectRelease(1, rt: 0.8675, p: 1.3)
        #expect(harness.releases.count == 2)

        harness.at(1.0) { $0.ingest([], done: true) }
        expectClose(harness.session.pacer?.items[2].plannedTime, 1.655)
        expectClose(harness.session.pacer?.items[2].pace, 1.4)

        harness.advance(to: 3)
        harness.expectRelease(2, rt: 1.655, p: 1.4)
        harness.expectRelease(3, rt: 2.4425, p: 1.4)
    }

    /// Example H: a line heard before its code arrives is back-dated.
    @Test func exampleHBackDatesTheStart() {
        var harness = Harness()
        harness.at(0) { $0.line(0) }
        harness.at(1.5) { $0.ingest([.say(words(5))] + Ls(100, 200), done: true) }

        expectClose(harness.session.pacer?.lines[0].start, 0)
        expectClose(harness.session.pacer?.window(ofLine: 0)?.end, 1.9231)
        harness.advance(to: 2)
        harness.expectRelease(0, rt: 1.5, p: 0.2464, gap: 0.1552, ink: 1.97, inkEnd: 2.18)
        harness.expectRelease(1, rt: 1.6552, p: 0.2464, gap: 0.1552, ink: 1.97)
    }

    /// Example K: a line never heard holds everything from its first item onward. `finish()` does not help.
    @Test func exampleKNeverHeardLineBlocksForever() {
        var harness = Harness()
        harness.at(0) {
            $0.ingest(
                [.say("one")] + Ls(100) + [.say("two")] + Ls(200) + [.say("three")] + Ls(300), done: true)
            $0.line(0)
        }
        harness.at(1) { $0.line(2) }
        harness.at(5) { $0.finish() }
        harness.advance(to: 100)
        #expect(harness.releases.map(\.index) == [0])
        #expect(!harness.session.isFinished)
        #expect(harness.session.timeline()?.lines[1].start == nil)
        #expect(harness.session.timeline()?.lines[2].start != nil)
        #expect(harness.session.tickDeadline == nil)
    }

    @Test func lengthOverridesAnEndSetByTheNextLine() {
        var harness = Harness()
        harness.at(0) {
            $0.ingest([.say(words(20))] + Ls(100) + [.say(words(5))] + Ls(200), done: true)
            $0.line(0)
        }
        harness.at(1) { $0.line(1) }
        expectClose(harness.session.pacer?.lines[0].end, 1)

        harness.at(1.1) { $0.lineLength(0, 3) }
        expectClose(harness.session.pacer?.lines[0].end, 3, tolerance: 1e-9)

        // Last write wins again.
        harness.at(1.2) { $0.lineLength(0, 2) }
        expectClose(harness.session.pacer?.lines[0].end, 2, tolerance: 1e-9)
    }

    @Test func nextLineWithKnownPreviousLengthLeavesTheWindowAlone() {
        var harness = Harness()
        harness.at(0) {
            $0.ingest([.say(words(4))] + Ls(100, 200, 300) + [.say(words(4))] + Ls(400), done: true)
            $0.line(0)
            $0.lineLength(0, 3)
        }
        let planned = harness.session.pacer?.items[1].plannedTime
        harness.at(0.5) { $0.line(1) }
        expectClose(harness.session.pacer?.lines[0].end, 3, tolerance: 1e-9)
        expectClose(harness.session.pacer?.items[1].plannedTime, planned ?? -1, tolerance: 1e-9)
        harness.advance(to: 5)
        // Line 1's mark queues behind line 0's marks.
        #expect(harness.releases.map(\.index) == [0, 1, 2, 3])
        #expect((harness.release(3)?.releaseTime ?? 0) >= (harness.release(2)?.releaseTime ?? 0))
    }

    @Test func repeatedLineCallKeepsEngineStartButMovesLengthBase() {
        var harness = Harness()
        harness.at(0) {
            $0.ingest([.say(words(20))] + Ls(100))
            $0.line(0)
        }
        harness.at(1) { $0.line(0) }
        expectClose(harness.session.pacer?.lines[0].start, 0, tolerance: 1e-9)
        #expect(harness.session.timeline()?.lines[0].start == 1)

        harness.at(1.5) { $0.lineLength(0, 2) }
        expectClose(harness.session.pacer?.lines[0].end, 3, tolerance: 1e-9)  // 1 (overwritten) + 2
        expectClose(harness.session.pacer?.lines[0].start, 0, tolerance: 1e-9)
    }

    @Test func aLengthHeardBeforeItsLineArrivesIsAppliedAtStart() {
        var harness = Harness()
        harness.at(0) {
            $0.line(0)
            $0.lineLength(0, 2)
        }
        harness.at(0.5) { $0.ingest([.say(words(20))] + Ls(100)) }
        expectClose(harness.session.pacer?.lines[0].start, 0, tolerance: 1e-9)
        expectClose(harness.session.pacer?.lines[0].end, 2, tolerance: 1e-9)
    }

    /// `lineEnd(k)` for a line not yet ingested is a no-op, so that line runs on its `words/2.6` estimate.
    @Test func lineEndBeforeTheSayArrivesIsLost() {
        var harness = Harness()
        harness.at(0) { $0.line(0) }
        harness.at(0.5) { $0.line(1) }
        harness.at(1) { $0.ingest([.say(words(13))] + Ls(100) + [.say(words(2))] + Ls(200)) }
        expectClose(harness.session.pacer?.window(ofLine: 0)?.end, 5, tolerance: 1e-9)
        expectClose(harness.session.pacer?.window(ofLine: 1)?.start, 0.5, tolerance: 1e-9)
    }

    @Test func invalidLengthsAreIgnored() {
        var harness = Harness()
        harness.at(0) {
            $0.ingest([.say(words(4))] + Ls(100))
            $0.line(0)
        }
        #expect(harness.at(0.1) { $0.lineLength(0, 0) } == false)
        #expect(harness.at(0.1) { $0.lineLength(0, -1) } == false)
        #expect(harness.at(0.1) { $0.lineLength(0, .nan) } == false)
        #expect(harness.session.pacer?.lines[0].end == nil)
        #expect(harness.at(0.1) { $0.lineLength(0, 1) } == true)
    }

    @Test func finishEndsTheLastLineAtNowWhenItsLengthIsUnknown() {
        var harness = Harness()
        harness.at(0) {
            $0.ingest([.say(words(20))] + Ls(100), done: true)
            $0.line(0)
        }
        #expect(harness.at(1) { $0.finish() })
        expectClose(harness.session.pacer?.lines[0].end, 1, tolerance: 1e-9)
    }

    @Test func finishLeavesAKnownLengthAlone() {
        var harness = Harness()
        harness.at(0) {
            $0.ingest([.say(words(20))] + Ls(100), done: true)
            $0.line(0)
            $0.lineLength(0, 4)
        }
        harness.at(1) { $0.finish() }
        expectClose(harness.session.pacer?.lines[0].end, 4, tolerance: 1e-9)
    }

    @Test func finishDoesNotStopAnythingOrSetFinished() {
        var harness = Harness()
        harness.at(0) { $0.ingest([.say(words(8))] + Ls(100, 200, 300)) }
        harness.at(1) {
            $0.line(0)
            $0.finish()
        }
        #expect(!harness.session.isFinished)
        harness.advance(to: 1.5)
        #expect(!harness.releases.isEmpty)
    }

    /// A heard line with no length yet is assumed to last words/2.6.
    @Test func heardLineGuessesItsLength() {
        var harness = Harness()
        harness.at(0) {
            $0.ingest([.say(words(8))] + Ls(100))
            $0.line(0)
        }
        expectClose(harness.session.pacer?.window(ofLine: 0)?.end, 3.0769)
    }

    /// Example A's note: a known length of 6.0 gives identical releases, since spread is capped.
    @Test func exampleACappedSpreadIgnoresALongLength() {
        func releases(length: Double?) -> [Double] {
            var harness = Harness()
            harness.at(0) {
                $0.ingest([.say(words(8))] + Ls(100, 200, 300), done: true)
                $0.line(0)
                if let length { $0.lineLength(0, length) }
            }
            harness.advance(to: 4)
            return harness.releases.map(\.releaseTime)
        }
        let unknown = releases(length: nil)
        let long = releases(length: 6)
        #expect(unknown.count == 3)
        for (a, b) in zip(unknown, long) { expectClose(a, b, tolerance: 1e-9) }
    }

    /// Example B: exact fit.
    @Test func exampleB() {
        var harness = Harness()
        harness.at(0) {
            $0.ingest([.say(words(8))] + Ls(100, 200, 300), done: true)
            $0.line(0)
            $0.lineLength(0, 2.3)
        }
        harness.advance(to: 4)
        harness.expectRelease(0, rt: 0.08, p: 1.129, gap: 0.7113)
        harness.expectRelease(1, rt: 0.7913, p: 1.129, gap: 0.7113)
        harness.expectRelease(2, rt: 1.5026, p: 1.129, gap: 0.7113)
        // The last stroke's end, before flights, is 2.3 − 0.12.
        expectClose((harness.release(2)?.releaseTime ?? 0) + 0.6 * 1.129, 2.18, tolerance: 0.0006)
    }

    /// When `f > 1.25` the spare time becomes a rest. When `f` is in range, re-planning reproduces the same `f`.
    @Test func closedFormOnTheScreenCanvas() {
        for length in stride(from: 0.4, through: 8, by: 0.31) {
            var harness = Harness()
            harness.at(0) {
                $0.ingest([.say(words(8))] + Ls(100, 200, 300, 400), done: true)
                $0.line(0)
                $0.lineLength(0, length)
            }
            harness.advance(to: 12)
            let f = (max(length, 0.2) - 0.2) / (3 * 0.63 + 0.6)
            if f > 0.05 / 2.49 {
                let first = harness.releases[0]
                expectClose(first.pace, min(max(f, 0.1), 1.4), tolerance: 1e-6)
                expectClose(first.gap / 0.63, min(max(f, 0.1), 1.25), tolerance: 1e-6)
            }
        }
    }

    @Test func sayOnlyProgramFinishesAtOnce() {
        var harness = Harness()
        harness.at(0) { $0.ingest([.say("nothing to draw")], done: true) }
        #expect(harness.session.isFinished)
        #expect(harness.session.state == .finished)
    }
}
