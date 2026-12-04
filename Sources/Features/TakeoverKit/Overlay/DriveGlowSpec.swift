import CoreGraphics
import Foundation

/// Every number of the drive glow.
public struct DriveGlowSpec: Sendable, Equatable {
    public static let restingOpacity: Float = 0.82
    public static let actingOpacity: Float = 1.0
    public static let fadeInDuration: TimeInterval = 0.7
    public static let hideDuration: TimeInterval = 0.3

    public static let breatheFromOpacity: Float = 0.72
    public static let breatheToOpacity: Float = 1
    public static let breatheDuration: TimeInterval = 2.6

    public static let spinInDuration: TimeInterval = 1.4
    public static let spinInCurve: (Float, Float, Float, Float) = (0.2, 0.7, 0.3, 1.0)
    public static let orbitDuration: TimeInterval = 16

    public static let pink = DriveColor(red: 1.0, green: 0.62, blue: 0.81)
    public static let yellow = DriveColor(red: 1.0, green: 0.86, blue: 0.48)
    public static let blue = DriveColor(red: 0.55, green: 0.79, blue: 1.0)
    public static let lavender = DriveColor(red: 0.78, green: 0.66, blue: 1.0)

    public static func gradientColors(accent: DriveColor) -> [DriveColor] {
        [accent, pink, yellow, accent, blue, lavender, accent]
    }

    public var viewSize: CGSize
    public var cornerRadius: CGFloat
    public var bleed: CGFloat

    public init(viewSize: CGSize, screenWidth: CGFloat, safeAreaTopInset: CGFloat) {
        self.viewSize = viewSize
        cornerRadius = safeAreaTopInset > 0 ? safeAreaTopInset : 12
        bleed = min(130, screenWidth * 0.12)
    }

    public var maskPixelSize: (width: Int, height: Int) {
        (Int(viewSize.width * 0.5), Int(viewSize.height * 0.5))
    }

    public var maskCornerRadius: CGFloat { cornerRadius * 0.5 }

    /// Two passes of a white shadow from the off-screen ring, drawn at half resolution.
    public var maskShadowPasses: [(blur: CGFloat, alpha: CGFloat)] {
        [(bleed * 0.5 * 0.95, 1.0), (bleed * 0.5 * 0.32, 0.55)]
    }

    public var gradientSide: CGFloat { hypot(viewSize.width, viewSize.height) }
}
