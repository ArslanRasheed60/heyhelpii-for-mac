import AppKit
import QuartzCore
import SwiftUI

/// Only the kinds something calls are built.
public struct RenderServerMotionTrack: Hashable, Sendable {
    public enum Kind: Hashable, Sendable {
        case translation(x: CGFloat, y: CGFloat)
        case rotationOscillation(degrees: CGFloat)
        case opacity(minimum: Double, maximum: Double)
    }

    public var kind: Kind
    public var period: Double
    public var phase: Double

    public static func translation(y: CGFloat, period: Double, phase: Double = 0) -> Self {
        Self(kind: .translation(x: 0, y: y), period: period, phase: phase)
    }

    public static func rotationOscillation(degrees: CGFloat, period: Double, phase: Double = 0) -> Self {
        Self(kind: .rotationOscillation(degrees: degrees), period: period, phase: phase)
    }

    public static func opacity(_ minimum: Double, _ maximum: Double, period: Double, phase: Double = 0) -> Self {
        Self(kind: .opacity(minimum: minimum, maximum: maximum), period: period, phase: phase)
    }

    /// `timeOffset = period × (phase mod 1)`, no `beginTime`.
    public var timeOffset: Double { period * phase.truncatingRemainder(dividingBy: 1) }

    /// `s = sin(2π·k/48)`, `k = 0…48`.
    public static let sineTable: [Double] = (0...48).map { sin(2 * .pi * Double($0) / 48) }
    public static let keyTimes: [NSNumber] = (0...48).map { NSNumber(value: Double($0) / 48) }

    public static func opacityValue(minimum: Double, maximum: Double, s: Double) -> Double {
        (minimum + maximum) / 2 + s * (maximum - minimum) / 2
    }
}

/// The loop consumers NotchUI owns.
public enum NotchMotionConsumers {
    public static let computerMarkAttention = RenderServerMotionTrack.opacity(0, 1, period: 1.8)
    public static let introSkillPing = RenderServerMotionTrack.translation(y: 3, period: 3.5, phase: 0.75)
    public static let introSkillPingSize = CGSize(width: 140, height: 140)

    public static func morningFloating(duration: Double) -> [RenderServerMotionTrack] {
        [.rotationOscillation(degrees: 1, period: 2 * duration, phase: 0.75),
         .translation(y: 1.5, period: 2 * duration, phase: 0.25)]
    }
}

/// Sine-driven transform and opacity loop in the render server, over hosted SwiftUI content.
public struct RenderServerLoop<Content: View>: NSViewRepresentable {
    public var size: CGSize
    public var tracks: [RenderServerMotionTrack]
    public var isStatic: Bool
    private let content: Content

    public init(size: CGSize, tracks: [RenderServerMotionTrack], isStatic: Bool, @ViewBuilder content: () -> Content) {
        self.size = size
        self.tracks = tracks
        self.isStatic = isStatic
        self.content = content()
    }

    public func makeNSView(context: Context) -> RenderServerLoopHostView {
        let view = RenderServerLoopHostView(frame: CGRect(origin: .zero, size: size))
        view.tracks = tracks
        view.isStatic = isStatic
        view.hostingView.rootView = AnyView(content.environment(\.self, context.environment))
        return view
    }

    public func updateNSView(_ view: RenderServerLoopHostView, context: Context) {
        view.hostingView.rootView = AnyView(content.environment(\.self, context.environment))
        if view.tracks != tracks || view.isStatic != isStatic {
            view.tracks = tracks
            view.isStatic = isStatic
            view.reinstall()
        } else {
            view.ensure()
        }
    }

    public func sizeThatFits(_ proposal: ProposedViewSize, nsView: RenderServerLoopHostView, context: Context) -> CGSize? { size }
}

/// No `hitTest` override: hosted content still takes clicks (motion-primitives R1).
public final class RenderServerLoopHostView: NSView {
    public let hostingView = NSHostingView(rootView: AnyView(EmptyView()))
    public var tracks: [RenderServerMotionTrack] = []
    public var isStatic = false
    public private(set) var installedAnimationKeys: [String] = []
    private var animatedBoundsSize = CGSize.zero

    public override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = false
        hostingView.sizingOptions = []
        hostingView.frame = bounds
        hostingView.autoresizingMask = [.width, .height]
        hostingView.wantsLayer = true
        addSubview(hostingView)
    }

    public required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    public override func layout() {
        super.layout()
        hostingView.frame = bounds
        if bounds.size != animatedBoundsSize { reinstall() } else { ensure() }
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        ensure()
    }

    func ensure() {
        guard window != nil, !isStatic, !tracks.isEmpty, let layer = hostingView.layer else { return }
        if installedAnimationKeys.isEmpty || installedAnimationKeys.contains(where: { layer.animation(forKey: $0) == nil }) {
            reinstall()
        }
    }

    /// `force` exists so tests can read animations without a window.
    func reinstall(force: Bool = false) {
        guard let layer = hostingView.layer else { return }
        installedAnimationKeys.forEach(layer.removeAnimation(forKey:))
        installedAnimationKeys = []
        animatedBoundsSize = bounds.size
        guard !isStatic, force || window != nil, bounds.width > 0, bounds.height > 0 else { return }

        let anchor = layer.anchorPoint
        let pivot = CGPoint(x: (0.5 - anchor.x) * bounds.width, y: (0.5 - anchor.y) * bounds.height)
        let sign: CGFloat = (layer.superlayer?.contentsAreFlipped() ?? false) ? 1 : -1
        for (index, track) in tracks.enumerated() {
            let key = "renderServerLoop.\(index)"
            let animation = CAKeyframeAnimation()
            switch track.kind {
            case .translation(let x, let y):
                animation.keyPath = "transform"
                animation.isAdditive = true
                animation.values = RenderServerMotionTrack.sineTable.map { s in
                    NSValue(caTransform3D: CATransform3DMakeTranslation(x * s, y * s * sign, 0))
                }
            case .rotationOscillation(let degrees):
                animation.keyPath = "transform"
                animation.isAdditive = true
                animation.values = RenderServerMotionTrack.sineTable.map { s in
                    var t = CATransform3DMakeTranslation(pivot.x, pivot.y, 0)
                    t = CATransform3DRotate(t, degrees * s * .pi / 180 * sign, 0, 0, 1)
                    return NSValue(caTransform3D: CATransform3DTranslate(t, -pivot.x, -pivot.y, 0))
                }
            case .opacity(let minimum, let maximum):
                animation.keyPath = "opacity"
                animation.values = RenderServerMotionTrack.sineTable.map {
                    RenderServerMotionTrack.opacityValue(minimum: minimum, maximum: maximum, s: $0)
                }
            }
            animation.keyTimes = RenderServerMotionTrack.keyTimes
            animation.calculationMode = .linear
            animation.duration = track.period
            animation.repeatCount = .infinity
            animation.isRemovedOnCompletion = false
            animation.timeOffset = track.timeOffset
            layer.add(animation, forKey: key)
            installedAnimationKeys.append(key)
        }
    }
}
