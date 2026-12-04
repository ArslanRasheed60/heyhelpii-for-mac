import AppKit
import CursorMotionKit
import QuartzCore
import SwiftUI

/// The breathing ring around a guided target.
public final class GuidedTargetPulseLayers {
    public static let breatheKey = "guidedTargetPulse.breathe"

    public let glowContainer: CALayer
    public let ring = CAShapeLayer()

    private var isPulsing = false

    public init(glowContainer: CALayer = CALayer()) {
        self.glowContainer = glowContainer
        PieceGlow.configure(glowContainer, opacity: 0, radius: 0)
        ring.fillColor = nil
        ring.lineWidth = GuidedTargetGeometry.pulseLineWidth
        ring.opacity = 0
        glowContainer.addSublayer(ring)
    }

    public func update(
        bounds: CGRect, ringSize: CGSize, cornerRadius: CGFloat, cornerStyle: RoundedCornerStyle,
        isControlOutline: Bool, tint: OverlayCursorColorChoice, visibility: CGFloat, isPulsing pulsing: Bool,
        pulseBeganAtMediaTime: Double
    ) {
        LayerTransaction.withoutActions {
            glowContainer.frame = bounds
            glowContainer.opacity = Float(min(visibility, 1))
            ring.bounds = CGRect(origin: .zero, size: ringSize)
            ring.position = CGPoint(x: bounds.midX, y: bounds.midY)
            ring.path = RoundedRectangle(cornerRadius: cornerRadius, style: cornerStyle)
                .path(in: CGRect(origin: .zero, size: ringSize)).cgPath
            ring.strokeColor = tint.cgColor
        }
        guard pulsing != isPulsing || (pulsing && ring.animation(forKey: Self.breatheKey) == nil) else { return }
        isPulsing = pulsing
        ring.removeAnimation(forKey: Self.breatheKey)
        guard pulsing else {
            LayerTransaction.withoutActions {
                ring.opacity = 0
                ring.transform = CATransform3DIdentity
            }
            return
        }
        ring.add(
            Self.breathe(ringSize: ringSize, isControlOutline: isControlOutline, beginTime: pulseBeganAtMediaTime),
            forKey: Self.breatheKey)
    }

    static func breathe(ringSize: CGSize, isControlOutline: Bool, beginTime: Double) -> CAAnimationGroup {
        let scales = GuidedTargetGeometry.pulseScales(ringSize: ringSize, isControlOutline: isControlOutline)
        let group = CAAnimationGroup()
        group.animations = [
            LayerAnimations.basic(
                keyPath: "opacity", from: GuidedTargetGeometry.pulseOpacityFrom, to: GuidedTargetGeometry.pulseOpacityTo,
                duration: GuidedTargetGeometry.pulseDuration),
            LayerAnimations.basic(
                keyPath: "transform.scale.x", from: 1, to: Double(scales.x), duration: GuidedTargetGeometry.pulseDuration),
            LayerAnimations.basic(
                keyPath: "transform.scale.y", from: 1, to: Double(scales.y), duration: GuidedTargetGeometry.pulseDuration),
        ]
        group.duration = GuidedTargetGeometry.pulseDuration
        group.autoreverses = true
        group.repeatCount = .infinity
        group.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        group.fillMode = .backwards
        group.isRemovedOnCompletion = false
        group.beginTime = beginTime
        return group
    }
}

final class GuidedTargetPulseView: CursorVoicePieceView {
    let pulse: GuidedTargetPulseLayers
    /// The latest inputs, reapplied when layout gives the view its real bounds.
    var apply: ((CGRect) -> Void)?

    init() {
        let glow = CALayer()
        pulse = GuidedTargetPulseLayers(glowContainer: glow)
        super.init(frame: .zero, glowContainer: glow)
    }

    override func layout() {
        super.layout()
        apply?(bounds)
    }
}

struct GuidedTargetPulse: NSViewRepresentable {
    var ringSize: CGSize
    var cornerRadius: CGFloat
    var cornerStyle: RoundedCornerStyle
    var isControlOutline: Bool
    var tint: OverlayCursorColorChoice
    var visibility: CGFloat
    var isPulsing: Bool
    var pulseBeganAtMediaTime: Double

    func makeNSView(context: Context) -> GuidedTargetPulseView { GuidedTargetPulseView() }

    func updateNSView(_ view: GuidedTargetPulseView, context: Context) {
        view.apply = { [weak view] bounds in
            view?.pulse.update(
                bounds: bounds, ringSize: ringSize, cornerRadius: cornerRadius, cornerStyle: cornerStyle,
                isControlOutline: isControlOutline, tint: tint, visibility: visibility, isPulsing: isPulsing,
                pulseBeganAtMediaTime: pulseBeganAtMediaTime)
        }
        view.apply?(view.bounds)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: GuidedTargetPulseView, context: Context) -> CGSize? {
        GuidedTargetGeometry.pulseFrameSize(ringSize: ringSize)
    }
}
