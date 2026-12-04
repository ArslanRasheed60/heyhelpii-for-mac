import CoreGraphics
import Foundation
import Testing

@testable import CursorMotionKit

@Suite struct CursorShapeTests {
    private let frame = CGRect(x: -8, y: -8, width: 16, height: 16)

    @Test func everyShapeDrawsInsideAReasonableBoxAroundTheFrame() {
        for shape in CursorShapeStyle.allCases {
            let box = CursorShapeGeometry.path(shape, in: frame).boundingBoxOfPath
            #expect(box.width > 4 && box.height > 4, "\(shape) is too small")
            #expect(box.width <= 17 && box.height <= 17, "\(shape) spills far past the frame")
            if shape != .triangle { #expect(abs(box.midX) < 1 && abs(box.midY) < 1, "\(shape) is off centre") }
        }
    }

    @Test func theClassicShapeAtFullSizeIsATriangle() {
        let classic = CursorTriangleGeometry.path(in: frame, appearance: .original)
        #expect(classic.boundingBoxOfPath == CursorTriangleGeometry.trianglePath(in: frame).boundingBoxOfPath)
    }

    @Test func sizeScalesTheShape() {
        let small = CursorShapeGeometry.path(.solidDot, in: frame, scale: 0.6).boundingBoxOfPath
        let large = CursorShapeGeometry.path(.solidDot, in: frame, scale: 1.4).boundingBoxOfPath
        #expect(large.width > small.width * 2)
        #expect(CursorAppearance(shape: .ring, scale: 9).scale == CursorAppearance.scaleRange.upperBound)
    }

    @Test func aRingHasAHole() {
        let ring = CursorShapeGeometry.path(.ring, in: frame)
        #expect(!ring.contains(CGPoint(x: 0, y: 0)))
        #expect(CursorShapeGeometry.path(.solidDot, in: frame).contains(CGPoint(x: 0, y: 0)))
    }

    @Test func nothingSavedMeansTrailingDotsAtFullSize() throws {
        let defaults = try #require(UserDefaults(suiteName: "cursor-shape-\(UUID().uuidString)"))
        #expect(CursorAppearanceStore.saved(in: defaults) == CursorAppearance(shape: .trailingDots, scale: 1))
        defaults.set("halo", forKey: CursorAppearanceStore.shapeKey)
        defaults.set(0.8, forKey: CursorAppearanceStore.scaleKey)
        #expect(CursorAppearanceStore.saved(in: defaults) == CursorAppearance(shape: .halo, scale: 0.8))
    }

    @Test func theSavedSpotStaysInsideTheCircle() throws {
        let defaults = try #require(UserDefaults(suiteName: "cursor-spot-\(UUID().uuidString)"))
        #expect(FollowOffsetStore.saved(in: defaults) == CursorConstants.preferredFollowOffset)
        defaults.set(-20.0, forKey: FollowOffsetStore.xKey)
        defaults.set(-10.0, forKey: FollowOffsetStore.yKey)
        #expect(FollowOffsetStore.saved(in: defaults) == CGVector(dx: -20, dy: -10))
        let far = FollowOffsetStore.clamped(CGVector(dx: 300, dy: 400))
        #expect(abs((far.dx * far.dx + far.dy * far.dy).squareRoot() - FollowOffsetStore.maximumReach) < 0.001)
        #expect(far.dx > 0 && far.dy > 0)
    }
}

@Suite struct CursorThinkingStyleTests {
    /// One cursor, one animation.
    @Test func everyShapeThinksInItsOwnWay() {
        for shape in CursorShapeStyle.allCases {
            #expect(CursorAppearance(shape: shape, scale: 1.2).thinkingStyle == shape)
        }
    }
}
