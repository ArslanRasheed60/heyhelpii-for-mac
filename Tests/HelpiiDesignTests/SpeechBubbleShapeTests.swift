import SwiftUI
import Testing
@testable import HelpiiDesign

/// `MascotSpeechBubbleShape`, path.
@Suite struct SpeechBubbleShapeTests {
    let rect = CGRect(x: 10, y: 20, width: 120, height: 41)

    @Test func theBoxStopsAboveTheTailAndTheTailHangsAtTheBottomLeading() {
        let path = MascotSpeechBubbleShape(cornerRadius: 17, tailDrop: 7).path(in: rect)
        let bounds = path.boundingRect
        #expect(abs(bounds.minX - 10) < 0.01 && abs(bounds.maxX - 130) < 0.01 && abs(bounds.minY - 20) < 0.01)
        // The tail's lowest point is 8.55 design units under the box: 8.55 * 7 / 9 = 6.65 pt, inside the 7 pt drop.
        #expect(bounds.maxY > 54 + 6 && bounds.maxY <= 61)
        // Under the box only the tail's side is filled.
        #expect(path.contains(CGPoint(x: 10 + 7 * 7 / 9.0, y: 54 + 4)))
        #expect(!path.contains(CGPoint(x: 100, y: 54 + 4)))
        // The box itself is whole, and its corners are cut.
        #expect(path.contains(CGPoint(x: 70, y: 37)))
        #expect(path.contains(CGPoint(x: 125, y: 37)))
        #expect(!path.contains(CGPoint(x: 11, y: 21)))
        #expect(!path.contains(CGPoint(x: 129, y: 21)))
    }

    @Test func theRadiusNeverExceedsHalfTheBox() {
        let short = MascotSpeechBubbleShape(cornerRadius: 17, tailDrop: 7).path(in: CGRect(x: 0, y: 0, width: 80, height: 27))
        // Box height 20: radius 10, so the leading edge's middle is on the outline and the top-left corner is cut.
        #expect(short.contains(CGPoint(x: 1, y: 10)))
        #expect(!short.contains(CGPoint(x: 1, y: 1)))
    }

    @Test func withNoDropItIsAPlainRoundedBox() {
        let plain = MascotSpeechBubbleShape(cornerRadius: 17, tailDrop: 0).path(in: rect)
        #expect(plain.boundingRect == rect)
        #expect(plain.contains(CGPoint(x: 70, y: 58)))
    }

    @Test func theTailsOutlineIsFixed() {
        #expect(MascotSpeechBubbleShape.tailStart == CGPoint(x: 32.13, y: 0))
        #expect(MascotSpeechBubbleShape.tailCurves.map(\.to) == [
            CGPoint(x: 16.12, y: 4.69), CGPoint(x: 7.66, y: 8.55), CGPoint(x: 5.72, y: 4.94), CGPoint(x: 8.36, y: 0.94), CGPoint(x: 6.43, y: -5.03),
        ])
        #expect(MascotSpeechBubbleShape.tailCurves.map(\.control1) == [
            CGPoint(x: 26.48, y: 0), CGPoint(x: 12.04, y: 6.95), CGPoint(x: 5.03, y: 8.76), CGPoint(x: 6.74, y: 3.61), CGPoint(x: 9.38, y: -1.19),
        ])
        #expect(MascotSpeechBubbleShape.tailCurves.map(\.control2) == [
            CGPoint(x: 21.08, y: 1.97), CGPoint(x: 8.53, y: 8.49), CGPoint(x: 4.69, y: 6.28), CGPoint(x: 7.91, y: 1.88), CGPoint(x: 8.18, y: -3.45),
        ])
        #expect(MascotSpeechBubbleShape.tailJoinControl == CGPoint(x: 2.48, y: -8.6))
        #expect(MascotSpeechBubbleShape.tailDesignDrop == 9 && MascotSpeechBubbleShape.joinControlRadiusFraction == 0.86)
    }
}
