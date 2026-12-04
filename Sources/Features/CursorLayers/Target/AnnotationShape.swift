import CoreGraphics
import CursorMotionKit
import Foundation
import SwiftUI

public enum AnnotationShapeKind: Int, Sendable, Equatable, CaseIterable {
    case line, arrow, circle, curve, polygon

    public init?(name: String) {
        switch name.lowercased() {
        case "line": self = .line
        case "arrow": self = .arrow
        case "circle": self = .circle
        case "curve": self = .curve
        case "polygon": self = .polygon
        default: return nil
        }
    }

    /// The draw leg's reveal: `easeOut(0.48)` for circle and polygon, else `spring(0.42, 0.9)`.
    public var usesEaseOutReveal: Bool { self == .circle || self == .polygon }
}

/// `AnnotationShapeOverlay` on one display: points local to it, top-left origin.
public struct AnnotationShapeVisual: Sendable, Equatable, Identifiable {
    public var id: UUID
    public var kind: AnnotationShapeKind
    public var localPoints: [CGPoint]
    public var label: String?
    /// Tags never fill.
    public var filled: Bool

    public init(id: UUID, kind: AnnotationShapeKind, localPoints: [CGPoint], label: String?, filled: Bool = false) {
        self.id = id
        self.kind = kind
        self.localPoints = localPoints
        self.label = label
        self.filled = filled
    }
}

/// `SketchStrokeGenerator` (AnnotationOverlay.swift): a seeded SplitMix-style generator, seeded by FNV-1a over the shape's id.
public struct AnnotationSketchGenerator {
    static let golden: UInt64 = 0x9E37_79B9_7F4A_7C15
    private var state: UInt64

    public init(seed: UInt64) {
        state = seed == 0 ? Self.golden : seed
    }

    /// FNV-1a 64 over the UUID's 16 bytes.
    public static func seed(for id: UUID) -> UInt64 {
        var hash: UInt64 = 0xCBF2_9CE4_8422_2325
        withUnsafeBytes(of: id.uuid) { bytes in
            for byte in bytes {
                hash ^= UInt64(byte)
                hash = hash &* 0x0000_0100_0000_01B3
            }
        }
        return hash
    }

    public mutating func next() -> UInt64 {
        state = state &+ Self.golden
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    public mutating func unit() -> Double { Double(next() >> 11) * 0x1p-53 }

    public mutating func jitter(_ amount: Double) -> Double { (2 * unit() - 1) * amount }

    /// x first, then y.
    public mutating func jitter(_ point: CGPoint, _ amount: Double) -> CGPoint {
        let x = point.x + jitter(amount)
        let y = point.y + jitter(amount)
        return CGPoint(x: x, y: y)
    }

    /// One hand-drawn segment: a cubic bowed to one side.
    public mutating func segment(_ path: CGMutablePath, from a: CGPoint, to b: CGPoint) {
        let d = CGPoint(x: b.x - a.x, y: b.y - a.y)
        let length = hypot(d.x, d.y)
        guard length > 0.001 else {
            path.addLine(to: b)
            return
        }
        let normal = CGPoint(x: -d.y / length, y: d.x / length)
        let amplitude = min(max(length * 0.03, 2), 7)
        let side: Double = unit() < 0.5 ? -1 : 1
        let o1 = side * amplitude * (0.6 + 0.4 * unit())
        let o2 = o1 * (0.85 + 0.3 * unit())
        let c1 = CGPoint(x: a.x + 0.33 * d.x + normal.x * o1, y: a.y + 0.33 * d.y + normal.y * o1)
        let c2 = CGPoint(x: a.x + 0.66 * d.x + normal.x * o2, y: a.y + 0.66 * d.y + normal.y * o2)
        path.addCurve(to: b, control1: c1, control2: c2)
    }
}

/// The paths of a shape.
public enum AnnotationShapePaths {
    public static let pointJitter = 2.0
    public static let curveControlJitter = 6.0
    public static let curveLift: CGFloat = 70
    public static let minimumCircleRadius: CGFloat = 8
    public static let circleSamples = 22
    public static let arrowheadLength: CGFloat = 16
    public static let arrowheadAngle = Double.pi / 7
    public static let arrowheadJitter = 1.4
    public static let arrowheadSeedOffset: UInt64 = 0x51

    public static func path(for shape: AnnotationShapeVisual) -> CGPath {
        let path = CGMutablePath()
        let points = shape.localPoints
        guard let first = points.first else { return path }
        var generator = AnnotationSketchGenerator(seed: AnnotationSketchGenerator.seed(for: shape.id))
        switch shape.kind {
        case .line, .arrow, .polygon:
            let start = generator.jitter(first, pointJitter)
            path.move(to: start)
            var previous = start
            for point in points.dropFirst() {
                let next = generator.jitter(point, pointJitter)
                generator.segment(path, from: previous, to: next)
                previous = next
            }
            if shape.kind == .polygon { generator.segment(path, from: previous, to: start) }
        case .circle:
            guard points.count >= 2 else { return path }
            circle(path, centre: first, radius: max(minimumCircleRadius, hypot(points[1].x - first.x, points[1].y - first.y)), generator: &generator)
        case .curve:
            guard points.count >= 2 else { return path }
            path.move(to: first)
            if points.count == 2 {
                let lift = CGPoint(x: (first.x + points[1].x) / 2, y: min(first.y, points[1].y) - curveLift)
                path.addQuadCurve(to: points[1], control: generator.jitter(lift, curveControlJitter))
            } else {
                path.addQuadCurve(to: points[2], control: generator.jitter(points[1], curveControlJitter))
            }
        }
        return path
    }

    private static func circle(_ path: CGMutablePath, centre: CGPoint, radius: CGFloat, generator: inout AnnotationSketchGenerator) {
        let wobble = min(max(radius * 0.04, 2), 8)
        let step = 2 * Double.pi / Double(circleSamples)
        let start = generator.unit() * 2 * Double.pi
        var samples: [CGPoint] = []
        var theta = start
        while theta <= start + 2 * Double.pi + step {
            let angle = theta + generator.jitter(0.3 * step)
            let r = radius + generator.jitter(wobble)
            samples.append(CGPoint(x: centre.x + r * cos(angle), y: centre.y + r * sin(angle)))
            theta += step
        }
        guard let first = samples.first, let last = samples.last else { return }
        path.move(to: first)
        for index in samples.indices.dropFirst() {
            let previous = samples[index - 1], point = samples[index]
            path.addQuadCurve(to: CGPoint(x: (previous.x + point.x) / 2, y: (previous.y + point.y) / 2), control: previous)
        }
        path.addLine(to: last)
    }

    /// The arrow's head at the last point, along the last two raw points; its own generator (seed + 0x51).
    public static func arrowhead(for shape: AnnotationShapeVisual) -> CGPath? {
        guard shape.kind == .arrow, shape.localPoints.count >= 2 else { return nil }
        let tip = shape.localPoints[shape.localPoints.count - 1], from = shape.localPoints[shape.localPoints.count - 2]
        let theta = atan2(tip.y - from.y, tip.x - from.x)
        var generator = AnnotationSketchGenerator(seed: AnnotationSketchGenerator.seed(for: shape.id) &+ arrowheadSeedOffset)
        func barb(_ angle: Double) -> CGPoint {
            generator.jitter(CGPoint(x: tip.x - arrowheadLength * cos(angle), y: tip.y - arrowheadLength * sin(angle)), arrowheadJitter)
        }
        let left = barb(theta - arrowheadAngle)
        let right = barb(theta + arrowheadAngle)
        let path = CGMutablePath()
        path.move(to: left)
        path.addLine(to: tip)
        path.addLine(to: right)
        return path
    }
}

/// `AnnotationShapeOverlayView`: the sketched stroke revealed by `progress`, its arrowhead past 0.84, and the label.
public struct AnnotationShapeView: View {
    public static let lineWidth: CGFloat = 3.5
    public static let shadowOpacity = 0.65
    public static let shadowRadius: CGFloat = 12
    public static let fillOpacity = 0.22
    public static let arrowheadProgress: CGFloat = 0.84
    public static let labelProgress: CGFloat = 0.22

    let shape: AnnotationShapeVisual
    let ink: Color
    let progress: CGFloat

    public init(shape: AnnotationShapeVisual, ink: Color, progress: CGFloat) {
        self.shape = shape
        self.ink = ink
        self.progress = progress
    }

    private var clamped: CGFloat { min(max(progress, 0), 1) }

    public var body: some View {
        let path = Path(AnnotationShapePaths.path(for: shape))
        let style = StrokeStyle(lineWidth: Self.lineWidth, lineCap: .round, lineJoin: .round)
        ZStack(alignment: .topLeading) {
            if shape.filled, shape.kind == .circle || shape.kind == .polygon {
                path.fill(ink.opacity(Double(clamped) * Self.fillOpacity))
            }
            path.trimmedPath(from: 0, to: max(0.001, min(progress, 1)))
                .stroke(ink, style: style)
                .shadow(color: ink.opacity(Self.shadowOpacity), radius: Self.shadowRadius)
            if progress > Self.arrowheadProgress, let head = AnnotationShapePaths.arrowhead(for: shape) {
                Path(head).stroke(ink, style: style).shadow(color: ink.opacity(Self.shadowOpacity), radius: Self.shadowRadius)
                    .transition(.opacity)
            }
            if let label = shape.label, let anchor = shape.localPoints.last {
                AnnotationShapeLabel(text: label, ink: ink)
                    // Beside the end point.
                    .fixedSize()
                    .position(x: anchor.x, y: anchor.y - 22)
                    .opacity(progress > Self.labelProgress ? 1 : 0)
                    .animation(.easeInOut(duration: 0.14), value: progress > Self.labelProgress)
            }
        }
        .allowsHitTesting(false)
    }
}

/// The label chip: 11 bold white, padding 9 by 5, on the ink in a continuous radius 6 with a white 0.22 hairline, shadow 0.3/10/4.
struct AnnotationShapeLabel: View {
    let text: String
    let ink: Color

    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .bold))
            .foregroundStyle(Color.white)
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(ink))
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).stroke(Color.white.opacity(0.22), lineWidth: 0.75))
            .shadow(color: Color.black.opacity(0.3), radius: 10, x: 0, y: 4)
    }
}
