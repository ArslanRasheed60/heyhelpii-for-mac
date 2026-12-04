import CoreGraphics
import Foundation

public struct HeyHelpiiOpeningFlightGeometry: Equatable, Sendable {
    /// Rectangles in screen coordinates.
    public var source: CGRect
    public var pill: CGRect
    public var target: CGRect
    public var panelFrame: CGRect

    public init(source: CGRect, target: CGRect, notchSize: CGSize) {
        self.source = source
        self.target = target
        pill = Self.pillRect(source: source, notchSize: notchSize)
        panelFrame = source.union(target).insetBy(dx: -60, dy: -60)
    }

    public static func pillRect(source: CGRect, notchSize: CGSize) -> CGRect {
        let width = min(source.width, notchSize.width + 34)
        let height = notchSize.height + 14
        return CGRect(x: source.midX - width / 2, y: source.maxY - height, width: width, height: height)
    }

    /// With auxiliary top areas: `max(120, frame - left - right)` × `max(24, safe top)`; otherwise 190 × 32.
    public static func notchSize(screenWidth: CGFloat, auxiliaryLeftWidth: CGFloat?, auxiliaryRightWidth: CGFloat?, safeAreaTop: CGFloat) -> CGSize {
        guard let auxiliaryLeftWidth, let auxiliaryRightWidth else { return CGSize(width: 190, height: 32) }
        return CGSize(
            width: max(120, screenWidth - auxiliaryLeftWidth - auxiliaryRightWidth),
            height: max(24, safeAreaTop)
        )
    }

    /// `r` is 10 before macOS 26, 16 from macOS 26.
    public static func targetCornerRadius(osMajorVersion: Int) -> CGFloat { osMajorVersion < 26 ? 10 : 16 }

    public func inPanel(_ rect: CGRect) -> CGRect {
        rect.offsetBy(dx: -panelFrame.minX, dy: -panelFrame.minY)
    }
}

public enum HeyHelpiiOpeningFlightTimeline {
    public enum Curve: Equatable, Sendable {
        case linear, easeOut, easeInEaseOut
        case bezier(Float, Float, Float, Float)
        case springA, springB
    }

    public enum Target: Equatable, Sendable { case shape, mask, host }

    public struct Step: Equatable, Sendable {
        public var target: Target
        public var key: String
        public var keyPath: String
        public var begin: Double
        public var duration: Double?
        public var curve: Curve
    }

    public static let panelLevel = 102
    public static let bloomDelay = 0.24
    public static let shadowRadius: CGFloat = 22
    public static let shadowOffset = CGSize(width: 0, height: -10)
    public static let shadowOpacity: Float = 0.32
    public static let settleStartScale: CGFloat = 0.955
    public static let handoffFadeDelay = 0.08
    public static let handoffFadeDuration = 0.14

    public static let springAStiffness = 157.91
    public static let springARatio = 0.74
    public static let springAMaxDuration = 0.95
    public static let springBStiffness = 194.955
    public static let springBDamping = 23.736
    public static let springBMaxDuration = 0.7

    public static var springADamping: Double { 2 * springAStiffness.squareRoot() * springARatio }

    public static let steps: [Step] = [
        Step(target: .shape, key: "cover", keyPath: "opacity", begin: 0, duration: 0.09, curve: .easeOut),
        Step(target: .shape, key: "fold", keyPath: "path", begin: 0, duration: 0.28, curve: .bezier(0.55, 0, 0.3, 1)),
        Step(target: .shape, key: "bloom", keyPath: "path", begin: 0.24, duration: nil, curve: .springA),
        Step(target: .shape, key: "shadowBloom", keyPath: "shadowPath", begin: 0.24, duration: nil, curve: .springA),
        Step(target: .shape, key: "shadowIn", keyPath: "shadowOpacity", begin: 0.24, duration: 0.4, curve: .linear),
        Step(target: .shape, key: "warm", keyPath: "fillColor", begin: 0.30, duration: 0.36, curve: .easeInEaseOut),
        Step(target: .mask, key: "bloom", keyPath: "path", begin: 0.24, duration: nil, curve: .springA),
        Step(target: .host, key: "fadeIn", keyPath: "opacity", begin: 0.44, duration: 0.3, curve: .easeInEaseOut),
        Step(target: .host, key: "settle", keyPath: "sublayerTransform", begin: 0.39, duration: nil, curve: .springB),
    ]

    /// `scale(s,s,1)` with translation `(1-s) * (mid - anchorPosition)`. `mid` is the layer center.
    public static func settleTranslation(bounds: CGRect, position: CGPoint, scale: CGFloat) -> CGPoint {
        CGPoint(
            x: (1 - scale) * (bounds.midX - position.x),
            y: (1 - scale) * (bounds.midY - position.y)
        )
    }
}

public enum HeyHelpiiFlightPath {
    public static let defaultCornerControlScale: CGFloat = 0.5523

    public static func clampedRadius(_ radius: CGFloat, rect: CGRect) -> CGFloat {
        min(max(radius, 0), min(rect.width, rect.height) / 2)
    }

    public static func make(rect: CGRect, topRadius: CGFloat, bottomRadius: CGFloat) -> CGPath {
        let top = clampedRadius(topRadius, rect: rect)
        let bottom = clampedRadius(bottomRadius, rect: rect)
        let k = defaultCornerControlScale
        let path = CGMutablePath()
        path.move(to: CGPoint(x: rect.minX + top, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.maxX - top, y: rect.maxY))
        path.addCurve(
            to: CGPoint(x: rect.maxX, y: rect.maxY - top),
            control1: CGPoint(x: rect.maxX - top + top * k, y: rect.maxY),
            control2: CGPoint(x: rect.maxX, y: rect.maxY - top + top * k)
        )
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + bottom))
        path.addCurve(
            to: CGPoint(x: rect.maxX - bottom, y: rect.minY),
            control1: CGPoint(x: rect.maxX, y: rect.minY + bottom - bottom * k),
            control2: CGPoint(x: rect.maxX - bottom + bottom * k, y: rect.minY)
        )
        path.addLine(to: CGPoint(x: rect.minX + bottom, y: rect.minY))
        path.addCurve(
            to: CGPoint(x: rect.minX, y: rect.minY + bottom),
            control1: CGPoint(x: rect.minX + bottom - bottom * k, y: rect.minY),
            control2: CGPoint(x: rect.minX, y: rect.minY + bottom - bottom * k)
        )
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY - top))
        path.addCurve(
            to: CGPoint(x: rect.minX + top, y: rect.maxY),
            control1: CGPoint(x: rect.minX, y: rect.maxY - top + top * k),
            control2: CGPoint(x: rect.minX + top - top * k, y: rect.maxY)
        )
        path.closeSubpath()
        return path
    }
}
