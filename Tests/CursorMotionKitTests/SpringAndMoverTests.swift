import CoreGraphics
import Foundation
import Testing

@testable import CursorMotionKit

@Suite("Springs")
struct SpringTests {
    @Test func namedSprings() {
        #expect(CursorSpring.follow == CursorSpring(response: 0.2, dampingFraction: 0.6))
        #expect(CursorSpring.standInEnter == CursorSpring(response: 0.4, dampingFraction: 0.75))
        #expect(CursorSpring.standInHover == CursorSpring(response: 0.32, dampingFraction: 0.55))
    }

    /// "For (0.2, 0.6): ω = 31.416, stiffness 986.96, damping 37.70."
    @Test func followCoefficients() {
        let spring = CursorSpring.follow
        #expect(spring.mass == 1)
        #expect(close(spring.angularFrequency, 31.416, tolerance: 0.001))
        #expect(close(spring.stiffness, 986.96, tolerance: 0.01))
        #expect(close(spring.damping, 37.70, tolerance: 0.01))
    }

    @Test func underdampedClosedForms() {
        let spring = CursorSpring.follow
        let omega = 2 * Double.pi / 0.2
        let zeta = 0.6
        let decay = zeta * omega
        let damped = omega * (1 - zeta * zeta).squareRoot()
        for t in [0.0, 0.01, 0.05, 0.1, 0.2, 0.4] {
            let envelope = exp(-decay * t)
            let g = spring.displacementResponse(at: t)
            let h = spring.velocityResponse(at: t)
            #expect(close(g.value, envelope * (cos(damped * t) + (decay / damped) * sin(damped * t))))
            #expect(close(g.derivative, -(omega * omega / damped) * envelope * sin(damped * t)))
            #expect(close(h.value, envelope * sin(damped * t) / damped))
            #expect(close(h.derivative, envelope * (cos(damped * t) - (decay / damped) * sin(damped * t))))
        }
    }

    @Test(arguments: [0.6, 1.0, 1.4])
    func initialConditions(zeta: Double) {
        let spring = CursorSpring(response: 0.3, dampingFraction: zeta)
        let g = spring.displacementResponse(at: 0)
        let h = spring.velocityResponse(at: 0)
        #expect(close(g.value, 1))
        #expect(close(g.derivative, 0))
        #expect(close(h.value, 0))
        #expect(close(h.derivative, 1))
    }

    /// "`t` clamped to ≥ 0": a negative age reads as age zero.
    @Test func negativeTimeClampsToZero() {
        let spring = CursorSpring.follow
        #expect(spring.displacementResponse(at: -1).value == 1)
        #expect(spring.velocityResponse(at: -1).value == 0)
    }

    /// Each response solves x'' + 2ζω x' + ω² x = 0 and its derivative is the slope of its value, for every regime.
    @Test(arguments: [0.6, 1.0, 1.4])
    func responsesSolveTheSpringEquation(zeta: Double) {
        let spring = CursorSpring(response: 0.25, dampingFraction: zeta)
        let dt = 1e-5
        for t in [0.02, 0.07, 0.15, 0.3] {
            for response in [spring.displacementResponse(at:), spring.velocityResponse(at:)] {
                let at = response(t)
                let ahead = response(t + dt)
                let behind = response(t - dt)
                #expect(close((ahead.value - behind.value) / (2 * dt), at.derivative, tolerance: 1e-3))
                let acceleration = (ahead.derivative - behind.derivative) / (2 * dt)
                let residual = acceleration + spring.damping * at.derivative + spring.stiffness * at.value
                #expect(abs(residual) < 1e-2)
            }
        }
    }

    /// `stepLifetimeSeconds` is what Core Animation computes for these values with zero initial velocity. The response
    /// must have decayed to a small residual by then.
    @Test func settlingDurationComesFromCoreAnimation() {
        let spring = CursorSpring.follow
        let settling = spring.settlingDuration
        #expect(settling > 0)
        #expect(abs(spring.displacementResponse(at: settling).value) < 0.05)
        #expect(CursorSpring.standInEnter.settlingDuration > 0)
        #expect(CursorSpring.standInHover.settlingDuration > 0)
    }

    @Test func steppingMatchesTheClosedForm() {
        let spring = CursorSpring.follow
        let target = CGPoint(x: 50, y: 60)
        let start = CursorSpringState(position: CGPoint(x: 150, y: 20), velocity: CGVector(dx: 30, dy: -10))
        let total = 0.1
        var state = start
        for _ in 0..<12 { state = spring.stepped(state, toward: target, by: total / 12) }
        let g = spring.displacementResponse(at: total).value
        let h = spring.velocityResponse(at: total).value
        #expect(close(state.position.x, 50 + 100 * g + 30 * h, tolerance: 1e-9))
        #expect(close(state.position.y, 60 - 40 * g - 10 * h, tolerance: 1e-9))
    }
}

@Suite("Mover motion")
struct MoverMotionTests {
    private func mover(at point: CGPoint = .zero) -> MoverMotion {
        MoverMotion(model: point, stepLifetimeSeconds: 1)
    }

    @Test func defaultsToFollowSpringAndCoreAnimationLifetime() {
        let motion = MoverMotion(model: .zero)
        #expect(motion.spring == .follow)
        #expect(motion.stepLifetimeSeconds == CursorSpring.follow.settlingDuration)
    }

    /// Append `Step(t, model − p, 0)`, `model = p`.
    @Test func retargetAppendsARestStep() {
        var motion = mover(at: CGPoint(x: 10, y: 20))
        let retarget = motion.retarget(to: CGPoint(x: 110, y: 70), at: 5)
        #expect(!retarget.planInterrupted)
        #expect(motion.model == CGPoint(x: 110, y: 70))
        #expect(motion.steps == [
            MoverMotion.Step(beginTime: 5, displacement: CGVector(dx: -100, dy: -50), velocity: .zero)
        ])
    }

    @Test func positionIsAdditive() {
        var motion = mover()
        motion.retarget(to: CGPoint(x: 100, y: 0), at: 0)
        motion.retarget(to: CGPoint(x: 100, y: 50), at: 0.05)
        let spring = motion.spring
        let t = 0.1
        let expectedX = 100 - 100 * spring.displacementResponse(at: t).value
        let expectedY = 50 - 50 * spring.displacementResponse(at: t - 0.05).value
        #expect(close(motion.position(at: t), CGPoint(x: expectedX, y: expectedY)))
    }

    /// "Retargeting adds springs on top of each other, which keeps position and velocity continuous."
    @Test func retargetKeepsPositionAndVelocityContinuous() {
        var motion = mover()
        motion.retarget(to: CGPoint(x: 300, y: 200), at: 1)
        let before = motion.state(at: 1.08)
        motion.retarget(to: CGPoint(x: -40, y: 90), at: 1.08)
        let after = motion.state(at: 1.08)
        #expect(close(before.position, after.position, tolerance: 1e-9))
        #expect(close(before.velocity, after.velocity, tolerance: 1e-9))
    }

    @Test func expiredStepsNoLongerCount() {
        var motion = mover()
        motion.retarget(to: CGPoint(x: 100, y: 0), at: 0)
        #expect(motion.position(at: 1.0) == CGPoint(x: 100, y: 0))
        motion.retarget(to: CGPoint(x: 200, y: 0), at: 1.0)
        #expect(motion.steps.count == 1)
        #expect(motion.steps[0].beginTime == 1.0)
    }

    private func plan(begin: Double = 10) -> MoverMotion.Plan {
        MoverMotion.Plan(
            beginTime: begin, stepSeconds: 0.5,
            positions: [CGPoint(x: 0, y: 0), CGPoint(x: 10, y: 0), CGPoint(x: 10, y: 20)])
    }

    @Test func planEnd() {
        #expect(plan().endTime == 11)
        #expect(MoverMotion.Plan(beginTime: 3, stepSeconds: 0.5, positions: []).endTime == 3)
    }

    /// Before the start the first point with zero velocity, past the end the last, otherwise linear.
    @Test func planSampling() {
        let plan = plan()
        #expect(plan.sample(at: 9) == CursorSpringState(position: .zero))
        let middle = plan.sample(at: 10.25)
        #expect(middle.position == CGPoint(x: 5, y: 0))
        #expect(middle.velocity == CGVector(dx: 20, dy: 0))
        let later = plan.sample(at: 10.75)
        #expect(later.position == CGPoint(x: 10, y: 10))
        #expect(later.velocity == CGVector(dx: 0, dy: 40))
        #expect(plan.sample(at: 20) == CursorSpringState(position: CGPoint(x: 10, y: 20)))
    }

    /// `installPlan`: no steps, set plan, model = last position.
    @Test func installPlan() {
        var motion = mover()
        motion.retarget(to: CGPoint(x: 5, y: 5), at: 9)
        motion.install(plan())
        #expect(motion.steps.isEmpty)
        #expect(motion.model == CGPoint(x: 10, y: 20))
        #expect(motion.position(at: 10.25) == CGPoint(x: 5, y: 0))
        #expect(motion.isPlanActive(at: 10.99))
        #expect(!motion.isPlanActive(at: 11))
    }

    /// "If a plan is active: replace all steps with one `Step(t, sample.pos − p, sample.velocity)`, clear the plan,
    /// `model = p`, report plan interrupted."
    @Test func retargetDuringAPlanInterruptsIt() {
        var motion = mover()
        motion.install(plan())
        let retarget = motion.retarget(to: CGPoint(x: 100, y: 100), at: 10.25)
        #expect(retarget.planInterrupted)
        #expect(motion.plan == nil)
        #expect(motion.model == CGPoint(x: 100, y: 100))
        #expect(motion.steps == [
            MoverMotion.Step(beginTime: 10.25, displacement: CGVector(dx: -95, dy: -100), velocity: CGVector(dx: 20, dy: 0))
        ])
        #expect(close(motion.position(at: 10.25), CGPoint(x: 5, y: 0)))
        #expect(close(motion.state(at: 10.25).velocity, CGVector(dx: 20, dy: 0)))
    }

    @Test func retargetAfterAnExpiredPlanIsAPlainStep() {
        var motion = mover()
        motion.install(plan())
        let retarget = motion.retarget(to: CGPoint(x: 100, y: 100), at: 11.5)
        #expect(!retarget.planInterrupted)
        #expect(motion.plan == nil)
        #expect(retarget.step.displacement == CGVector(dx: -90, dy: -80))
    }

    /// `setWithoutSpring`: `model = p`, no steps, no plan.
    @Test func setWithoutSpring() {
        var motion = mover()
        motion.install(plan())
        motion.retarget(to: CGPoint(x: 1, y: 1), at: 10.1)
        motion.setWithoutSpring(CGPoint(x: 7, y: 8))
        #expect(motion.model == CGPoint(x: 7, y: 8))
        #expect(motion.steps.isEmpty)
        #expect(motion.plan == nil)
    }

    /// The plan sample while a plan runs, otherwise the target with no residual.
    @Test func targetPositionIgnoresSpringResidual() {
        var motion = mover()
        motion.retarget(to: CGPoint(x: 100, y: 0), at: 0)
        #expect(motion.targetPosition(at: 0.01) == CGPoint(x: 100, y: 0))
        motion.install(plan())
        #expect(motion.targetPosition(at: 10.25) == CGPoint(x: 5, y: 0))
    }
}

@Suite("Mover animations")
struct MoverAnimationTests {
    /// Velocity zero: `CASpringAnimation` from `(dx, dy)` to zero with mass, stiffness, damping, key `cursor.follow.n`.
    @Test func restStepBecomesASpring() {
        var motion = MoverMotion(model: .zero, stepLifetimeSeconds: 0.75)
        let step = motion.retarget(to: CGPoint(x: 30, y: 40), at: 2).step
        guard case .spring(let spec) = MoverAnimation.follow(step: step, motion: motion, serial: 7) else {
            Issue.record("expected a spring")
            return
        }
        #expect(spec.key == "cursor.follow.7")
        #expect(spec.fromOffset == CGVector(dx: -30, dy: -40))
        #expect(spec.mass == 1)
        #expect(close(spec.stiffness, 986.96, tolerance: 0.01))
        #expect(close(spec.damping, 37.70, tolerance: 0.01))
        #expect(spec.beginTime == 2)
        #expect(spec.duration == 0.75)
    }

    /// Velocity non-zero: linear keyframes, `max(2, ceil(lifetime × 120))` intervals of `disp × g(t) + vel × h(t)`.
    @Test func movingStepBecomesKeyframes() {
        let motion = MoverMotion(model: .zero, stepLifetimeSeconds: 0.5)
        let step = MoverMotion.Step(beginTime: 3, displacement: CGVector(dx: 10, dy: 0), velocity: CGVector(dx: 0, dy: 90))
        guard case .keyframes(let spec) = MoverAnimation.follow(step: step, motion: motion, serial: 2) else {
            Issue.record("expected keyframes")
            return
        }
        #expect(spec.key == "cursor.follow.2")
        #expect(spec.offsets.count == 61)
        #expect(spec.beginTime == 3)
        #expect(spec.duration == 0.5)
        #expect(close(spec.offsets[0], CGVector(dx: 10, dy: 0)))
        let g = motion.spring.displacementResponse(at: 0.25).value
        let h = motion.spring.velocityResponse(at: 0.25).value
        #expect(close(spec.offsets[30], CGVector(dx: 10 * g, dy: 90 * h)))
    }

    @Test func aVeryShortLifetimeStillGetsTwoIntervals() {
        let motion = MoverMotion(model: .zero, stepLifetimeSeconds: 0.001)
        let step = MoverMotion.Step(beginTime: 0, displacement: .zero, velocity: CGVector(dx: 1, dy: 1))
        guard case .keyframes(let spec) = MoverAnimation.follow(step: step, motion: motion, serial: 1) else {
            Issue.record("expected keyframes")
            return
        }
        #expect(spec.offsets.count == 3)
    }

    /// Additive linear keyframes of `(p_i − end)`, key `cursor.plan`, `duration = max(1/120, planEnd − begin)`.
    @Test func planAnimation() {
        let plan = MoverMotion.Plan(
            beginTime: 4, stepSeconds: 1.0 / 120, positions: [CGPoint(x: 0, y: 10), CGPoint(x: 5, y: 15), CGPoint(x: 9, y: 19)])
        guard case .keyframes(let spec) = MoverAnimation.plan(plan) else {
            Issue.record("expected keyframes")
            return
        }
        #expect(spec.key == "cursor.plan")
        #expect(spec.offsets == [CGVector(dx: -9, dy: -9), CGVector(dx: -4, dy: -4), .zero])
        #expect(spec.beginTime == 4)
        #expect(close(spec.duration, 2.0 / 120))

        let single = MoverMotion.Plan(beginTime: 4, stepSeconds: 1.0 / 120, positions: [.zero])
        guard case .keyframes(let singleSpec) = MoverAnimation.plan(single) else {
            Issue.record("expected keyframes")
            return
        }
        #expect(singleSpec.duration == 1.0 / 120)
    }
}
