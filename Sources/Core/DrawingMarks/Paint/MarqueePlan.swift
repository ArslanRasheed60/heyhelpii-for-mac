import CoreGraphics
import Foundation

/// The spring a frame opens with, mass 1. Duration is the spring's own settling time.
public struct MarqueeSpring: Sendable, Hashable, Codable {
    public var duration: Double
    public var response: Double
    public var stiffness: Double
    public var damping: Double
    public let mass: Double

    /// `D` is the spec duration, 0.55 by default.
    public init(duration D: Double = MarkTiming.marqueeDuration) {
        duration = D
        response = Swift.max(0.15, 0.87 * D)
        stiffness = pow(2 * Double.pi / response, 2)
        damping = 1.36 * stiffness.squareRoot()
        mass = 1
    }
}

/// Every number the host needs to drag a frame open: the final and start paths and the helper layers. `u` is units per
/// point.
public struct MarqueePlan: Sendable, Hashable, Codable {
    public struct RoundedBox: Sendable, Hashable, Codable {
        public var x: Double
        public var y: Double
        public var w: Double
        public var h: Double
        public var radius: Double
    }

    public struct FadeOut: Sendable, Hashable, Codable {
        public var delay: Double
        public var duration: Double
    }

    public var spring: MarqueeSpring
    public var unitsPerPoint: Double
    /// Radius limited to half the shorter side −0.001.
    public var finalBox: RoundedBox
    /// Same top-left, size `max(1, 0.02w) × max(1, 0.02h)`, radius `0.02·r`.
    public var startBox: RoundedBox
    public var mainShadowOpacity = 0.55
    public var mainShadowRadius: Double
    public var ghostAlpha = 0.18
    public var ghostWidth: Double
    public var ghostDash: [Double]
    public var ghostFade: FadeOut
    public var bandAlpha = 0.45
    public var bandWidth: Double
    public var bandDash: [Double]
    /// The band's fixed end, 3u inside the box's top-left corner.
    public var bandStart: CGPoint
    /// The band's other end at the start of the spring: 3u short of the opening corner on both axes.
    public var bandEndFrom: CGPoint
    /// The band's other end at rest.
    public var bandEndTo: CGPoint
    public var bandFade: FadeOut
    public var knobRadius: Double
    public var knobStrokeWidth: Double
    public var knobFade: FadeOut
    public var hostBoundsInset: Double
    public static let cursorCurve = CubicBezier.frameCursor
    public static let cursorPointCount = 2

    public init(box: MarqueeBox, duration D: Double = MarkTiming.marqueeDuration, pointsPerUnit: Double) {
        let u = 1 / Swift.max(pointsPerUnit, 0.01)
        spring = MarqueeSpring(duration: D)
        unitsPerPoint = u
        let limit = Swift.max(0, Swift.min(box.w, box.h) / 2 - 0.001)
        finalBox = RoundedBox(x: box.x, y: box.y, w: box.w, h: box.h, radius: Swift.min(box.radius, limit))
        let startW = Swift.max(1, 0.02 * box.w), startH = Swift.max(1, 0.02 * box.h)
        startBox = RoundedBox(x: box.x, y: box.y, w: startW, h: startH, radius: Swift.min(0.02 * box.radius, Swift.max(0, Swift.min(startW, startH) / 2 - 0.001)))
        mainShadowRadius = 12 * u
        ghostWidth = u
        ghostDash = [5 * u, 6 * u]
        ghostFade = FadeOut(delay: 0, duration: 1.2 * D)
        bandWidth = 1.5 * u
        bandDash = [4 * u, 4 * u]
        bandStart = CGPoint(x: box.x + 3 * u, y: box.y + 3 * u)
        bandEndFrom = CGPoint(x: box.x + startW - 3 * u, y: box.y + startH - 3 * u)
        bandEndTo = CGPoint(x: box.x + box.w - 3 * u, y: box.y + box.h - 3 * u)
        bandFade = FadeOut(delay: 0.4 * D, duration: 0.8 * D)
        knobRadius = 3.5 * u
        knobStrokeWidth = 2 * u
        knobFade = FadeOut(delay: D + 0.25, duration: 0.3)
        hostBoundsInset = -20 * u
    }
}
