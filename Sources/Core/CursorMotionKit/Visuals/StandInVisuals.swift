import CoreGraphics
import Foundation

/// A layer builds a `transform` keyframe animation (rotation then scale) and a `shadowRadius` keyframe animation from
/// `keyframes` with `keyTimes`, linear, grouped with `beginTime` and `duration`, removed on completion, under `key`.
/// In a no-actions transaction it first removes animations and sets the model to `restingRotationDegrees` at scale 1
/// with shadow radius 8.
public struct StandInFlightVisuals: Sendable, Hashable {
    public struct Keyframe: Sendable, Hashable {
        /// Seconds into the flight.
        public var time: Double
        public var rotationDegrees: Double
        public var scale: CGFloat
        public var shadowRadius: CGFloat

        public init(time: Double, rotationDegrees: Double, scale: CGFloat, shadowRadius: CGFloat) {
            self.time = time
            self.rotationDegrees = rotationDegrees
            self.scale = scale
            self.shadowRadius = shadowRadius
        }
    }

    public static let key = "cursor.flight"
    public static let modelScale: CGFloat = 1
    public static let modelShadowRadius = CursorConstants.flightShadowBase

    public var beginTime: Double
    public var duration: Double
    public var keyframes: [Keyframe]
    /// The last pose's rotation, which becomes the resting rotation.
    public var restingRotationDegrees: Double

    /// `poses` is `path.poses()`. Two holds at the start rotation, then every pose from 1/60 s on.
    public init(
        path: PointingFlightPath, poses: [PointingFlightPath.Pose], beginTime: Double, startRotationDegrees: Double
    ) {
        self.beginTime = beginTime
        duration = path.duration
        let hold = Keyframe(
            time: 0, rotationDegrees: startRotationDegrees, scale: 1, shadowRadius: CursorConstants.flightShadowBase)
        var frames = [hold]
        var heldUntilLead = hold
        heldUntilLead.time = CursorConstants.flightKeyframeHoldLead
        frames.append(heldUntilLead)
        for (index, pose) in poses.enumerated() {
            let time = min(Double(index) * CursorConstants.planSampleStep, path.duration)
            guard time >= CursorConstants.flightFrameInterval else { continue }
            frames.append(
                Keyframe(
                    time: time, rotationDegrees: pose.rotationDegrees, scale: pose.scale,
                    shadowRadius: Self.shadowRadius(scale: pose.scale)))
        }
        keyframes = frames
        restingRotationDegrees = poses.last?.rotationDegrees ?? startRotationDegrees
    }

    public var keyTimes: [Double] { keyframes.map { $0.time / duration } }

    public static func shadowRadius(scale: CGFloat) -> CGFloat {
        (scale - 1) * CursorConstants.flightShadowSlope + CursorConstants.flightShadowBase
    }
}

/// `transform.rotation.z` from the normalized resting rotation to the target, in radians.
public struct StandInSettleAnimation: Sendable, Hashable {
    public static let key = "cursor.settle"
    public static let keyPath = "transform.rotation.z"

    public var fromRadians: Double
    public var toRadians: Double
    public var duration: Double
    public var curve: CursorAnimationCurve
    /// In a no-actions transaction: remove animations, set the rotation at scale 1 with shadow radius 8, add this.
    public var modelRotationDegrees: Double

    public init(fromDegrees: Double, toDegrees: Double) {
        fromRadians = fromDegrees * .pi / 180
        toRadians = toDegrees * .pi / 180
        duration = CursorConstants.settleDuration
        curve = .easeInEaseOut
        modelRotationDegrees = toDegrees
    }

    /// Into (−90, 270].
    public static func normalized(_ degrees: Double) -> Double {
        var value = degrees
        while value > CursorConstants.settleNormalizeUpperBound { value -= 360 }
        while value <= CursorConstants.settleNormalizeLowerBound { value += 360 }
        return value
    }
}

/// The layers of `OverlayCursorFlightTriangleView`, `container → hover → pulse → bloom → triangle`.
public enum StandInLayer: Sendable, Hashable {
    case hover
    case pulse
    case bloom
    case triangle
}

/// A one-shot spring on a stand-in layer. `settlingDuration` of `spring` gives the duration.
public struct StandInSpringAnimation: Sendable, Hashable {
    public var key: String
    public var layer: StandInLayer
    public var keyPath: String
    /// Enter uses this value. Exit starts from the presentation value and falls back to it.
    public var from: Double
    public var to: Double
    public var spring: CursorSpring
    public var beginTime: Double?

    public init(
        key: String, layer: StandInLayer, keyPath: String, from: Double, to: Double, spring: CursorSpring,
        beginTime: Double? = nil
    ) {
        self.key = key
        self.layer = layer
        self.keyPath = keyPath
        self.from = from
        self.to = to
        self.spring = spring
        self.beginTime = beginTime
    }
}

/// A pulse: basic, autoreversing, infinite, `easeInEaseOut`, not removed.
public struct StandInPulseAnimation: Sendable, Hashable {
    public var key: String
    public var layer: StandInLayer
    public var keyPath: String
    public var from: Double
    public var to: Double
    public var duration: Double
    public var beginTime: Double
}

/// The final look a no-actions transaction installs before any animation.
public struct DetachedLookBase: Sendable, Hashable {
    public var hoverRotationDegrees: Double
    public var hoverScale: CGFloat
    public var pulseScale: CGFloat = 1
    public var bloomScale = CursorConstants.detachedBloomScale
    public var bloomShadowOpacity: CGFloat = 1
    public var bloomShadowRadius = CursorConstants.detachedBloomRadius
    public var triangleRotationDegrees: Double
    public var triangleScale: CGFloat = 1
    public var triangleShadowRadius = CursorConstants.detachedGlowRadius

    public init(isHovered: Bool, triangleRotationDegrees: Double) {
        hoverRotationDegrees = isHovered ? CursorConstants.detachedHoverRotationDegrees : 0
        hoverScale = isHovered ? CursorConstants.detachedHoverScale : 1
        self.triangleRotationDegrees = triangleRotationDegrees
    }
}

/// The detached look being installed.
public struct DetachedLookPlan: Sendable, Hashable {
    public var tint: OverlayCursorColorChoice
    public var base: DetachedLookBase
    /// Empty unless entering.
    public var enterAnimations: [StandInSpringAnimation]
    public var pulseAnimations: [StandInPulseAnimation]

    public init(
        tint: OverlayCursorColorChoice, rotationDegrees: Double, isHovered: Bool, entering: Bool, now: Double
    ) {
        self.tint = tint
        base = DetachedLookBase(isHovered: isHovered, triangleRotationDegrees: rotationDegrees)
        enterAnimations = entering ? Self.enter(now: now) : []
        let pulseBegin = entering ? now + CursorConstants.detachedPulseDuration : now
        pulseAnimations = Self.pulse(beginTime: pulseBegin)
    }

    private static func enter(now: Double) -> [StandInSpringAnimation] {
        let spring = CursorSpring.standInEnter
        return [
            StandInSpringAnimation(
                key: "cursor.detachedEnterScale", layer: .bloom, keyPath: "transform.scale", from: 1,
                to: Double(CursorConstants.detachedBloomScale), spring: spring, beginTime: now),
            StandInSpringAnimation(
                key: "cursor.detachedEnterBloomRadius", layer: .bloom, keyPath: "shadowRadius", from: 0,
                to: Double(CursorConstants.detachedBloomRadius), spring: spring, beginTime: now),
            StandInSpringAnimation(
                key: "cursor.detachedEnterBloomOpacity", layer: .bloom, keyPath: "shadowOpacity", from: 0, to: 1,
                spring: spring, beginTime: now),
            StandInSpringAnimation(
                key: "cursor.detachedEnterGlow", layer: .triangle, keyPath: "shadowRadius",
                from: Double(CursorConstants.restGlowRadius), to: Double(CursorConstants.detachedGlowRadius),
                spring: spring, beginTime: now),
        ]
    }

    private static func pulse(beginTime: Double) -> [StandInPulseAnimation] {
        let duration = CursorConstants.detachedPulseDuration
        return [
            StandInPulseAnimation(
                key: "cursor.detachedPulseScale", layer: .pulse, keyPath: "transform.scale", from: 1,
                to: CursorConstants.detachedPulseScale, duration: duration, beginTime: beginTime),
            StandInPulseAnimation(
                key: "cursor.detachedPulseGlow", layer: .triangle, keyPath: "shadowRadius",
                from: Double(CursorConstants.detachedGlowRadius),
                to: Double(CursorConstants.detachedPulseGlowRadius), duration: duration, beginTime: beginTime),
            StandInPulseAnimation(
                key: "cursor.detachedPulseBloom", layer: .bloom, keyPath: "shadowRadius",
                from: Double(CursorConstants.detachedBloomRadius),
                to: Double(CursorConstants.detachedPulseBloomRadius), duration: duration, beginTime: beginTime),
        ]
    }
}

/// `transform` on the hover layer, from its presentation value to the hover or identity target.
public struct DetachedHoverAnimation: Sendable, Hashable {
    public static let key = "cursor.detachedHover"

    public var rotationDegrees: Double
    public var scale: CGFloat
    public var spring: CursorSpring

    public init(isHovered: Bool) {
        rotationDegrees = isHovered ? CursorConstants.detachedHoverRotationDegrees : 0
        scale = isHovered ? CursorConstants.detachedHoverScale : 1
        spring = .standInHover
    }
}

/// Springs from presentation values back to rest, `from` being each fallback. Hover goes to identity on its own spring.
/// Models reset first.
public struct DetachedExitPlan: Sendable, Hashable {
    public static let hoverKey = "cursor.detachedExitHover"

    public var animations: [StandInSpringAnimation]
    public var hoverSpring: CursorSpring

    public init() {
        let spring = CursorSpring.standInEnter
        animations = [
            StandInSpringAnimation(
                key: "cursor.detachedExitPulse", layer: .pulse, keyPath: "transform.scale", from: 1, to: 1,
                spring: spring),
            StandInSpringAnimation(
                key: "cursor.detachedExitScale", layer: .bloom, keyPath: "transform.scale",
                from: Double(CursorConstants.detachedBloomScale), to: 1, spring: spring),
            StandInSpringAnimation(
                key: "cursor.detachedExitBloomRadius", layer: .bloom, keyPath: "shadowRadius",
                from: Double(CursorConstants.detachedBloomRadius), to: 0, spring: spring),
            StandInSpringAnimation(
                key: "cursor.detachedExitBloomOpacity", layer: .bloom, keyPath: "shadowOpacity", from: 1, to: 0,
                spring: spring),
            StandInSpringAnimation(
                key: "cursor.detachedExitGlow", layer: .triangle, keyPath: "shadowRadius",
                from: Double(CursorConstants.detachedGlowRadius), to: Double(CursorConstants.restGlowRadius),
                spring: spring),
        ]
        hoverSpring = .standInHover
    }
}

/// The hosting layers of the body mover that float while detached.
public enum FloatTarget: Sendable, Hashable, CaseIterable {
    case triangleHosting
    case flightTriangle
    case contentHosting

    public static let triangleLayers: [FloatTarget] = [.triangleHosting, .flightTriangle]
}

/// `transform.translation.y`, additive, ±4, 1.6 s, `easeInEaseOut`, autoreverses, infinite, fill backwards, not
/// removed.
public struct FloatAnimation: Sendable, Hashable {
    public static let key = "detachedCursorFloat"
    public static let keyPath = "transform.translation.y"
    public static let settleKey = "cursor.detachedFloatSettle"

    public var beginTime: Double
    public var duration: Double

    public init(beginTime: Double) {
        self.beginTime = beginTime
        duration = CursorConstants.floatHalfPeriod
    }

    /// `s` is +1 when the superlayer's contents are flipped, otherwise −1. A layer with no superlayer counts as flipped.
    public static func range(superlayerContentsAreFlipped flipped: Bool) -> (from: CGFloat, to: CGFloat) {
        let sign: CGFloat = flipped ? 1 : -1
        return (-CursorConstants.floatAmplitude * sign, CursorConstants.floatAmplitude * sign)
    }

    /// Stopping reads the presentation offset and removes the float. A larger offset than 0.01 settles to zero:
    /// additive, 0.25 s, `easeOut`, under `settleKey`.
    public static func settleOffset(presentationOffset: CGFloat) -> CGFloat? {
        abs(presentationOffset) > CursorConstants.floatSettleThreshold ? presentationOffset : nil
    }
}

/// What the stages must do. A stage applies these to its layers in order.
public enum CursorLayerCommand: Sendable, Hashable {
    /// Key of the `fade` on `setStandInOpacity`.
    public static let standInFadeKey = "cursor.standInFade"

    // Movers
    case setMoverModelPosition(OverlayCursorStageRole, CGPoint)
    case removeAllMoverAnimations(OverlayCursorStageRole)
    case addMoverAnimation(OverlayCursorStageRole, MoverAnimation)

    // Stand-in triangle
    case setStandInTint(OverlayCursorColorChoice)
    /// Hover layer visible, hosted triangle alpha 0.
    case showStandIn
    /// Hosted triangle alpha 1.
    case restoreHostedTriangle
    /// Remove the triangle layer's animations and hide the hover layer.
    case clearStandIn
    case applyFlightVisuals(StandInFlightVisuals)
    /// In a no-actions transaction, remove animations and hold this pose.
    case freezeStandIn(rotationDegrees: Double, scale: CGFloat, shadowRadius: CGFloat)
    case settleStandIn(StandInSettleAnimation)
    /// Clamped to 0…1. `fade` is set when the detached look shows, otherwise the opacity jumps.
    case setStandInOpacity(Double, fade: CursorValueAnimation?)

    // Detached look
    case applyDetachedLook(DetachedLookPlan)
    case animateDetachedHover(DetachedHoverAnimation)
    case exitDetachedLook(DetachedExitPlan)

    // Float
    case addFloat(FloatTarget, FloatAnimation)
    case stopFloat(FloatTarget)
}
