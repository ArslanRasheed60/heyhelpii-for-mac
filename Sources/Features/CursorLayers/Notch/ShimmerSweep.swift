import AppKit
import QuartzCore
import SwiftUI

/// The white sweep across notch surfaces.
public final class ShimmerSweepLayers {
    public static let key = "coreAnimationShimmerSweep.position"
    public static let widthFactor: CGFloat = 1.5

    public let root: CALayer
    public let gradient = CAGradientLayer()
    public private(set) var sweptBoundsSize = CGSize.zero
    public var sweepDurationSeconds: Double
    public var peakWhiteOpacity: CGFloat {
        didSet { applyColors() }
    }

    public init(root: CALayer = CALayer(), peakWhiteOpacity: CGFloat, sweepDurationSeconds: Double) {
        self.root = root
        self.peakWhiteOpacity = peakWhiteOpacity
        self.sweepDurationSeconds = sweepDurationSeconds
        root.masksToBounds = true
        gradient.startPoint = CGPoint(x: 0, y: 0.5)
        gradient.endPoint = CGPoint(x: 1, y: 0.5)
        root.addSublayer(gradient)
        applyColors()
    }

    private func applyColors() {
        gradient.colors = [
            CGColor(gray: 1, alpha: 0), CGColor(gray: 1, alpha: peakWhiteOpacity), CGColor(gray: 1, alpha: 0),
        ]
    }

    /// Restarts on a size change, and when moved into a window without the animation.
    public func update(bounds: CGRect, force: Bool = false) {
        let changed = bounds.size != sweptBoundsSize
        guard changed || force || gradient.animation(forKey: Self.key) == nil else { return }
        sweptBoundsSize = bounds.size
        let width = bounds.width
        let start = bounds.midX - Self.widthFactor * width
        LayerTransaction.withoutActions {
            gradient.bounds = CGRect(x: 0, y: 0, width: Self.widthFactor * width, height: bounds.height)
            gradient.position = CGPoint(x: start, y: bounds.midY)
        }
        gradient.removeAnimation(forKey: Self.key)
        let sweep = LayerAnimations.basic(
            keyPath: "position.x", from: start, to: bounds.midX + Self.widthFactor * width,
            duration: sweepDurationSeconds, timing: .easeInEaseOut)
        sweep.repeatCount = .infinity
        sweep.isRemovedOnCompletion = false
        gradient.add(sweep, forKey: Self.key)
    }
}

public final class CoreAnimationShimmerSweepView: NSView {
    public private(set) var shimmer: ShimmerSweepLayers!

    public init(peakWhiteOpacity: CGFloat, sweepDurationSeconds: Double) {
        super.init(frame: .zero)
        wantsLayer = true
        shimmer = ShimmerSweepLayers(
            root: layer ?? CALayer(), peakWhiteOpacity: peakWhiteOpacity, sweepDurationSeconds: sweepDurationSeconds)
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    public override func layout() {
        super.layout()
        shimmer.update(bounds: bounds)
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil { shimmer.update(bounds: bounds) }
    }

    public override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

public struct CoreAnimationShimmerSweep: NSViewRepresentable {
    public var peakWhiteOpacity: CGFloat
    public var sweepDurationSeconds: Double

    public init(peakWhiteOpacity: CGFloat, sweepDurationSeconds: Double) {
        self.peakWhiteOpacity = peakWhiteOpacity
        self.sweepDurationSeconds = sweepDurationSeconds
    }

    public func makeNSView(context: Context) -> CoreAnimationShimmerSweepView {
        CoreAnimationShimmerSweepView(peakWhiteOpacity: peakWhiteOpacity, sweepDurationSeconds: sweepDurationSeconds)
    }

    public func updateNSView(_ view: CoreAnimationShimmerSweepView, context: Context) {
        view.shimmer.peakWhiteOpacity = peakWhiteOpacity
        if view.shimmer.sweepDurationSeconds != sweepDurationSeconds {
            view.shimmer.sweepDurationSeconds = sweepDurationSeconds
            view.shimmer.update(bounds: view.bounds, force: true)
        }
    }
}
