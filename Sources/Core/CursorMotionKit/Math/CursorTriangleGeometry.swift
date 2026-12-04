import CoreGraphics
import Foundation

/// The shared triangle: the SwiftUI triangle, the stand-in and the pen all draw this.
public enum CursorTriangleGeometry {
    public static let cornerRadiusFactor: CGFloat = 0.09
    /// The rect the stand-in and the pen draw in, centred on the layer position.
    public static let standInBounds = CGRect(x: -8, y: -8, width: 16, height: 16)

    /// Apex first, then lower left and lower right, for the largest equilateral triangle by `min(width, height)`.
    public static func vertices(in rect: CGRect) -> [CGPoint] {
        let side = min(rect.width, rect.height)
        let height = side * CGFloat(3.0.squareRoot()) / 2
        return [
            CGPoint(x: rect.midX, y: rect.midY - height / 1.5),
            CGPoint(x: rect.midX - side / 2, y: rect.midY + height / 3),
            CGPoint(x: rect.midX + side / 2, y: rect.midY + height / 3),
        ]
    }

    /// Starts at the midpoint of the first edge and rounds each corner with a tangent arc of radius `side × 0.09`.
    /// `rotationDegrees` turns it about the rect's centre; the pen bakes −35° in this way.
    public static func path(in rect: CGRect, rotationDegrees: Double = 0, appearance: CursorAppearance = CursorAppearanceStore.current) -> CGPath {
        let path = CursorShapeGeometry.path(appearance.shape, in: rect, scale: appearance.scale)
        guard rotationDegrees != 0 else { return path }
        var transform = CGAffineTransform(translationX: rect.midX, y: rect.midY)
            .rotated(by: CGFloat(rotationDegrees * .pi / 180))
            .translatedBy(x: -rect.midX, y: -rect.midY)
        return path.copy(using: &transform) ?? path
    }

    public static func trianglePath(in rect: CGRect) -> CGPath {
        let points = vertices(in: rect)
        let radius = min(rect.width, rect.height) * cornerRadiusFactor
        let path = CGMutablePath()
        path.move(to: CGPoint(x: (points[0].x + points[1].x) / 2, y: (points[0].y + points[1].y) / 2))
        for index in 1...3 {
            path.addArc(tangent1End: points[index % 3], tangent2End: points[(index + 1) % 3], radius: radius)
        }
        path.closeSubpath()
        return path
    }
}

/// Rotation facts the stages need.
public enum CursorRotation {
    /// The triangle has 120° symmetry, so a change by a multiple of 120° looks like no change and is not animated.
    public static func isIdentityJump(from previous: Double?, to next: Double) -> Bool {
        guard let previous, previous != next else { return false }
        return abs(remainder(next - previous, CursorConstants.triangleSymmetryDegrees)) < 0.001
    }
}

public enum CursorCopy {
    public static let welcome = "hi, im heyhelpii"
    public static let detachedPillHovered = "click again to stop recording"
    public static let detachedPill = "click to stop"
    public static let hideFloatingCursorLabel = "Hide floating cursor"
    public static let hideFloatingCursorDetail = "The cursor goes away and no longer follows you."
    public static let hideFloatingCursorAnalyticsID = "dock_cursor"
}
