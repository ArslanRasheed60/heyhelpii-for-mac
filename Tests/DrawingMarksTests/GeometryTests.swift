import CoreGraphics
import Foundation
import Testing
@testable import DrawingMarks

/// Numeric vectors computed separately from the formulas in.
@Suite("Hand geometry")
struct GeometryTests {
    @Test func catmullUnderTwoPointsCopies() {
        #expect(HandGeometry.catmull([], closed: false).isEmpty)
        #expect(HandGeometry.catmull(pts([[3, 4]]), closed: true).count == 1)
    }

    @Test func catmullThroughTwoPointsIsAStraightLineWithNoCurve() {
        let out = HandGeometry.catmull(pts([[0, 0], [60, 0]]), closed: false)
        #expect(out == HandGeometry.densify(pts([[0, 0], [60, 0]]), step: 12))
        #expect(out.count == 6)
        #expect(out.allSatisfy { $0.y == 0 })
    }

    @Test func catmullOpenMatchesTheFormula() {
        let out = HandGeometry.catmull(pts([[0, 0], [40, 30], [90, 10]]), closed: false)
        #expect(nearPoint(out[1], 1.7387346381429223, 1.4610832954028221, 1e-9))
        #expect(nearPoint(out[13], 40, 30))
        #expect(nearPoint(out[14], 43.38192419825073, 30.06377551020408, 1e-9))
        #expect(nearPoint(out[out.count - 1], 90, 10))
    }

    @Test func catmullClosedReturnsToItsFirstPoint() {
        let out = HandGeometry.catmull(pts([[0, 0], [40, 0], [20, 30]]), closed: true)
        #expect(out.count == 31)
        #expect(nearPoint(out[1], 1.84, -1.35, 1e-9))
        #expect(nearPoint(out[10], 40, 0))
        #expect(nearPoint(out[11], 40.43, 2.055, 1e-9))
        #expect(nearPoint(out[29], -0.43, 2.055, 1e-9))
        #expect(out.last == CGPoint(x: 0, y: 0))
    }

    @Test func catmullAfterAPenBowCapsEachSpanAtSixSamples() {
        let out = HandGeometry.catmull(pts([[0, 0], [100, 0], [100, 100]]), closed: false, seg: 2)
        #expect(out.count == 13)
        #expect(nearPoint(out[1], 12.037037037037035, -1.1574074074074072, 1e-9))
        #expect(nearPoint(out[7], 105.78703703703704, 12.037037037037035, 1e-9))
    }

    @Test func densifySplitsEachSegmentIntoEqualParts() {
        let out = HandGeometry.densify(pts([[0, 0], [13, 0], [13, 1]]), step: 6)
        #expect(out.count == 1 + 3 + 1)
        #expect(nearPoint(out[1], 13.0 / 3, 0))
        #expect(HandGeometry.densify(pts([[1, 1], [1, 1]])).count == 2)
    }

    @Test func dashesWalkArcLength() {
        let runs = HandGeometry.dashes(pts([[0, 0], [100, 0]]), on: 10, off: 7.5)
        // On 10, off 7.5 on a 2-unit walk: the pen goes down again where accumulated ≥ off, which lands on the grid.
        #expect(nearPoint(runs[0][0], 0, 0))
        #expect(nearPoint(runs[0][runs[0].count - 1], 10, 0))
        #expect(nearPoint(runs[1][0], 18, 0))
        #expect(nearPoint(runs[1][runs[1].count - 1], 28, 0))
        #expect(runs.allSatisfy { $0.count > 1 })
    }

    @Test func dashesDropATrailingRunOfOnePoint() {
        let runs = HandGeometry.dashes(pts([[0, 0], [12, 0]]), on: 4, off: 8)
        #expect(runs.count == 1)
    }

    @Test func defaultBowUsesOneDrawPerEdge() {
        var noise = SeededNoise(seed: "3")
        let out = HandGeometry.handSegments(pts([[0, 0], [20, 0], [20, 20]]), closed: false, noise: &noise, amount: 0.6)
        let expected: [[Double]] = [[0, 0], [5, -0.06215473359371808], [10, -0.08790006721392274], [15, -0.06215473359371809], [20, 0],
                                    [19.897041564760208, 5], [19.854394784523173, 10], [19.897041564760208, 15], [20, 20]]
        #expect(nearList(out, expected, 1e-9))
        var check = SeededNoise(seed: "3")
        _ = check.next()
        _ = check.next()
        #expect(noise == check)
    }

    @Test func penBowUsesSignThenMagnitude() {
        var noise = SeededNoise(seed: "5")
        let out = HandGeometry.handSegments(pts([[0, 0], [100, 0]]), closed: false, noise: &noise, amount: 1, penBow: true, unitPoints: 1.125)
        #expect(out.count == 21)
        #expect(nearPoint(out[1], 5, -0.2977010059686148, 1e-9))
        #expect(nearPoint(out[10], 50, -1.9030397546477618, 1e-9))
        #expect(nearPoint(out[20], 100, 0, 1e-9))
    }

    @Test func aShortEdgeBarelyBendsUnderThePenBow() {
        var noise = SeededNoise(seed: "5")
        let out = HandGeometry.handSegments(pts([[0, 0], [10, 0]]), closed: false, noise: &noise, amount: 1, penBow: true, unitPoints: 1)
        #expect(nearList(out, [[0, 0], [5, -0.19030397546477615], [10, 0]], 1e-9))
    }

    @Test func penBowStaysBetweenTwoAndSevenPointsOnLongEdges() {
        // Lpt 400: 3% is 12, clamped to 7; the magnitude draw scales it by 0.6…1.
        for seed in 0..<40 {
            var noise = SeededNoise(seed: String(seed))
            let out = HandGeometry.handSegments(pts([[0, 0], [400, 0]]), closed: false, noise: &noise, amount: 1, penBow: true, unitPoints: 1)
            let peak = out.map { abs(Double($0.y)) }.max()!
            #expect(peak >= 0.6 * 7 - 1e-9 && peak <= 7 + 1e-9)
        }
    }

    @Test func jitterDrawsTwicePerPointBeforeAnyBow() {
        var noise = SeededNoise(seed: "9")
        let out = HandGeometry.handSegments(pts([[0, 0], [30, 0], [30, 30]]), closed: true, noise: &noise, amount: 0.7, penBow: true, jitter: 2, unitPoints: 2)
        #expect(nearPoint(out[0], -0.48368307761847973, -0.10263695428147912, 1e-9))
        #expect(nearPoint(out[1], 3.9644769145186274, 0.2781349648805026, 1e-9))
        #expect(nearPoint(out[7], 30.69581056665629, 0.5555995092727245, 1e-9))
        #expect(nearPoint(out[8], 30.20768080372969, 5.365941331491196, 1e-9))
        let (first, last) = (out[0], out[out.count - 1])
        #expect(nearPoint(last, Double(first.x), Double(first.y), 1e-9))
    }

    @Test func ellipseOvershootsAndSpirals() {
        var noise = SeededNoise(seed: "2")
        let out = HandGeometry.ellipsePoints(cx: 100, cy: 50, rx: 30, ry: 20, rot: 0.3, noise: &noise)
        #expect(out.count == 29)
        #expect(nearPoint(out[0], 93.06720474485606, 68.91618439664823, 1e-9))
        #expect(nearPoint(out[1], 86.47957351476246, 66.1714628008248, 1e-9))
        #expect(nearPoint(out[28], 82.62444293660555, 64.38584034270427, 1e-9))
    }

    @Test func ellipseWashHasNoOvershoot() {
        var noise = SeededNoise.forEllipseWash(index: 2)
        let out = HandGeometry.ellipsePoints(cx: 100, cy: 50, rx: 30, ry: 20, rot: 0.3, noise: &noise, wobble: 0.5, overshoot: false)
        #expect(nearPoint(out[0], 70.9680128039324, 43.516334602063864, 1e-9))
        #expect(nearPoint(out[1], 72.42173743042298, 39.31365573433564, 1e-9))
    }

    @Test func ellipsePointCountFollowsTheRadii() {
        var noise = SeededNoise(seed: "1")
        let out = HandGeometry.ellipsePoints(cx: 0, cy: 0, rx: 100, ry: 100, rot: 0, noise: &noise)
        #expect(out.count == 92)
    }

    @Test func outlineUnderTwoPointsIsNothing() {
        #expect(HandGeometry.outline(pts([[1, 1]]), size: 3) == nil)
        #expect(HandGeometry.length(pts([[1, 1]])) == 0)
    }

    @Test func outlinePressesAndSwells() {
        let ring = HandGeometry.outline(pts([[0, 0], [10, 0], [20, 5]]), size: 4)!
        // left forward, right reversed, to 0.1 unit
        #expect(nearList(ring, [[0, 0.7], [9.5, 1.9], [19.7, 5.6], [20.3, 4.4], [10.5, -1.9], [0, -0.7]]))
    }

    @Test func taperScalesTheRamp() {
        let ring = HandGeometry.outline(pts([[0, 0], [30, 0]]), size: 2.8, taper: 0.4)!
        #expect(nearList(ring, [[0, 0.5], [30, 0.4], [30, -0.4], [0, -0.5]]))
    }

    @Test func taperZeroIsAnEvenOutlineWithRoundCaps() {
        let ring = HandGeometry.outline(pts([[0, 0], [10, 0]]), size: 4, taper: 0)!
        #expect(ring.count == 2 + 7 + 2 + 7)
        #expect(ring == HandGeometry.evenOutline(pts([[0, 0], [10, 0]]), halfWidth: 2))
        #expect(nearPoint(ring[1], 10, 2))
        #expect(nearPoint(ring[2], 10.8, 1.8))
        #expect(nearPoint(ring[5], 12, 0))
        #expect(nearPoint(ring[9], 10, -2))
        #expect(nearPoint(ring[14], -2, 0))
        #expect(nearPoint(ring[17], -0.8, 1.8))
    }

    @Test func pathDataPrintsOneDecimal() {
        #expect(HandGeometry.pathData(pts([[1.25, 2], [3, 4.04]])) == "M1.3 2.0 L3.0 4.0")
        #expect(HandGeometry.pathData(pts([[1, 2], [3, 4]]), closed: true) == "M1.0 2.0 L3.0 4.0 Z")
    }

    @Test func roundRectHasSevenPointsPerCorner() {
        let out = HandGeometry.roundRect(0, 0, 100, 40, 10)
        #expect(out.count == 28)
        #expect(nearPoint(out[0], 90, 0, 1e-9))
        #expect(nearPoint(out[6], 100, 10, 1e-9))
        #expect(nearPoint(out[7], 100, 30, 1e-9))
        #expect(nearPoint(out[14], 10, 40, 1e-9))
        #expect(nearPoint(out[21], 0, 10, 1e-9))
        #expect(nearPoint(out[27], 10, 0, 1e-9))
    }

    @Test func roundRectClampsItsRadius() {
        let out = HandGeometry.roundRect(0, 0, 100, 40, 90)
        #expect(nearPoint(out[0], 80, 0, 1e-9))
        let square = HandGeometry.roundRect(0, 0, 100, 40, -5)
        #expect(nearPoint(square[0], 100, 0, 1e-9))
    }

    @Test func capsuleTopCutsStraightAcross() {
        let top = HandGeometry.capsuleTop(10, 10, 100, 40, fraction: 0.42)
        #expect(top.count == 22)
        let cutY = 10 + 40 * 0.42
        #expect(nearPoint(top[10], Double(top[10].x), cutY, 1e-9))
        #expect(near(Double(top[11].y), cutY, 1e-9))
        #expect(nearPoint(top[0], 90, 10, 1e-9))
        #expect(nearPoint(top[21], 30, 10, 1e-9))
    }

    @Test func capsuleTopFractionIsFloored() {
        let top = HandGeometry.capsuleTop(0, 0, 100, 40, fraction: 0)
        #expect(near(Double(top[10].y), 40 * 0.02, 1e-9))
    }
}

@Suite("SVG path")
struct SVGPathTests {
    @Test func readsAbsoluteAndRelativeCommands() {
        let path = SVGPath("M10 10 L20 10 l0 10 H5 v-5 Z")
        #expect(path.segments.count == 6)
        #expect(path.segments[2] == .line(CGPoint(x: 20, y: 20)))
        #expect(path.segments[3] == .line(CGPoint(x: 5, y: 20)))
        #expect(path.segments[4] == .line(CGPoint(x: 5, y: 15)))
        #expect(near(path.length, 10 + 10 + 15 + 5 + hypot(5, 5), 1e-9))
    }

    @Test func implicitLinesFollowAMove() {
        let path = SVGPath("M0,0 10,0 10,10")
        #expect(path.segments == [.move(.zero), .line(CGPoint(x: 10, y: 0)), .line(CGPoint(x: 10, y: 10))])
    }

    @Test func smoothCommandsReflectTheirControl() {
        let path = SVGPath("M0 0 Q10 10 20 0 T40 0")
        #expect(path.segments[2] == .quad(CGPoint(x: 30, y: -10), CGPoint(x: 40, y: 0)))
        let cubic = SVGPath("M0 0 C0 10 10 10 10 0 S20 -10 20 0")
        #expect(cubic.segments[2] == .cubic(CGPoint(x: 10, y: -10), CGPoint(x: 20, y: -10), CGPoint(x: 20, y: 0)))
    }

    @Test func arcsBecomeCubicsOfAtMostAQuarterTurn() {
        let half = SVGPath("M0 0 A10 10 0 0 1 20 0")
        #expect(half.segments.count == 3)
        #expect(near(half.length, Double.pi * 10, 1e-2))
    }

    @Test func pointAtLengthClampsAndInterpolates() {
        let path = SVGPath("M0 0 L10 0 L10 10")
        #expect(path.point(atLength: -1) == CGPoint(x: 0, y: 0))
        #expect(nearPoint(path.point(atLength: 5), 5, 0))
        #expect(nearPoint(path.point(atLength: 15), 10, 5))
        #expect(path.point(atLength: 99) == CGPoint(x: 10, y: 10))
    }

    @Test func movesAddNoLengthButJumpPoints() {
        let path = SVGPath("M0 0 L10 0 m10 0 l10 0")
        #expect(near(path.length, 20))
        #expect(nearPoint(path.point(atLength: 15), 25, 0))
    }

    @Test func samplesAreEqualArc() {
        let samples = SVGPath("M0 0 L100 0").samples(4)
        #expect(nearList(samples, [[0, 0], [25, 0], [50, 0], [75, 0], [100, 0]], 1e-9))
    }

    @Test func curvesFlattenByTheirControlPolygon() {
        let small = SVGPath("M0 0 Q1 1 2 0")
        let large = SVGPath("M0 0 Q500 500 1000 0")
        // 16 parts, the floor, and 1024, the ceiling: chord sums worked out separately.
        #expect(near(small.length, 2.294666122905896, 1e-9))
        #expect(near(large.length, 1147.7934623047129, 1e-6))
    }

    @Test func boundsAreTheTightPathBox() {
        // Top edge of a band: the curve's extreme, not its control point.
        let box = SVGPath("M0 2 Q50 -1 100 1").bounds!
        #expect(near(box.y, 0.2, 1e-9))
        #expect(near(box.w, 100, 1e-9))
        #expect(SVGPath("").bounds == nil)
    }

    @Test func pathPiecesSplitAtEachUppercaseMove() {
        #expect(DrawingBoard.pathPieces("M1 1 L2 2 M3 3 l1 1") == ["M1 1 L2 2", "M3 3 l1 1"])
        #expect(DrawingBoard.pathPieces("") == [])
    }
}
