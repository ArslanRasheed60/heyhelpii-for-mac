import AppKit
import NotchUI
import CursorLayers
import CursorMotionKit
import OnboardingKit
import PortraitsKit
import SwiftUI

public struct PermissionCoachPresentation: Equatable, Sendable {
    public var id: UUID
    public var kind: PermissionKind
    public var text: String
    public var showsBubble: Bool
    public var launchOrigin: CGPoint?
    public var neutralPoint: CGPoint?
    public var start: CGPoint
    public var target: CGPoint
    public var autoDismissAfter: TimeInterval?

    public init(
        id: UUID = UUID(), kind: PermissionKind, text: String? = nil, showsBubble: Bool = true, launchOrigin: CGPoint? = nil, neutralPoint: CGPoint? = nil, start: CGPoint,
        target: CGPoint, autoDismissAfter: TimeInterval? = nil
    ) {
        self.id = id
        self.kind = kind
        self.text = text ?? kind.coachLine
        self.showsBubble = showsBubble
        self.launchOrigin = launchOrigin
        self.neutralPoint = neutralPoint
        self.start = start
        self.target = target
        self.autoDismissAfter = autoDismissAfter
    }

    /// No bubble and no auto-dismiss. In the guide panel `p`: drag rows launch at (maxX − 72, maxY − 30) and start at
    /// (minX + 14 + 74, minY + 13 + 23); the toggle callout at (maxX − 52, midY + 2) and (minX + 14 + 36, midY). The
    /// neutral point is the start.
    public static func forGuide(kind: PermissionKind, style: PermissionGuideTracker.Style, panel p: CGRect, settingsFrame f: CGRect, boundary: PermissionGuideBoundary?) -> Self {
        let launch: CGPoint
        let start: CGPoint
        switch style {
        case .callout:
            launch = CGPoint(x: p.maxX - 52, y: p.midY + 2)
            start = CGPoint(x: p.minX + 14 + 36, y: p.midY)
        case .dragToAllow:
            launch = CGPoint(x: p.maxX - 72, y: p.maxY - 30)
            start = CGPoint(x: p.minX + 14 + 74, y: p.minY + 13 + 23)
        }
        return Self(
            kind: kind, showsBubble: false, launchOrigin: launch, neutralPoint: start, start: start,
            target: guideTarget(style: style, panel: p, settingsFrame: f, boundary: boundary))
    }

    public static func guideTarget(style: PermissionGuideTracker.Style, panel p: CGRect, settingsFrame f: CGRect, boundary: PermissionGuideBoundary?) -> CGPoint {
        if style == .dragToAllow, let boundary { return CGPoint(x: p.midX, y: f.maxY - boundary.dropTargetOffset) }
        if style == .callout { return CGPoint(x: p.minX + 14 + 104, y: min(f.maxY - 184, p.maxY + 170)) }
        return CGPoint(x: p.midX, y: min(f.maxY - 184, p.maxY + 208))
    }
}

extension CursorCoordinator {
    /// Cancels the prior dismiss task, makes a new id, and with `autoDismissAfter` dismisses only if still that id.
    /// Coach positions are global bottom-left points. The overlay on the screen holding `start` draws it, others stay
    /// as they are.
    public func presentPermissionCoach(_ presentation: PermissionCoachPresentation) {
        coachDismiss?.cancel()
        coachDismiss = nil
        coachPresentation = presentation
        showOverlayIfHidden()
        for controller in controllers {
            guard controller.machine.display.contains(global: presentation.start) else {
                controller.coach.cancel()
                continue
            }
            controller.coach.present(
                PermissionCoachController.Request(
                    text: presentation.text, showsBubble: presentation.showsBubble, start: controller.machine.display.local(fromGlobal: presentation.start),
                    target: controller.machine.display.local(fromGlobal: presentation.target)))
        }
        if let delay = presentation.autoDismissAfter {
            let id = presentation.id
            coachDismiss = schedulerForFeeders.after(delay) { [weak self] in
                guard self?.coachPresentation?.id == id else { return }
                self?.dismissPermissionCoach()
            }
        }
    }

    public func dismissPermissionCoach() {
        coachDismiss?.cancel()
        coachDismiss = nil
        coachPresentation = nil
        controllers.forEach { $0.coach.dismiss() }
    }

    /// Clear without the exit animation.
    public func clearPermissionCoach() {
        coachDismiss?.cancel()
        coachDismiss = nil
        coachPresentation = nil
        controllers.forEach { $0.coach.cancel() }
    }

    /// Fed when a skill is pinned or removed: `PowerUpWiggle` runs on the triangle.
    public func powerUpPulse(direction: PowerUpWiggle.Direction) {
        updateContent {
            $0.powerUpCelebrationPulseID += 1
            $0.powerUpCelebrationLastDirection = direction
        }
    }
}

/// The hover scheduler on the one `HelpiiPointerEventSource`, at 20 Hz with button changes.
@MainActor
final class SharedNotchPointerEvents: NotchPointerEventSource {
    private let source: PointerEventSource
    private var subscription: PointerEventSource.Subscription?

    init(source: PointerEventSource) { self.source = source }

    func start(minimumInterval: TimeInterval, handler: @escaping () -> Void) {
        subscription = source.subscribe(rateHz: 1 / minimumInterval, includesButtonChanges: true) { _ in handler() }
    }

    func stop() {
        subscription?.cancel()
        subscription = nil
    }
}
