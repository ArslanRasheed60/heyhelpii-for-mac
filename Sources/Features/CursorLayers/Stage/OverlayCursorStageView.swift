import AppKit
import CursorMotionKit
import QuartzCore

/// Turns a `MoverAnimation` into its additive Core Animation.
public enum MoverAnimationBuilder {
    public static func animation(for spec: MoverAnimation, ySign: CGFloat) -> CAAnimation {
        switch spec {
        case .spring(let spring):
            let animation = CASpringAnimation(keyPath: MoverAnimation.translationKeyPath)
            animation.isAdditive = true
            animation.fromValue = NSValue(size: size(spring.fromOffset, ySign: ySign))
            animation.toValue = NSValue(size: .zero)
            animation.mass = CGFloat(spring.mass)
            animation.stiffness = CGFloat(spring.stiffness)
            animation.damping = CGFloat(spring.damping)
            animation.beginTime = spring.beginTime
            animation.duration = spring.duration
            return animation
        case .keyframes(let keyframes):
            let animation = CAKeyframeAnimation(keyPath: MoverAnimation.translationKeyPath)
            animation.isAdditive = true
            animation.values = keyframes.offsets.map { NSValue(size: size($0, ySign: ySign)) }
            animation.calculationMode = .linear
            animation.beginTime = keyframes.beginTime
            animation.duration = keyframes.duration
            return animation
        }
    }

    private static func size(_ offset: CGVector, ySign: CGFloat) -> CGSize {
        CGSize(width: offset.dx, height: offset.dy * ySign)
    }
}

/// How a mover's `sublayerTransform` y maps to its superlayer.
public enum MoverYSign {
    /// Temporarily applies a +100 translation and converts the content layer's origin into the superlayer: −1 if the
    /// point moved to a smaller y, else +1. `nil` without a superlayer. The transform is restored.
    public static func measure(mover: CALayer, content: CALayer) -> CGFloat? {
        guard let superlayer = mover.superlayer else { return nil }
        let saved = mover.sublayerTransform
        var sign: CGFloat = 1
        LayerTransaction.withoutActions {
            mover.sublayerTransform = CATransform3DIdentity
            let rest = content.convert(CGPoint.zero, to: superlayer).y
            mover.sublayerTransform = CATransform3DMakeTranslation(0, 100, 0)
            let moved = content.convert(CGPoint.zero, to: superlayer).y
            mover.sublayerTransform = saved
            sign = moved < rest ? -1 : 1
        }
        return sign
    }
}

/// Canvas sized, layer-backed, unclipped. Subviews in z order: triangle hosting, flight triangle, content hosting; the
/// first two on the body stage only. Moves its content with `sublayerTransform`.
public final class OverlayCursorMoverView: NSView {
    public let role: OverlayCursorStageRole
    public let contentHostingView: NSView
    public let triangleHostingView: NSView?
    public let flightTriangleView: OverlayCursorFlightTriangleView?
    public var onDidMoveToWindow: (() -> Void)?

    public private(set) var modelPosition: CGPoint?
    private var measuredLayerTranslationYSign: CGFloat?

    public init(role: OverlayCursorStageRole, contentHostingView: NSView, triangleHostingView: NSView?) {
        self.role = role
        self.contentHostingView = contentHostingView
        self.triangleHostingView = role == .body ? triangleHostingView : nil
        let canvas = NSRect(origin: .zero, size: role.canvasSize)
        flightTriangleView =
            role == .body ? OverlayCursorFlightTriangleView(frame: canvas, localAnchor: role.localAnchor) : nil
        super.init(frame: canvas)
        wantsLayer = true
        layer?.masksToBounds = false
        for subview in [self.triangleHostingView, flightTriangleView, contentHostingView].compactMap({ $0 }) {
            subview.frame = bounds
            subview.autoresizingMask = [.width, .height]
            addSubview(subview)
        }
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    public override func hitTest(_ point: NSPoint) -> NSView? { nil }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        writePosition()
        onDidMoveToWindow?()
    }

    /// Only written once a model exists, and only when it differs.
    public func setModelPosition(_ position: CGPoint) {
        modelPosition = position
        writePosition()
    }

    private func writePosition() {
        guard let modelPosition, let layer else { return }
        let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor
        let offset = MoverGeometry.translation(
            model: modelPosition, role: role, backingScale: scale, ySign: ySign())
        let transform = CATransform3DMakeTranslation(offset.dx, offset.dy, 0)
        guard !CATransform3DEqualToTransform(layer.sublayerTransform, transform) else { return }
        LayerTransaction.withoutActions { layer.sublayerTransform = transform }
    }

    /// Cached only once the view has a window. Without a tree to measure, +1.
    public func ySign() -> CGFloat {
        if let measuredLayerTranslationYSign { return measuredLayerTranslationYSign }
        guard let layer, let content = contentHostingView.layer, let sign = MoverYSign.measure(mover: layer, content: content)
        else { return 1 }
        if window != nil { measuredLayerTranslationYSign = sign }
        return sign
    }

    public func removeAllMoverAnimations() { layer?.removeAllAnimations() }

    public func add(_ animation: MoverAnimation) {
        layer?.add(MoverAnimationBuilder.animation(for: animation, ySign: ySign()), forKey: animation.key)
    }
}

/// Screen sized, layer-backed, unclipped, flipped, transparent to the mouse.
public final class OverlayCursorStageView: NSView {
    public let moverView: OverlayCursorMoverView

    public init(screenSize: CGSize, moverView: OverlayCursorMoverView) {
        self.moverView = moverView
        super.init(frame: NSRect(origin: .zero, size: screenSize))
        wantsLayer = true
        layer?.masksToBounds = false
        addSubview(moverView)
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    public override var isFlipped: Bool { true }

    public override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// The three stages of one overlay and the application of the machine's layer commands to them.
public final class OverlayCursorStageSet {
    public let bubble: OverlayCursorStageView
    public let navigation: OverlayCursorStageView
    public let body: OverlayCursorStageView

    public init(
        screenSize: CGSize, bubbleContent: NSView, navigationContent: NSView, bodyContent: NSView, triangleContent: NSView
    ) {
        func stage(_ role: OverlayCursorStageRole, _ content: NSView, _ triangle: NSView? = nil) -> OverlayCursorStageView {
            OverlayCursorStageView(
                screenSize: screenSize,
                moverView: OverlayCursorMoverView(role: role, contentHostingView: content, triangleHostingView: triangle))
        }
        bubble = stage(.bubble, bubbleContent)
        navigation = stage(.navigation, navigationContent)
        body = stage(.body, bodyContent, triangleContent)
    }

    public func stage(_ role: OverlayCursorStageRole) -> OverlayCursorStageView {
        switch role {
        case .bubble: bubble
        case .navigation: navigation
        case .body: body
        }
    }

    private var bodyMover: OverlayCursorMoverView { body.moverView }
    private var flight: FlightTriangleLayers? { bodyMover.flightTriangleView?.triangle }

    private func floatLayer(_ target: FloatTarget) -> CALayer? {
        switch target {
        case .triangleHosting: bodyMover.triangleHostingView?.layer
        case .flightTriangle: bodyMover.flightTriangleView?.layer
        case .contentHosting: bodyMover.contentHostingView.layer
        }
    }

    /// Float targets still carrying the animation. A move between windows can drop them.
    public var floatTargetsCarryingAnimation: Set<FloatTarget> {
        Set(FloatTarget.allCases.filter { floatLayer($0)?.animation(forKey: FloatAnimation.key) != nil })
    }

    public var hasPulseAnimation: Bool {
        flight?.pulse.animation(forKey: "cursor.detachedPulseScale") != nil
    }

    /// Applies one command, in the order the machine emits them.
    public func apply(_ command: CursorLayerCommand) {
        switch command {
        case .setMoverModelPosition(let role, let position):
            stage(role).moverView.setModelPosition(position)
        case .removeAllMoverAnimations(let role):
            stage(role).moverView.removeAllMoverAnimations()
        case .addMoverAnimation(let role, let animation):
            stage(role).moverView.add(animation)
        case .setStandInTint(let tint):
            flight?.setTint(tint)
        case .showStandIn:
            bodyMover.triangleHostingView?.alphaValue = 0
            flight?.setShown(true)
        case .restoreHostedTriangle:
            bodyMover.triangleHostingView?.alphaValue = 1
        case .clearStandIn:
            flight?.clear()
        case .applyFlightVisuals(let visuals):
            flight?.apply(visuals)
        case .freezeStandIn(let rotation, let scale, let shadowRadius):
            flight?.freeze(rotationDegrees: rotation, scale: scale, shadowRadius: shadowRadius)
        case .settleStandIn(let settle):
            flight?.apply(settle)
        case .setStandInOpacity(let opacity, let fade):
            if let layer = bodyMover.flightTriangleView?.layer {
                StandInOpacity.apply(opacity, fade: fade, to: layer)
            }
        case .applyDetachedLook(let plan):
            flight?.setTint(plan.tint)
            flight?.apply(plan)
        case .animateDetachedHover(let animation):
            flight?.apply(animation)
        case .exitDetachedLook(let plan):
            flight?.apply(plan)
        case .addFloat(let target, let animation):
            if let layer = floatLayer(target) { FloatLayerAnimator.add(animation, to: layer) }
        case .stopFloat(let target):
            if let layer = floatLayer(target) { FloatLayerAnimator.stop(on: layer) }
        }
    }
}
