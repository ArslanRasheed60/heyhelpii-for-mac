import Foundation

/// A timing curve's four control numbers.
public struct CubicBezier: Sendable, Hashable, Codable {
    public var x1: Double
    public var y1: Double
    public var x2: Double
    public var y2: Double

    public init(_ x1: Double, _ y1: Double, _ x2: Double, _ y2: Double) {
        self.x1 = x1
        self.y1 = y1
        self.x2 = x2
        self.y2 = y2
    }

    public static let screenPen = CubicBezier(0.35, 0.2, 0.55, 0.95)
    public static let labPen = CubicBezier(0.4, 0.1, 0.3, 1)
    public static let easeOut = CubicBezier(0, 0, 0.58, 1)
    public static let hostDefault = CubicBezier(0.25, 0.1, 0.25, 1)
    public static let editMotion = CubicBezier(0.455, 0.03, 0.515, 0.955)
    public static let letter = CubicBezier(0.2, 0.7, 0.3, 1)
    public static let grow = CubicBezier(0.22, 1, 0.36, 1)
    public static let frameCursor = CubicBezier(0.2, 0.85, 0.3, 1)

    /// y at time x, solved by bisection: for the erase and glide progress a host wants to sample.
    public func value(at x: Double) -> Double {
        if x <= 0 { return 0 }
        if x >= 1 { return 1 }
        func bezier(_ a: Double, _ b: Double, _ t: Double) -> Double {
            let u = 1 - t
            return 3 * u * u * t * a + 3 * u * t * t * b + t * t * t
        }
        var lo = 0.0, hi = 1.0
        for _ in 0..<40 {
            let mid = (lo + hi) / 2
            if bezier(x1, x2, mid) < x { lo = mid } else { hi = mid }
        }
        return bezier(y1, y2, (lo + hi) / 2)
    }
}

/// One band of a contrast halo: a masked copy of the ink's outline. Halo lists run widest first.
public struct HaloBand: Sendable, Hashable, Codable {
    public var colour: String
    public var opacity: Double
    public var width: Double

    public init(colour: String, opacity: Double, width: Double) {
        self.colour = colour
        self.opacity = opacity
        self.width = width
    }
}

/// How fast and with what the pen draws: the engine's defaults, or the screen canvas's.
public struct PenConfig: Sendable, Hashable {
    public var per: Double
    public var base: Double
    public var min: Double
    public var max: Double
    public var ease: CubicBezier?
    public var halo: [String: [HaloBand]]
    public var wash: Bool
    public var washMaxArea: Double

    public init(per: Double, base: Double, min: Double, max: Double, ease: CubicBezier?, halo: [String: [HaloBand]], wash: Bool, washMaxArea: Double) {
        self.per = per
        self.base = base
        self.min = min
        self.max = max
        self.ease = ease
        self.halo = halo
        self.wash = wash
        self.washMaxArea = washMaxArea
    }

    public static let lab = PenConfig(per: 600, base: 0, min: 0.14, max: 0.7, ease: nil, halo: [:], wash: true, washMaxArea: .infinity)

    public static let screen = PenConfig(
        per: 1400, base: 0.25, min: 0.3, max: 1.4, ease: .screenPen,
        halo: [
            "#FFFFFF": [HaloBand(colour: "#080E1E", opacity: 0.16, width: 7), HaloBand(colour: "#080E1E", opacity: 0.45, width: 3)],
            "#15171C": [HaloBand(colour: "#FFFFFF", opacity: 0.35, width: 7), HaloBand(colour: "#FFFFFF", opacity: 0.85, width: 3)],
        ],
        wash: true, washMaxArea: 60000)

    public func duration(forLength length: Double) -> Double {
        Swift.max(min, Swift.min(max, base + length / per))
    }

    public var curve: CubicBezier { ease ?? .labPen }

    public func halo(forColour colour: String) -> [HaloBand]? { halo[colour.uppercased()] }
}

/// Timing and painter constants a renderer needs.
public enum PainterConstants {
    public static let maskRemovalSlack = 0.05  // A finished mask goes at end + 0.05 s
    public static let maskRemovalMinimumStrokeEnd = 0.999  // Below this the mask stays
    public static let maskRemovalTimerFloor = 0.01
    public static let minimumHostDuration = 0.001

    public static let windowFadeStartScale = 0.96
    public static let windowGrowthDuration = 0.5
    public static let defaultWindowBackground = "#FAF5EA"
    public static let defaultWindowTint = "#0F7FFF"

    public static let photoArrivalDuration = 0.45
    public static let photoArrivalStartScale = 1.03

    public static let highlightOpacity = 0.72
    public static let highlightDefaultTone = "butter"

    public static let fullScreenBackdropAlpha = 0.42
    public static let fullScreenBackdropFadeIn = 0.3
    public static let fullScreenBackdropFadeOut = 0.25

    /// Mark budget per program; more throws.
    public static let markLimit = 2000
    /// Identity base of marks an edit makes.
    public static let editMarkBase = 2000
    public static let warningLimit = 40
}
