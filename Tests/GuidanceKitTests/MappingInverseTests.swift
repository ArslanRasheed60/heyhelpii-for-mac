import CoreGraphics
import Testing

@testable import GuidanceKit

@Suite struct MappingInverseTests {
    @Test func screenPointsGoBackToTheSameModelPixels() {
        let mapping = GuidedCoordinateMapping(imageSize: CGSize(width: 1280, height: 831), displayFrame: CGRect(x: -1512, y: 120, width: 1512, height: 982))
        for model in [CGPoint(x: 0, y: 0), CGPoint(x: 640, y: 415), CGPoint(x: 1280, y: 831), CGPoint(x: 375, y: 180)] {
            let back = mapping.modelPoint(mapping.point(model))
            #expect(abs(back.x - model.x) < 0.001 && abs(back.y - model.y) < 0.001)
        }
        let box = CGRect(x: 250, y: 140, width: 100, height: 30)
        let round = mapping.modelRect(mapping.rect(box))
        #expect(abs(round.minX - box.minX) < 0.001 && abs(round.minY - box.minY) < 0.001 && abs(round.width - box.width) < 0.001)
    }
}
