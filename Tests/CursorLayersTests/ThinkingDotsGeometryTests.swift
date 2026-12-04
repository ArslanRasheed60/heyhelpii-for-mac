import CoreGraphics
import CursorMotionKit
import Foundation
import Testing

@testable import CursorLayers

private typealias G = ThinkingDotsGeometry

@Suite struct ThinkingDotsGeometryTests {
    @Test func derivedConstantsMatchTheContract() {
        #expect(close(G.triangleHeight, 13.8564, tolerance: 1e-4))
        #expect(close(G.circumradiusToCornerCentre, 6.3576, tolerance: 1e-4))
        #expect(close(G.gatherOpacityKeyTime, 0.3404, tolerance: 1e-4))
    }

    @Test func gatherPoseLinesUpWithTheJoinedLobes() {
        #expect(close(G.dotRadius * G.settleStartScale, G.joinedEndRadius, tolerance: 1e-12))
        #expect(close(G.orbitRadius * G.settleStartScale, G.joinedEndDistance, tolerance: 1e-12))
    }

    @Test func slotZeroIsTheApexAtTheRestingRotation() {
        let point = G.polar(radius: 8.2, slot: 0)
        let angle = -125.0 * .pi / 180
        #expect(close(point, CGPoint(x: 8.2 * cos(angle), y: 8.2 * sin(angle)), tolerance: 1e-9))
        #expect(close(G.polar(radius: 8.2, slot: 1), CGPoint(x: 8.2 * cos(-5.0 * .pi / 180), y: 8.2 * sin(-5.0 * .pi / 180)), tolerance: 1e-9))
    }

    @Test func samplingIncludesBothEnds() {
        let split = G.samples(duration: 0.31)
        #expect(split.count == 20)  // n = round(18.6) = 19
        #expect(split.first == 0)
        #expect(close(split.last!, 0.31))
        #expect(G.samples(duration: 0.19).count == 12)  // n = round(11.4) = 11
        #expect(G.samples(duration: 2.16).count == 131)
        #expect(G.samples(duration: 0.001).count == 3)  // n is at least 2
    }

    @Test func joinedShapeEasesRadiusButNotPinch() {
        #expect(G.joinedShape(progress: 0) == .rest)
        let end = G.joinedShape(progress: 1)
        #expect(close(end.pinch, 0.96))
        #expect(close(end.circleRadius, 2.116))
        #expect(close(end.circleDistance, 7.544))
        let middle = G.joinedShape(progress: 0.5)
        #expect(close(middle.pinch, 0.48))
        #expect(close(middle.circleRadius, 1.44 + (2.116 - 1.44) * 0.875))
        #expect(close(middle.circleDistance, G.circumradiusToCornerCentre + (7.544 - G.circumradiusToCornerCentre) * 0.875))
    }

    @Test func restPathIsExactlyTheRoundedTriangleAtMinus35() {
        let joined = G.joinedPath(.rest).boundingBoxOfPath
        let triangle = CursorTriangleGeometry.path(in: CursorTriangleGeometry.standInBounds, rotationDegrees: -35)
            .boundingBoxOfPath
        #expect(close(joined.minX, triangle.minX, tolerance: 0.01))
        #expect(close(joined.maxX, triangle.maxX, tolerance: 0.01))
        #expect(close(joined.minY, triangle.minY, tolerance: 0.01))
        #expect(close(joined.maxY, triangle.maxY, tolerance: 0.01))
    }

    @Test func everyJoinedShapeHasTheSameStructure() {
        for shape in ThinkingDotsTimeline.splitShapes + ThinkingDotsTimeline.mergeShapes {
            let counts = elementCounts(G.joinedPath(shape))
            #expect(counts.moves == 1)
            #expect(counts.curves == 15)  // 3 × (4 arc cubics + 1 edge)
            #expect(counts.lines == 0)
            #expect(counts.closes == 1)
        }
    }

    @Test func fullyPinchedShapeReachesTheThreeDotLobes() {
        // At t = 1 each lobe is a circle of radius 2.116 at distance 7.544, so the farthest point is their sum.
        let box = G.joinedPath(G.joinedShape(progress: 1)).boundingBoxOfPath
        let extent = max(abs(box.minX), abs(box.maxX), abs(box.minY), abs(box.maxY))
        #expect(extent <= 7.544 + 2.116 + 0.01)
        #expect(extent >= 7.544)
        // The waist pinches inward: the edge midpoint offset targets 0.45 from the origin at full pinch.
        let edge = G.edge(
            from: G.polar(radius: 7.544, slot: 0), to: G.polar(radius: 7.544, slot: 1), radius: 2.116,
            theta: Double.pi / 2 - 0.96 * 1.2, pinch: 0.96)
        let midpoint = CGPoint(
            x: (edge.start.x + 3 * edge.control1.x + 3 * edge.control2.x + edge.end.x) / 8,
            y: (edge.start.y + 3 * edge.control1.y + 3 * edge.control2.y + edge.end.y) / 8)
        #expect(hypot(midpoint.x, midpoint.y) < 3)
    }

    @Test func orbitPoseAtRestSitsOnItsSlot() {
        let pose = G.pose(loopTime: 0, index: 1)
        #expect(close(pose.center, G.polar(radius: 8.2, slot: 1)))
        #expect(close(pose.stretchAlong, 1))
        #expect(close(pose.stretchAcross, 1))
        #expect(pose.slot == 1)  // e = 0, so the `from` slot
    }

    @Test func orbitPeakStretchIsAtTheChordMidpoint() {
        let pose = G.pose(loopTime: 0.22, index: 0)
        let a = G.polar(radius: 8.2, slot: 0)
        let b = G.polar(radius: 8.2, slot: 1)
        #expect(close(pose.center, CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2), tolerance: 1e-9))
        #expect(close(pose.stretchAlong, 1.32))
        #expect(close(pose.stretchAcross, 1 / 1.32.squareRoot()))
        #expect(close(pose.stretchAcross, 0.87, tolerance: 0.001))
        #expect(close(pose.travelAngle, atan2(b.y - a.y, b.x - a.x)))
        #expect(pose.slot == 1)
    }

    @Test func dotsRestForThePartOfTheStepAfterTheMove() {
        let moved = G.pose(loopTime: 0.5, index: 0)
        #expect(close(moved.center, G.polar(radius: 8.2, slot: 1)))
        #expect(close(moved.stretchAlong, 1))
        let nextStep = G.pose(loopTime: 0.72, index: 0)
        #expect(close(nextStep.center, G.polar(radius: 8.2, slot: 1)))
        #expect(nextStep.slot == 1)
    }

    @Test func allThreeDotsMoveInLockstepAndTheLoopCloses() {
        for time in stride(from: 0.0, to: 2.16, by: 0.1) {
            let poses = (0..<3).map { G.pose(loopTime: time, index: $0) }
            #expect(close(poses[0].stretchAlong, poses[1].stretchAlong))
            #expect(close(poses[1].stretchAlong, poses[2].stretchAlong))
        }
        #expect(close(G.pose(loopTime: 2.16, index: 2).center, G.pose(loopTime: 0, index: 2).center, tolerance: 1e-9))
        #expect(close(G.pose(loopTime: -3, index: 2).center, G.pose(loopTime: 0, index: 2).center))
    }

    @Test func easeAndItsVelocityAreConsistent() {
        #expect(close(G.easeInOutCubic(0), 0))
        #expect(close(G.easeInOutCubic(0.5), 0.5))
        #expect(close(G.easeInOutCubic(1), 1))
        #expect(close(G.easeInOutCubicVelocity(0.5), 3))
        let h = 1e-6
        for p in [0.2, 0.4, 0.7, 0.9] {
            let numeric = (G.easeInOutCubic(p + h) - G.easeInOutCubic(p - h)) / (2 * h)
            #expect(close(numeric, G.easeInOutCubicVelocity(p), tolerance: 1e-4))
        }
    }

    @Test func settleCurveStartsSmallAndOvershootsToOne() {
        #expect(close(G.settleScale(0), 0.92))
        #expect(close(G.settleScale(1), 0.92 + 0.08 * (1 - exp(-7) * cos(9))))
        #expect(close(G.settleScale(1), 1, tolerance: 0.001))
    }

    @Test func gatheringBeforeTheLoopUsesTheRestingSlot() {
        let pose = G.gatherStartPose(elapsed: -0.1, index: 2)
        #expect(close(pose.center, G.polar(radius: 8.2, slot: 2)))
        #expect(pose.slot == 2)
        #expect(pose.stretchAlong == 1)
        #expect(pose.travelAngle == 0)
        #expect(G.gatherStartPose(elapsed: 0.22, index: 0) == G.pose(loopTime: 0.22, index: 0))
    }

    @Test func timelineTablesMatchTheContract() {
        #expect(close(ThinkingDotsTimeline.settleScales.first!, 0.92))
        #expect(close(ThinkingDotsTimeline.settlePositions(index: 0).first!, G.polar(radius: 0.92 * 8.2, slot: 0)))
        let orbit = ThinkingDotsTimeline.orbitPoses(index: 0)
        #expect(orbit.first == orbit.last)
        #expect(ThinkingDotsTimeline.mergeShapes.first == G.joinedShape(progress: 1))
        #expect(close(ThinkingDotsTimeline.mergeShapes.last!.pinch, 0, tolerance: 1e-12))
    }
}
