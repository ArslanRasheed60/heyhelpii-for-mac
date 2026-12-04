import CoreGraphics
import Foundation
import SwiftUI
import Testing
@testable import HelpiiDesign

@Test func sketchRandomMatchesSplitMix() {
    // Reference: SplitMix64 from state 0 gives 0xE220A8397B1DCDAF first.
    let gamma: UInt64 = 0x9E37_79B9_7F4A_7C15
    var random = SketchRandom(seed: Int(bitPattern: UInt(0 &- gamma)))
    let expected = Double(UInt64(0xE220_A839_7B1D_CDAF) >> 11) / 9_007_199_254_740_992.0
    #expect(random.unit() == expected)
}

@Test func sketchGeometryIsDeterministicAndBounded() {
    let rect = CGRect(x: 0, y: 0, width: 200, height: 38)
    let one = HeyHelpiiSketchGeometry.sketchRectPoints(rect, radius: 7, seed: 9, jitter: 0.5)
    #expect(one == HeyHelpiiSketchGeometry.sketchRectPoints(rect, radius: 7, seed: 9, jitter: 0.5))
    #expect(one != HeyHelpiiSketchGeometry.sketchRectPoints(rect, radius: 7, seed: 10, jitter: 0.5))
    // Drift is bounded by jitter, noise by 0.25.
    for point in one {
        #expect(point.x > -0.76 && point.x < 200.76 && point.y > -0.66 && point.y < 38.66)
    }
    let flat = HeyHelpiiSketchGeometry.wavyLinePoints(from: CGPoint(x: 0, y: 2), to: CGPoint(x: 64, y: 2.5), wobble: 0.8, segment: 8, seed: 3)
    #expect(flat.count == 9)
    for point in flat {
        #expect(point.y >= 2 - 0.8 && point.y <= 2.5 + 0.8)
    }
    #expect(abs(flat[4].x - 32) <= 0.3)
}

@Test func smoothedClosedPathReturnsToStart() {
    let path = HeyHelpiiSketchGeometry.smoothedPath([CGPoint(x: 0, y: 0), CGPoint(x: 10, y: 0), CGPoint(x: 10, y: 10), CGPoint(x: 0, y: 10)], closed: true)
    #expect(path.currentPoint == CGPoint(x: 5, y: 0))
    #expect(HeyHelpiiSketchGeometry.smoothedPath([CGPoint.zero], closed: false).isEmpty)
}

