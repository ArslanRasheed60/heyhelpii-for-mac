import CoreGraphics
import Foundation

/// The per-display view state that drives a `BlueCursorView`-equivalent. Times are the scheduler's clock.
public struct CursorOverlayState: Sendable, Equatable {
    public var cursorPosition: CGPoint
    public var isCursorOnThisScreen: Bool
    public var buddyNavigationMode = BuddyNavigationMode.followingCursor
    public var triangleRotationDegrees = CursorConstants.restingRotationDegrees
    public var buddyFlightScale: CGFloat = 1
    /// Nothing sets this yet.
    public var isHelpiiDockFlightActive = false
    public var isHelpiiDockSettleActive = false

    public var cursorPositionWhenNavigationStarted = CGPoint.zero
    public var isReturningToCursor = false
    public var isParkedAtAnnotationMark = false
    public var annotationParkMouseBaseline = CGPoint.zero
    public var isScreenDrawingPenBorrowed = false
    public var isScreenDrawingPenOnCanvas = false
    public var overlayNavigationModeStartedAt: Double?
    public var detachedCursorFloatOffset: CGFloat = 0

    public var navigationBubbleText = ""
    public var navigationBubbleOpacity = 0.0
    public var navigationBubbleScale: CGFloat = 1
    public var navigationBubbleSize = CGSize.zero

    public var isTracingAnnotationShape = false
    public var annotationShapeOpacity = 0.0
    public var annotationShapeDrawProgress: CGFloat = CursorOverlayDefaults.revealProgress
    public var isSelectingAnnotationRegion = false
    public var annotationHighlightOpacity = 0.0
    public var annotationHighlightScale: CGFloat = CursorOverlayDefaults.highlightScale
    public var annotationHighlightSelectionProgress: CGFloat = CursorOverlayDefaults.revealProgress
    public var annotationHighlightDismissGeneration = 0
    public var guidedTargetRevealProgress: CGFloat = CursorOverlayDefaults.revealProgress
    public var guidedTargetOpacity = 0.0
    public var isGuidedTargetPulseRunning = false

    public var cursorOpacity = 0.0
    public var systemCursorVisibilityOpacity = 1.0
    public var bubbleSize = CGSize.zero
    public var streamedCursorBubbleSize = CGSize.zero
    public var panelPlacements = CursorAdjacentPanelPlacements()

    public var showWelcome = false
    public var welcomeText = ""
    public var hasStartedWelcomeAnimation = false
    public var isShowingPermissionCoach = false

    public init(cursorPosition: CGPoint, isCursorOnThisScreen: Bool) {
        self.cursorPosition = cursorPosition
        self.isCursorOnThisScreen = isCursorOnThisScreen
    }

    var isWelcomeBlocking: Bool { showWelcome && !welcomeText.isEmpty }
}

/// What the three stages read, as one value. motion "Types and fields"
public struct PerformanceCursorViewState: Sendable, Equatable {
    public var screenFrame: CGRect
    public var isCursorOnThisScreen: Bool
    public var buddyNavigationMode: BuddyNavigationMode
    public var isShowingPermissionCoach: Bool
    public var isScreenDrawingPenOnCanvas: Bool
    public var triangleRotationDegrees: Double
    public var buddyFlightScale: CGFloat
    public var isHelpiiDockFlightActive: Bool
    public var isHelpiiDockSettleActive: Bool
    public var reduceMotion: Bool
    public var detachedCursorFloatOffset: CGFloat
}

public enum CursorOverlayDefaults {
    public static let revealProgress: CGFloat = 0.001  // visual "Types and fields"
    public static let highlightScale: CGFloat = 0.98  // visual "Types and fields"
    public static let navigationPointerPhrases = [
        "right here!", "this one!", "over here!", "click this!", "here it is!", "found it!",
    ]  // motion "UI copy"
    public static let fallbackPointerPhrase = "right here!"
}

/// A value whose change a visual layer should animate rather than jump to.
public enum CursorAnimatedValue: Sendable, Hashable {
    case cursorOpacity
    case systemCursorVisibilityOpacity
    case annotationShapeDrawProgress
    /// The 2.7 s fade of the current shape.
    case annotationShapeOpacity
    case annotationHighlightSelectionProgress
    case guidedTargetRevealProgress
}

/// What a machine asks the world to do.
public enum CursorOverlayOutput: Sendable, Equatable {
    case layer(CursorLayerCommand)
    /// The rendered cursor position: global, `nil` when absent from this display.
    case renderedPositionChanged(CGPoint?)
    /// The state already holds the target; this is how to get there.
    case animate(CursorAnimatedValue, CursorValueAnimation)
    /// Two seconds after a first appearance.
    case startWelcomeAnimation
    /// A shake was detected. The manager's `detach` decides.
    case requestDetach(globalRect: CGRect)
    /// At the end of every return.
    case returnFinished
    /// Clear the flying flag and both undock positions.
    case undockFlightFinished
    /// On disappear unless rebuilding or preserving the intro video.
    case managerTeardown
    /// Fade the drawn annotation marks, 2.7 s after parking when not holding.
    case drawnVisualFadeDue
    /// Dismiss the highlight with this generation.
    case highlightAutoDismissDue(generation: Int)
}

/// The cursor side of the pen hand-off: `ScreenDrawingPenHandoff`, implemented by the pen controller.
public protocol CursorPenHandoffClient: AnyObject {
    func clearIfDeparted(frame: CGRect)
    /// Takes the pen back and reports where it was, global.
    func reclaim(frame: CGRect) -> CGPoint?
    func arrivedHome(frame: CGRect, globalPosition: CGPoint)
}

/// The older stroke-driven path: `ScreenDrawingPenFollower`, implemented by the pen package.
public protocol CursorPenStrokeFollower: AnyObject {
    func begin(stroke: PenStrokeMessage, localPoints: [CGPoint])
    func step(now: Double, from position: CGPoint) -> (position: CGPoint, isDone: Bool)
}

/// `ScreenDrawingPenStroke`, published when the pen cannot be used.
public struct PenStrokeMessage: Sendable, Equatable {
    public var globalPoints: [CGPoint]
    public var startTime: Double
    public var durationSeconds: Double
    public var ease: PenStrokeEase
    public var displayFrame: CGRect

    public init(
        globalPoints: [CGPoint], startTime: Double, durationSeconds: Double, ease: PenStrokeEase,
        displayFrame: CGRect
    ) {
        self.globalPoints = globalPoints
        self.startTime = startTime
        self.durationSeconds = durationSeconds
        self.ease = ease
        self.displayFrame = displayFrame
    }
}

public struct PenStrokeEase: Sendable, Equatable {
    public var x1: Double
    public var y1: Double
    public var x2: Double
    public var y2: Double

    public init(x1: Double, y1: Double, x2: Double, y2: Double) {
        self.x1 = x1
        self.y1 = y1
        self.x2 = x2
        self.y2 = y2
    }
}

/// The seven closures an overlay registers with the pen hand-off. All points are global.
public struct CursorPenOverlay {
    public var takeOver: () -> (center: CGPoint, tint: OverlayCursorColorChoice)?
    public var handBack: (CGPoint) -> Void
    public var depart: (CGPoint) -> (exit: CGPoint, seconds: Double)?
    public var arrive: (CGPoint) -> Void
    public var flyHome: () -> Void
    public var returnNow: () -> Void
    public var hideHere: () -> Void
}

/// A drawn annotation for this display, in local points.
public struct AnnotationShapeFlight: Sendable, Equatable {
    public var id: UUID
    public var firstPoint: CGPoint
    public var lastPoint: CGPoint
    public var usesEaseOutReveal: Bool

    public init(id: UUID, firstPoint: CGPoint, lastPoint: CGPoint, usesEaseOutReveal: Bool) {
        self.id = id
        self.firstPoint = firstPoint
        self.lastPoint = lastPoint
        self.usesEaseOutReveal = usesEaseOutReveal
    }
}

/// A highlighted region of this display, in local points.
public struct AnnotationHighlightFlight: Sendable, Equatable {
    public var id: UUID
    public var localRect: CGRect

    public init(id: UUID, localRect: CGRect) {
        self.id = id
        self.localRect = localRect
    }
}

/// A guided click target on this display, in global points.
public struct GuidedTargetFlight: Sendable, Equatable {
    public var id: UUID
    public var globalPoint: CGPoint

    public init(id: UUID, globalPoint: CGPoint) {
        self.id = id
        self.globalPoint = globalPoint
    }
}

/// The per-display cursor logic of `BlueCursorView`: who owns the position, every flow's holds, thresholds and retries.
/// One per overlay.
///
/// Confined to one thread, the main thread in the app. Feed it pointer ticks and companion snapshots; read `state` and
/// `visibilityInputs`; apply `output`. Timers come from the injected scheduler, the clock with them.
public final class CursorOverlayMachine {
    /// What the machine reads from the world.
    public struct Environment {
        public var scheduler: any CursorScheduling
        /// `NSEvent.mouseLocation`, global.
        public var mouseLocation: () -> CGPoint
        public var random: any CursorRandomSource
        public var reduceMotion: () -> Bool
        public var pointerSource: PointerEventSource?
        public var visibilityMonitor: SystemCursorVisibilityMonitor?
        public var penHandoff: (any CursorPenHandoffClient)?
        public var penFollower: (any CursorPenStrokeFollower)?

        public init(
            scheduler: any CursorScheduling, mouseLocation: @escaping () -> CGPoint,
            random: any CursorRandomSource = SystemCursorRandom(), reduceMotion: @escaping () -> Bool = { false },
            pointerSource: PointerEventSource? = nil, visibilityMonitor: SystemCursorVisibilityMonitor? = nil,
            penHandoff: (any CursorPenHandoffClient)? = nil, penFollower: (any CursorPenStrokeFollower)? = nil
        ) {
            self.scheduler = scheduler
            self.mouseLocation = mouseLocation
            self.random = random
            self.reduceMotion = reduceMotion
            self.pointerSource = pointerSource
            self.visibilityMonitor = visibilityMonitor
            self.penHandoff = penHandoff
            self.penFollower = penFollower
        }
    }

    public let display: CursorDisplay
    public let isFirstAppearance: Bool
    public let performance: CursorPerformanceController
    public internal(set) var state: CursorOverlayState
    public private(set) var companion: CompanionCursorState

    public var output: ((CursorOverlayOutput) -> Void)?
    /// Called once per outer event, after everything it caused.
    public var onStateChange: ((CursorOverlayState) -> Void)?

    let environment: Environment
    var scheduler: any CursorScheduling { environment.scheduler }

    var navigationAnimationTimer: (any CursorScheduledTask)?
    private var pointerSubscription: PointerEventSource.Subscription?
    private var visibilitySubscription: SystemCursorVisibilityMonitor.Subscription?
    private var drawnVisualFadeTask: (any CursorScheduledTask)?
    private var highlightAutoDismissTask: (any CursorScheduledTask)?
    private var eventDepth = 0
    private var lastSettledFollowInputs: PerformanceCursorFollowRuleInputs
    private var lastSettledMode: BuddyNavigationMode
    private var lastPublishedState: CursorOverlayState

    var currentAnnotationShape: AnnotationShapeFlight?
    var currentAnnotationHighlight: AnnotationHighlightFlight?
    var currentGuidedTarget: GuidedTargetFlight?

    /// Starts at `pointer + (35, 25)`, both movers there.
    public init(
        display: CursorDisplay, isFirstAppearance: Bool, companion: CompanionCursorState,
        environment: Environment, stepLifetimeSeconds: Double? = nil
    ) {
        self.display = display
        self.isFirstAppearance = isFirstAppearance
        self.companion = companion
        self.environment = environment
        let mouse = environment.mouseLocation()
        let position = CursorPlacement.followTarget(pointerLocal: display.local(fromGlobal: mouse))
        state = CursorOverlayState(cursorPosition: position, isCursorOnThisScreen: display.contains(global: mouse))
        performance = CursorPerformanceController(
            model: position, scheduler: environment.scheduler, stepLifetimeSeconds: stepLifetimeSeconds)
        lastSettledFollowInputs = Self.followInputs(state: state, companion: companion)
        lastSettledMode = state.buddyNavigationMode
        lastPublishedState = state
        performance.sink = { [weak self] command in self?.output?(.layer(command)) }
    }

    private static func followInputs(
        state: CursorOverlayState, companion: CompanionCursorState
    ) -> PerformanceCursorFollowRuleInputs {
        PerformanceCursorFollowRuleInputs(
            buddyNavigationMode: state.buddyNavigationMode, isReturningToCursor: state.isReturningToCursor,
            isParkedAtAnnotationMark: state.isParkedAtAnnotationMark, isCursorDetached: companion.isCursorDetached,
            isHelpiiCursorDocked: companion.isHelpiiCursorDocked, isHelpiiCursorFlying: companion.isHelpiiCursorFlying,
            hasUserCompletedFirstVoiceTurn: companion.hasUserCompletedFirstVoiceTurn,
            voiceState: companion.voiceState, showStreamedCursorBubble: companion.showStreamedCursorBubble)
    }

    /// The inputs of every opacity and presence rule, as of now.
    public var visibilityInputs: CursorVisibilityInputs {
        CursorVisibilityInputs(
            companion: companion, mode: state.buddyNavigationMode, display: display,
            isCursorOnThisScreen: state.isCursorOnThisScreen,
            isScreenDrawingPenOnCanvas: state.isScreenDrawingPenOnCanvas,
            isShowingPermissionCoach: state.isShowingPermissionCoach,
            isThinkingDotsHoldingCursorBody: performance.presentation.isThinkingDotsHoldingCursorBody,
            cursorOpacity: state.cursorOpacity, systemCursorVisibilityOpacity: state.systemCursorVisibilityOpacity)
    }

    public var followRuleInputs: PerformanceCursorFollowRuleInputs {
        Self.followInputs(state: state, companion: companion)
    }

    public var performanceViewState: PerformanceCursorViewState {
        PerformanceCursorViewState(
            screenFrame: display.frame, isCursorOnThisScreen: state.isCursorOnThisScreen,
            buddyNavigationMode: state.buddyNavigationMode, isShowingPermissionCoach: state.isShowingPermissionCoach,
            isScreenDrawingPenOnCanvas: state.isScreenDrawingPenOnCanvas,
            triangleRotationDegrees: state.triangleRotationDegrees, buddyFlightScale: state.buddyFlightScale,
            isHelpiiDockFlightActive: state.isHelpiiDockFlightActive,
            isHelpiiDockSettleActive: state.isHelpiiDockSettleActive, reduceMotion: environment.reduceMotion(),
            detachedCursorFloatOffset: state.detachedCursorFloatOffset)
    }

    /// Global, `nil` when absent.
    public var renderedPosition: CGPoint? {
        guard visibilityInputs.isPresent else { return nil }
        let body = performance.bodyTargetPosition(at: scheduler.now)
        let floatOffset =
            companion.isCursorDetached && companion.voiceState == .idle ? state.detachedCursorFloatOffset : 0
        return CGPoint(x: display.frame.minX + body.x, y: display.frame.minY + display.frame.height - (body.y + floatOffset))
    }

    func send(_ output: CursorOverlayOutput) { self.output?(output) }

    /// Runs one external event, then the work SwiftUI would run after the state change: the mode-change side effects
    /// and the forced tick when the follow-rule inputs changed.
    func perform(_ body: () -> Void) {
        eventDepth += 1
        body()
        eventDepth -= 1
        guard eventDepth == 0 else { return }
        settle()
    }

    private func settle() {
        eventDepth += 1
        var passes = 0
        while passes < 4 {
            passes += 1
            if state.buddyNavigationMode != lastSettledMode {
                lastSettledMode = state.buddyNavigationMode
                modeDidChange()
            }
            let inputs = Self.followInputs(state: state, companion: companion)
            guard inputs != lastSettledFollowInputs else { break }
            lastSettledFollowInputs = inputs
            tick(global: environment.mouseLocation(), isMoved: false)
        }
        performance.setStandInOpacity(visibilityInputs.standInOpacity)
        eventDepth -= 1
        guard state != lastPublishedState else { return }
        lastPublishedState = state
        onStateChange?(state)
    }

    private func modeDidChange() {
        state.overlayNavigationModeStartedAt = scheduler.now
        publishRenderedPosition()
        if state.buddyNavigationMode == .followingCursor, companion.isCursorDetached {
            performance.reapplyDetachedLook(force: false)
        }
    }

    func publishRenderedPosition() { send(.renderedPositionChanged(renderedPosition)) }

    // MARK: Lifecycle

    public func appear() {
        perform {
            let mouse = environment.mouseLocation()
            state.isCursorOnThisScreen = display.contains(global: mouse)
            setCursorPosition(CursorPlacement.followTarget(pointerLocal: display.local(fromGlobal: mouse)))
            publishRenderedPosition()
            startSubscriptions()
            if companion.isCursorDetached { applyDetachedChange(entering: false) }
            if isFirstAppearance, state.isCursorOnThisScreen, !state.hasStartedWelcomeAnimation {
                state.hasStartedWelcomeAnimation = true
                setCursorOpacityToOne()
                send(
                    .animate(
                        .cursorOpacity,
                        CursorValueAnimation(
                            target: 1, duration: CursorConstants.firstAppearanceFadeDuration, curve: .easeIn)))
                scheduler.after(CursorConstants.firstAppearanceFadeDuration) { [weak self] in
                    self?.send(.startWelcomeAnimation)
                }
            } else {
                setCursorOpacityToOne()
            }
        }
    }

    private func setCursorOpacityToOne() {
        state.cursorOpacity = 1
        performance.presentation.cursorOpacity = 1
    }

    private func startSubscriptions() {
        if let source = environment.pointerSource {
            pointerSubscription = source.subscribe(
                rateHz: Double(display.pointerRateHz), includesButtonChanges: false
            ) { [weak self] sample in
                self?.pointerTick(global: sample.location, isMoved: true)
            }
        }
        if let monitor = environment.visibilityMonitor {
            visibilitySubscription = monitor.subscribe { [weak self] visible in
                self?.systemCursorVisibilityChanged(visible)
            }
            applySystemCursorVisibility(monitor.isBuddyVisibleForSystemCursor)
        }
        tick(global: environment.mouseLocation(), isMoved: false)
    }

    public func disappear(isRebuildingForDisplayChange: Bool, preservesIntroVideo: Bool = false) {
        perform {
            send(.renderedPositionChanged(nil))
            invalidateNavigationTimer()
            pointerSubscription?.cancel()
            pointerSubscription = nil
            visibilitySubscription?.cancel()
            visibilitySubscription = nil
            performance.teardown()
            drawnVisualFadeTask?.cancel()
            drawnVisualFadeTask = nil
            if !isRebuildingForDisplayChange, !preservesIntroVideo { send(.managerTeardown) }
        }
    }

    // MARK: Pointer tick

    /// One pointer update, global. `isMoved` is false for forced ticks.
    public func pointerTick(global: CGPoint, isMoved: Bool) {
        perform { tick(global: global, isMoved: isMoved) }
    }

    private func tick(global: CGPoint, isMoved: Bool) {
        let now = scheduler.now
        let contains = display.contains(global: global)
        let entered = contains && !state.isCursorOnThisScreen
        if contains != state.isCursorOnThisScreen { state.isCursorOnThisScreen = contains }
        let local = display.local(fromGlobal: global)

        if state.buddyNavigationMode == .navigatingToTarget, state.isReturningToCursor {
            if (local - state.cursorPositionWhenNavigationStarted).length > CursorConstants.returnCancelDistance {
                cancelReturn()
            }
            return
        }
        if state.isParkedAtAnnotationMark {
            if (local - state.annotationParkMouseBaseline).length > CursorConstants.unparkDistance {
                state.isParkedAtAnnotationMark = false
                flyToPointer()
            }
            return
        }
        if state.buddyNavigationMode != .followingCursor {
            performance.setBubbleChasingBody(companion.showStreamedCursorBubble)
            recomputePanelPlacements()
            return
        }

        performance.setBubbleChasingBody(false)
        guard contains else { return }
        let target = CursorPlacement.followTarget(pointerLocal: local)
        if entered {
            performance.snap(to: target, role: .bubble)
        } else {
            performance.follow(to: target, at: now, role: .bubble)
        }
        recomputePanelPlacements()
        if visibilityInputs.isBodyFrozenByFollowRule { return }

        if isMoved, companion.isShakeToDetachEnabled {
            performance.shake.addSample(global, at: now)
            if companion.voiceState == .idle, state.isCursorOnThisScreen, performance.shake.isShaking(at: now) {
                performance.shake.markDetected(at: now)
                send(
                    .requestDetach(
                        globalRect: ShakeDetector.detachRect(
                            bodyLocal: performance.bodyTargetPosition(at: now), display: display)))
                return
            }
        }

        let before = performance.bodyTargetPosition(at: now)
        if entered {
            performance.snap(to: target, role: .body)
        } else {
            performance.follow(to: target, at: now, role: .body)
        }
        if performance.bodyTargetPosition(at: now) != before { publishRenderedPosition() }
    }

    // MARK: Companion updates

    /// A new companion snapshot. Runs the handlers the view attaches to each value.
    public func update(companion new: CompanionCursorState) {
        perform {
            let old = companion
            guard new != old else { return }
            companion = new

            if new.voiceState != old.voiceState { voiceStateChanged(to: new.voiceState) }
            if new.showStreamedCursorBubble, !old.showStreamedCursorBubble { streamedBubbleTurnedOn() }
            if new.isCursorDetached != old.isCursorDetached { applyDetachedChange(entering: true) }
            if new.isDetachedCursorHovered != old.isDetachedCursorHovered {
                performance.setDetachedHover(new.isDetachedCursorHovered)
            }
            if new.detectedElementScreenLocation != old.detectedElementScreenLocation {
                detectedElementChanged(to: new.detectedElementScreenLocation)
            }
            if new.helpiiCursorUndockFlightTargetScreenPosition != old.helpiiCursorUndockFlightTargetScreenPosition {
                undockTargetChanged()
            }
            if new.needsPanelPlacements, !old.needsPanelPlacements { recomputePanelPlacements() }
        }
    }

    private func voiceStateChanged(to voice: CompanionVoiceState) {
        publishRenderedPosition()
        performance.setTriangleFloatPaused(voice != .idle)
        if voice != .idle, visibilityInputs.isDockedHidden, state.buddyNavigationMode == .followingCursor {
            seatBesidePointer()
        }
    }

    private func streamedBubbleTurnedOn() {
        recomputePanelPlacements()
        if companion.isHelpiiCursorDocked, !companion.isHelpiiCursorFlying, companion.hasUserCompletedFirstVoiceTurn,
            companion.voiceState == .idle, state.buddyNavigationMode == .followingCursor
        {
            seatBesidePointer()
        }
    }

    /// The companion appears next to the pointer without travelling.
    private func seatBesidePointer() {
        setCursorPosition(
            CursorPlacement.followTarget(pointerLocal: display.local(fromGlobal: environment.mouseLocation())))
    }

    /// `entering` is true on a change and false on appear.
    private func applyDetachedChange(entering: Bool) {
        let detached = companion.isCursorDetached
        state.detachedCursorFloatOffset = detached ? CursorConstants.detachedFloatOffset : 0
        performance.setTriangleFloatPaused(companion.voiceState != .idle)
        performance.setFloating(detached)
        if detached {
            performance.showDetachedLook(
                tint: companion.cursorColor, rotationDegrees: state.triangleRotationDegrees,
                isHovered: companion.isDetachedCursorHovered, entering: entering)
        } else {
            performance.exitDetachedLook()
        }
    }

    // MARK: System cursor visibility

    public func systemCursorVisibilityChanged(_ visible: Bool) {
        perform { applySystemCursorVisibility(visible) }
    }

    private func applySystemCursorVisibility(_ visible: Bool) {
        guard
            let change = SystemCursorVisibilityLogic.opacityChange(
                visible: visible, presentationOpacity: performance.presentation.systemCursorVisibilityOpacity,
                viewOpacity: state.systemCursorVisibilityOpacity)
        else { return }
        performance.presentation.systemCursorVisibilityOpacity = change.target
        state.systemCursorVisibilityOpacity = change.target
        send(.animate(.systemCursorVisibilityOpacity, change))
    }

    // MARK: View state set by other contracts

    /// Welcome text blocks pen borrowing and target flights while non-empty.
    public func setWelcome(show: Bool, text: String) {
        perform {
            state.showWelcome = show
            state.welcomeText = text
        }
    }

    public func setPermissionCoachShowing(_ showing: Bool) {
        perform { state.isShowingPermissionCoach = showing }
    }

    public func setThinkingDotsHoldingCursorBody(_ holding: Bool) {
        perform { performance.presentation.isThinkingDotsHoldingCursorBody = holding }
    }

    public func setNavigationBubbleSize(_ size: CGSize) {
        perform { state.navigationBubbleSize = size }
    }

    public func setBubbleSize(_ size: CGSize) {
        perform {
            state.bubbleSize = size
            recomputePanelPlacements()
        }
    }

    public func setStreamedCursorBubbleSize(_ size: CGSize) {
        perform {
            state.streamedCursorBubbleSize = size
            recomputePanelPlacements()
        }
    }

    /// Anchored at the bubble mover's target, written only on change.
    private func recomputePanelPlacements() {
        guard companion.needsPanelPlacements else { return }
        let next = state.panelPlacements.updated(
            promptSize: state.bubbleSize, streamedBubbleSize: state.streamedCursorBubbleSize,
            anchor: performance.bubbleMotion.model, visible: display.localVisibleFrame)
        if next != state.panelPlacements { state.panelPlacements = next }
    }

    // MARK: Position and flight primitives

    /// Every write of the cursor position reaches the controller, which snaps the body unless the value was marked.
    func setCursorPosition(_ position: CGPoint) {
        state.cursorPosition = position
        performance.statePositionDidChange(position)
    }

    func invalidateNavigationTimer() {
        navigationAnimationTimer?.cancel()
        navigationAnimationTimer = nil
    }

    private var hoverExtraRotation: Double {
        companion.isCursorDetached && companion.isDetachedCursorHovered
            ? CursorConstants.hoverExtraRotationDegrees : 0
    }

    /// Not detached.
    private var usesPerformanceFlight: Bool { !companion.isCursorDetached }

    func settleRotation() {
        performance.settle(
            toRotationDegrees: state.triangleRotationDegrees + hoverExtraRotation,
            animated: state.buddyNavigationMode != .navigatingToTarget)
    }

    func resetToRest() {
        performance.stopFlight()
        performance.settle(toRotationDegrees: CursorConstants.restingRotationDegrees, animated: false)
        let position = performance.state(of: .body, at: scheduler.now).position
        performance.snap(to: position, role: .body)
        performance.markStatePositionWrittenWithoutMoving(position)
        setCursorPosition(position)
    }

    /// Takes the pen away from anyone who has it.
    func reclaimGuard() {
        guard state.isScreenDrawingPenBorrowed else { return }
        let handoff = environment.penHandoff
        handoff?.clearIfDeparted(frame: display.frame)
        if let point = handoff?.reclaim(frame: display.frame) {
            setCursorPosition(display.local(fromGlobal: point))
        }
        state.isScreenDrawingPenBorrowed = false
        state.isScreenDrawingPenOnCanvas = false
    }

    /// Every flight starts here.
    func flyTo(
        _ end: CGPoint, minimumDuration: Double = CursorConstants.flightDefaultMinimumDuration,
        minimumArc: CGFloat = CursorConstants.flightDefaultMinimumArc, completion: @escaping () -> Void
    ) {
        invalidateNavigationTimer()
        reclaimGuard()
        if startPerformanceFlight(to: end, minimumDuration: minimumDuration, minimumArc: minimumArc, completion) {
            return
        }
        startTimerFlight(to: end, minimumDuration: minimumDuration, minimumArc: minimumArc, completion)
    }

    private func startPerformanceFlight(
        to end: CGPoint, minimumDuration: Double, minimumArc: CGFloat, _ completion: @escaping () -> Void
    ) -> Bool {
        guard usesPerformanceFlight else {
            resetToRest()
            return false
        }
        let start = performance.state(of: .body, at: scheduler.now).position
        let path = PointingFlightPath(from: start, to: end, minimumDuration: minimumDuration, minimumArc: minimumArc)
        performance.setBubbleChasingBody(
            state.buddyNavigationMode == .followingCursor ? false : companion.showStreamedCursorBubble)
        performance.setStandInOpacity(visibilityInputs.standInOpacity)
        performance.startFlight(
            path: path, tint: companion.cursorColor,
            startRotationDegrees: state.triangleRotationDegrees + hoverExtraRotation
        ) { [weak self] in
            guard let self else { return }
            self.perform {
                self.performance.markStatePositionWrittenWithoutMoving(end)
                self.setCursorPosition(end)
                self.state.buddyFlightScale = 1
                self.publishRenderedPosition()
                completion()
            }
        }
        publishRenderedPosition()
        return true
    }

    /// Detached. Each tick writes the view's values from the same formulas.
    private func startTimerFlight(
        to end: CGPoint, minimumDuration: Double, minimumArc: CGFloat, _ completion: @escaping () -> Void
    ) {
        let flight = TimerFlight(
            from: state.cursorPosition, to: end, minimumDuration: minimumDuration, minimumArc: minimumArc)
        var frame = 0
        navigationAnimationTimer = scheduler.every(CursorConstants.flightFrameInterval) { [weak self] in
            guard let self else { return }
            self.perform {
                frame += 1
                if frame > flight.totalFrames {
                    self.invalidateNavigationTimer()
                    self.setCursorPosition(end)
                    self.state.buddyFlightScale = 1
                    completion()
                } else {
                    let pose = flight.pose(atFrame: frame)
                    self.setCursorPosition(pose.position)
                    self.state.triangleRotationDegrees = pose.rotationDegrees
                    self.state.buddyFlightScale = pose.scale
                }
            }
        }
    }

    func clearNavigationBubble() {
        state.navigationBubbleText = ""
        state.navigationBubbleOpacity = 0
        state.navigationBubbleScale = 1
    }

    // MARK: Park and return

    func parkWithoutFade() {
        state.triangleRotationDegrees = CursorConstants.restingRotationDegrees
        state.buddyFlightScale = 1
        state.buddyNavigationMode = .navigatingToTarget
        state.isReturningToCursor = false
        state.annotationParkMouseBaseline = display.local(fromGlobal: environment.mouseLocation())
        state.isParkedAtAnnotationMark = true
        settleRotation()
    }

    func park() {
        invalidateNavigationTimer()
        performance.stopFlight()
        parkWithoutFade()
        scheduleDrawnVisualFade()
    }

    private func scheduleDrawnVisualFade() {
        drawnVisualFadeTask?.cancel()
        drawnVisualFadeTask = nil
        guard !companion.shouldHoldAnnotationVisuals else { return }
        drawnVisualFadeTask = scheduler.after(CursorConstants.drawnVisualFadeDelay) { [weak self] in
            guard let self else { return }
            // Only the current shape fades, `easeInOut(0.5)`; the retained marks stay.
            self.state.annotationShapeOpacity = 0
            self.send(.animate(.annotationShapeOpacity, CursorValueAnimation(target: 0, duration: 0.5, curve: .easeInEaseOut)))
            self.send(.drawnVisualFadeDue)
        }
    }

    func cancelDrawnVisualFade() {
        drawnVisualFadeTask?.cancel()
        drawnVisualFadeTask = nil
    }

    func scheduleHighlightAutoDismiss() {
        highlightAutoDismissTask?.cancel()
        state.annotationHighlightDismissGeneration += 1
        let generation = state.annotationHighlightDismissGeneration
        highlightAutoDismissTask = scheduler.after(CursorConstants.highlightAutoDismissDelay) { [weak self] in
            guard let self, self.state.annotationHighlightDismissGeneration == generation else { return }
            self.send(.highlightAutoDismissDue(generation: generation))
        }
    }

    func cancelHighlightAutoDismiss() {
        highlightAutoDismissTask?.cancel()
        highlightAutoDismissTask = nil
    }

    /// The return flight. The target is fixed at start; after landing the next tick springs to the live pointer.
    func flyToPointer() {
        reclaimGuard()
        let pointer = display.local(fromGlobal: environment.mouseLocation())
        state.cursorPositionWhenNavigationStarted = pointer
        state.buddyNavigationMode = .navigatingToTarget
        state.isReturningToCursor = true
        flyTo(CursorPlacement.followTarget(pointerLocal: pointer)) { [weak self] in
            self?.finishReturn()
        }
    }

    func finishReturn() {
        invalidateNavigationTimer()
        performance.stopFlight()
        state.buddyNavigationMode = .followingCursor
        environment.penHandoff?.arrivedHome(
            frame: display.frame, globalPosition: display.global(fromLocal: state.cursorPosition))
        state.isReturningToCursor = false
        state.triangleRotationDegrees = CursorConstants.restingRotationDegrees
        state.buddyFlightScale = 1
        settleRotation()
        clearNavigationBubble()
        send(.returnFinished)
    }

    /// The frozen pose then springs to the pointer.
    private func cancelReturn() {
        invalidateNavigationTimer()
        performance.stopFlight()
        clearNavigationBubble()
        state.buddyFlightScale = 1
        finishReturn()
    }
}
