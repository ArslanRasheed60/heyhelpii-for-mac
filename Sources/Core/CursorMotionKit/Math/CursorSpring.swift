import CoreGraphics
import Foundation
import QuartzCore

/// A spring described by response and damping fraction, with the closed-form responses of.
public struct CursorSpring: Sendable, Hashable {
    public var response: Double
    public var dampingFraction: Double

    public init(response: Double, dampingFraction: Double) {
        self.response = response
        self.dampingFraction = dampingFraction
    }

    /// Default for both movers.
    public static let follow = CursorSpring(response: 0.2, dampingFraction: 0.6)
    /// Detached enter and exit.
    public static let standInEnter = CursorSpring(response: 0.4, dampingFraction: 0.75)
    public static let standInHover = CursorSpring(response: 0.32, dampingFraction: 0.55)

    public var mass: Double { 1 }
    public var angularFrequency: Double { 2 * .pi / response }
    public var stiffness: Double { angularFrequency * angularFrequency }
    public var damping: Double { 2 * dampingFraction * angularFrequency }

    /// `g(t)` and `g'(t)`: the response to x(0) = 1, v(0) = 0. `t` is clamped to ≥ 0.
    public func displacementResponse(at time: Double) -> (value: Double, derivative: Double) {
        let t = max(0, time)
        let omega = angularFrequency
        let zeta = dampingFraction
        let decay = zeta * omega
        if zeta < 1 {
            let damped = omega * (1 - zeta * zeta).squareRoot()
            let envelope = exp(-decay * t)
            let sine = sin(damped * t)
            return (
                envelope * (cos(damped * t) + (decay / damped) * sine),
                -(omega * omega / damped) * envelope * sine
            )
        }
        if zeta == 1 {
            let envelope = exp(-decay * t)
            return (envelope * (decay * t + 1), -(omega * omega) * t * envelope)
        }
        let (slow, fast) = overdampedRoots
        let slowShare = fast / (fast - slow)
        let fastShare = -slow / (fast - slow)
        return (
            slowShare * exp(slow * t) + fastShare * exp(fast * t),
            slowShare * slow * exp(slow * t) + fastShare * fast * exp(fast * t)
        )
    }

    /// `h(t)` and `h'(t)`: the response to x(0) = 0, v(0) = 1. `t` is clamped to ≥ 0.
    public func velocityResponse(at time: Double) -> (value: Double, derivative: Double) {
        let t = max(0, time)
        let omega = angularFrequency
        let zeta = dampingFraction
        let decay = zeta * omega
        if zeta < 1 {
            let damped = omega * (1 - zeta * zeta).squareRoot()
            let envelope = exp(-decay * t)
            let sine = sin(damped * t)
            return (
                envelope * sine / damped,
                envelope * (cos(damped * t) - (decay / damped) * sine)
            )
        }
        if zeta == 1 {
            let envelope = exp(-decay * t)
            return (t * envelope, envelope * (1 - decay * t))
        }
        let (slow, fast) = overdampedRoots
        let share = 1 / (slow - fast)
        return (
            share * (exp(slow * t) - exp(fast * t)),
            share * (slow * exp(slow * t) - fast * exp(fast * t))
        )
    }

    private var overdampedRoots: (slow: Double, fast: Double) {
        let omega = angularFrequency
        let spread = omega * (dampingFraction * dampingFraction - 1).squareRoot()
        let decay = dampingFraction * omega
        return (-decay - spread, -decay + spread)
    }

    public var settlingDuration: Double {
        let animation = CASpringAnimation()
        animation.mass = CGFloat(mass)
        animation.stiffness = CGFloat(stiffness)
        animation.damping = CGFloat(damping)
        animation.initialVelocity = 0
        return animation.settlingDuration
    }

    /// One exact step towards a fixed target.
    public func stepped(_ state: CursorSpringState, toward target: CGPoint, by dt: Double) -> CursorSpringState {
        let g = displacementResponse(at: dt)
        let h = velocityResponse(at: dt)
        let offset = state.position - target
        return CursorSpringState(
            position: CGPoint(
                x: target.x + offset.dx * g.value + state.velocity.dx * h.value,
                y: target.y + offset.dy * g.value + state.velocity.dy * h.value),
            velocity: CGVector(
                dx: offset.dx * g.derivative + state.velocity.dx * h.derivative,
                dy: offset.dy * g.derivative + state.velocity.dy * h.derivative))
    }
}
