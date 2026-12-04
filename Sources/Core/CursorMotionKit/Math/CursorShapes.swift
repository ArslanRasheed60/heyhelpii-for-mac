import Combine
import CoreGraphics
import Foundation

public enum CursorShapeStyle: String, CaseIterable, Sendable, Identifiable {
    case triangle, teardrop, softKite, orb, chevron, comet, spark, hollowTriangle, solidDot, halo, ring, trailingDots, triad, target, softDoubleRing

    /// What a person with no saved choice sees.
    public static let preferred = CursorShapeStyle.trailingDots

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .triangle: "Classic"
        case .teardrop: "Teardrop"
        case .softKite: "Soft kite"
        case .orb: "Orb"
        case .chevron: "Chevron"
        case .comet: "Comet"
        case .spark: "Spark"
        case .hollowTriangle: "Hollow triangle"
        case .solidDot: "Solid dot"
        case .halo: "Halo"
        case .ring: "Ring"
        case .trailingDots: "Trailing dots"
        case .triad: "Triad"
        case .target: "Target"
        case .softDoubleRing: "Soft double ring"
        }
    }
}

/// The shape and size every cursor drawing reads: the floating cursor, the flight stand-in, the pen and the Settings swatches.
public struct CursorAppearance: Sendable, Equatable {
    public var shape: CursorShapeStyle
    public var scale: Double
    /// What plays while the cursor thinks: always the shape's own.
    public var thinkingStyle: CursorShapeStyle { shape }

    public static let scaleRange: ClosedRange<Double> = 0.6...1.4
    /// Before the app loads the saved choice, and in tests.
    public static let original = CursorAppearance(shape: .triangle, scale: 1)

    public init(shape: CursorShapeStyle, scale: Double) {
        self.shape = shape
        self.scale = min(max(scale, Self.scaleRange.lowerBound), Self.scaleRange.upperBound)
    }
}

/// The saved appearance, shared across the process. The app loads it at launch and after every change on the Cursor page.
public enum CursorAppearanceStore {
    public static let shapeKey = "heyhelpii.cursor.shape"
    public static let scaleKey = "heyhelpii.cursor.scale"
    public static let didChange = Notification.Name("heyhelpii.cursorAppearanceDidChange")

    private static let lock = NSLock()
    nonisolated(unsafe) private static var stored = CursorAppearance.original

    public static var current: CursorAppearance { lock.withLock { stored } }

    public static func saved(in defaults: UserDefaults) -> CursorAppearance {
        let shape = defaults.string(forKey: shapeKey).flatMap(CursorShapeStyle.init(rawValue:)) ?? .preferred
        let scale = defaults.object(forKey: scaleKey) == nil ? 1 : defaults.double(forKey: scaleKey)
        return CursorAppearance(shape: shape, scale: scale)
    }

    public static func load(from defaults: UserDefaults) {
        set(saved(in: defaults))
    }

    public static func set(_ appearance: CursorAppearance) {
        let changed = lock.withLock {
            defer { stored = appearance }
            return stored != appearance
        }
        if changed { NotificationCenter.default.post(name: didChange, object: nil) }
    }
}

/// SwiftUI drawings watch this to redraw when the appearance changes.
@MainActor public final class CursorAppearanceModel: ObservableObject {
    public static let shared = CursorAppearanceModel()
    @Published public private(set) var appearance = CursorAppearanceStore.current
    private var observer: NSObjectProtocol?

    private init() {
        observer = NotificationCenter.default.addObserver(forName: CursorAppearanceStore.didChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.appearance = CursorAppearanceStore.current }
        }
    }
}

/// Every shape but the triangle is drawn tip-up in the triangle's frame, so the resting −35° turn points it up-left like the triangle.
/// Shapes are fills only: a ring is two circles of opposite direction.
public enum CursorShapeGeometry {
    public static func path(_ shape: CursorShapeStyle, in rect: CGRect, scale: Double = 1) -> CGPath {
        let side = min(rect.width, rect.height)
        if shape == .triangle {
            let grown = side * scale
            let square = CGRect(x: rect.midX - grown / 2, y: rect.midY - grown / 2, width: grown, height: grown)
            return CursorTriangleGeometry.trianglePath(in: square)
        }
        // Drawn tip at top left in its own box, then turned 45° so the tip is up.
        let raw = rawPath(shape)
        var turn = CGAffineTransform(rotationAngle: .pi / 4)
        guard let turned = raw.copy(using: &turn) else { return raw }
        let box = turned.boundingBoxOfPath
        let target = side * fill(shape) * scale
        let factor = target / max(box.width, box.height, 0.001)
        var place = CGAffineTransform(translationX: rect.midX, y: rect.midY)
            .scaledBy(x: factor, y: factor)
            .translatedBy(x: -box.midX, y: -box.midY)
        return turned.copy(using: &place) ?? turned
    }

    /// The share of the frame each shape spans at scale 1: pointing shapes about 13 of 16 points, dots smaller.
    static func fill(_ shape: CursorShapeStyle) -> CGFloat {
        switch shape {
        case .triangle: 1
        case .solidDot: 0.6
        case .ring: 0.7
        case .triad, .target: 0.75
        case .halo: 0.78
        case .softDoubleRing, .teardrop, .softKite, .orb, .chevron, .spark, .hollowTriangle: 0.82
        case .comet: 0.88
        case .trailingDots: 0.98
        }
    }

    static func rawPath(_ shape: CursorShapeStyle) -> CGPath {
        let path = CGMutablePath()
        switch shape {
        case .triangle:
            return CursorTriangleGeometry.trianglePath(in: CGRect(x: 0, y: 0, width: 13, height: 13))
        case .teardrop:
            addTangentDrop(to: path, tip: CGPoint(x: 0, y: 0), center: CGPoint(x: 7.6, y: 7.6), radius: 5)
        case .softKite:
            addRoundedPolygon(to: path, [CGPoint(x: 0.8, y: 0.8), CGPoint(x: 11.5, y: 4.5), CGPoint(x: 8, y: 8), CGPoint(x: 4.5, y: 11.5)], radius: 1)
        case .orb:
            addCircle(to: path, CGPoint(x: 6, y: 6), 3.6)
            addRing(to: path, CGPoint(x: 6, y: 6), inner: 5.2, outer: 6.2)
        case .chevron:
            addRoundedPolygon(
                to: path,
                [CGPoint(x: 1, y: 1), CGPoint(x: 12, y: 4.5), CGPoint(x: 9.5, y: 7), CGPoint(x: 4.5, y: 5), CGPoint(x: 7, y: 9.5), CGPoint(x: 4.5, y: 12)],
                radius: 0.7)
        case .comet:
            addTangentDrop(to: path, tip: CGPoint(x: 13, y: 13), center: CGPoint(x: 4, y: 4), radius: 3.8)
        case .spark:
            path.move(to: CGPoint(x: 6.5, y: 0))
            path.addQuadCurve(to: CGPoint(x: 13, y: 6.5), control: CGPoint(x: 7.4, y: 5.6))
            path.addQuadCurve(to: CGPoint(x: 6.5, y: 13), control: CGPoint(x: 7.4, y: 7.4))
            path.addQuadCurve(to: CGPoint(x: 0, y: 6.5), control: CGPoint(x: 5.6, y: 7.4))
            path.addQuadCurve(to: CGPoint(x: 6.5, y: 0), control: CGPoint(x: 5.6, y: 5.6))
            path.closeSubpath()
            // Turned so one point leads after the 45° turn.
            var back = CGAffineTransform(translationX: 6.5, y: 6.5).rotated(by: -.pi / 4).translatedBy(x: -6.5, y: -6.5)
            return path.copy(using: &back) ?? path
        case .hollowTriangle:
            let outer = [CGPoint(x: 0.4, y: 0.4), CGPoint(x: 12.6, y: 4.8), CGPoint(x: 4.8, y: 12.6)]
            addRoundedPolygon(to: path, outer, radius: 1.2)
            // The hole: the same triangle inset, wound the other way.
            let inner = [CGPoint(x: 2.5, y: 2.5), CGPoint(x: 6.6, y: 9.6), CGPoint(x: 9.6, y: 6.6)]
            addRoundedPolygon(to: path, inner, radius: 0.4)
        case .solidDot:
            addCircle(to: path, CGPoint(x: 5, y: 5), 4.5)
        case .halo:
            addCircle(to: path, CGPoint(x: 6, y: 6), 3.4)
            addRing(to: path, CGPoint(x: 6, y: 6), inner: 5.1, outer: 6)
        case .ring:
            addRing(to: path, CGPoint(x: 5.5, y: 5.5), inner: 3.7, outer: 5.5)
        case .trailingDots:
            addCircle(to: path, CGPoint(x: 4, y: 4), 4)
            addCircle(to: path, CGPoint(x: 10, y: 10), 2.2)
            addCircle(to: path, CGPoint(x: 13.6, y: 13.6), 1.2)
        case .triad:
            addCircle(to: path, CGPoint(x: 2.6, y: 2.6), 2.6)
            addCircle(to: path, CGPoint(x: 9.4, y: 4.4), 2.2)
            addCircle(to: path, CGPoint(x: 4.4, y: 9.4), 2.2)
        case .target:
            addRing(to: path, CGPoint(x: 6, y: 6), inner: 4.6, outer: 5.8)
            addCircle(to: path, CGPoint(x: 6, y: 6), 2.3)
        case .softDoubleRing:
            addRing(to: path, CGPoint(x: 6.5, y: 6.5), inner: 5.9, outer: 6.7)
            addRing(to: path, CGPoint(x: 6.5, y: 6.5), inner: 3.9, outer: 4.8)
            addCircle(to: path, CGPoint(x: 6.5, y: 6.5), 2.4)
        }
        return path
    }

    static func addCircle(to path: CGMutablePath, _ center: CGPoint, _ radius: CGFloat) {
        path.move(to: CGPoint(x: center.x + radius, y: center.y))
        path.addArc(center: center, radius: radius, startAngle: 0, endAngle: 2 * .pi, clockwise: false)
        path.closeSubpath()
    }

    /// Outer circle one way, inner the other, so a nonzero fill leaves the middle empty.
    static func addRing(to path: CGMutablePath, _ center: CGPoint, inner: CGFloat, outer: CGFloat) {
        addCircle(to: path, center, outer)
        path.move(to: CGPoint(x: center.x + inner, y: center.y))
        path.addArc(center: center, radius: inner, startAngle: 0, endAngle: -2 * .pi, clockwise: true)
        path.closeSubpath()
    }

    /// A point joined to a circle by its two tangents: a teardrop when the circle trails, a comet when it leads.
    static func addTangentDrop(to path: CGMutablePath, tip: CGPoint, center: CGPoint, radius: CGFloat) {
        let dx = tip.x - center.x, dy = tip.y - center.y
        let distance = (dx * dx + dy * dy).squareRoot()
        guard distance > radius else { return addCircle(to: path, center, radius) }
        let toward = atan2(dy, dx)
        let spread = acos(radius / distance)
        path.move(to: tip)
        path.addLine(to: CGPoint(x: center.x + radius * cos(toward + spread), y: center.y + radius * sin(toward + spread)))
        path.addArc(center: center, radius: radius, startAngle: toward + spread, endAngle: toward - spread + 2 * .pi, clockwise: false)
        path.closeSubpath()
    }

    static func addRoundedPolygon(to path: CGMutablePath, _ points: [CGPoint], radius: CGFloat) {
        guard points.count > 2 else { return }
        let first = points[0], last = points[points.count - 1]
        path.move(to: CGPoint(x: (first.x + last.x) / 2, y: (first.y + last.y) / 2))
        for index in 0..<points.count {
            path.addArc(tangent1End: points[index], tangent2End: points[(index + 1) % points.count], radius: radius)
        }
        path.closeSubpath()
    }
}
