import AppKit
import CursorMotionKit
import QuartzCore
import SwiftUI

enum LayerTransaction {
    static func withoutActions(_ body: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        body()
        CATransaction.commit()
    }
}

/// The window's backing scale, else the main screen's, else 2.
enum LayerScale {
    @MainActor
    static func resolved(for view: NSView) -> CGFloat {
        view.window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
    }
}

extension OverlayCursorColorChoice {
    public var nsColor: NSColor {
        let value = sRGB
        return NSColor(srgbRed: value.red, green: value.green, blue: value.blue, alpha: 1)
    }

    public var cgColor: CGColor {
        let value = sRGB
        return CGColor(srgbRed: value.red, green: value.green, blue: value.blue, alpha: 1)
    }

    public var color: Color {
        let value = sRGB
        return Color(.sRGB, red: value.red, green: value.green, blue: value.blue)
    }
}

extension CursorSpring {
    var swiftUIAnimation: Animation { .spring(response: response, dampingFraction: dampingFraction) }
}

extension CursorValueAnimation {
    /// The SwiftUI form of a timed change the machine asks for.
    public var swiftUIAnimation: Animation {
        switch curve {
        case .linear: .linear(duration: duration)
        case .easeIn: .easeIn(duration: duration)
        case .easeOut: .easeOut(duration: duration)
        case .easeInEaseOut: .easeInOut(duration: duration)
        case .spring(let spring): spring.swiftUIAnimation
        }
    }
}

enum LayerAnimations {
    /// A one-shot `CASpringAnimation` lasting its settling duration.
    static func spring(
        keyPath: String, from: Any, to: Any, spring: CursorSpring, beginTime: Double? = nil
    ) -> CASpringAnimation {
        let animation = CASpringAnimation(keyPath: keyPath)
        animation.fromValue = from
        animation.toValue = to
        animation.mass = CGFloat(spring.mass)
        animation.stiffness = CGFloat(spring.stiffness)
        animation.damping = CGFloat(spring.damping)
        animation.initialVelocity = 0
        animation.duration = spring.settlingDuration
        if let beginTime { animation.beginTime = beginTime }
        return animation
    }

    static func basic(
        keyPath: String, from: Any?, to: Any?, duration: Double, timing: CAMediaTimingFunctionName? = nil,
        beginTime: Double? = nil
    ) -> CABasicAnimation {
        let animation = CABasicAnimation(keyPath: keyPath)
        animation.fromValue = from
        animation.toValue = to
        animation.duration = duration
        if let timing { animation.timingFunction = CAMediaTimingFunction(name: timing) }
        if let beginTime { animation.beginTime = beginTime }
        return animation
    }

    static func keyframes(
        keyPath: String, values: [Any], keyTimes: [Double]? = nil, mode: CAAnimationCalculationMode = .linear,
        duration: Double, beginTime: Double? = nil
    ) -> CAKeyframeAnimation {
        let animation = CAKeyframeAnimation(keyPath: keyPath)
        animation.values = values
        animation.keyTimes = keyTimes?.map { NSNumber(value: $0) }
        animation.calculationMode = mode
        animation.duration = duration
        if let beginTime { animation.beginTime = beginTime }
        return animation
    }
}

extension CATransform3D {
    static func rotationDegrees(_ degrees: Double) -> CATransform3D {
        CATransform3DMakeRotation(CGFloat(degrees * .pi / 180), 0, 0, 1)
    }

    static func pose(rotationDegrees degrees: Double, scale: CGFloat) -> CATransform3D {
        CATransform3DScale(rotationDegrees(degrees), scale, scale, 1)
    }
}
