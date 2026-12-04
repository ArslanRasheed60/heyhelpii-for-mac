import Testing

@testable import DrawingPacing

private func expectTiming(
    _ mark: PacedMark, dur: Double, adv: Double, sequential: Double,
    sourceLocation: SourceLocation = #_sourceLocation
) {
    let natural = NaturalTiming.of(mark)
    let paced = NaturalTiming.sequential(mark)
    expectClose(natural.dur, dur, tolerance: 1e-9, "dur", sourceLocation: sourceLocation)
    expectClose(natural.adv, adv, tolerance: 1e-9, "adv", sourceLocation: sourceLocation)
    expectClose(paced.dur, dur, tolerance: 1e-9, "sequential dur", sourceLocation: sourceLocation)
    expectClose(paced.adv, sequential, tolerance: 1e-9, "sequential adv", sourceLocation: sourceLocation)
}

private func points(_ pairs: (Double, Double)...) -> [CanvasPoint?] {
    pairs.map { CanvasPoint($0.0, $0.1) }
}

private func pen(_ length: Double) -> Double {
    PenProfile.screen.duration(forLength: length)
}

@Suite("Natural durations")
struct NaturalTimingTests {
    @Test func penFloorAndCeiling() {
        #expect(pen(0) == 0.3)
        #expect(pen(70) == 0.3)
        #expect(pen(71) > 0.3)
        #expect(pen(1610) == 1.4)
        #expect(pen(1609) < 1.4)
        #expect(pen(5000) == 1.4)
        expectClose(PenProfile.engineDefault.duration(forLength: 60), 0.14, tolerance: 1e-12)
        expectClose(PenProfile.engineDefault.duration(forLength: 300), 0.5, tolerance: 1e-12)
        expectClose(PenProfile.engineDefault.duration(forLength: 600), 0.7, tolerance: 1e-12)
    }

    @Test func lineMarquee() {
        expectTiming(PacedMark(.line(points: [], dash: true, marquee: true)), dur: 0.55, adv: 0.44, sequential: 0.58)
    }

    @Test func lineDashed() {
        expectTiming(
            PacedMark(.line(points: points((0, 0), (450, 0)), dash: true)),
            dur: 0.7, adv: 0.49, sequential: 0.73)
        expectTiming(
            PacedMark(.line(points: points((0, 0), (5000, 0)), dash: true)),
            dur: 0.9, adv: 0.63, sequential: 0.93)
    }

    @Test func linePlain() {
        expectTiming(
            PacedMark(.line(points: points((100, 100), (590, 100)))), dur: 0.6, adv: 0.42, sequential: 0.63)
    }

    @Test func lineSkipsMissingPoints() {
        // (0,0)-(30,40) is 50; the missing point breaks the path, so (100,100) adds nothing on either side.
        let mapped: [CanvasPoint?] = [CanvasPoint(0, 0), CanvasPoint(30, 40), nil, CanvasPoint(100, 100)]
        expectClose(NaturalTiming.polylineLength(mapped), 50, tolerance: 1e-9)
    }

    @Test func arrow() {
        let mark = PacedMark(.arrow(points: points((0, 0), (490, 0))))
        expectTiming(mark, dur: 0.76, adv: 0.7, sequential: 0.79)
    }

    @Test func circleAndEllipse() {
        let filled = PacedMark(.circle(radius: 50), outline: false)
        expectTiming(filled, dur: 0.3, adv: 0.21, sequential: 0.21)
        let filledEllipse = PacedMark(.ellipse(radiusX: 50, radiusY: 20), outline: false)
        expectTiming(filledEllipse, dur: 0.3, adv: 0.21, sequential: 0.21)

        let length = Double.pi * 100 * 1.06
        expectTiming(
            PacedMark(.circle(radius: 50)), dur: pen(length), adv: pen(length) * 0.7, sequential: pen(length) + 0.03)
        let ellipseLength = Double.pi * (30 + 20) * 1.06
        expectTiming(
            PacedMark(.ellipse(radiusX: 30, radiusY: 20)),
            dur: pen(ellipseLength), adv: pen(ellipseLength) * 0.7, sequential: pen(ellipseLength) + 0.03)
    }

    @Test func circleDefaultsToRadiusTen() {
        let length = Double.pi * 20 * 1.06
        expectClose(NaturalTiming.of(PacedMark(.circle(radius: nil))).dur, pen(length), tolerance: 1e-12)
        expectClose(NaturalTiming.of(PacedMark(.circle(radius: 0))).dur, pen(length), tolerance: 1e-12)
        // r wins over rx and ry when both are present.
        let withRadius = Double.pi * 200 * 1.06
        expectClose(
            NaturalTiming.of(PacedMark(.ellipse(radius: 100, radiusX: 1, radiusY: 1))).dur, pen(withRadius),
            tolerance: 1e-12)
    }

    @Test func rect() {
        expectTiming(PacedMark(.rect(width: 200, height: 100), outline: false), dur: 0.3, adv: 0.21, sequential: 0.21)
        let dur = pen(600)
        expectTiming(PacedMark(.rect(width: 200, height: 100)), dur: dur, adv: dur * 0.7, sequential: dur + 0.03)
        expectTiming(PacedMark(.rect(width: -200, height: -100)), dur: dur, adv: dur * 0.7, sequential: dur + 0.03)
    }

    @Test func poly() {
        expectTiming(PacedMark(.poly(points: [], marquee: true), outline: false), dur: 0.55, adv: 0, sequential: 0)
        expectTiming(PacedMark(.poly(points: []), outline: false), dur: 0.3, adv: 0.21, sequential: 0.21)
        // A triangle of sides 300, 400, 500 closed back to the first point.
        let dur = pen(1200)
        expectTiming(
            PacedMark(.poly(points: points((0, 0), (300, 0), (300, 400)))),
            dur: dur, adv: dur * 0.7, sequential: dur + 0.03)
    }

    @Test func pathWithLowercaseCommands() {
        expectTiming(PacedMark(.path(data: "m0 0 l100 100")), dur: 0.4, adv: 0.28, sequential: 0.43)
        expectTiming(PacedMark(.path(data: "m0 0 l100 100"), outline: false), dur: 0.4, adv: 0.28, sequential: 0.28)
        // An absent `d` reads as lowercase text.
        expectTiming(PacedMark(.path(data: nil)), dur: 0.4, adv: 0.28, sequential: 0.43)
    }

    @Test func pathOfNumberPairs() {
        // Numbers pair up whatever the commands between them: 0,0 to 300,400 is 500.
        let dur = pen(500)
        expectTiming(PacedMark(.path(data: "M0 0 L300 400")), dur: dur, adv: dur * 0.7, sequential: dur + 0.03)
        expectTiming(
            PacedMark(.path(data: "M0 0 L300 400"), outline: false), dur: dur, adv: dur * 0.7, sequential: dur * 0.7)
        // `e-` is an exponent, not a lowercase command.
        #expect(NaturalTiming.of(PacedMark(.path(data: "M1e-3 0 L300 400"))).dur != 0.4)
    }

    @Test func pathNumberScanner() {
        #expect(NaturalTiming.pathNumbers("M10,20.5 L-3 .5") == [10, 20.5, -3, 0.5])
        #expect(NaturalTiming.pathNumbers("1.2.3") == [1.2, 0.3])
        #expect(NaturalTiming.pathNumbers("5. -.5 --2") == [5, -0.5, -2])
        #expect(NaturalTiming.pathNumbers("none").isEmpty)
    }

    @Test func dot() {
        expectTiming(PacedMark(.dot(radius: 5)), dur: 0.25, adv: 0.06, sequential: 0.06)
    }

    @Test func highlight() {
        expectTiming(PacedMark(.highlight), dur: 0.35, adv: 0.245, sequential: 0.38)
    }

    @Test func text() {
        expectTiming(PacedMark(.text("Hello world")), dur: 0.565, adv: (0.35 + 11 * 0.012) * 0.7, sequential: 0.595)
        expectTiming(PacedMark(.label3d("Hello world")), dur: 0.565, adv: (0.35 + 11 * 0.012) * 0.7, sequential: 0.595)
        // UTF-16 units, so an emoji counts twice.
        expectClose(NaturalTiming.of(PacedMark(.text("😀"))).dur, 0.4 + 2 * 0.015, tolerance: 1e-12)
    }

    @Test func fixedKinds() {
        expectTiming(PacedMark(.molecule), dur: 0.6, adv: 0.42, sequential: 0.63)
        expectTiming(PacedMark(.stage3d), dur: 0.35, adv: 0.12, sequential: 0.38)
        expectTiming(PacedMark(.image), dur: 0.5, adv: 0.3, sequential: 0.53)
        expectTiming(PacedMark(.window), dur: 0.45, adv: 0.3, sequential: 0.48)
        expectTiming(PacedMark(.part3d()), dur: 0.65, adv: 0.12, sequential: 0.68)
        expectTiming(PacedMark(.part3d(isCopyOrGroup: true)), dur: 0.65, adv: 0.12, sequential: 0.12)
        expectTiming(PacedMark(.motion3d), dur: 0, adv: 0, sequential: 0.03)
        expectTiming(PacedMark(.camera3d), dur: 0, adv: 0, sequential: 0.03)
        expectTiming(PacedMark(.tick3d), dur: 0, adv: 0, sequential: 0.03)
        expectTiming(PacedMark(.other("wat")), dur: 0.3, adv: 0.21, sequential: 0.33)
        expectTiming(PacedMark(.scene3d), dur: 0.3, adv: 0.21, sequential: 0.33)
    }

    @Test func estimatedLineLengthCountsWordsByCharacterWhitespace() {
        let thirteen = (0..<13).map(String.init).joined(separator: " ")
        #expect(abs(LineLengthEstimate.seconds(forText: thirteen) - 4.44) < 1e-9)
        #expect(LineLengthEstimate.seconds(forText: "") == 1.6)
        #expect(LineLengthEstimate.seconds(forText: String(repeating: "w ", count: 40)) == 6)
        // Runs of whitespace omit their empties: 6 words, not more.
        #expect(abs(LineLengthEstimate.seconds(forText: "  a \n\t b  c d\r\ne   f ") - (0.8 + 0.28 * 6)) < 1e-9)
        // U+0085 separates under Character.isWhitespace; U+FEFF does not, though JS `\s` says the opposite of both.
        let sevenWithNEL = "a b c d e f g\u{0085}h"
        let sevenWithBOM = "a b c d e f g\u{FEFF}h"
        #expect(abs(LineLengthEstimate.seconds(forText: sevenWithNEL) - (0.8 + 0.28 * 8)) < 1e-9)
        #expect(abs(LineLengthEstimate.seconds(forText: sevenWithBOM) - (0.8 + 0.28 * 7)) < 1e-9)
    }

    @Test func togetherZeroesAdvanceBeforeTheSequentialRule() {
        // Only outline-less marks and dots keep the zero.
        expectTiming(
            PacedMark(.poly(points: []), outline: false, together: true), dur: 0.3, adv: 0, sequential: 0)
        expectTiming(PacedMark(.dot(radius: 3), together: true), dur: 0.25, adv: 0, sequential: 0)
        expectTiming(
            PacedMark(.line(points: points((100, 100), (590, 100))), together: true),
            dur: 0.6, adv: 0, sequential: 0.63)
        expectTiming(PacedMark(.text("Hello world"), together: true), dur: 0.565, adv: 0, sequential: 0.595)
    }

    @Test func workedValues() {
        func line(_ length: Double) -> PacedMark { PacedMark(.line(points: points((0, 0), (length, 0)))) }
        expectTiming(line(0), dur: 0.3, adv: 0.21, sequential: 0.33)
        expectTiming(line(70), dur: 0.3, adv: 0.21, sequential: 0.33)
        expectClose(NaturalTiming.sequential(line(100)).dur, 0.3214)
        expectClose(NaturalTiming.sequential(line(100)).adv, 0.3514)
        expectClose(NaturalTiming.sequential(line(490)).dur, 0.6)
        expectClose(NaturalTiming.sequential(line(490)).adv, 0.63)
        expectClose(NaturalTiming.sequential(line(1000)).dur, 0.9643)
        expectClose(NaturalTiming.sequential(line(1000)).adv, 0.9943)
        expectClose(NaturalTiming.sequential(line(1610)).dur, 1.4)
        expectClose(NaturalTiming.sequential(line(1610)).adv, 1.43)
        expectClose(NaturalTiming.sequential(line(9000)).dur, 1.4)

        let arrow490 = PacedMark(.arrow(points: points((0, 0), (490, 0))))
        expectClose(NaturalTiming.sequential(arrow490).dur, 0.76)
        expectClose(NaturalTiming.sequential(arrow490).adv, 0.79)
        let arrow700 = PacedMark(.arrow(points: points((0, 0), (700, 0))))
        expectClose(NaturalTiming.sequential(arrow700).dur, 0.91)
        expectClose(NaturalTiming.sequential(arrow700).adv, 0.94)

        expectClose(NaturalTiming.sequential(PacedMark(.circle(radius: 50))).dur, 0.4879)
        expectClose(NaturalTiming.sequential(PacedMark(.circle(radius: 50))).adv, 0.5179)
        expectClose(NaturalTiming.sequential(PacedMark(.rect(width: 200, height: 100))).dur, 0.6786)
        expectClose(NaturalTiming.sequential(PacedMark(.rect(width: 200, height: 100))).adv, 0.7086)
        expectClose(NaturalTiming.sequential(PacedMark(.text("Hello world"))).dur, 0.565)
        expectClose(NaturalTiming.sequential(PacedMark(.text("Hello world"))).adv, 0.595)

        let gel = PacedMark(.poly(points: []), outline: false, together: true)
        expectClose(NaturalTiming.sequential(gel).dur, 0.3)
        expectClose(NaturalTiming.sequential(gel).adv, 0)

        let hostDot = TestMarks.hostSpot(0, 0, role: .target)
        expectClose(NaturalTiming.sequential(hostDot).dur, 0.25)
        expectClose(NaturalTiming.sequential(hostDot).adv, 0.06)

        var startOver = PacedMark(.edit(EditOperation(kind: .startOver)))
        startOver.editEstimate = NaturalTiming.editEstimate(
            kind: .startOver, touched: [PacedMark(.highlight), PacedMark(.highlight)])
        expectClose(NaturalTiming.sequential(startOver).dur, 0.43)
        expectClose(NaturalTiming.sequential(startOver).adv, 0.46)
    }

    @Test func editEstimateTable() {
        let one = [PacedMark(.highlight)]
        let two = one + one
        let twelve = Array(repeating: PacedMark(.highlight), count: 12)
        func estimate(_ kind: EditOperation.Kind?, _ touched: [PacedMark]?) -> Double {
            NaturalTiming.editEstimate(kind: kind, touched: touched)
        }

        #expect(estimate(.turn, nil) == 0)
        #expect(estimate(.turn, []) == 0)
        #expect(estimate(.startOver, []) == 0.02)
        #expect(estimate(.erase, []) == 0.05)
        #expect(estimate(.move, []) == 0.05)
        #expect(estimate(.recolor, []) == 0.05)

        #expect(estimate(.erase, nil) == 0.6)
        expectClose(estimate(.erase, one), 0.4, tolerance: 1e-12)
        expectClose(estimate(.erase, two), 0.45, tolerance: 1e-12)
        expectClose(estimate(.erase, twelve), 0.9, tolerance: 1e-12)

        #expect(estimate(.startOver, nil) == 0.7)
        expectClose(estimate(.startOver, one), 0.4, tolerance: 1e-12)
        expectClose(estimate(.startOver, two), 0.43, tolerance: 1e-12)
        expectClose(estimate(.startOver, twelve), 0.7, tolerance: 1e-12)

        #expect(estimate(.move, nil) == 0.5)
        #expect(estimate(.moveTo, one) == 0.5)
        #expect(estimate(.scale, two) == 0.5)
        #expect(estimate(.highlight, one) == 0.6)
        #expect(estimate(.recolor, nil) == 0.6)
        #expect(estimate(.restyle, nil) == 0.6)
        #expect(estimate(.other, one) == 0.3)
        #expect(estimate(nil, nil) == 0.3)

        // Recolor reruns the touched marks' natural values at 0.55 pace, minimum 0.3.
        expectClose(estimate(.recolor, [PacedMark(.dot(radius: 3))]), 0.3, tolerance: 1e-12)
        let longLine = PacedMark(.line(points: points((100, 100), (590, 100))))
        expectClose(estimate(.restyle, [longLine, longLine]), 0.42 * 0.55 + 0.6 * 0.55, tolerance: 1e-12)
    }

    @Test func staggers() {
        #expect(NaturalTiming.eraseStagger(count: 1, brisk: false) == 0)
        #expect(NaturalTiming.eraseStagger(count: 2, brisk: false) == 0.05)
        expectClose(NaturalTiming.eraseStagger(count: 12, brisk: false), 0.5 / 11, tolerance: 1e-12)
        #expect(NaturalTiming.eraseStagger(count: 2, brisk: true) == 0.03)
        expectClose(NaturalTiming.eraseStagger(count: 12, brisk: true), 0.3 / 11, tolerance: 1e-12)
    }

    @Test func editMarkUsesEstimateOrFallback() {
        expectTiming(PacedMark(.edit(EditOperation(kind: .erase))), dur: 0.6, adv: 0.6, sequential: 0.63)
        expectTiming(PacedMark(.edit(EditOperation(kind: .turn))), dur: 0, adv: 0, sequential: 0.03)
        var known = PacedMark(.edit(EditOperation(kind: .erase)))
        known.editEstimate = 0.45
        expectTiming(known, dur: 0.45, adv: 0.45, sequential: 0.48)
    }

    @Test func spokenLineEstimates() {
        expectClose(LineLengthEstimate.seconds(forWords: 13), 4.44, tolerance: 1e-12)
        expectClose(13 / PacingConstants.wordsPerSecond, 5.0, tolerance: 1e-12)
        #expect(LineLengthEstimate.seconds(forWords: 0) == 1.6)
        #expect(LineLengthEstimate.seconds(forWords: 2) == 1.6)
        #expect(LineLengthEstimate.seconds(forWords: 100) == 6)
        expectClose(LineLengthEstimate.seconds(forText: " a  b\tc\nd "), 1.92, tolerance: 1e-12)
    }
}
