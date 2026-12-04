import AppKit
import CursorMotionKit
import QuartzCore

/// The Core Animation stand-in triangle: `container → hover → pulse → bloom → triangle`. Used during flights and for
/// the whole detached look.
public final class FlightTriangleLayers {
    public let container = CALayer()
    public let hover = CALayer()
    public let pulse = CALayer()
    public let bloom = CALayer()
    public let triangle = CAShapeLayer()

    /// Radians at the −35° resting rotation.
    public static let restingRotationRadians = -0.6108652381980153
    public static let bloomShadowAlpha = CursorConstants.detachedBloomShadowAlpha
    private var appearanceObserver: NSObjectProtocol?

    public init() {
        let bounds = CursorTriangleGeometry.standInBounds
        for layer in [hover, pulse, bloom] {
            layer.bounds = bounds
            layer.masksToBounds = false
            layer.position = .zero
        }
        container.masksToBounds = false
        bloom.shadowOffset = .zero
        bloom.shadowOpacity = 0
        bloom.shadowRadius = 0

        let path = CursorTriangleGeometry.path(in: bounds)
        triangle.bounds = bounds
        triangle.path = path
        triangle.shadowPath = path
        triangle.shadowOpacity = 1
        triangle.shadowRadius = CursorConstants.restGlowRadius
        triangle.shadowOffset = .zero
        triangle.position = .zero
        triangle.transform = CATransform3DMakeRotation(Self.restingRotationRadians, 0, 0, 1)

        appearanceObserver = NotificationCenter.default.addObserver(forName: CursorAppearanceStore.didChange, object: nil, queue: .main) {
            [weak self] _ in self?.redrawShape()
        }

        hover.isHidden = true
        container.addSublayer(hover)
        hover.addSublayer(pulse)
        pulse.addSublayer(bloom)
        bloom.addSublayer(triangle)
    }

    private func redrawShape() {
        let path = CursorTriangleGeometry.path(in: CursorTriangleGeometry.standInBounds)
        LayerTransaction.withoutActions {
            triangle.path = path
            triangle.shadowPath = path
        }
    }

    deinit {
        if let appearanceObserver { NotificationCenter.default.removeObserver(appearanceObserver) }
    }

    /// `geometryFlipped` makes the container y-down whatever the host's layers are.
    public func layout(bounds: CGRect, hostContentsAreFlipped: Bool, localAnchor: CGPoint) {
        LayerTransaction.withoutActions {
            container.frame = bounds
            container.isGeometryFlipped = !hostContentsAreFlipped
            hover.position = localAnchor
        }
    }

    public var isShown: Bool { !hover.isHidden }

    public func setShown(_ shown: Bool) {
        LayerTransaction.withoutActions { hover.isHidden = !shown }
    }

    public func setTint(_ tint: OverlayCursorColorChoice) {
        LayerTransaction.withoutActions {
            triangle.fillColor = tint.cgColor
            triangle.shadowColor = tint.cgColor
            bloom.shadowColor = tint.nsColor.withAlphaComponent(Self.bloomShadowAlpha).cgColor
        }
    }

    private func layer(_ which: StandInLayer) -> CALayer {
        switch which {
        case .hover: hover
        case .pulse: pulse
        case .bloom: bloom
        case .triangle: triangle
        }
    }

    // MARK: Flight

    public func apply(_ visuals: StandInFlightVisuals) {
        let transforms = visuals.keyframes.map {
            NSValue(caTransform3D: .pose(rotationDegrees: $0.rotationDegrees, scale: $0.scale))
        }
        let radii = visuals.keyframes.map { NSNumber(value: Double($0.shadowRadius)) }
        let transform = LayerAnimations.keyframes(
            keyPath: "transform", values: transforms, keyTimes: visuals.keyTimes, duration: visuals.duration)
        let shadow = LayerAnimations.keyframes(
            keyPath: "shadowRadius", values: radii, keyTimes: visuals.keyTimes, duration: visuals.duration)
        let group = CAAnimationGroup()
        group.animations = [transform, shadow]
        group.beginTime = visuals.beginTime
        group.duration = visuals.duration
        LayerTransaction.withoutActions {
            triangle.removeAllAnimations()
            setModelPose(rotationDegrees: visuals.restingRotationDegrees)
            triangle.add(group, forKey: StandInFlightVisuals.key)
        }
    }

    private func setModelPose(rotationDegrees: Double) {
        triangle.transform = .pose(rotationDegrees: rotationDegrees, scale: StandInFlightVisuals.modelScale)
        triangle.shadowRadius = StandInFlightVisuals.modelShadowRadius
    }

    public func freeze(rotationDegrees: Double, scale: CGFloat, shadowRadius: CGFloat) {
        LayerTransaction.withoutActions {
            triangle.removeAllAnimations()
            triangle.transform = .pose(rotationDegrees: rotationDegrees, scale: scale)
            triangle.shadowRadius = shadowRadius
        }
    }

    public func apply(_ settle: StandInSettleAnimation) {
        LayerTransaction.withoutActions {
            triangle.removeAllAnimations()
            setModelPose(rotationDegrees: settle.modelRotationDegrees)
            triangle.add(
                LayerAnimations.basic(
                    keyPath: StandInSettleAnimation.keyPath, from: settle.fromRadians, to: settle.toRadians,
                    duration: settle.duration, timing: .easeInEaseOut),
                forKey: StandInSettleAnimation.key)
        }
    }

    public func clear() {
        LayerTransaction.withoutActions {
            triangle.removeAllAnimations()
            hover.isHidden = true
        }
    }

    // MARK: Detached look

    public func apply(_ plan: DetachedLookPlan) {
        let base = plan.base
        LayerTransaction.withoutActions {
            [hover, pulse, bloom, triangle].forEach { $0.removeAllAnimations() }
            hover.transform = Self.hoverTransform(rotationDegrees: base.hoverRotationDegrees, scale: base.hoverScale)
            pulse.transform = CATransform3DMakeScale(base.pulseScale, base.pulseScale, 1)
            bloom.transform = CATransform3DMakeScale(base.bloomScale, base.bloomScale, 1)
            bloom.shadowOpacity = Float(base.bloomShadowOpacity)
            bloom.shadowRadius = base.bloomShadowRadius
            triangle.transform = .pose(rotationDegrees: base.triangleRotationDegrees, scale: base.triangleScale)
            triangle.shadowRadius = base.triangleShadowRadius
        }
        for spec in plan.enterAnimations {
            layer(spec.layer).add(
                LayerAnimations.spring(
                    keyPath: spec.keyPath, from: spec.from, to: spec.to, spring: spec.spring,
                    beginTime: spec.beginTime),
                forKey: spec.key)
        }
        for spec in plan.pulseAnimations {
            let animation = LayerAnimations.basic(
                keyPath: spec.keyPath, from: spec.from, to: spec.to, duration: spec.duration, timing: .easeInEaseOut,
                beginTime: spec.beginTime)
            animation.autoreverses = true
            animation.repeatCount = .infinity
            animation.isRemovedOnCompletion = false
            layer(spec.layer).add(animation, forKey: spec.key)
        }
    }

    /// `rotate(6°)` then `scale(1.083, 1.083, 1)`.
    static func hoverTransform(rotationDegrees: Double, scale: CGFloat) -> CATransform3D {
        guard rotationDegrees != 0 || scale != 1 else { return CATransform3DIdentity }
        return CATransform3DConcat(.rotationDegrees(rotationDegrees), CATransform3DMakeScale(scale, scale, 1))
    }

    public func apply(_ animation: DetachedHoverAnimation) {
        let target = Self.hoverTransform(rotationDegrees: animation.rotationDegrees, scale: animation.scale)
        let current = hover.presentation()?.transform ?? hover.transform
        LayerTransaction.withoutActions { hover.transform = target }
        hover.add(
            LayerAnimations.spring(
                keyPath: "transform", from: NSValue(caTransform3D: current), to: NSValue(caTransform3D: target),
                spring: animation.spring),
            forKey: DetachedHoverAnimation.key)
    }

    /// Every spring starts from what is showing, falling back to the plan's value. Models reset first.
    public func apply(_ plan: DetachedExitPlan) {
        let starts = plan.animations.map { spec -> Double in
            let shown = layer(spec.layer).presentation()?.value(forKeyPath: spec.keyPath) as? NSNumber
            return shown?.doubleValue ?? spec.from
        }
        let hoverStart = hover.presentation()?.transform ?? hover.transform
        LayerTransaction.withoutActions {
            [hover, pulse, bloom, triangle].forEach { $0.removeAllAnimations() }
            hover.transform = CATransform3DIdentity
            pulse.transform = CATransform3DIdentity
            bloom.transform = CATransform3DIdentity
            bloom.shadowRadius = 0
            bloom.shadowOpacity = 0
            triangle.shadowRadius = CursorConstants.restGlowRadius
        }
        for (spec, start) in zip(plan.animations, starts) {
            layer(spec.layer).add(
                LayerAnimations.spring(keyPath: spec.keyPath, from: start, to: spec.to, spring: spec.spring),
                forKey: spec.key)
        }
        hover.add(
            LayerAnimations.spring(
                keyPath: "transform", from: NSValue(caTransform3D: hoverStart),
                to: NSValue(caTransform3D: CATransform3DIdentity), spring: plan.hoverSpring),
            forKey: DetachedExitPlan.hoverKey)
    }
}

/// The detached float on one layer.
public enum FloatLayerAnimator {
    public static func add(_ spec: FloatAnimation, to layer: CALayer) {
        let range = FloatAnimation.range(superlayerContentsAreFlipped: layer.superlayer?.contentsAreFlipped() ?? true)
        let animation = LayerAnimations.basic(
            keyPath: FloatAnimation.keyPath, from: Double(range.from), to: Double(range.to), duration: spec.duration,
            timing: .easeInEaseOut, beginTime: spec.beginTime)
        animation.isAdditive = true
        animation.autoreverses = true
        animation.repeatCount = .infinity
        animation.fillMode = .backwards
        animation.isRemovedOnCompletion = false
        layer.add(animation, forKey: FloatAnimation.key)
    }

    /// Reads where the float is, removes it, and settles to zero if it was off centre.
    public static func stop(on layer: CALayer) {
        let shown = layer.presentation()?.value(forKeyPath: FloatAnimation.keyPath) as? NSNumber
        layer.removeAnimation(forKey: FloatAnimation.key)
        guard let offset = FloatAnimation.settleOffset(presentationOffset: CGFloat(shown?.doubleValue ?? 0)) else {
            return
        }
        let settle = LayerAnimations.basic(
            keyPath: FloatAnimation.keyPath, from: Double(offset), to: 0,
            duration: CursorConstants.floatSettleDuration, timing: .easeOut)
        settle.isAdditive = true
        layer.add(settle, forKey: FloatAnimation.settleKey)
    }
}

/// The stand-in's opacity on the flight view's layer.
public enum StandInOpacity {
    public static func apply(_ opacity: Double, fade: CursorValueAnimation?, to layer: CALayer) {
        let target = Float(min(max(opacity, 0), 1))
        if let fade, layer.opacity != target {
            let shown = layer.presentation()?.opacity ?? layer.opacity
            layer.add(
                LayerAnimations.basic(
                    keyPath: "opacity", from: shown, to: target, duration: fade.duration, timing: .easeIn),
                forKey: CursorLayerCommand.standInFadeKey)
        }
        LayerTransaction.withoutActions { layer.opacity = target }
    }
}

public final class OverlayCursorFlightTriangleView: NSView {
    public let triangle = FlightTriangleLayers()
    public let localAnchor: CGPoint

    public init(frame frameRect: NSRect, localAnchor: CGPoint) {
        self.localAnchor = localAnchor
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = false
        layer?.addSublayer(triangle.container)
        syncLayout()
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    private func syncLayout() {
        triangle.layout(
            bounds: bounds, hostContentsAreFlipped: layer?.contentsAreFlipped() ?? false, localAnchor: localAnchor)
    }

    public override func layout() {
        super.layout()
        syncLayout()
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        syncLayout()
    }

    public override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
