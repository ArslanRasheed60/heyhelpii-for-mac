import SwiftUI

/// `HelpiiPaperRandom`: xorshift64* seeded by the golden ratio.
public struct HelpiiPaperRandom {
    private var state: UInt64

    public init(seed: UInt64) { state = (seed &* 0x9E37_79B9_7F4A_7C15) | 1 }

    public mutating func next() -> UInt64 {
        state ^= state >> 12
        state ^= state << 25
        state ^= state >> 27
        return state &* 0x2545_F491_4F6C_DD1D
    }

    public mutating func unit() -> Double { Double(next() >> 11) / 9_007_199_254_740_992 }

    public mutating func range(_ low: Double, _ high: Double) -> Double { low + unit() * (high - low) }
}

/// `HelpiiHandRing { seed, overshoot }`: a hand-drawn ring of 41 points from a little before the top, each radius
/// jittered ±3.5 %, running `overshoot` of a turn past its start, smoothed through midpoints and left open.
public enum HelpiiHandRing {
    public static func points(in rect: CGRect, seed: Int, overshoot: Double) -> [CGPoint] {
        var random = HelpiiPaperRandom(seed: UInt64(bitPattern: Int64(seed + 7)))
        let start = -0.35 + random.range(-0.2, 0.2)
        return (0...40).map { index in
            let angle = start + Double(index) / 40 * 2 * .pi * (1 + overshoot)
            let wobble = 1 + random.range(-0.035, 0.035)
            return CGPoint(x: rect.midX + rect.width / 2 * cos(angle) * wobble, y: rect.midY + rect.height / 2 * sin(angle) * wobble)
        }
    }

    public static func path(in rect: CGRect, seed: Int, overshoot: Double = 0.16) -> Path {
        let points = points(in: rect, seed: seed, overshoot: overshoot)
        var path = Path()
        guard let first = points.first, let last = points.last else { return path }
        path.move(to: first)
        for index in 1..<(points.count - 1) {
            let point = points[index], next = points[index + 1]
            path.addQuadCurve(to: CGPoint(x: (point.x + next.x) / 2, y: (point.y + next.y) / 2), control: point)
        }
        path.addLine(to: last)
        return path
    }
}

/// The ring as a `Shape`.
public struct HelpiiHandRingShape: Shape {
    public var seed: Int
    public var overshoot: Double

    public init(seed: Int, overshoot: Double = 0.16) {
        self.seed = seed
        self.overshoot = overshoot
    }

    public func path(in rect: CGRect) -> Path { HelpiiHandRing.path(in: rect, seed: seed, overshoot: overshoot) }
}

/// `HelpiiWobblyRect { seed, wobble }`: the rect's four corners, each moved by `±wobble` in x then y from the paper
/// random seeded `seed + 1`, joined by straight lines and closed. Wobble 1.1 by default.
public struct HelpiiWobblyRect: Shape {
    public var seed: Int
    public var wobble: CGFloat

    public init(seed: Int, wobble: CGFloat = 1.1) {
        self.seed = seed
        self.wobble = wobble
    }

    public func path(in rect: CGRect) -> Path {
        var random = HelpiiPaperRandom(seed: UInt64(bitPattern: Int64(seed + 1)))
        func jitter() -> CGFloat { CGFloat(random.range(-1, 1)) * wobble }
        var path = Path()
        path.move(to: CGPoint(x: rect.minX + jitter(), y: rect.minY + jitter()))
        path.addLine(to: CGPoint(x: rect.maxX + jitter(), y: rect.minY + jitter()))
        path.addLine(to: CGPoint(x: rect.maxX + jitter(), y: rect.maxY + jitter()))
        path.addLine(to: CGPoint(x: rect.minX + jitter(), y: rect.maxY + jitter()))
        path.closeSubpath()
        return path
    }
}
