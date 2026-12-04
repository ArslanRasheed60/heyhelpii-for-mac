import AppKit
import CursorMotionKit
import SwiftUI

/// One display's overlay: machine, three stages, SwiftUI content and everything connecting them.
@MainActor
public final class CursorOverlayController {
    public let machine: CursorOverlayMachine
    public let surface: CursorOverlaySurfaceModel
    public let stages: OverlayCursorStageSet
    public let coach: PermissionCoachController
    public let welcome: CursorWelcomeAnimator
    public private(set) lazy var rootHostingView: NSView = hosting(AnyView(rootContent))

    /// Outputs the overlay does not consume itself: detach requests, return and undock notices, teardown, fades.
    public var onOutput: ((CursorOverlayOutput) -> Void)?
    public var onRenderedPosition: ((CGPoint?) -> Void)?
    /// The manager can skip the greeting.
    public var shouldStartWelcome: () -> Bool = { true }

    private let hosting: (AnyView) -> NSView
    private let slots: CursorOverlaySlots
    private var content: CursorSurfaceContent
    private var wasGuidedPulseRunning = false
    private var guidedPulseBeganAt = 0.0
    private let scheduler: any CursorScheduling

    /// `hosting` makes a view for SwiftUI content. Tests pass plain views.
    public init(
        machine: CursorOverlayMachine, scheduler: any CursorScheduling,
        content: CursorSurfaceContent = CursorSurfaceContent(), audioLevel: any CursorAudioLevelSource, slots: CursorOverlaySlots = CursorOverlaySlots(),
        reduceMotion: @escaping () -> Bool = { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion },
        hosting: ((AnyView) -> NSView)? = nil
    ) {
        self.machine = machine
        self.scheduler = scheduler
        self.content = content
        self.slots = slots
        let hosting = hosting ?? Self.defaultHosting
        self.hosting = hosting
        let surface = CursorOverlaySurfaceModel(
            snapshot: CursorOverlaySnapshot(
                visibility: machine.visibilityInputs, overlay: machine.state, surface: content))
        self.surface = surface
        coach = PermissionCoachController(
            screenSize: machine.display.size, scheduler: scheduler, reduceMotion: reduceMotion)
        welcome = CursorWelcomeAnimator(scheduler: scheduler)

        let holdChange: (Bool) -> Void = { [weak machine, weak surface] holding in
            machine?.setThinkingDotsHoldingCursorBody(holding)
            if let machine { surface?.snapshot.visibility = machine.visibilityInputs }
        }
        let bubbleSize: (CGSize) -> Void = { [weak machine] in machine?.setBubbleSize($0) }
        let streamedSize: (CGSize) -> Void = { [weak machine] in machine?.setStreamedCursorBubbleSize($0) }
        let navigationSize: (CGSize) -> Void = { [weak machine] in machine?.setNavigationBubbleSize($0) }
        stages = OverlayCursorStageSet(
            screenSize: machine.display.size,
            bubbleContent: hosting(
                AnyView(
                    CursorBubbleStageContent(
                        surface: surface, slots: slots, onBubbleSize: bubbleSize, onStreamedBubbleSize: streamedSize))),
            navigationContent: hosting(AnyView(CursorNavigationStageContent(surface: surface, onSize: navigationSize))),
            bodyContent: hosting(
                AnyView(
                    CursorBodyPiecesContent(
                        surface: surface, audioLevel: audioLevel, scheduler: scheduler,
                        onCursorBodyHoldChange: holdChange))),
            triangleContent: hosting(AnyView(CursorTriangleStageContent(surface: surface))))
        coach.onShowingChange = { [weak self] showing in
            self?.machine.setPermissionCoachShowing(showing)
            self?.refresh()
        }
        welcome.onUpdate = { [weak self] update, fadeIn in self?.applyWelcome(update, fadeIn: fadeIn) }
    }

    private static func defaultHosting(_ view: AnyView) -> NSView {
        let host = NSHostingView(rootView: view)
        host.sizingOptions = []
        return host
    }

    /// Set the output, attach the stages and appear, in that order.
    public func start() {
        machine.output = { [weak self] output in self?.handle(output) }
        machine.onStateChange = { [weak self] _ in self?.refresh() }
        for role in OverlayCursorStageRole.allCases { machine.performance.stageDidAttach(role) }
        stages.body.moverView.onDidMoveToWindow = { [weak self] in
            guard let self else { return }
            self.machine.performance.bodyMoverDidMoveToWindow(
                floatTargetsCarryingAnimation: self.stages.floatTargetsCarryingAnimation,
                hasPulseAnimation: self.stages.hasPulseAnimation)
        }
        machine.appear()
        refresh()
    }

    public func stop(isRebuildingForDisplayChange: Bool, preservesIntroVideo: Bool = false) {
        welcome.cancel()
        coach.cancel()
        machine.disappear(
            isRebuildingForDisplayChange: isRebuildingForDisplayChange, preservesIntroVideo: preservesIntroVideo)
        for role in OverlayCursorStageRole.allCases { machine.performance.stageDidDetach(role) }
        stages.body.moverView.onDidMoveToWindow = nil
        machine.output = nil
        machine.onStateChange = nil
    }

    public func update(companion: CompanionCursorState) {
        machine.update(companion: companion)
        refresh()
    }

    public func update(content new: CursorSurfaceContent) {
        content = new
        refresh()
    }

    public func updateContent(_ change: (inout CursorSurfaceContent) -> Void) {
        change(&content)
        refresh()
    }

    private func handle(_ output: CursorOverlayOutput) {
        switch output {
        case .layer(let command):
            stages.apply(command)
        case .animate(let value, let animation):
            surface.animate(value, animation)
        case .renderedPositionChanged(let position):
            onRenderedPosition?(position)
        case .startWelcomeAnimation:
            if shouldStartWelcome() { welcome.start() }
        default:
            onOutput?(output)
        }
    }

    private func applyWelcome(_ update: CursorWelcomeAnimator.Update, fadeIn: Bool) {
        machine.setWelcome(show: update.show, text: update.text)
        content.welcomeBubbleOpacity = update.bubbleOpacity
        if fadeIn {
            withAnimation(.easeIn(duration: CursorWelcomeAnimator.fadeInDuration)) { refresh() }
        } else {
            refresh()
        }
    }

    /// Republishes only on a real change, so SwiftUI stays idle while following.
    public func refresh() {
        let state = machine.state
        if state.isGuidedTargetPulseRunning, !wasGuidedPulseRunning { guidedPulseBeganAt = scheduler.now }
        wasGuidedPulseRunning = state.isGuidedTargetPulseRunning
        let next = CursorOverlaySnapshot(
            visibility: machine.visibilityInputs, overlay: state, surface: content,
            guidedPulseBeganAtMediaTime: guidedPulseBeganAt)
        if next != surface.snapshot { surface.snapshot = next }
    }

    private var rootContent: some View {
        CursorOverlayRootContent(surface: surface, coach: coach, stages: stages, slots: slots)
    }
}

struct CursorOverlayRootContent: View {
    @ObservedObject var surface: CursorOverlaySurfaceModel
    var coach: PermissionCoachController
    var stages: OverlayCursorStageSet
    var slots: CursorOverlaySlots

    private var snapshot: CursorOverlaySnapshot { surface.snapshot }
    private var overlay: CursorOverlayState { snapshot.overlay }
    private var tint: OverlayCursorColorChoice { snapshot.visibility.companion.cursorColor }

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.black.opacity(0.001)
            StageHost(view: stages.bubble).allowsHitTesting(false)
            PermissionCoachView(coach: coach, tint: tint)
            StageHost(view: stages.navigation).allowsHitTesting(false)
            if let highlight = snapshot.surface.annotationHighlight {
                AnnotationHighlightView(
                    highlight: highlight, tint: tint, opacity: overlay.annotationHighlightOpacity,
                    scale: overlay.annotationHighlightScale, selectionProgress: overlay.annotationHighlightSelectionProgress
                )
            }
            if let target = snapshot.surface.guidedTarget {
                GuidedTargetView(
                    target: target, tint: tint, revealProgress: overlay.guidedTargetRevealProgress,
                    opacity: overlay.guidedTargetOpacity, isPulseRunning: overlay.isGuidedTargetPulseRunning,
                    pulseBeganAtMediaTime: snapshot.guidedPulseBeganAtMediaTime
                )
            }
            ForEach(snapshot.surface.retainedAnnotationShapes) { shape in
                AnnotationShapeView(shape: shape, ink: tint.color, progress: 1)
            }
            .opacity(snapshot.surface.annotationDrawnMarksOpacity)
            if let shape = snapshot.surface.annotationShape {
                AnnotationShapeView(shape: shape, ink: tint.color, progress: overlay.annotationShapeDrawProgress)
                    .opacity(overlay.annotationShapeOpacity * snapshot.surface.annotationDrawnMarksOpacity)
            }
            if let drawn = slots.drawnShapes {
                drawn.opacity(snapshot.surface.annotationDrawnMarksOpacity).allowsHitTesting(false)
            }
            StageHost(view: stages.body).allowsHitTesting(false)
        }
    }

    private struct StageHost: NSViewRepresentable {
        var view: NSView

        func makeNSView(context: Context) -> NSView { view }
        func updateNSView(_ nsView: NSView, context: Context) {}
    }
}
