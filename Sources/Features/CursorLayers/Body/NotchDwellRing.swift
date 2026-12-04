import AppKit
import CursorMotionKit
import QuartzCore
import SwiftUI

/// `CompanionManager.NotchHoverDwellState`, as the ring reads it.
public struct NotchHoverDwellVisual: Sendable, Equatable {
    /// In the scheduler's clock.
    public var startedAt: Double
    public var duration: Double
    public var visibility: Double

    public init(startedAt: Double, duration: Double, visibility: Double = 1) {
        self.startedAt = startedAt
        self.duration = duration
        self.visibility = visibility
    }
}

/// The 16 × 16 ring that replaces the triangle while hovering the notch.
public final class NotchDwellRingLayers {
    public static let side: CGFloat = 16
    public static let lineWidth: CGFloat = 2.5
    public static let trackAlpha: CGFloat = 0.22
    public static let fillKey = "notchDwellRing.fill"
    public static let minimumDuration = 0.01

    public let glowContainer: CALayer
    public let track = CAShapeLayer()
    public let fill = CAShapeLayer()

    private let scheduler: any CursorScheduling
    private var shownDwell: NotchHoverDwellVisual?

    public init(glowContainer: CALayer = CALayer(), scheduler: any CursorScheduling) {
        self.glowContainer = glowContainer
        self.scheduler = scheduler
        PieceGlow.configure(glowContainer, opacity: 0, radius: 0)
        for layer in [track, fill] {
            layer.fillColor = nil
            layer.lineWidth = Self.lineWidth
            layer.lineCap = .round
            glowContainer.addSublayer(layer)
        }
        fill.strokeEnd = 0
    }

    /// Frames centred at `mid − 8`.
    public func layout(bounds: CGRect, isYDown: Bool) {
        let frame = CGRect(
            x: bounds.midX - Self.side / 2, y: bounds.midY - Self.side / 2, width: Self.side, height: Self.side)
        LayerTransaction.withoutActions {
            glowContainer.frame = bounds
            track.frame = frame
            fill.frame = frame
            let path = Self.arcPath(isYDown: isYDown)
            track.path = path
            fill.path = path
        }
    }

    static func arcPath(isYDown: Bool) -> CGPath {
        let path = CGMutablePath()
        let centre = CGPoint(x: side / 2, y: side / 2)
        let radius = side / 2 - CursorProvisional.dwellRingRadiusInset
        let top = isYDown ? -CGFloat.pi / 2 : CGFloat.pi / 2
        path.addArc(
            center: centre, radius: radius, startAngle: top, endAngle: top + (isYDown ? 2 : -2) * .pi,
            clockwise: !isYDown)
        return path
    }

    public func update(dwell: NotchHoverDwellVisual, tint: OverlayCursorColorChoice) {
        LayerTransaction.withoutActions {
            track.strokeColor = tint.nsColor.withAlphaComponent(CGFloat(dwell.visibility) * Self.trackAlpha).cgColor
            fill.strokeColor = tint.cgColor
        }
        guard dwell.startedAt != shownDwell?.startedAt || dwell.duration != shownDwell?.duration else { return }
        shownDwell = dwell
        startFill(dwell)
    }

    /// Back-dated by the time since the dwell began, so a late view is correct.
    private func startFill(_ dwell: NotchHoverDwellVisual) {
        fill.removeAnimation(forKey: Self.fillKey)
        let elapsed = max(0, scheduler.now - dwell.startedAt)
        LayerTransaction.withoutActions { fill.strokeEnd = 1 }
        let animation = LayerAnimations.basic(
            keyPath: "strokeEnd", from: 0, to: 1, duration: max(Self.minimumDuration, dwell.duration), timing: .linear,
            beginTime: fill.convertTime(scheduler.now, from: nil) - elapsed)
        animation.fillMode = .backwards
        fill.add(animation, forKey: Self.fillKey)
    }
}

public final class NotchDwellRingView: CursorVoicePieceView {
    public let ring: NotchDwellRingLayers

    public init(scheduler: any CursorScheduling) {
        let glow = CALayer()
        ring = NotchDwellRingLayers(glowContainer: glow, scheduler: scheduler)
        let side = NotchDwellRingLayers.side
        super.init(frame: NSRect(x: 0, y: 0, width: side, height: side), glowContainer: glow)
    }

    public override func layout() {
        super.layout()
        ring.layout(bounds: bounds, isYDown: isYDown)
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        ring.layout(bounds: bounds, isYDown: isYDown)
    }
}

/// Framed 16 × 16.
struct NotchDwellRing: NSViewRepresentable {
    var dwell: NotchHoverDwellVisual
    var tint: OverlayCursorColorChoice
    var scheduler: any CursorScheduling

    func makeNSView(context: Context) -> NotchDwellRingView { NotchDwellRingView(scheduler: scheduler) }

    func updateNSView(_ view: NotchDwellRingView, context: Context) {
        view.ring.update(dwell: dwell, tint: tint)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NotchDwellRingView, context: Context) -> CGSize? {
        CGSize(width: NotchDwellRingLayers.side, height: NotchDwellRingLayers.side)
    }
}
