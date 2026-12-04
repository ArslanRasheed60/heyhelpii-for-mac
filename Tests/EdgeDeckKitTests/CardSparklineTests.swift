import HelpiiDesign
import AppKit
import JobsKit
import SwiftUI
import Testing
@testable import EdgeDeckKit

@MainActor @Suite struct CardSparklineTests {
    @Test func pointsAreInsetAndScaled() {
        let size = CGSize(width: 136, height: 56)
        #expect(HelpiiCardSparkline.points([], in: size).isEmpty)
        #expect(HelpiiCardSparkline.points([5], in: size).isEmpty)
        let points = HelpiiCardSparkline.points([10, 20, 15], in: size)
        #expect(points == [CGPoint(x: 4, y: 46), CGPoint(x: 64, y: 4), CGPoint(x: 124, y: 25)])
        // A flat series sits at the bottom of the plot.
        #expect(HelpiiCardSparkline.points([3, 3], in: size).map(\.y) == [46, 46])
    }

    @Test func theRingHas41PointsAndRunsPastItsStart() {
        let rect = CGRect(x: 0, y: 0, width: 24, height: 22)
        let points = HelpiiHandRing.points(in: rect, seed: 5, overshoot: 0.18)
        #expect(points.count == 41)
        #expect(points == HelpiiHandRing.points(in: rect, seed: 5, overshoot: 0.18))
        for point in points {
            let dx = (point.x - 12) / 12, dy = (point.y - 11) / 11
            #expect(abs((dx * dx + dy * dy).squareRoot() - 1) <= 0.0351)
        }
    }

    @Test func dotsAreAGridEvery34From17() {
        #expect(HelpiiCardDots.centers(in: CGSize(width: 136, height: 56)) == [17.0, 51.0].flatMap { y in [17.0, 51.0, 85.0, 119.0].map { CGPoint(x: $0, y: y) } })
        #expect(HelpiiCardDots.centers(in: CGSize(width: 10, height: 10)).isEmpty)
    }

    @Test func oneChangingNumberGivesASeries() {
        #expect(HelpiiCardSparkline.number("$1,240") == 1240)
        #expect(HelpiiCardSparkline.number("12.5%") == 12.5)
        #expect(HelpiiCardSparkline.number("3 days") == nil)
        #expect(HelpiiCardSparkline.series(for: [.init(value: "$1,240", label: "Revenue", was: "$980")]) == [980, 1240])
        #expect(HelpiiCardSparkline.series(for: [.init(value: "4", was: "3"), .init(value: "2", was: "1")]) == nil)
        #expect(HelpiiCardSparkline.series(for: [.init(value: "soon", was: "later")]) == nil)
    }

    @Test func theResultCardDrawsIt() throws {
        let answer = HelpiiAnswer(line: "Revenue is up this week.", numbers: [.init(value: "$1,240", label: "Revenue", was: "$980", better: "up")])
        let view = HelpiiResultCardFace(title: "Weekly revenue", answer: answer, whenLine: "just now").frame(width: 360).padding(16)
            .background(Color(red: 0.953, green: 0.914, blue: 0.8))
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2
        let image = try #require(renderer.cgImage)
        if let folder = ProcessInfo.processInfo.environment["HEYHELPII_RENDER_DIR"] {
            try NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?
                .write(to: URL(fileURLWithPath: folder).appendingPathComponent("result-card-sparkline.png"))
        }
        #expect(image.width > 0)
    }
}
