import AppKit
import QuartzCore
import SwiftUI

/// `HomeSpaceTypingIndicatorBubble`: three rippling dots on a grey capsule with a two-circle tail at its bottom left,
/// labelled Working.
public struct HomeSpaceTypingBubble: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init() {}

    public var body: some View {
        HomeSpaceTypingDotsView(isStatic: reduceMotion)
            .frame(width: 34, height: 8)
            .padding(.horizontal, 13)
            .frame(height: 30)
            .background(Capsule().fill(HomeSpaceWindowTheme.receivedBubble))
            // The tail, two circles over the capsule's bottom-left corner.
            .overlay(alignment: .bottomLeading) {
                Circle().fill(HomeSpaceWindowTheme.receivedBubble).frame(width: 10, height: 10).offset(x: -2, y: 2)
            }
            .overlay(alignment: .bottomLeading) {
                Circle().fill(HomeSpaceWindowTheme.receivedBubble).frame(width: 5, height: 5).offset(x: -7, y: 8)
            }
            // Room for the tail on the leading and bottom edges.
            .padding(.leading, 8)
            .padding(.bottom, 8)
            .accessibilityLabel("Working")
    }
}

/// `HomeSpaceTypingDotsView { isStatic }`: three dots in AppKit layers.
public struct HomeSpaceTypingDotsView: NSViewRepresentable {
    public var isStatic: Bool

    public init(isStatic: Bool) { self.isStatic = isStatic }

    public func makeNSView(context: Context) -> TypingDotsLayerView { TypingDotsLayerView() }

    public func updateNSView(_ nsView: TypingDotsLayerView, context: Context) {
        nsView.isStatic = isStatic
    }
}

public final class TypingDotsLayerView: NSView {
    public static let dotCount = 3
    public static let dotDiameter: CGFloat = 8
    /// A dot's centre: `4 + 13 * index` from the leading edge, at mid height.
    public static let firstCentreX: CGFloat = 4
    public static let centreStep: CGFloat = 13
    public static let baseOpacity: Float = 0.38
    public static let peakOpacity: Float = 1
    public static let restScale = 0.86
    public static let peakScale = 1.08
    public static let period: CFTimeInterval = 1.1
    /// Each dot starts a sixth of the period behind the one before it: `timeOffset = -period * index / 6`.
    public static let staggerDivisor: Double = 6
    /// With motion reduced the dots stand still, the middle one brighter.
    public static let staticMiddleOpacity: Float = 0.75
    public static let animationKey = "ripple"

    public var isStatic = false {
        didSet {
            if isStatic != oldValue { restart() }
        }
    }

    public private(set) var dots: [CALayer] = []

    override public init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = CGColor.clear
        for _ in 0..<Self.dotCount {
            let dot = CALayer()
            dot.cornerRadius = Self.dotDiameter / 2
            dot.bounds = CGRect(x: 0, y: 0, width: Self.dotDiameter, height: Self.dotDiameter)
            layer?.addSublayer(dot)
            dots.append(dot)
        }
        applyColor()
        restart()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override public func hitTest(_ point: NSPoint) -> NSView? { nil }

    public static func centreX(index: Int) -> CGFloat { firstCentreX + centreStep * CGFloat(index) }

    override public func layout() {
        super.layout()
        for (index, dot) in dots.enumerated() {
            dot.position = CGPoint(x: Self.centreX(index: index), y: bounds.midY)
        }
    }

    override public func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColor()
    }

    /// A layer loses its animations off-window, so the ripple starts again on return.
    override public func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil, !isStatic, dots.first?.animation(forKey: Self.animationKey) == nil else { return }
        restart()
    }

    /// `white 1 @0.72` dark, `white 0 @0.42` light.
    private func applyColor() {
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let color = isDark ? NSColor(white: 1, alpha: 0.72) : NSColor(white: 0, alpha: 0.42)
        dots.forEach { $0.backgroundColor = color.cgColor }
    }

    public func restart() {
        for (index, dot) in dots.enumerated() {
            dot.removeAllAnimations()
            if isStatic {
                dot.opacity = index == 1 ? Self.staticMiddleOpacity : Self.baseOpacity
                dot.transform = CATransform3DIdentity
            } else {
                dot.opacity = Self.baseOpacity
                dot.add(Self.rippleAnimation(index: index), forKey: Self.animationKey)
            }
        }
    }

    public static func rippleAnimation(index: Int) -> CAAnimationGroup {
        let opacity = CAKeyframeAnimation(keyPath: "opacity")
        opacity.values = [baseOpacity, peakOpacity, baseOpacity]
        opacity.keyTimes = [0, 0.5, 1]
        let scale = CAKeyframeAnimation(keyPath: "transform.scale")
        scale.values = [restScale, peakScale, restScale]
        scale.keyTimes = [0, 0.5, 1]
        let group = CAAnimationGroup()
        group.animations = [opacity, scale]
        group.duration = period
        group.repeatCount = .infinity
        group.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        group.timeOffset = -period * Double(index) / staggerDivisor
        group.isRemovedOnCompletion = false
        return group
    }
}
