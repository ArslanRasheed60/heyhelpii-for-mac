import CoreGraphics
import Foundation

/// The motion of one stage mover: a target plus additive spring residuals, or a sampled position plan.
///
/// Each retarget appends a step instead of restarting a spring, which keeps position and velocity continuous.
/// `state(at:)` is the software form of what the additive Core Animation layers show.
public struct MoverMotion: Sendable, Hashable {
    public struct Step: Sendable, Hashable {
        public var beginTime: Double
        public var displacement: CGVector
        public var velocity: CGVector

        public init(beginTime: Double, displacement: CGVector, velocity: CGVector) {
            self.beginTime = beginTime
            self.displacement = displacement
            self.velocity = velocity
        }
    }

    public struct Plan: Sendable, Hashable {
        public var beginTime: Double
        public var stepSeconds: Double
        public var positions: [CGPoint]

        public init(beginTime: Double, stepSeconds: Double, positions: [CGPoint]) {
            self.beginTime = beginTime
            self.stepSeconds = stepSeconds
            self.positions = positions
        }

        public var endTime: Double { beginTime + stepSeconds * Double(max(0, positions.count - 1)) }

        /// Before the start, the first point with zero velocity. Past the end, the last.
        public func sample(at time: Double) -> CursorSpringState {
            guard let last = positions.last else { return CursorSpringState(position: .zero) }
            guard positions.count >= 2 else { return CursorSpringState(position: last) }
            let index = (time - beginTime) / stepSeconds
            guard index > 0 else { return CursorSpringState(position: positions[0]) }
            let whole = Int(index)
            guard whole < positions.count - 1 else { return CursorSpringState(position: last) }
            let fraction = CGFloat(index - Double(whole))
            let from = positions[whole]
            let to = positions[whole + 1]
            return CursorSpringState(
                position: CGPoint(x: from.x + (to.x - from.x) * fraction, y: from.y + (to.y - from.y) * fraction),
                velocity: CGVector(
                    dx: (to.x - from.x) / CGFloat(stepSeconds), dy: (to.y - from.y) / CGFloat(stepSeconds)))
        }
    }

    public struct Retarget: Sendable, Hashable {
        public var step: Step
        public var planInterrupted: Bool
    }

    public var spring: CursorSpring
    public var stepLifetimeSeconds: Double
    /// The target the mover is heading for.
    public var model: CGPoint
    public var steps: [Step] = []
    public var plan: Plan?

    public init(model: CGPoint, spring: CursorSpring = .follow, stepLifetimeSeconds: Double? = nil) {
        self.model = model
        self.spring = spring
        self.stepLifetimeSeconds = stepLifetimeSeconds ?? spring.settlingDuration
    }

    public func isPlanActive(at time: Double) -> Bool {
        guard let plan else { return false }
        return time < plan.endTime
    }

    /// Plan sample while a plan runs, otherwise the target plus every live spring residual.
    public func state(at time: Double) -> CursorSpringState {
        if let plan, time < plan.endTime { return plan.sample(at: time) }
        var offset = CGVector.zero
        var velocity = CGVector.zero
        for step in steps {
            let age = time - step.beginTime
            guard age < stepLifetimeSeconds else { continue }
            let g = spring.displacementResponse(at: age)
            let h = spring.velocityResponse(at: age)
            offset = offset + step.displacement * g.value + step.velocity * h.value
            velocity = velocity + step.displacement * g.derivative + step.velocity * h.derivative
        }
        return CursorSpringState(position: model + offset, velocity: velocity)
    }

    public func position(at time: Double) -> CGPoint { state(at: time).position }

    /// The plan sample while a plan runs, otherwise the target with no spring residual.
    public func targetPosition(at time: Double) -> CGPoint {
        if let plan, time < plan.endTime { return plan.sample(at: time).position }
        return model
    }

    /// Drops steps past their lifetime and an expired plan.
    public mutating func prune(at time: Double) {
        steps.removeAll { time - $0.beginTime >= stepLifetimeSeconds }
        if let plan, time >= plan.endTime { self.plan = nil }
    }

    @discardableResult
    public mutating func retarget(to position: CGPoint, at time: Double) -> Retarget {
        prune(at: time)
        if let plan, time < plan.endTime {
            let sample = plan.sample(at: time)
            self.plan = nil
            let step = Step(beginTime: time, displacement: sample.position - position, velocity: sample.velocity)
            steps = [step]
            model = position
            return Retarget(step: step, planInterrupted: true)
        }
        plan = nil
        let step = Step(beginTime: time, displacement: model - position, velocity: .zero)
        model = position
        steps.append(step)
        return Retarget(step: step, planInterrupted: false)
    }

    public mutating func setWithoutSpring(_ position: CGPoint) {
        model = position
        steps = []
        plan = nil
    }

    public mutating func install(_ plan: Plan) {
        steps = []
        self.plan = plan
        if let last = plan.positions.last { model = last }
    }
}

/// How a follow step reaches the screen. Offsets are y-down; a stage multiplies dy by its measured `ySign`.
public enum MoverAnimation: Sendable, Hashable {
    /// Additive `CASpringAnimation` on `sublayerTransform.translation`, from `fromOffset` to zero.
    case spring(MoverSpringAnimation)
    /// Additive linear `CAKeyframeAnimation` on `sublayerTransform.translation`.
    case keyframes(MoverKeyframeAnimation)

    public var key: String {
        switch self {
        case .spring(let spec): spec.key
        case .keyframes(let spec): spec.key
        }
    }

    public static let translationKeyPath = "sublayerTransform.translation"
    public static let planKey = "cursor.plan"

    public static func followKey(serial: Int) -> String { "cursor.follow.\(serial)" }

    /// The animation for a follow step: a spring when the step starts at rest, otherwise keyframes.
    public static func follow(step: MoverMotion.Step, motion: MoverMotion, serial: Int) -> MoverAnimation {
        let key = followKey(serial: serial)
        let lifetime = motion.stepLifetimeSeconds
        if step.velocity == .zero {
            return .spring(
                MoverSpringAnimation(
                    key: key, fromOffset: step.displacement, mass: motion.spring.mass,
                    stiffness: motion.spring.stiffness, damping: motion.spring.damping, beginTime: step.beginTime,
                    duration: lifetime))
        }
        let intervals = max(2, Int((lifetime / CursorConstants.planSampleStep).rounded(.up)))
        let offsets = (0...intervals).map { index -> CGVector in
            let time = lifetime * Double(index) / Double(intervals)
            return step.displacement * motion.spring.displacementResponse(at: time).value
                + step.velocity * motion.spring.velocityResponse(at: time).value
        }
        return .keyframes(
            MoverKeyframeAnimation(key: key, offsets: offsets, beginTime: step.beginTime, duration: lifetime))
    }

    /// Additive keyframes of each plan position relative to the final one.
    public static func plan(_ plan: MoverMotion.Plan) -> MoverAnimation {
        let end = plan.positions.last ?? .zero
        return .keyframes(
            MoverKeyframeAnimation(
                key: planKey, offsets: plan.positions.map { $0 - end }, beginTime: plan.beginTime,
                duration: max(CursorConstants.planSampleStep, plan.endTime - plan.beginTime)))
    }
}

public struct MoverSpringAnimation: Sendable, Hashable {
    public var key: String
    public var fromOffset: CGVector
    public var mass: Double
    public var stiffness: Double
    public var damping: Double
    public var beginTime: Double
    public var duration: Double
}

public struct MoverKeyframeAnimation: Sendable, Hashable {
    public var key: String
    public var offsets: [CGVector]
    public var beginTime: Double
    public var duration: Double
}
