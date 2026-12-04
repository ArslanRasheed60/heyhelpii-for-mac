import CursorMotionKit
import SwiftUI

/// What the overlay draws that the motion kit does not hold. The host fills this from its companion and onboarding state.
public struct CursorSurfaceContent: Sendable, Equatable {
    public var powerUpCelebrationPulseID = 0
    public var powerUpCelebrationLastDirection = PowerUpWiggle.Direction.added
    public var notchHoverDwell: NotchHoverDwellVisual?
    public var isOnboardingInterviewSendOffInProgress = false

    public var streamedCursorBubbleText = ""
    public var onboardingPromptText = ""
    public var onboardingPromptOpacity = 0.0
    public var welcomeBubbleOpacity = 0.0

    public var isOnboardingVideoShown = false
    public var onboardingVideoOpacity = 0.0
    public var onboardingVideoRemainingSeconds = 0.0
    public var showSkipOnboardingHint = false
    public var skipOnboardingHintText = ""
    public var skipOnboardingHintOpacity = 0.0

    public var guidedTarget: GuidedTargetVisual?
    public var annotationHighlight: AnnotationHighlightVisual?
    public var annotationShape: AnnotationShapeVisual?
    public var retainedAnnotationShapes: [AnnotationShapeVisual] = []
    /// The whole drawn-marks group's opacity. The host runs its fade on `.drawnVisualFadeDue`.
    public var annotationDrawnMarksOpacity = 1.0

    public init() {}
}

/// Views only the host can make. The player and the drawn annotation marks belong to other packages.
public struct CursorOverlaySlots {
    public var onboardingVideo: AnyView?
    public var drawnShapes: AnyView?

    public init(onboardingVideo: AnyView? = nil, drawnShapes: AnyView? = nil) {
        self.onboardingVideo = onboardingVideo
        self.drawnShapes = drawnShapes
    }
}

public struct CursorOverlaySnapshot: Sendable, Equatable {
    public var visibility: CursorVisibilityInputs
    public var overlay: CursorOverlayState
    public var surface: CursorSurfaceContent
    public var guidedPulseBeganAtMediaTime: Double

    public init(
        visibility: CursorVisibilityInputs, overlay: CursorOverlayState, surface: CursorSurfaceContent,
        guidedPulseBeganAtMediaTime: Double = 0
    ) {
        self.visibility = visibility
        self.overlay = overlay
        self.surface = surface
        self.guidedPulseBeganAtMediaTime = guidedPulseBeganAtMediaTime
    }

    public var gates: CursorBodyGates {
        CursorBodyGates(
            inputs: visibility,
            extras: CursorBodyExtras(
                isNotchHoverDwelling: surface.notchHoverDwell != nil,
                isOnboardingInterviewSendOffInProgress: surface.isOnboardingInterviewSendOffInProgress),
            isHelpiiDockFlightActive: overlay.isHelpiiDockFlightActive,
            isHelpiiDockSettleActive: overlay.isHelpiiDockSettleActive)
    }
}

/// The published snapshot the SwiftUI stages read.
public final class CursorOverlaySurfaceModel: ObservableObject {
    @Published public var snapshot: CursorOverlaySnapshot

    public init(snapshot: CursorOverlaySnapshot) { self.snapshot = snapshot }

    /// The machine's `.animate` arrives before its state publishes. Writing the target here, in the animation, means the
    /// publish that follows changes nothing visible and leaves the animation running.
    public func animate(_ value: CursorAnimatedValue, _ animation: CursorValueAnimation) {
        withAnimation(animation.swiftUIAnimation) {
            write(value, CGFloat(animation.target))
        }
    }

    func write(_ value: CursorAnimatedValue, _ target: CGFloat) {
        switch value {
        case .cursorOpacity:
            snapshot.visibility.cursorOpacity = Double(target)
            snapshot.overlay.cursorOpacity = Double(target)
        case .systemCursorVisibilityOpacity:
            snapshot.visibility.systemCursorVisibilityOpacity = Double(target)
            snapshot.overlay.systemCursorVisibilityOpacity = Double(target)
        case .annotationShapeDrawProgress:
            snapshot.overlay.annotationShapeDrawProgress = target
        case .annotationShapeOpacity:
            snapshot.overlay.annotationShapeOpacity = Double(target)
        case .annotationHighlightSelectionProgress:
            snapshot.overlay.annotationHighlightSelectionProgress = target
        case .guidedTargetRevealProgress:
            snapshot.overlay.guidedTargetRevealProgress = target
        }
    }
}

/// The first appearance's greeting: characters every 0.03 s, a two second hold, a fade and removal.
public final class CursorWelcomeAnimator {
    public static let characterInterval = 0.03
    public static let fadeInDuration = 0.4
    public static let fadeOutDelay = 2.0
    public static let removeDelay = 2.5

    public struct Update: Sendable, Equatable {
        public var show: Bool
        public var text: String
        public var bubbleOpacity: Double
    }

    /// `fadeIn` is true for the update that should run inside `easeIn(0.4)`.
    public var onUpdate: ((Update, _ fadeIn: Bool) -> Void)?
    /// The manager continues after the greeting.
    public var onFinished: (() -> Void)?

    private let scheduler: any CursorScheduling
    private let message: String
    private var timer: (any CursorScheduledTask)?
    private var generation = 0

    public init(scheduler: any CursorScheduling, message: String = CursorCopy.welcome) {
        self.scheduler = scheduler
        self.message = message
    }

    public func start() {
        generation += 1
        let current = generation
        var text = ""
        onUpdate?(Update(show: true, text: "", bubbleOpacity: 1), true)
        var remaining = Array(message)[...]
        timer = scheduler.every(Self.characterInterval) { [weak self] in
            guard let self, self.generation == current else { return }
            guard let next = remaining.popFirst() else { return }
            text.append(next)
            self.onUpdate?(Update(show: true, text: text, bubbleOpacity: 1), false)
            guard remaining.isEmpty else { return }
            self.timer?.cancel()
            self.timer = nil
            self.scheduler.after(Self.fadeOutDelay) { [weak self] in
                guard let self, self.generation == current else { return }
                self.onUpdate?(Update(show: true, text: text, bubbleOpacity: 0), false)
            }
            self.scheduler.after(Self.removeDelay) { [weak self] in
                guard let self, self.generation == current else { return }
                self.onUpdate?(Update(show: false, text: text, bubbleOpacity: 0), false)
                self.onFinished?()
            }
        }
    }

    public func cancel() {
        generation += 1
        timer?.cancel()
        timer = nil
    }
}
