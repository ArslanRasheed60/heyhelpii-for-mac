import Foundation
import Testing

@testable import DrawingPacing

/// A sample program written out as marks. Boxes and painted lengths are the values the program produces.
@Suite("Regression, pacing Example R")
struct RegressionTests {
    private static func polar(_ radius: Double, _ step: Double) -> (Double, Double) {
        let angle = step * .pi / 5
        return (220 + cos(angle) * radius, 200 + sin(angle) * radius)
    }

    private static func events() -> [ProgramEvent] {
        var events: [ProgramEvent] = [.step(1), .say("Canvas self test, line one.")]

        events.append(
            .mark(
                PacedMark(
                    .circle(radius: 70), hasFill: true, box: TestMarks.box(148, 128, 292, 272),
                    // The real wobbled outline is a little longer than the raw estimate.
                    painted: .shape(outline: .plain(length: 470.4), hasFill: true))))
        for a in 0..<10 {
            events.append(
                .mark(TestMarks.line([polar(90, Double(a)), polar(125, Double(a))])))
        }

        events += [.step(2), .say("Second line: a tag, a note and an arrow in ink.")]

        // tag: a gel pill of six layers, five together, then its words.
        let pillBoxes = [
            TestMarks.box(358.5, 149.5, 446.5, 175.5), TestMarks.box(357.5, 147.5, 447.5, 175.5),
            TestMarks.box(358.5, 148.5, 446.5, 174.5), TestMarks.box(358.517, 148.5, 446.483, 169.44),
            TestMarks.box(358.648, 148.5, 446.352, 161.16), TestMarks.box(360.57, 149.742, 444.43, 162.172),
        ]
        for (index, box) in pillBoxes.enumerated() {
            events.append(.mark(TestMarks.fillLayer(box: box, role: .label, together: index < 5)))
        }
        events.append(.mark(TestMarks.text("self test", box: TestMarks.box(377.12, 156.04, 427.88, 168.64), role: .label)))

        // sticky: three paper layers, a fold, a tab, then its words.
        let paper = TestMarks.box(355.585, 228.585, 533.577, 407.415)
        events.append(.mark(TestMarks.fillLayer(box: paper, role: .paper, together: true)))
        events.append(
            .mark(TestMarks.fillLayer(box: TestMarks.box(355.585, 226.585, 533.577, 405.415), role: .paper, together: true)))
        events.append(.mark(TestMarks.fillLayer(box: TestMarks.box(355.585, 225.585, 533.577, 404.415), role: .paper)))
        events.append(.mark(TestMarks.fillLayer(box: TestMarks.box(504.926, 374.089, 531.074, 401.911))))
        events.append(.mark(TestMarks.fillLayer(box: TestMarks.box(409.172, 218.407, 480.654, 243.68), role: .paper)))
        events.append(
            .mark(TestMarks.text("Readable text means the canvas is fine!", box: TestMarks.box(376, 223.8, 514, 304.1))))

        // ink: a short arrow. Its head gets the pen's floor.
        let arrow: [CanvasPoint?] = [CanvasPoint(350, 170), CanvasPoint(300, 190)]
        events.append(.mark(PacedMark(.arrow(points: arrow), box: .enclosing(arrow))))
        return events
    }

    private func run() -> (harness: Harness, analysis: ProgramAnalysis?) {
        var harness = Harness()
        let analysis = harness.at(0) {
            let result = $0.ingest(Self.events(), done: true)
            $0.line(0)
            $0.lineLength(0, 2.4)
            return result
        }
        harness.at(2.6) {
            $0.line(1)
            $0.lineLength(1, 2.4)
        }
        harness.at(5.2) { $0.finish() }
        harness.advance(to: 9.2)
        return (harness, analysis)
    }

    @Test func analysis() {
        let analysis = run().analysis
        #expect(analysis?.lines.count == 2)
        #expect(analysis?.marks == 25)
        #expect(analysis?.pointingLines == [1])
        #expect(analysis?.cardLines == [1])
        #expect(analysis?.picture == true)
    }

    @Test func cadence() {
        let harness = run().harness
        #expect(harness.session.isFinished)
        #expect(harness.releases.map(\.index) == Array(0..<25))

        struct Row {
            var i: Int
            var rt: Double
            var p: Double
            var start: Double
            var end: Double
        }
        var rows: [Row] = [
            Row(i: 0, rt: 0.08, p: 0.5666, start: 0.55, end: 0.882),
            Row(i: 1, rt: 0.4273, p: 0.5666, start: 0.55, end: 0.72),
            Row(i: 2, rt: 0.6143, p: 0.5666, start: 0.634, end: 0.804),
        ]
        // Marks 3 to 10: +0.187 each, to 2.11.
        let times = [0.8012, 0.9882, 1.1752, 1.3622, 1.5491, 1.7361, 1.9231, 2.11]
        let starts = [0.821, 1.008, 1.195, 1.382, 1.569, 1.756, 1.943, 2.13]
        let ends = [0.991, 1.178, 1.365, 1.552, 1.739, 1.926, 2.113, 2.3]
        for offset in times.indices {
            rows.append(Row(i: 3 + offset, rt: times[offset], p: 0.5666, start: starts[offset], end: ends[offset]))
        }
        for i in 11...16 { rows.append(Row(i: i, rt: 2.68, p: 0.7639, start: 2.7, end: 2.929)) }
        rows.append(Row(i: 17, rt: 2.8404, p: 0.7639, start: 2.86, end: 3.21))
        for i in 18...20 { rows.append(Row(i: i, rt: 3.272, p: 0.7639, start: 3.559, end: 3.788)) }
        rows.append(Row(i: 21, rt: 3.4324, p: 0.7639, start: 3.559, end: 3.788))
        rows.append(Row(i: 22, rt: 3.5928, p: 0.7639, start: 3.885, end: 4.114))
        rows.append(Row(i: 23, rt: 3.7533, p: 0.7639, start: 3.885, end: 4.51))
        rows.append(Row(i: 24, rt: 4.5286, p: 0.7639, start: 4.81, end: 5.039))

        for row in rows {
            guard let release = harness.release(row.i), let placed = release.schedule?.placed else {
                Issue.record("mark \(row.i) has no placement")
                continue
            }
            expectClose(release.releaseTime, row.rt, tolerance: 0.0002, "i\(row.i) rt")
            expectClose(release.pace, row.p, "i\(row.i) p")
            expectClose(placed.start, row.start, tolerance: 1e-9, "i\(row.i) placed start")
            expectClose(placed.end, row.end, tolerance: 1e-9, "i\(row.i) placed end")
        }
    }
}
