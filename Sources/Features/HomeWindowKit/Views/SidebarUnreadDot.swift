import AppKit
import HelpiiDesign
import QuartzCore
import SwiftUI

struct HomeSpaceSidebarUnreadDot: View {
    var state: HomeSpaceSidebarUnreadDotState
    var diameter: CGFloat = HomeSpacePulsingDotMotion.sidebarDiameter

    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion

    var body: some View {
        Group {
            switch state.fill {
            case .breathing:
                HomeSpacePulsingDotView(isStatic: systemReduceMotion, diameter: diameter)
            case .red:
                Circle().fill(Color.red)
            case .blue:
                Circle().fill(HomeSpaceWindowTheme.Token.link.color)
            }
        }
        .frame(width: diameter, height: diameter)
        .accessibilityLabel(state.accessibilityLabel)
    }
}

/// `HomeSpacePulsingDotView { isStatic, diameter }`, an AppKit layer so the pulse costs no SwiftUI updates.
struct HomeSpacePulsingDotView: NSViewRepresentable {
    var isStatic: Bool
    var diameter: CGFloat

    func makeNSView(context: Context) -> DotView {
        let view = DotView(diameter: diameter)
        view.isStatic = isStatic
        return view
    }

    func updateNSView(_ view: DotView, context: Context) {
        view.isStatic = isStatic
        view.resumeIfNeeded()
    }

    final class DotView: NSView {
        static let dotColor = HomeSpaceDynamicToken(light: HomeSpaceWindowTheme.Token.primaryText.light, dark: .white)

        let dotLayer = CALayer()
        let diameter: CGFloat

        /// A change re-applies the animation.
        var isStatic = false {
            didSet { if isStatic != oldValue { applyAnimation() } }
        }

        init(diameter: CGFloat) {
            self.diameter = diameter
            super.init(frame: NSRect(x: 0, y: 0, width: diameter, height: diameter))
            wantsLayer = true
            layer?.backgroundColor = CGColor.clear
            dotLayer.cornerRadius = diameter / 2
            dotLayer.bounds = CGRect(x: 0, y: 0, width: diameter, height: diameter)
            applyColor()
            layer?.addSublayer(dotLayer)
            applyAnimation()
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

        override var intrinsicContentSize: NSSize { NSSize(width: diameter, height: diameter) }

        override func layout() {
            super.layout()
            dotLayer.position = CGPoint(x: bounds.midX, y: bounds.midY)
        }

        /// A layer loses its animations off-window, so the pulse starts again on return.
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            resumeIfNeeded()
        }

        override func viewDidChangeEffectiveAppearance() {
            super.viewDidChangeEffectiveAppearance()
            applyColor()
        }

        func resumeIfNeeded() {
            guard window != nil, !isStatic, dotLayer.animation(forKey: HomeSpacePulsingDotMotion.animationKey) == nil else { return }
            applyAnimation()
        }

        private func applyColor() {
            dotLayer.backgroundColor = Self.dotColor.cgColor(in: effectiveAppearance)
        }

        func applyAnimation() {
            dotLayer.removeAllAnimations()
            guard !isStatic else {
                dotLayer.opacity = HomeSpacePulsingDotMotion.staticOpacity
                return
            }
            dotLayer.opacity = HomeSpacePulsingDotMotion.breathingRestOpacity
            dotLayer.add(Self.breathe(), forKey: HomeSpacePulsingDotMotion.animationKey)
        }

        static func breathe() -> CAKeyframeAnimation {
            let animation = CAKeyframeAnimation(keyPath: HomeSpacePulsingDotMotion.keyPath)
            animation.values = HomeSpacePulsingDotMotion.values
            animation.keyTimes = HomeSpacePulsingDotMotion.keyTimes.map { NSNumber(value: $0) }
            animation.duration = HomeSpacePulsingDotMotion.duration
            animation.repeatCount = .infinity
            animation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            animation.isRemovedOnCompletion = false
            return animation
        }
    }
}
