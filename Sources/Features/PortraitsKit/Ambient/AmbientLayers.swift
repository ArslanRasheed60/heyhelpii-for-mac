import AppKit
import QuartzCore
import SwiftUI

/// Base for looping layer views: flipped, never hit, re-scales and restarts its loop as needed.
open class HomeSpaceLoopingLayerHostView: NSView {
    private var lastSize: CGSize?

    public override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = false
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public override var isFlipped: Bool { true }

    public override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// Places sublayers for the current bounds. Runs without implicit animations when the size changes.
    open func layoutHostedLayers() {}

    /// (Re)starts looping animations. Called on window moves and size changes.
    open func restartAnimations() {}

    public override func layout() {
        super.layout()
        guard bounds.size != lastSize else { return }
        lastSize = bounds.size
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layoutHostedLayers()
        CATransaction.commit()
        restartAnimations()
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        applyBackingScale()
        restartAnimations()
    }

    public override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        applyBackingScale()
    }

    private func applyBackingScale() {
        guard let layer else { return }
        let scale = window?.backingScaleFactor ?? 2
        func apply(_ target: CALayer) {
            target.contentsScale = scale
            target.sublayers?.forEach(apply)
        }
        apply(layer)
    }

    /// Time offset that keeps every instance in phase, from the reference date.
    public static func phaseTimeOffset(speed: Double, phase: Double, period: Double, referenceTime: Double = Date.timeIntervalSinceReferenceDate) -> Double {
        var value = (speed * referenceTime + phase).truncatingRemainder(dividingBy: period)
        if value < 0 { value += period }
        return value / speed
    }
}

/// Pure values of the phase loops, separated so that they can be tested without a view.
public enum AmbientLoopValues {
    /// Rest heights of the four bars.
    public static let barHeights: [CGFloat] = [7, 12, 9, 11]
    public static let barWidth: CGFloat = 2.5
    public static let barPitch: CGFloat = 5
    public static let barsWidth: CGFloat = 17.5
    public static let barSamples = 36

    /// Speed of the bar wave: 7 when energetic, 4.2 otherwise.
    public static func barSpeed(isEnergetic: Bool) -> Double { isEnergetic ? 7 : 4.2 }

    /// Height sample: `|sin(t * π)| * 8 + 5`.
    public static func barHeight(sample index: Int, of count: Int = barSamples) -> CGFloat {
        CGFloat(abs(sin(Double(index) / Double(count) * .pi)) * 8 + 5)
    }

    public static let dotCount = 3
    public static let dotSize: CGFloat = 4.5
    public static let dotPitch: CGFloat = 8
    public static let dotsWidth: CGFloat = 20.5
    public static let dotSpeed = 3.4
    public static let dotSamples = 48
    public static let staticDotOpacity: Float = 0.7

    /// Opacity sample: `(sin(2π t) * .5 + .5) * .65 + .35`.
    public static func dotOpacity(sample index: Int, of count: Int = dotSamples) -> Float {
        Float((sin(Double(index) / Double(count) * 2 * .pi) * 0.5 + 0.5) * 0.65 + 0.35)
    }
}

/// Four bars whose heights ride a sine in phase across instances.
public final class HomeSpacePhaseBarsHostView: HomeSpaceLoopingLayerHostView {
    public private(set) var barLayers: [CALayer] = []
    public private(set) var isEnergetic = false
    public private(set) var isStatic = false
    private var configured = false

    public override init(frame: NSRect) {
        super.init(frame: frame)
        for _ in 0..<AmbientLoopValues.barHeights.count {
            let bar = CALayer()
            bar.cornerRadius = 1.25
            layer?.addSublayer(bar)
            barLayers.append(bar)
        }
    }

    public func configure(color: CGColor, isEnergetic: Bool, isStatic: Bool) {
        for bar in barLayers { bar.backgroundColor = color }
        guard !configured || isEnergetic != self.isEnergetic || isStatic != self.isStatic else { return }
        configured = true
        self.isEnergetic = isEnergetic
        self.isStatic = isStatic
        restartAnimations()
    }

    public override func layoutHostedLayers() {
        let inset = (bounds.width - AmbientLoopValues.barsWidth) / 2
        for (index, bar) in barLayers.enumerated() {
            bar.bounds = CGRect(x: 0, y: 0, width: AmbientLoopValues.barWidth, height: AmbientLoopValues.barHeights[index])
            bar.position = CGPoint(x: inset + 1.25 + CGFloat(index) * AmbientLoopValues.barPitch, y: bounds.midY)
        }
    }

    public override func restartAnimations() {
        let speed = AmbientLoopValues.barSpeed(isEnergetic: isEnergetic)
        for (index, bar) in barLayers.enumerated() {
            bar.removeAllAnimations()
            guard !isStatic, window != nil else { continue }
            let count = AmbientLoopValues.barSamples
            let animation = CAKeyframeAnimation(keyPath: "bounds.size.height")
            animation.values = (0...count).map { AmbientLoopValues.barHeight(sample: $0, of: count) }
            animation.keyTimes = (0...count).map { NSNumber(value: Double($0) / Double(count)) }
            animation.calculationMode = .linear
            animation.duration = .pi / speed
            animation.repeatCount = .infinity
            animation.isRemovedOnCompletion = false
            animation.timeOffset = Self.phaseTimeOffset(speed: speed, phase: Double(index) * 0.9, period: .pi)
            bar.add(animation, forKey: "phaseBars")
        }
    }
}

/// Three dots pulsing in phase across instances.
public final class HomeSpacePhaseDotsHostView: HomeSpaceLoopingLayerHostView {
    public private(set) var dotLayers: [CALayer] = []
    public private(set) var isStatic = false
    private var configured = false

    public override init(frame: NSRect) {
        super.init(frame: frame)
        for _ in 0..<AmbientLoopValues.dotCount {
            let dot = CALayer()
            dot.bounds = CGRect(x: 0, y: 0, width: AmbientLoopValues.dotSize, height: AmbientLoopValues.dotSize)
            dot.cornerRadius = 2.25
            layer?.addSublayer(dot)
            dotLayers.append(dot)
        }
    }

    public func configure(color: CGColor, isStatic: Bool) {
        for dot in dotLayers { dot.backgroundColor = color }
        guard !configured || isStatic != self.isStatic else { return }
        configured = true
        self.isStatic = isStatic
        restartAnimations()
    }

    public override func layoutHostedLayers() {
        let inset = (bounds.width - AmbientLoopValues.dotsWidth) / 2
        for (index, dot) in dotLayers.enumerated() {
            dot.position = CGPoint(x: inset + 2.25 + CGFloat(index) * AmbientLoopValues.dotPitch, y: bounds.midY)
        }
    }

    public override func restartAnimations() {
        let period = Double.pi * 2
        for (index, dot) in dotLayers.enumerated() {
            dot.removeAllAnimations()
            dot.opacity = AmbientLoopValues.staticDotOpacity
            guard !isStatic, window != nil else { continue }
            let count = AmbientLoopValues.dotSamples
            let animation = CAKeyframeAnimation(keyPath: "opacity")
            animation.values = (0...count).map { AmbientLoopValues.dotOpacity(sample: $0, of: count) }
            animation.keyTimes = (0...count).map { NSNumber(value: Double($0) / Double(count)) }
            animation.calculationMode = .linear
            animation.duration = period / AmbientLoopValues.dotSpeed
            animation.repeatCount = .infinity
            animation.isRemovedOnCompletion = false
            animation.timeOffset = Self.phaseTimeOffset(speed: AmbientLoopValues.dotSpeed, phase: Double(index) * -0.8, period: period)
            dot.add(animation, forKey: "phaseDots")
        }
    }
}

/// A highlight sliding across a gradient.
public final class HomeSpaceShimmerSweepHostView: HomeSpaceLoopingLayerHostView {
    public let gradientLayer = CAGradientLayer()
    public private(set) var isStatic = false
    private var configured = false

    public static let sweepDuration: CFTimeInterval = 1.4
    public static let restStart = CGPoint(x: -1, y: 0.5)
    public static let restEnd = CGPoint(x: -0.3, y: 0.5)
    public static let travelStart = CGPoint(x: 1.3, y: 0.5)
    public static let travelEnd = CGPoint(x: 2, y: 0.5)

    public override init(frame: NSRect) {
        super.init(frame: frame)
        layer?.masksToBounds = true
        layer?.cornerCurve = .continuous
        gradientLayer.startPoint = Self.restStart
        gradientLayer.endPoint = Self.restEnd
        layer?.addSublayer(gradientLayer)
    }

    public func configure(colors: [CGColor], cornerRadius: CGFloat, isStatic: Bool) {
        gradientLayer.colors = colors
        layer?.cornerRadius = cornerRadius
        guard !configured || isStatic != self.isStatic else { return }
        configured = true
        self.isStatic = isStatic
        restartAnimations()
    }

    public override func layoutHostedLayers() {
        gradientLayer.frame = bounds
    }

    public override func restartAnimations() {
        gradientLayer.removeAllAnimations()
        guard !isStatic, window != nil, bounds.width > 0 else { return }
        let start = CABasicAnimation(keyPath: "startPoint")
        start.fromValue = NSValue(point: Self.restStart)
        start.toValue = NSValue(point: Self.travelStart)
        let end = CABasicAnimation(keyPath: "endPoint")
        end.fromValue = NSValue(point: Self.restEnd)
        end.toValue = NSValue(point: Self.travelEnd)
        let group = CAAnimationGroup()
        group.animations = [start, end]
        group.duration = Self.sweepDuration
        group.timingFunction = CAMediaTimingFunction(name: .linear)
        group.repeatCount = .infinity
        group.isRemovedOnCompletion = false
        gradientLayer.add(group, forKey: "sweep")
    }
}

// MARK: SwiftUI wrappers

public struct HomeSpaceLayerPhaseBarsView: NSViewRepresentable {
    public var color: Color
    public var isEnergetic: Bool
    public var isStatic: Bool

    public init(color: Color, isEnergetic: Bool = false, isStatic: Bool = false) {
        self.color = color
        self.isEnergetic = isEnergetic
        self.isStatic = isStatic
    }

    public func makeNSView(context: Context) -> HomeSpacePhaseBarsHostView { HomeSpacePhaseBarsHostView(frame: .zero) }

    public func updateNSView(_ view: HomeSpacePhaseBarsHostView, context: Context) {
        view.configure(color: color.resolvedCGColor(in: context.environment), isEnergetic: isEnergetic, isStatic: isStatic)
    }
}

public struct HomeSpaceLayerPhaseDotsView: NSViewRepresentable {
    public var color: Color
    public var isStatic: Bool

    public init(color: Color, isStatic: Bool = false) {
        self.color = color
        self.isStatic = isStatic
    }

    public func makeNSView(context: Context) -> HomeSpacePhaseDotsHostView { HomeSpacePhaseDotsHostView(frame: .zero) }

    public func updateNSView(_ view: HomeSpacePhaseDotsHostView, context: Context) {
        view.configure(color: color.resolvedCGColor(in: context.environment), isStatic: isStatic)
    }
}

public struct HomeSpaceLayerShimmerSweepView: NSViewRepresentable {
    public var base: Color
    public var highlight: Color
    public var cornerRadius: CGFloat
    public var isStatic: Bool

    public init(base: Color, highlight: Color, cornerRadius: CGFloat, isStatic: Bool = false) {
        self.base = base
        self.highlight = highlight
        self.cornerRadius = cornerRadius
        self.isStatic = isStatic
    }

    public func makeNSView(context: Context) -> HomeSpaceShimmerSweepHostView { HomeSpaceShimmerSweepHostView(frame: .zero) }

    public func updateNSView(_ view: HomeSpaceShimmerSweepHostView, context: Context) {
        let baseColor = base.resolvedCGColor(in: context.environment)
        let highlightColor = highlight.resolvedCGColor(in: context.environment)
        view.configure(colors: [baseColor, highlightColor, baseColor], cornerRadius: cornerRadius, isStatic: isStatic)
    }
}

extension Color {
    func resolvedCGColor(in environment: EnvironmentValues) -> CGColor {
        let resolved = resolve(in: environment)
        return CGColor(srgbRed: CGFloat(resolved.red), green: CGFloat(resolved.green), blue: CGFloat(resolved.blue), alpha: CGFloat(resolved.opacity))
    }
}
