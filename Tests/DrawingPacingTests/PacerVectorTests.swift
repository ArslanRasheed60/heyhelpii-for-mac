import Testing

@testable import DrawingPacing

private struct PacerScript {
    typealias Event = (time: Double, apply: (inout DrawingPacer) -> Void)

    var pacer: DrawingPacer
    var events: [Event] = []
    var nextIndex = 0

    init(_ configuration: PacerConfiguration = .screenCanvas) {
        pacer = DrawingPacer(configuration: configuration)
    }

    mutating func line(words count: Int, at time: Double = 0, items: [(dur: Double, adv: Double)] = []) {
        let k = pacer.addLine(text: words(count), at: time)
        for item in items {
            pacer.addItem(index: nextIndex, natural: NaturalTiming(dur: item.dur, adv: item.adv), at: time)
            pacer.assign(index: nextIndex, toLine: k)
            nextIndex += 1
        }
    }

    mutating func run(horizon: Double = 60) -> [DrawingPacer.Item] {
        var queue = events.sorted { $0.time < $1.time }
        var now = 0.0
        var released = pacer.due(at: now)
        while true {
            let timer = pacer.nextAt(now).map { now + max(PacingConstants.minimumTimer, $0 - now) }
            if let event = queue.first, event.time <= (timer ?? .infinity) {
                now = max(now, event.time)
                event.apply(&pacer)
                queue.removeFirst()
            } else if let timer, timer <= horizon {
                now = timer
            } else {
                return released
            }
            released += pacer.due(at: now)
        }
    }
}

private func expectRows(
    _ items: [DrawingPacer.Item], _ rows: [(i: Int, rt: Double, p: Double, gap: Double)],
    sourceLocation: SourceLocation = #_sourceLocation
) {
    #expect(items.map(\.index) == rows.map(\.i), sourceLocation: sourceLocation)
    for (item, row) in zip(items, rows) {
        expectClose(item.releaseTime, row.rt, "i\(row.i) rt", sourceLocation: sourceLocation)
        expectClose(item.pace, row.p, "i\(row.i) p", sourceLocation: sourceLocation)
        expectClose(item.gap, row.gap, "i\(row.i) gap", sourceLocation: sourceLocation)
    }
}

private let stroke = (dur: 0.6, adv: 0.63)

@Suite("Pacer vectors")
struct PacerVectorTests {
    @Test func v1ClosedLineSpareTime() {
        var script = PacerScript()
        script.line(words: 8, items: [stroke, stroke, stroke])
        script.pacer.closeAll()
        script.events = [(0, { $0.start(line: 0, at: 0) })]
        expectRows(
            script.run(), [(0, 0.08, 1.4, 0.7875), (1, 0.8675, 1.4, 0.7875), (2, 1.655, 1.4, 0.7875)])
    }

    @Test func v2ExactFit() {
        var script = PacerScript()
        script.line(words: 8, items: [stroke, stroke, stroke])
        script.pacer.closeAll()
        script.events = [
            (
                0,
                {
                    $0.start(line: 0, at: 0)
                    $0.end(line: 0, at: 2.3)
                }
            )
        ]
        expectRows(
            script.run(), [(0, 0.08, 1.129, 0.7113), (1, 0.7913, 1.129, 0.7113), (2, 1.5026, 1.129, 0.7113)])
    }

    @Test func v3LongLineGivesSameAsV1() {
        var script = PacerScript()
        script.line(words: 8, items: [stroke, stroke, stroke])
        script.pacer.closeAll()
        script.events = [
            (
                0,
                {
                    $0.start(line: 0, at: 0)
                    $0.end(line: 0, at: 6)
                }
            )
        ]
        expectRows(
            script.run(), [(0, 0.08, 1.4, 0.7875), (1, 0.8675, 1.4, 0.7875), (2, 1.655, 1.4, 0.7875)])
    }

    @Test func v4Crowded() {
        var script = PacerScript()
        script.line(words: 3, items: Array(repeating: stroke, count: 6))
        script.pacer.closeAll()
        script.events = [
            (
                0,
                {
                    $0.start(line: 0, at: 0)
                    $0.end(line: 0, at: 1.5)
                }
            )
        ]
        let times = [0.08, 0.2984, 0.5168, 0.7352, 0.9536, 1.172]
        expectRows(script.run(), times.enumerated().map { ($0.offset, $0.element, 0.3467, 0.2184) })
    }

    @Test func v5VeryCrowdedHitsRushFloor() {
        var script = PacerScript()
        script.line(words: 3, items: Array(repeating: stroke, count: 6))
        script.pacer.closeAll()
        script.events = [
            (
                0,
                {
                    $0.start(line: 0, at: 0)
                    $0.end(line: 0, at: 0.5)
                }
            )
        ]
        let times = [0.08, 0.143, 0.206, 0.269, 0.332, 0.395]
        expectRows(script.run(), times.enumerated().map { ($0.offset, $0.element, 0.1, 0.063) })
    }

    @Test func v6OpenLineCapsAt1Point3() {
        var script = PacerScript()
        script.line(words: 13, items: [stroke, stroke, stroke])
        script.events = [(0, { $0.start(line: 0, at: 0) })]
        expectRows(script.run(), [(0, 0.08, 1.3, 0.7875), (1, 0.8675, 1.3, 0.7875), (2, 1.655, 1.3, 0.7875)])
    }

    @Test func v7OpenLineBelowMinPace() {
        var script = PacerScript()
        script.line(words: 3, items: [stroke, stroke])
        script.events = [(0, { $0.start(line: 0, at: 0) })]
        expectRows(script.run(), [(0, 0.08, 0.7755, 0.4886), (1, 0.5686, 0.7755, 0.4886)])
    }

    @Test func v8NextLineStartsEarly() {
        var script = PacerScript()
        script.line(words: 20, items: Array(repeating: stroke, count: 5))
        script.line(words: 3, items: [stroke])
        script.pacer.closeAll()
        script.events = [
            (0, { $0.start(line: 0, at: 0) }),
            (1.0, { $0.end(line: 0, at: 1.0) }),
            (1.0, { $0.start(line: 1, at: 1.0) }),
        ]
        expectRows(
            script.run(),
            [
                (0, 0.08, 1.4, 0.7875), (1, 0.8675, 1.4, 0.7875), (2, 1.655, 0.1, 0.063), (3, 1.718, 0.1, 0.063),
                (4, 1.781, 0.1, 0.063), (5, 1.844, 0.3164, 0.1993),
            ])
    }

    @Test func v9HeardBeforeItArrives() {
        var script = PacerScript()
        script.events = [
            (
                1.5,
                {
                    let k = $0.addLine(text: words(5), at: 1.5)
                    $0.addItem(index: 0, natural: NaturalTiming(dur: 0.6, adv: 0.63), at: 1.5)
                    $0.addItem(index: 1, natural: NaturalTiming(dur: 0.6, adv: 0.63), at: 1.5)
                    $0.assign(index: 0, toLine: k)
                    $0.assign(index: 1, toLine: k)
                    $0.start(line: k, at: 0)
                    $0.closeAll()
                }
            )
        ]
        expectRows(script.run(), [(0, 1.5, 0.2464, 0.1552), (1, 1.6552, 0.2464, 0.1552)])
    }

    @Test func v10FillsLandTogether() {
        var script = PacerScript()
        let fill = (dur: 0.3, adv: 0.0)
        script.line(words: 6, items: [fill, fill, fill, fill, fill, (0.3, 0.21), (0.49, 0.52)])
        script.pacer.closeAll()
        script.events = [
            (
                0,
                {
                    $0.start(line: 0, at: 0)
                    $0.end(line: 0, at: 2.5)
                }
            )
        ]
        expectRows(
            script.run(),
            [
                (0, 0.08, 1.4, 0), (1, 0.08, 1.4, 0), (2, 0.08, 1.4, 0), (3, 0.08, 1.4, 0), (4, 0.08, 1.4, 0),
                (5, 0.08, 1.4, 0.2625), (6, 0.3425, 1.4, 0.65),
            ])
    }

    @Test func v11NoLineRunsAtPaceOne() {
        var script = PacerScript()
        let items = [(0.6, 0.63), (0.6, 0.63), (0.25, 0.06)]
        for (index, item) in items.enumerated() {
            script.pacer.addItem(index: index, natural: NaturalTiming(dur: item.0, adv: item.1), at: 0)
            script.pacer.assign(index: index, toLine: DrawingPacer.noLine)
        }
        expectRows(script.run(), [(0, 0, 1, 0.63), (1, 0.63, 1, 0.63), (2, 1.26, 1, 0.06)])
    }

    @Test func v12NeverHeardLineHoldsWhatFollows() {
        var script = PacerScript()
        script.line(words: 4, items: [stroke])
        script.line(words: 4, items: [stroke])
        script.line(words: 4, items: [stroke])
        script.pacer.closeAll()
        script.events = [
            (0, { $0.start(line: 0, at: 0) }),
            (1, { $0.start(line: 2, at: 1) }),
            (2, { $0.end(line: 2, at: 2) }),
        ]
        expectRows(script.run(), [(0, 0.08, 1.4, 0.7875)])
    }

    @Test func v13LineEndsImmediately() {
        var script = PacerScript()
        script.line(words: 4, items: [(0.3, 0.33), (0.3, 0.33)])
        script.pacer.closeAll()
        script.events = [
            (
                0,
                {
                    $0.start(line: 0, at: 0)
                    $0.end(line: 0, at: 0)
                }
            )
        ]
        expectRows(script.run(), [(0, 0.08, 0.1, 0.033), (1, 0.113, 0.1, 0.033)])
    }

    @Test func v14LongLineOneMark() {
        var script = PacerScript()
        script.line(words: 4, items: [(0.4, 0.43)])
        script.pacer.closeAll()
        script.events = [
            (
                0,
                {
                    $0.start(line: 0, at: 0)
                    $0.end(line: 0, at: 10)
                }
            )
        ]
        expectRows(script.run(), [(0, 0.08, 1.4, 0.5375)])
    }

    @Test func v15ZeroWorkUsesTheDenominatorFloor() {
        var script = PacerScript()
        script.line(words: 2, items: [(0, 0.03)])
        script.events = [(0, { $0.start(line: 0, at: 0) })]
        expectRows(script.run(), [(0, 0.08, 1.3, 0.0375)])
    }

    @Test func v16EndWithNoStartSetsTheStartToo() {
        var script = PacerScript()
        script.line(words: 2, items: [(0.3, 0.33)])
        script.pacer.closeAll()
        script.events = [(2, { $0.end(line: 0, at: 2) })]
        expectRows(script.run(), [(0, 2.08, 0.1, 0.033)])
    }

    @Test func v17EstimateModeDefaults() {
        var script = PacerScript(.engineDefaults)
        script.line(words: 13, items: [(0.3, 0.21), (0.3, 0.21)])
        script.line(words: 5, items: [(0.3, 0.21)])
        script.pacer.closeAll()
        expectRows(script.run(), [(0, 0.08, 2, 4.2), (1, 4.28, 2, 0.42), (2, 5.33, 2, 1.2062)])
    }

    @Test func v18EstimateModeNoGap() {
        var script = PacerScript(PacerConfiguration(gap: 0))
        script.line(words: 13, items: [(0.3, 0.21)])
        script.line(words: 5, items: [(0.3, 0.21)])
        script.pacer.closeAll()
        expectRows(script.run(), [(0, 0.08, 2, 3.36), (1, 5.08, 2, 1.2062)])
    }

    @Test func v19ExternalWithEngineDefaults() {
        var script = PacerScript(PacerConfiguration(speech: .external))
        script.line(words: 8, items: [(0.6, 0.42), (0.6, 0.42), (0.6, 0.42)])
        script.pacer.closeAll()
        script.events = [(0, { $0.start(line: 0, at: 0) })]
        expectRows(script.run(), [(0, 0.08, 1.9979, 0.8391), (1, 0.9191, 1.9979, 0.8391), (2, 1.7582, 1.9979, 0.8391)])
    }

    @Test func v20RushReleasesTheRestTogether() {
        var script = PacerScript()
        script.line(words: 20, items: Array(repeating: stroke, count: 4))
        script.events = [
            (0, { $0.start(line: 0, at: 0) }),
            (1.0, { $0.rush() }),
        ]
        expectRows(
            script.run(),
            [(0, 0.08, 1.3, 0.7875), (1, 0.8675, 1.3, 0.7875), (2, 1.0, 0.35, 0.0756), (3, 1.0, 0.35, 0.0756)])
    }

    @Test func exampleGFillsLandTogether() {
        var script = PacerScript()
        let fill = (dur: 0.3, adv: 0.0)
        script.line(words: 6, items: [fill, fill, fill, fill, fill, (0.3, 0.21), (0.49, 0.52)])
        script.pacer.closeAll()
        script.events = [
            (
                0,
                {
                    $0.start(line: 0, at: 0)
                    $0.end(line: 0, at: 0.9)
                }
            )
        ]
        let items = script.run()
        #expect(items.count == 7)
        for index in 0..<6 { expectClose(items[index].releaseTime, 0.08) }
        for index in 0..<5 { expectClose(items[index].gap, 0) }
        expectClose(items[5].gap, 0.21)
        expectClose(items[6].releaseTime, 0.29)
        expectClose(items[6].releaseTime.map { $0 + 0.49 }, 0.78)
    }
}

/// `spread` against the painted length, on the screen canvas.
@Suite("Sequential versus spread")
struct SequentialSpreadTests {
    /// Runs two strokes of `dur`, sequential `adv = dur + 0.03`, on a line of `length`, and returns the first release.
    private func first(dur: Double, length: Double) -> DrawingPacer.Item? {
        var script = PacerScript()
        script.line(words: 4, items: [(dur, dur + 0.03), (dur, dur + 0.03)])
        script.pacer.closeAll()
        script.events = [
            (
                0,
                {
                    $0.start(line: 0, at: 0)
                    $0.end(line: 0, at: length)
                }
            )
        ]
        return script.run().first
    }

    private func overlap(_ item: DrawingPacer.Item?) -> Double? {
        item.map { $0.dur * max($0.pace, PacingConstants.painterPaceFloor) - $0.gap }
    }

    /// `f ≥ 1.4`: the next stroke starts `0.15·dur − 0.0375` before the previous ends.
    @Test func atFullStretchStrokesSlightlyOverlap() {
        expectClose(overlap(first(dur: 0.3, length: 60)), 0.0075, tolerance: 1e-9)
        expectClose(overlap(first(dur: 1.4, length: 60)), 0.1725, tolerance: 1e-9)
    }

    /// `0.35 ≤ f ≤ 1.25`: no overlap, the gap exceeds the painted length by `0.03·f`.
    @Test func inTheMiddleOneStrokeRunsAtATime() {
        let item = first(dur: 0.6, length: 1.2)
        let f = (1.2 - 0.2) / (0.63 + 0.6)
        expectClose(item?.pace, f, tolerance: 1e-9)
        expectClose(overlap(item), -0.03 * f, tolerance: 1e-9)
    }

    /// `f ≤ 0.1`: maximum overlap, gap `0.1·(dur + 0.03)`, painted length `0.35·dur`.
    @Test func atTheFloorStrokesOverlapMost() {
        let item = first(dur: 0.6, length: 0.21)
        expectClose(item?.pace, 0.1, tolerance: 1e-9)
        expectClose(item?.gap, 0.1 * 0.63, tolerance: 1e-9)
        expectClose(overlap(item), 0.35 * 0.6 - 0.1 * 0.63, tolerance: 1e-9)
    }

    /// With no spread cap and no sequential rule, `f > maxSlow` stretches the gaps so the last stroke ends at `Te − tail`.
    @Test func uncappedSpreadEndsTheLastStrokeAtTheLineEnd() {
        var script = PacerScript(PacerConfiguration(speech: .external))
        script.line(words: 8, items: [(0.6, 0.42), (0.6, 0.42), (0.6, 0.42)])
        script.pacer.closeAll()
        script.events = [(0, { $0.start(line: 0, at: 0) })]
        guard let last = script.run().last else {
            Issue.record("nothing released")
            return
        }
        expectClose((last.releaseTime ?? 0) + last.dur * last.pace, 8 / 2.6 - 0.12, tolerance: 1e-9)
    }
}

@Suite("Pacer operations")
struct PacerOperationTests {
    @Test func dropRemovesOnlyUnreleasedItems() {
        var pacer = DrawingPacer()
        let k = pacer.addLine(text: words(8), at: 0)
        for index in 0..<3 {
            pacer.addItem(index: index, natural: NaturalTiming(dur: 0.6, adv: 0.63), at: 0)
            pacer.assign(index: index, toLine: k)
        }
        pacer.start(line: k, at: 0)
        #expect(pacer.due(at: 0.08).map(\.index) == [0])

        let dropped = pacer.drop { _ in true }
        #expect(dropped.map(\.index).sorted() == [1, 2])
        #expect(pacer.items.map(\.index) == [0])
        #expect(pacer.isEmpty)
    }

    @Test func reopenClearsProgramDoneButNotClosedLines() {
        var pacer = DrawingPacer()
        pacer.addLine(text: "one", at: 0)
        pacer.addLine(text: "two", at: 0)
        pacer.close(line: 0)
        pacer.closeAll()
        pacer.rush()
        pacer.reopen()
        #expect(!pacer.programDone)
        #expect(!pacer.isRushing)
        #expect(pacer.closedThrough == 0)
    }

    @Test func nextAtIsNilWhenHeld() {
        var pacer = DrawingPacer()
        pacer.addItem(index: 0, natural: NaturalTiming(dur: 0.6, adv: 0.63), at: 0)
        #expect(pacer.nextAt(0) == nil)
        #expect(pacer.due(at: 100).isEmpty)
    }

    @Test func releaseToleranceIs4ms() {
        var pacer = DrawingPacer()
        let k = pacer.addLine(text: words(8), at: 0)
        pacer.addItem(index: 0, natural: NaturalTiming(dur: 0.6, adv: 0.63), at: 0)
        pacer.assign(index: 0, toLine: k)
        pacer.start(line: k, at: 0)
        #expect(pacer.due(at: 0.075).isEmpty)
        #expect(pacer.due(at: 0.0761).map(\.index) == [0])
    }

    @Test func windowWordsAtTwoPointSixAndMinimum() {
        var pacer = DrawingPacer()
        let k = pacer.addLine(text: "  thirteen   words in a very very spaced out line that goes on on ", at: 0)
        #expect(pacer.lines[k].words == 13)
        #expect(pacer.window(ofLine: k) == nil)
        pacer.start(line: k, at: 1)
        expectClose(pacer.window(ofLine: k)?.end, 6)
        pacer.end(line: k, at: 1)
        expectClose(pacer.window(ofLine: k)?.end, 1.2)
    }

    @Test func rushPaceIsClampedToMinPace() {
        #expect(PacerConfiguration(minPace: 0.5, rushPace: 0.7).rushPace == 0.5)
        #expect(PacerConfiguration(minPace: 0.5).rushPace == 0.5)
        #expect(PacerConfiguration.screenCanvas.rushPace == 0.1)
    }
}

@Suite("Pacer invariants")
struct PacerPropertyTests {
    /// Runs one random trace and checks every invariant after every step.
    private func runTrace(seed: UInt64) {
        var random = SplitMix64(seed: seed)
        var pacer = DrawingPacer(configuration: .screenCanvas)
        var now = 0.0
        var nextIndex = 0
        var firstStarts: [Int: Double] = [:]
        var lastEnds: [Int: Double] = [:]
        var frozen: [Int: DrawingPacer.Item] = [:]
        var previous: DrawingPacer.Item?

        func checkReleased(_ released: [DrawingPacer.Item], pacer: DrawingPacer) {
            for item in released {
                if let previous {
                    // 1. Strictly increasing index.
                    #expect(item.index > previous.index, "seed \(seed)")
                    // 3. The frozen gap holds back the next release, across lines.
                    #expect(
                        (item.releaseTime ?? 0) >= (previous.releaseTime ?? 0) + previous.gap - 0.004 - 1e-9,
                        "seed \(seed)")
                }
                previous = item
                frozen[item.index] = item
                // 2. No stroke before the line's lead.
                if let line = item.line, line >= 0, let start = pacer.lines[line].start {
                    #expect((item.releaseTime ?? 0) >= start + 0.08 - 0.004 - 1e-9, "seed \(seed)")
                }
                // 5. Bounds on the screen canvas.
                #expect(item.pace >= 0.1 - 1e-12 && item.pace <= 1.4 + 1e-12, "seed \(seed)")
                if item.adv > 0 {
                    let spread = item.gap / item.adv
                    #expect(spread >= 0.1 - 1e-9 && spread <= 1.25 + 1e-9, "seed \(seed)")
                }
                let scale = max(item.pace, 0.35)
                #expect(scale >= 0.35 && scale <= 1.4 + 1e-12, "seed \(seed)")
            }
        }

        func checkFrozen(_ pacer: DrawingPacer) {
            // 4. A released item's p and gap never change.
            for item in pacer.items.prefix(pacer.releasedCount) {
                #expect(item == frozen[item.index], "seed \(seed)")
            }
        }

        for _ in 0..<60 {
            now += Double.random(in: 0...0.4, using: &random)
            switch Int.random(in: 0..<10, using: &random) {
            case 0, 1:
                pacer.addLine(text: words(Int.random(in: 1...20, using: &random)), at: now)
                if pacer.lines.count > 1 { pacer.close(line: pacer.lines.count - 2) }
            case 2, 3, 4:
                let dur = Double.random(in: 0...1.4, using: &random)
                let adv = Bool.random(using: &random) ? dur + 0.03 : Double.random(in: 0...0.6, using: &random)
                pacer.addItem(index: nextIndex, natural: NaturalTiming(dur: dur, adv: adv), at: now)
                if !pacer.lines.isEmpty, Int.random(in: 0..<4, using: &random) > 0 {
                    pacer.assign(index: nextIndex, toLine: pacer.lines.count - 1)
                } else if Bool.random(using: &random) {
                    pacer.assign(index: nextIndex, toLine: DrawingPacer.noLine)
                }
                nextIndex += 1
            case 5, 6:
                guard !pacer.lines.isEmpty else { break }
                let k = Int.random(in: 0..<pacer.lines.count, using: &random)
                pacer.start(line: k, at: now)
                if firstStarts[k] == nil { firstStarts[k] = now }
            case 7:
                guard !pacer.lines.isEmpty else { break }
                let k = Int.random(in: 0..<pacer.lines.count, using: &random)
                let end = now + Double.random(in: -0.5...3, using: &random)
                pacer.end(line: k, at: end)
                if firstStarts[k] == nil { firstStarts[k] = end }
                lastEnds[k] = end
            case 8:
                let chosen = Int.random(in: 0...max(0, nextIndex), using: &random)
                pacer.drop { $0 == chosen }
            default:
                if Bool.random(using: &random) { pacer.closeAll() } else { pacer.reopen() }
            }

            checkReleased(pacer.due(at: now), pacer: pacer)
            checkFrozen(pacer)

            // 7. Start is immutable once set, end is last-write-wins.
            for (k, start) in firstStarts { #expect(pacer.lines[k].start == start, "seed \(seed)") }
            for (k, end) in lastEnds { #expect(pacer.lines[k].end == end, "seed \(seed)") }
        }

        // 6. Marks are never skipped for lateness: once every line is heard and every item owned, all of them release.
        let remaining = pacer.items[pacer.releasedCount...].map(\.index)
        for index in remaining where pacer.items.first(where: { $0.index == index })?.line == nil {
            pacer.assign(index: index, toLine: DrawingPacer.noLine)
        }
        for k in pacer.lines.indices { pacer.start(line: k, at: now) }
        pacer.closeAll()
        var released: [Int] = []
        for _ in 0..<(remaining.count * 4 + 8) {
            let batch = pacer.due(at: now)
            checkReleased(batch, pacer: pacer)
            released += batch.map(\.index)
            guard let next = pacer.nextAt(now) else { break }
            now = max(now + PacingConstants.minimumTimer, next)
        }
        #expect(released == remaining, "seed \(seed)")
        #expect(pacer.isEmpty, "seed \(seed)")
    }

    @Test func invariantsHoldOverRandomTraces() {
        for seed in UInt64(1)...400 { runTrace(seed: seed) }
    }
}
