import AppKit
import NotchCore
import QuartzCore
import SwiftUI

/// `curve` is the root's animation.
public struct NotchLiveEventCornerGlow: NSViewRepresentable {
    public var presentation: NotchPresentation
    public var edges: NotchGlowEdges
    public var agentTint: NotchRGBA?
    public var curve: NotchAnimationCurve?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(presentation: NotchPresentation, edges: NotchGlowEdges = Self.rootEdges, agentTint: NotchRGBA? = nil, curve: NotchAnimationCurve? = nil) {
        self.presentation = presentation
        self.edges = edges
        self.agentTint = agentTint
        self.curve = curve
    }

    public static var rootEdges: NotchGlowEdges { .trailing }

    public func makeNSView(context: Context) -> NotchCornerGlowLayerView { NotchCornerGlowLayerView() }

    public func updateNSView(_ view: NotchCornerGlowLayerView, context: Context) {
        view.update(
            NotchCornerGlowConfiguration(
                presentation: presentation,
                appearance: .appearance(for: presentation, agentTintOverride: agentTint),
                edges: edges,
                reduceMotion: reduceMotion
            ),
            animation: curve
        )
    }
}

public final class NotchCornerGlowLayerView: NSView {
    final class CornerLayers {
        let isLeading: Bool
        let fadeLayer = CALayer()
        let pulseLayer = CALayer()
        let maskedLayer = CALayer()
        let maskGradientLayer = CAGradientLayer()
        var gradientLayers: [CAGradientLayer] = []

        init(isLeading: Bool) {
            self.isLeading = isLeading
            fadeLayer.opacity = 0
            fadeLayer.compositingFilter = "screenBlendMode"
            fadeLayer.addSublayer(pulseLayer)
            pulseLayer.addSublayer(maskedLayer)
            maskedLayer.mask = maskGradientLayer
            maskGradientLayer.type = .radial
            maskGradientLayer.locations = NotchGlowGeometry.maskLocations.map { NSNumber(value: $0) }
            maskGradientLayer.colors = NotchGlowGeometry.maskAlphas.map { CGColor(genericGrayGamma2_2Gray: 1, alpha: $0) }
            let blur = CIFilter(name: "CIGaussianBlur", parameters: ["inputRadius": NotchGlowGeometry.gradientBlurRadius])
            for _ in NotchGlowGeometry.blobs.indices {
                let gradient = CAGradientLayer()
                gradient.type = .radial
                gradient.locations = NotchGlowGeometry.gradientLocations.map { NSNumber(value: $0) }
                gradient.filters = blur.map { [$0] }
                maskedLayer.addSublayer(gradient)
                gradientLayers.append(gradient)
            }
        }
    }

    /// One process-wide epoch, so loops stay phase-locked across panels and reinstalls.
    private static let epoch = CACurrentMediaTime()

    var cornerLayers: [CornerLayers] = []
    public private(set) var state = NotchCornerGlowState()
    private var settleAnimationCounter = 0
    private var previousMotion: NotchGlowAppearance?

    public override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layerUsesCoreImageFilters = true
        layer?.masksToBounds = false
    }

    public required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    public override func hitTest(_ point: NSPoint) -> NSView? { nil }

    public func update(_ configuration: NotchCornerGlowConfiguration, animation: NotchAnimationCurve?) {
        for effect in state.update(configuration, animation: animation) {
            switch effect {
            case .rebuildLayers: rebuildLayers(edges: configuration.edges)
            case .fadeOut(let generation, let timing): fadeOut(generation: generation, timing: timing)
            case .setPalette(let animated, let timing): setPalette(configuration.appearance, timing: animated ? timing : nil)
            case .installMotion: installMotion(configuration.appearance)
            case .installStaticState: installStaticState()
            case .fadeIn(let opacity, let timing), .animateOpacity(let opacity, let timing): fade(to: opacity, timing: timing)
            case .repairCheck: repairMotion()
            }
        }
    }

    private func rebuildLayers(edges: NotchGlowEdges) {
        cornerLayers.forEach { $0.fadeLayer.removeFromSuperlayer() }
        cornerLayers = []
        previousMotion = nil
        if edges.contains(.leading) { cornerLayers.append(CornerLayers(isLeading: true)) }
        if edges.contains(.trailing) { cornerLayers.append(CornerLayers(isLeading: false)) }
        cornerLayers.forEach { layer?.addSublayer($0.fadeLayer) }
        needsLayout = true
    }

    public override func layout() {
        super.layout()
        layoutCorners()
        repairMotion()
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        repairMotion()
    }

    func layoutCorners() {
        guard bounds.width > 0, bounds.height > 0 else { return }
        NotchLayerTransaction.withoutActions {
            for corner in cornerLayers {
                corner.fadeLayer.frame = bounds
                corner.pulseLayer.frame = bounds
                corner.maskedLayer.frame = bounds
                let flipped = corner.maskGradientLayer.contentsAreFlipped()
                for (i, gradient) in corner.gradientLayers.enumerated() {
                    gradient.frame = bounds
                    if let points = NotchGlowGeometry.gradientPoints(index: i, isLeading: corner.isLeading, size: bounds.size, contentsAreFlipped: flipped) {
                        gradient.startPoint = points.start
                        gradient.endPoint = points.end
                    }
                }
                corner.maskGradientLayer.frame = bounds
                if let points = NotchGlowGeometry.maskPoints(isLeading: corner.isLeading, size: bounds.size, contentsAreFlipped: flipped) {
                    corner.maskGradientLayer.startPoint = points.start
                    corner.maskGradientLayer.endPoint = points.end
                }
            }
        }
    }

    // MARK: Palette and fade

    private func gradientColors(_ appearance: NotchGlowAppearance, index: Int) -> [CGColor] {
        let color = appearance.palette[index]
        return NotchGlowGeometry.stopAlphas(index: index, colorAlpha: color.alpha).map { color.withAlpha($0).cgColor }
    }

    private func setPalette(_ appearance: NotchGlowAppearance, timing: NotchAnimationCurve?) {
        NotchLayerTransaction.withoutActions {
            for corner in cornerLayers {
                for (i, gradient) in corner.gradientLayers.enumerated() {
                    let previous = (gradient.presentation() ?? gradient).colors
                    gradient.removeAnimation(forKey: "palette")
                    let next = gradientColors(appearance, index: i)
                    gradient.colors = next
                    if let previous, previous.count == next.count, let animation = timing?.caAnimation(keyPath: "colors") as? CABasicAnimation {
                        animation.fromValue = previous
                        animation.toValue = next
                        gradient.add(animation, forKey: "palette")
                    }
                }
            }
        }
    }

    private func fade(to opacity: Double, timing: NotchAnimationCurve?) {
        NotchLayerTransaction.withoutActions {
            for corner in cornerLayers {
                let previous = (corner.fadeLayer.presentation() ?? corner.fadeLayer).opacity
                corner.fadeLayer.removeAnimation(forKey: "fade")
                corner.fadeLayer.opacity = Float(opacity)
                if let animation = timing?.caAnimation(keyPath: "opacity") as? CABasicAnimation {
                    animation.fromValue = previous
                    animation.toValue = Float(opacity)
                    corner.fadeLayer.add(animation, forKey: "fade")
                }
            }
        }
    }

    private func fadeOut(generation: Int, timing: NotchAnimationCurve?) {
        fade(to: 0, timing: timing)
        let delay = (timing?.settlingDuration ?? 0) + 0.05
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self, self.state.fadeGeneration == generation else { return }
            self.removeMotion()
            self.state.clearInstalledMotion()
            self.previousMotion = nil
        }
    }

    // MARK: Motion

    private func removeMotion() {
        for corner in cornerLayers {
            for gradient in corner.gradientLayers {
                (gradient.animationKeys() ?? []).filter { $0.hasPrefix("motion.") }.forEach(gradient.removeAnimation(forKey:))
            }
            (corner.pulseLayer.animationKeys() ?? []).filter { $0.hasPrefix("pulse") }.forEach(corner.pulseLayer.removeAnimation(forKey:))
        }
    }

    private func installStaticState() {
        removeMotion()
        previousMotion = nil
        NotchLayerTransaction.withoutActions {
            for corner in cornerLayers {
                corner.gradientLayers.forEach { $0.transform = CATransform3DIdentity }
                corner.pulseLayer.opacity = 1
            }
        }
    }

    /// Needs a window and positive bounds, unless a test forces it.
    func installMotion(_ appearance: NotchGlowAppearance, force: Bool = false) {
        guard force || (window != nil && bounds.width > 0 && bounds.height > 0) else {
            state.clearInstalledMotion()
            return
        }
        let elapsed = CACurrentMediaTime() - Self.epoch
        let old = previousMotion
        NotchLayerTransaction.withoutActions {
            for corner in cornerLayers {
                let flipped = corner.maskedLayer.contentsAreFlipped()
                for (i, gradient) in corner.gradientLayers.enumerated() {
                    gradient.removeAnimation(forKey: "motion.primary")
                    gradient.removeAnimation(forKey: "motion.secondary")
                    gradient.transform = CATransform3DIdentity
                    let circles = NotchGlowGeometry.motionCircles(for: appearance, gradientIndex: i, isLeading: corner.isLeading)
                    for circle in circles {
                        gradient.add(motionAnimation(circle, flipped: flipped, elapsed: elapsed), forKey: circle.key)
                    }
                    if let old {
                        addTransformSettle(gradient, old: old, new: circles, index: i, isLeading: corner.isLeading, flipped: flipped, elapsed: elapsed)
                    }
                }
                installPulse(corner, appearance: appearance, old: old, elapsed: elapsed)
            }
        }
        previousMotion = appearance
    }

    private func motionAnimation(_ circle: NotchGlowGeometry.MotionCircle, flipped: Bool, elapsed: Double) -> CAKeyframeAnimation {
        let frames = NotchGlowGeometry.motionKeyframes(circle, contentsAreFlipped: flipped)
        let animation = CAKeyframeAnimation(keyPath: "transform")
        animation.values = frames.map { NSValue(caTransform3D: CATransform3DMakeTranslation($0.dx, $0.dy, 0)) }
        animation.keyTimes = frames.map { NSNumber(value: $0.keyTime) }
        animation.calculationMode = .linear
        animation.isAdditive = true
        animation.duration = circle.period
        animation.repeatCount = .infinity
        animation.isRemovedOnCompletion = false
        animation.timeOffset = NotchGlowGeometry.timeOffset(elapsed: elapsed, period: circle.period)
        return animation
    }

    private func installPulse(_ corner: CornerLayers, appearance: NotchGlowAppearance, old: NotchGlowAppearance?, elapsed: Double) {
        corner.pulseLayer.removeAnimation(forKey: "pulse")
        corner.pulseLayer.opacity = Float(NotchGlowGeometry.pulseRest(appearance))
        if let frames = NotchGlowGeometry.pulseKeyframes(appearance) {
            let animation = CAKeyframeAnimation(keyPath: "opacity")
            animation.values = frames.map(\.opacity)
            animation.keyTimes = frames.map { NSNumber(value: $0.keyTime) }
            animation.calculationMode = .linear
            animation.duration = appearance.pulseCycleSeconds
            animation.repeatCount = .infinity
            animation.isRemovedOnCompletion = false
            animation.timeOffset = NotchGlowGeometry.timeOffset(elapsed: elapsed, period: appearance.pulseCycleSeconds)
            corner.pulseLayer.add(animation, forKey: "pulse")
        }
        guard let old else { return }
        let difference = pulseValue(old, elapsed: elapsed) - pulseValue(appearance, elapsed: elapsed)
        guard abs(difference) > 0.0001, let settle = settleAnimation(keyPath: "opacity") else { return }
        settle.fromValue = difference
        settle.toValue = 0
        settleAnimationCounter += 1
        corner.pulseLayer.add(settle, forKey: "pulse.settle.\(settleAnimationCounter)")
    }

    private func pulseValue(_ appearance: NotchGlowAppearance, elapsed: Double) -> Double {
        guard appearance.pulseAmplitude != 0, appearance.pulseCycleSeconds > 0 else { return NotchGlowGeometry.pulseRest(appearance) }
        let value = appearance.pulseCenter + appearance.pulseAmplitude * sin(2 * .pi * elapsed / appearance.pulseCycleSeconds)
        return min(max(value, 0), 1)
    }

    private func addTransformSettle(
        _ gradient: CALayer, old: NotchGlowAppearance, new: [NotchGlowGeometry.MotionCircle],
        index: Int, isLeading: Bool, flipped: Bool, elapsed: Double
    ) {
        let sum: ([NotchGlowGeometry.MotionCircle]) -> (Double, Double) = { circles in
            circles.reduce((0, 0)) { partial, circle in
                let offset = circle.offset(at: elapsed)
                return (partial.0 + offset.dx, partial.1 + offset.dy)
            }
        }
        let before = sum(NotchGlowGeometry.motionCircles(for: old, gradientIndex: index, isLeading: isLeading))
        let after = sum(new)
        guard let settle = settleAnimation(keyPath: "transform") else { return }
        let f: Double = flipped ? 1 : -1
        settle.fromValue = NSValue(caTransform3D: CATransform3DMakeTranslation(before.0 - after.0, (before.1 - after.1) * f, 0))
        settle.toValue = NSValue(caTransform3D: CATransform3DIdentity)
        settleAnimationCounter += 1
        gradient.add(settle, forKey: "motion.settle.\(settleAnimationCounter)")
    }

    private func settleAnimation(keyPath: String) -> CABasicAnimation? {
        let animation = CoreCurves.expand.caAnimation(keyPath: keyPath) as? CABasicAnimation
        animation?.isAdditive = true
        return animation
    }

    private func repairMotion() {
        guard let configuration = state.configuration else { return }
        let hasMotion = cornerLayers.first?.gradientLayers.first?.animation(forKey: "motion.primary") != nil
        let expectsMotion = configuration.appearance.motionAmplitude != 0 && configuration.appearance.motionCycleSeconds > 0
        if state.needsMotionRepair(firstLayerHasMotion: hasMotion || !expectsMotion) || previousMotion == nil && state.isShowingGlow && !configuration.reduceMotion {
            installMotion(configuration.appearance)
        }
    }
}
