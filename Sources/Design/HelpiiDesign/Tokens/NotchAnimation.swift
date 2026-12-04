import SwiftUI

/// The notch's shared animation statics.
public enum NotchAnimation {
    /// `spring(0.42, 0.82)`: the default curve for size and presentation changes.
    public static let standard = Animation.spring(response: 0.42, dampingFraction: 0.82, blendDuration: 0)
    /// `spring(0.45, 1.0)`: the curve for returning to idle.
    public static let idle = Animation.spring(response: 0.45, dampingFraction: 1, blendDuration: 0)
    /// `spring(0.34, 0.86)`: drives `surfaceTransition`.
    public static let surface = Animation.spring(response: 0.34, dampingFraction: 0.86, blendDuration: 0)
    /// `spring(0.2, 0.9)`: the curve for the text composer and `composerTransition`.
    public static let composer = Animation.spring(response: 0.2, dampingFraction: 0.9, blendDuration: 0)

    /// `T_A`: fade with a scale from 0.92 at the top edge.
    public static let surfaceTransition = AnyTransition.opacity
        .combined(with: .scale(scale: 0.92, anchor: .top))
        .animation(surface)
    /// `T_B`: the same transition on the composer spring.
    public static let composerTransition = AnyTransition.opacity
        .combined(with: .scale(scale: 0.92, anchor: .top))
        .animation(composer)

    public static func decelerate(duration: Double) -> Animation {
        .timingCurve(0.23, 1, 0.32, 1, duration: duration)
    }

    public static func accelerate(duration: Double) -> Animation {
        .timingCurve(0.55, 0, 0.65, 0.6, duration: duration)
    }

    public static func standardCurve(duration: Double) -> Animation {
        .timingCurve(0.32, 0.72, 0, 1, duration: duration)
    }
}

/// The spring helper of the gel controls: a response and a bounce instead of a damping fraction.
public enum HelpiiGelSpring {
    /// Bounce at or below -1 maps to infinity, negative bounce to `1/(bounce+1)`, zero to 1 and positive bounce to
    /// `1 - min(bounce, 1)`.
    public static func dampingFraction(forBounce bounce: Double) -> Double {
        if bounce <= -1 { return .infinity }
        if bounce < 0 { return 1 / (bounce + 1) }
        if bounce == 0 { return 1 }
        return 1 - min(bounce, 1)
    }

    public static func animation(response: Double, bounce: Double = 0) -> Animation {
        .spring(response: response, dampingFraction: dampingFraction(forBounce: bounce), blendDuration: 0)
    }
}
