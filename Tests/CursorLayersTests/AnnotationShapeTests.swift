import AppKit
import CoreGraphics
import Foundation
import SwiftUI
import Testing

@testable import CursorLayers

@MainActor @Suite struct AnnotationShapeTests {
    private let id = UUID(uuidString: "00000000-0000-0000-0000-000000000000")!

    @Test func theSeedIsFNV1aOverTheIDAndZeroBecomesTheGoldenRatio() {
        // FNV-1a 64 over sixteen zero bytes.
        var expected: UInt64 = 0xCBF2_9CE4_8422_2325
        for _ in 0..<16 { expected = expected &* 0x0000_0100_0000_01B3 }
        #expect(AnnotationSketchGenerator.seed(for: id) == expected)
        var zero = AnnotationSketchGenerator(seed: 0)
        var golden = AnnotationSketchGenerator(seed: 0x9E37_79B9_7F4A_7C15)
        #expect(zero.next() == golden.next())
    }

    @Test func theStepIsSplitMix() {
        var generator = AnnotationSketchGenerator(seed: 1)
        // SplitMix64 from state 1: state += golden, then the two multiplies and three shifts.
        var z: UInt64 = 1 &+ 0x9E37_79B9_7F4A_7C15
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        z ^= z >> 31
        #expect(generator.next() == z)
        let unit = generator.unit()
        #expect(unit >= 0 && unit < 1)
    }

    @Test func theSameShapeDrawsTheSameStrokeEveryTime() {
        let shape = AnnotationShapeVisual(id: UUID(), kind: .line, localPoints: [CGPoint(x: 10, y: 10), CGPoint(x: 200, y: 40)], label: nil)
        #expect(AnnotationShapePaths.path(for: shape) == AnnotationShapePaths.path(for: shape))
        let other = AnnotationShapeVisual(id: UUID(), kind: .line, localPoints: shape.localPoints, label: nil)
        #expect(AnnotationShapePaths.path(for: shape) != AnnotationShapePaths.path(for: other))
    }

    @Test func eachKindStaysNearItsPoints() {
        let points = [CGPoint(x: 100, y: 100), CGPoint(x: 300, y: 100), CGPoint(x: 300, y: 250)]
        for kind in AnnotationShapeKind.allCases {
            let shape = AnnotationShapeVisual(id: UUID(), kind: kind, localPoints: points, label: nil)
            let box = AnnotationShapePaths.path(for: shape).boundingBoxOfPath
            #expect(!box.isEmpty, "\(kind)")
        }
        // A circle is centred on the first point with the second on its edge (radius 200, at least 8).
        let circle = AnnotationShapeVisual(id: UUID(), kind: .circle, localPoints: [CGPoint(x: 300, y: 300), CGPoint(x: 302, y: 300)], label: nil)
        let box = AnnotationShapePaths.path(for: circle).boundingBox
        #expect(box.width > 12 && box.width < 26)
        // Only an arrow has a head.
        #expect(AnnotationShapePaths.arrowhead(for: AnnotationShapeVisual(id: UUID(), kind: .arrow, localPoints: points, label: nil)) != nil)
        #expect(AnnotationShapePaths.arrowhead(for: AnnotationShapeVisual(id: UUID(), kind: .line, localPoints: points, label: nil)) == nil)
    }

    @Test func theNumbersAreFixed() {
        #expect(AnnotationShapeView.lineWidth == 3.5)
        #expect(AnnotationShapeView.arrowheadProgress == 0.84)
        #expect(AnnotationShapePaths.circleSamples == 22)
        #expect(AnnotationShapePaths.arrowheadLength == 16)
        #expect(abs(AnnotationShapePaths.arrowheadAngle - 0.4487989505) < 1e-9)
        #expect(AnnotationShapeKind(name: "Polygon") == .polygon && AnnotationShapeKind(name: "box") == nil)
    }

    @Test func theShapesDraw() throws {
        let shapes: [AnnotationShapeVisual] = [
            .init(id: UUID(), kind: .arrow, localPoints: [CGPoint(x: 30, y: 160), CGPoint(x: 220, y: 60)], label: "Click here"),
            .init(id: UUID(), kind: .circle, localPoints: [CGPoint(x: 330, y: 110), CGPoint(x: 380, y: 110)], label: nil),
            .init(id: UUID(), kind: .curve, localPoints: [CGPoint(x: 420, y: 170), CGPoint(x: 580, y: 170)], label: nil),
            .init(id: UUID(), kind: .polygon, localPoints: [CGPoint(x: 620, y: 60), CGPoint(x: 740, y: 80), CGPoint(x: 700, y: 180)], label: "Area"),
        ]
        let view = ZStack(alignment: .topLeading) {
            ForEach(shapes) { AnnotationShapeView(shape: $0, ink: Color(red: 0.2, green: 0.5, blue: 1), progress: 1) }
        }
        .frame(width: 780, height: 220, alignment: .topLeading)
        .background(Color(white: 0.95))
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2
        let rep = NSBitmapImageRep(cgImage: try #require(renderer.cgImage))
        if let folder = ProcessInfo.processInfo.environment["HEYHELPII_RENDER_DIR"] {
            try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: folder).appendingPathComponent("annotation-shapes.png"))
        }
        #expect(rep.pixelsWide == 1560)
    }
}
