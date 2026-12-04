import CoreGraphics
import Foundation
import SwiftUI

/// SplitMix64 stream used by the sketch shapes.
struct SketchRandom {
    private static let gamma: UInt64 = 0x9E37_79B9_7F4A_7C15
    private var state: UInt64

    init(seed: Int) {
        state = UInt64(bitPattern: Int64(seed)) &+ Self.gamma
    }

    mutating func unit() -> Double {
        state &+= Self.gamma
        var value = (state ^ (state >> 30)) &* 0xBF58_476D_1CE4_E5B9
        value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
        value ^= value >> 31
        return Double(value >> 11) / 9_007_199_254_740_992.0
    }

    mutating func next(_ low: Double, _ high: Double) -> Double {
        low + (high - low) * unit()
    }
}

/// Point generators for the hand-drawn shapes of the sidebar. `HelpiiSketchRect` and the wavy line; home-window called
/// the rect `HelpiiWobblyRect`, but the call shape `(radius, seed, jitter)` matches `HelpiiSketchRect`. Whether the
/// index ranges are closed (0...n) was not resolved.
public enum HeyHelpiiSketchGeometry {
    static let rectStep: CGFloat = 7

    /// Outline samples before jitter.
    static func rectOutline(_ rect: CGRect, radius: CGFloat) -> [CGPoint] {
        let r = min(radius, rect.width / 2, rect.height / 2)
        var points: [CGPoint] = []

        func line(_ a: CGPoint, _ b: CGPoint) {
            let count = max(2, Int(hypot(b.x - a.x, b.y - a.y) / rectStep))
            for i in 0...count {
                let t = CGFloat(i) / CGFloat(count)
                points.append(CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t))
            }
        }

        func arc(center: CGPoint, from start: CGFloat, to end: CGFloat) {
            let count = max(2, Int(abs(end - start) * r / rectStep) + 1)
            for i in 0...count {
                let angle = start + (end - start) * CGFloat(i) / CGFloat(count)
                points.append(CGPoint(x: center.x + r * cos(angle), y: center.y + r * sin(angle)))
            }
        }

        let minX = rect.minX, maxX = rect.maxX, minY = rect.minY, maxY = rect.maxY
        line(CGPoint(x: minX + r, y: minY), CGPoint(x: maxX - r, y: minY))
        arc(center: CGPoint(x: maxX - r, y: minY + r), from: -.pi / 2, to: 0)
        line(CGPoint(x: maxX, y: minY + r), CGPoint(x: maxX, y: maxY - r))
        arc(center: CGPoint(x: maxX - r, y: maxY - r), from: 0, to: .pi / 2)
        line(CGPoint(x: maxX - r, y: maxY), CGPoint(x: minX + r, y: maxY))
        arc(center: CGPoint(x: minX + r, y: maxY - r), from: .pi / 2, to: .pi)
        line(CGPoint(x: minX, y: maxY - r), CGPoint(x: minX, y: minY + r))
        arc(center: CGPoint(x: minX + r, y: minY + r), from: .pi, to: 4.71238898038469)
        return points
    }

    public static func sketchRectPoints(_ rect: CGRect, radius: CGFloat, seed: Int, jitter: CGFloat) -> [CGPoint] {
        var random = SketchRandom(seed: seed)
        var drift = 0.0
        return rectOutline(rect, radius: radius).map { point in
            drift = drift * 0.6 + random.next(-Double(jitter), Double(jitter)) * 0.4
            let noiseX = random.next(-0.25, 0.25)
            let noiseY = random.next(-0.25, 0.25)
            return CGPoint(x: point.x + drift + noiseX, y: point.y + drift * 0.8 + noiseY)
        }
    }

    /// At least 2 segments of about `segment` points.
    public static func wavyLinePoints(from a: CGPoint, to b: CGPoint, wobble: CGFloat, segment: CGFloat, seed: Int) -> [CGPoint] {
        var random = SketchRandom(seed: seed)
        let count = max(2, Int(hypot(b.x - a.x, b.y - a.y) / segment))
        return (0...count).map { i in
            let t = CGFloat(i) / CGFloat(count)
            let x = a.x + (b.x - a.x) * t + random.next(-0.3, 0.3)
            let y = a.y + (b.y - a.y) * t + random.next(-Double(wobble), Double(wobble))
            return CGPoint(x: x, y: y)
        }
    }

    /// A closed path repeats the first two points.
    public static func smoothedPath(_ input: [CGPoint], closed: Bool) -> CGPath {
        let path = CGMutablePath()
        guard input.count >= 2 else { return path }
        var points = input
        if closed { points += input.prefix(2) }
        path.move(to: midpoint(points[0], points[1]))
        for i in 1..<(points.count - 1) {
            path.addQuadCurve(to: midpoint(points[i], points[i + 1]), control: points[i])
        }
        if closed { path.closeSubpath() }
        return path
    }

    private static func midpoint(_ a: CGPoint, _ b: CGPoint) -> CGPoint {
        CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
    }
}

/// Selected-row paper: `HelpiiSketchRect(radius 7, seed: keySeed + 2, jitter 0.5)`.
public struct HelpiiSketchRect: Shape {
    public var radius: CGFloat
    public var seed: Int
    public var jitter: CGFloat

    public init(radius: CGFloat, seed: Int, jitter: CGFloat) {
        self.radius = radius
        self.seed = seed
        self.jitter = jitter
    }

    public func path(in rect: CGRect) -> Path {
        // Insets nothing itself; the caller passes the rect.
        Path(HeyHelpiiSketchGeometry.smoothedPath(
            HeyHelpiiSketchGeometry.sketchRectPoints(rect, radius: radius, seed: seed, jitter: jitter),
            closed: true
        ))
    }
}
