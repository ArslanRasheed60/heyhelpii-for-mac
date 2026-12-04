import AppKit
import HelpiiSound
import Combine
import CursorLayers
import CursorMotionKit
import DrawingPen
import Foundation
import AppCore
import SettingsKit
import SwiftUI

/// One overlay window per display, the app-wide cursor model and the pen relay.
@MainActor
public final class CursorCoordinator {
    public let model: CompanionCursorModel
    public let lifecycle: OverlayWindowLifecycle
    public let manager: OverlayWindowManager
    public let pointerSource: PointerEventSource
    public let visibilityMonitor: SystemCursorVisibilityMonitor
    public let audioLevel = CursorAudioLevelModel()
    /// One per app. Companion's canvases need it through `PenCursorController.Environment(handoff:)`.
    public let penHandoff: PenHandoff
    /// Companion's canvases: `publishFollowerStroke` delivers here, which reaches every machine.
    public let penStrokes = PassthroughSubject<PenStrokeMessage, Never>()
    public private(set) var controllers: [CursorOverlayController] = []
    public private(set) var content = CursorSurfaceContent()
    /// Slots are fixed when a controller is made, so each is an observing view over a late value.
    public let slotContent = CursorSlotContent()

    /// Called with `.startRecordingFromDetachedClick` and `.stopRecording`, to the voice lane.
    public var features: FeatureRegistry?
    public var capture: CaptureRegistry?
    public var welcomeAllowed: () -> Bool = { true }
    /// True when onboarding took the shake.
    public var onShake: () -> Bool = { false }
    public var welcomeFinished: () -> Void = {}

    private let platform: SurfacesPlatform
    private let defaults: UserDefaults
    private var subscriptions: Set<AnyCancellable> = []
    private var pendingGoodbye: [any CursorScheduledTask] = []
    private var penStrokeTokens: [ObjectIdentifier: AnyCancellable] = [:]
    private var transientHide: (any CursorScheduledTask)?
    private var bubbleStream: (any CursorScheduledTask)?
    private var bubbleFadeIn: (any CursorScheduledTask)?
    private var currentGuidedFlight: GuidedTargetFlight?
    var coachPresentation: PermissionCoachPresentation?
    var coachDismiss: (any CursorScheduledTask)?
    var schedulerForFeeders: any CursorScheduling { platform.scheduler }

    public init(platform: SurfacesPlatform, defaults: UserDefaults) {
        self.platform = platform
        self.defaults = defaults
        let scheduler = platform.scheduler
        pointerSource = PointerEventSource(system: platform.pointerSystem, scheduler: scheduler)
        (platform.pointerSystem as? LivePointerEventSystem)?.source = pointerSource
        visibilityMonitor = SystemCursorVisibilityMonitor(environment: platform.cursorEnvironment, scheduler: scheduler)
        let displays = platform.cursorDisplays
        model = CompanionCursorModel(
            environment: .init(
                scheduler: scheduler, mouseLocation: platform.mouseLocation,
                displayForUndock: { point in
                    let all = displays()
                    return all.first { $0.contains(global: point) } ?? all.first
                }, defaults: defaults))
        lifecycle = OverlayWindowLifecycle(scheduler: scheduler)
        penHandoff = PenHandoff(mouseLocation: platform.mouseLocation)
        var entryFactory: (CursorDisplay, Bool) -> any OverlayWindowEntry = { _, _ in fatalError("set below") }
        let detached = platform.makeDetachedPanel
        var register: PlatformHook = { _ in }
        manager = OverlayWindowManager(
            lifecycle: lifecycle, displays: displays, makeEntry: { entryFactory($0, $1) }, makeDetachedPanel: { detached(register) })
        register = { [weak self] window in self?.capture?.excludeFromOwnCapture(window) }
        entryFactory = { [weak self] display, isFirst in
            guard let self else { fatalError("cursor composition released with its manager") }
            return self.makeEntry(display: display, isFirstAppearance: isFirst)
        }
        model.onStateChange = { [weak self] state in
            guard let self else { return }
            let leftCompatibility = self.lifecycle.isCompatibilityModeActive && !state.isCompatibilityModeActive
            self.lifecycle.isCompatibilityModeActive = state.isCompatibilityModeActive
            // The mode's exit may ask for the overlay before its flag clears, and `show` refuses while it is set.
            if leftCompatibility, self.model.isOverlayVisible, self.controllers.isEmpty { self.lifecycle.show() }
            self.controllers.forEach { $0.update(companion: state) }
            self.onModelChange(state)
        }
        model.output = { [weak self] in self?.handle($0) }
    }

    private typealias PlatformHook = (NSWindow) -> Void

    private func makeEntry(display: CursorDisplay, isFirstAppearance: Bool) -> any OverlayWindowEntry {
        let follower = PenFollower()
        let environment = CursorOverlayMachine.Environment(
            scheduler: platform.scheduler, mouseLocation: platform.mouseLocation, reduceMotion: platform.reduceMotion,
            pointerSource: pointerSource, visibilityMonitor: visibilityMonitor, penHandoff: penHandoff, penFollower: follower)
        let machine = CursorOverlayMachine(
            display: display, isFirstAppearance: isFirstAppearance, companion: model.state, environment: environment)
        let controller = CursorOverlayController(
            machine: machine, scheduler: platform.scheduler, content: content, audioLevel: audioLevel,
            slots: CursorOverlaySlots(
                onboardingVideo: AnyView(CursorSlotHost(content: slotContent, keyPath: \.onboardingVideo)),
                drawnShapes: AnyView(CursorSlotHost(content: slotContent, keyPath: \.drawnShapes))),
            reduceMotion: platform.reduceMotion, hosting: platform.overlayHosting)
        controller.shouldStartWelcome = { [weak self] in self?.welcomeAllowed() ?? false }
        controller.welcome.onFinished = { [weak self] in self?.welcomeFinished() }
        controller.onOutput = { [weak self, weak controller] output in
            guard let self, let controller else { return }
            self.route(output, from: controller)
        }
        penStrokeTokens[ObjectIdentifier(controller)] = penStrokes.sink { [weak machine] in machine?.receivePenStroke($0) }
        controllers.append(controller)
        let inner = platform.makeOverlayEntry(display, controller, lifecycle) { [weak self] window in
            self?.capture?.excludeFromOwnCapture(window)
        }
        // Entries go on hide, recreate and rebuild, and so do their controllers (cursor-motion 2, 18).
        let entry = PruningOverlayEntry(inner) { [weak self, weak controller] in
            guard let self, let controller else { return }
            self.controllers.removeAll { $0 === controller }
            self.penStrokeTokens[ObjectIdentifier(controller)] = nil
        }
        // Registered after the entry starts the machine, once per display frame; overlays are never removed.
        penHandoff.register(frame: display.frame, overlay: machine.penOverlay)
        if let currentGuidedFlight, display.contains(global: currentGuidedFlight.globalPoint) { machine.guidedTargetChanged(currentGuidedFlight) }
        onOverlayCreated()
        return entry
    }

    private func route(_ output: CursorOverlayOutput, from controller: CursorOverlayController) {
        switch output {
        case .requestDetach(let rect):
            // The shake that detaches the cursor also skips the intro video.
            if onShake() { return }
            model.detach(globalRect: rect)
        case .undockFlightFinished:
            model.undockFlightFinished()
        case .drawnVisualFadeDue:
            break  // The machine fades the current shape itself; the retained marks stay.
        case .highlightAutoDismissDue:
            // The highlight leaves.
            updateContent { $0.annotationHighlight = nil }
            // The dismissal also clears the highlight's state.
            model.mutate { $0.activeAnnotationHighlightID = nil }
        case .managerTeardown:
            // Tears down onboarding video state; the sequence owner is told through this.
            onManagerTeardown()
        case .returnFinished:
            // Every finished return clears the detected element fields.
            model.mutate {
                $0.detectedElementScreenLocation = nil
                $0.detectedElementDisplayFrame = nil
                $0.detectedElementBubbleText = nil
            }
        case .layer, .animate, .renderedPositionChanged, .startWelcomeAnimation:
            break  // Consumed by the controller.
        }
        _ = controller
    }

    public var onManagerTeardown: () -> Void = {}
    /// An overlay window came to exist: flights have a new display to route to.
    public var onOverlayCreated: () -> Void = {}
    public var onModelChange: (CompanionCursorState) -> Void = { _ in }
    /// A bubble this feature raised itself: goodbye, tour lines, notices. The voice lane's flag must not clear it.
    private var ownBubble = false

    private func handle(_ output: CompanionCursorOutput) {
        switch output {
        case .showGoodbyeBubble(let text, let hold, let fade):
            showBubble(text)
            let scheduler = platform.scheduler
            pendingGoodbye = [
                scheduler.after(hold) { [weak self] in self?.model.goodbyeFadeBegan() },
                scheduler.after(hold + fade) { [weak self] in
                    self?.model.goodbyeBubbleFinished()
                    self?.hideBubble()
                },
            ]
        case .animateGoodbyeOpacity:
            break  // The state already holds zero. The triangle stage animates it with `easeOut(0.6)`.
        case .showOverlayForDetach:
            lifecycle.showForDetach()
        case .cancelTransientHide:
            cancelTransientHide()
        case .didReattach:
            scheduleTransientHide()
        case .showDetachedClickPanel(let frame):
            manager.showDetachedPanel(
                around: frame,
                onHoverChanged: { [weak self] in self?.model.detachedHoverChanged($0) },
                onClicked: { [weak self] in self?.model.detachedCursorClicked() })
        case .hideDetachedClickPanel:
            manager.hideDetachedPanel()
        case .startRecordingFromDetachedClick:
            features?.companion?.beginVoiceCapture(source: .detachedCursorClick)
        case .stopRecording:
            features?.companion?.endVoiceCapture()
        case .analytics:
            break
        }
    }

    /// Without a hold it stays.
    public func showBubble(_ text: String, hold: TimeInterval? = nil, fadeOut: TimeInterval = 0.3) {
        ownBubble = true
        bubbleStream?.cancel()
        let tokens = Self.bubbleTokens(text)
        updateContent { $0.streamedCursorBubbleText = "" }
        model.mutate {
            $0.streamedCursorBubbleOpacity = 0
            $0.showStreamedCursorBubble = true
        }
        fadeBubbleIn()
        streamBubble(tokens[...], hold: hold, fadeOut: fadeOut)
    }

    private func streamBubble(_ tokens: ArraySlice<String>, hold: TimeInterval?, fadeOut: TimeInterval) {
        guard let next = tokens.first else {
            guard let hold else { return }
            bubbleStream = platform.scheduler.after(max(0, hold)) { [weak self] in
                guard let self, self.ownBubble else { return }
                self.model.mutate { $0.streamedCursorBubbleOpacity = 0 }
                self.bubbleStream = self.platform.scheduler.after(max(0, fadeOut)) { [weak self] in
                    guard let self, self.ownBubble else { return }
                    self.hideBubble()
                }
            }
            return
        }
        updateContent { $0.streamedCursorBubbleText += next }
        bubbleStream = platform.scheduler.after(Self.bubbleTokenPause(next)) { [weak self] in
            guard let self, self.ownBubble else { return }
            self.streamBubble(tokens.dropFirst(), hold: hold, fadeOut: fadeOut)
        }
    }

    /// After the trimmed token's last character, 0.32 s for `.`, `!` or `?`, 0.205 s for `,`, `;` or `:`; otherwise
    /// 0.112 s plus 0.01 s per character up to ten; 0.06 s for a token with nothing but space.
    static func bubbleTokenPause(_ token: String) -> TimeInterval {
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let last = trimmed.last else { return 0.06 }
        if ".!?".contains(last) { return 0.32 }
        if ",;:".contains(last) { return 0.205 }
        return 0.112 + 0.01 * Double(min(trimmed.count, 10))
    }

    static func bubbleTokens(_ text: String) -> [String] {
        var tokens: [String] = []
        var current = ""
        for character in text {
            current.append(character)
            if character.isWhitespace {
                tokens.append(current)
                current = ""
            }
        }
        if !current.isEmpty { tokens.append(current) }
        return tokens
    }

    /// One frame after the bubble is in the tree at 0, so the stage's `easeIn(0.4)` has a change to animate. The frame is this build's own.
    private func fadeBubbleIn() {
        bubbleFadeIn?.cancel()
        bubbleFadeIn = platform.scheduler.after(1.0 / 60) { [weak self] in
            self?.model.mutate { $0.streamedCursorBubbleOpacity = 1 }
        }
    }

    public func hideBubble() {
        ownBubble = false
        bubbleStream?.cancel()
        bubbleStream = nil
        model.mutate { $0.showStreamedCursorBubble = false }
        updateContent { $0.streamedCursorBubbleText = "" }
    }

    /// Applies to every display, and to overlays made later.
    public func updateContent(_ change: (inout CursorSurfaceContent) -> Void) {
        change(&content)
        let next = content
        controllers.forEach { $0.update(content: next) }
    }

    /// CompanionState onto the cursor's snapshot. Companion writes; this reads. The level goes straight to the bars.
    public func observe(_ state: CompanionState) {
        apply(state)
        state.$audioLevel
            .sink { [weak self] level in self?.audioLevel.level = CGFloat(level) }
            .store(in: &subscriptions)
        Publishers.MergeMany(
            state.$voiceState.map { _ in () }.eraseToAnyPublisher(),
            state.$recordingSource.map { _ in () }.eraseToAnyPublisher(),
            state.$cursorBubbleText.map { _ in () }.eraseToAnyPublisher(),
            state.$showsCursorBubble.map { _ in () }.eraseToAnyPublisher(),
            state.$isSecureCommerceCompatibilityModeActive.map { _ in () }.eraseToAnyPublisher(),
            state.$isSystemCaptureCompatibilityModeActive.map { _ in () }.eraseToAnyPublisher()
        )
        .receive(on: DispatchQueue.main)
        .sink { [weak self, weak state] in
            guard let self, let state else { return }
            MainActor.assumeIsolated { self.apply(state) }
        }
        .store(in: &subscriptions)
    }

    public func apply(_ state: CompanionState) {
        let firstTurn = defaults.bool(forKey: SharedPreferenceKey.firstVoiceTurnCompleted)
        if !ownBubble, content.streamedCursorBubbleText != state.cursorBubbleText, state.showsCursorBubble {
            updateContent { $0.streamedCursorBubbleText = state.cursorBubbleText }
        }
        let bubbleRises = (state.showsCursorBubble || ownBubble) && !model.state.showStreamedCursorBubble
        model.mutate {
            if bubbleRises { $0.streamedCursorBubbleOpacity = 0 }
            $0.voiceState = state.voiceState
            $0.lastRecordingStartSource = state.recordingSource
            $0.showStreamedCursorBubble = state.showsCursorBubble || self.ownBubble
            $0.isSecureCommerceCompatibilityModeActive = state.isSecureCommerceCompatibilityModeActive
            $0.isSystemCaptureCompatibilityModeActive = state.isSystemCaptureCompatibilityModeActive
            $0.hasUserCompletedFirstVoiceTurn = firstTurn
        }
        if bubbleRises { fadeBubbleIn() }
    }

    /// Observes displays only. What shows the overlay is `showOverlay`, from the launch gate and the paths named at its callers.
    public func start() {
        manager.startObservingScreenChanges()
    }

    public func stop() {
        cancelTransientHide()
        manager.stopObservingScreenChanges()
        hideOverlay()
    }

    /// Then `isOverlayVisible = true`.
    public func showOverlay() {
        cancelTransientHide()
        model.isOverlayVisible = true
        lifecycle.show()
    }

    public func showOverlayIfHidden() {
        if !model.isOverlayVisible || controllers.isEmpty { showOverlay() }
    }

    public func hideOverlay() {
        model.isOverlayVisible = false
        lifecycle.hide()
    }

    public func cancelTransientHide() {
        transientHide?.cancel()
        transientHide = nil
    }

    /// Only with the cursor disabled and the overlay up.
    public func scheduleTransientHide() {
        cancelTransientHide()
        guard !model.state.isHelpiiCursorEnabled, model.isOverlayVisible else { return }
        waitToHide()
    }

    private func waitToHide() {
        let state = model.state
        if state.detectedElementScreenLocation != nil || state.activeGuidedTargetID != nil || state.showStreamedCursorBubble {
            transientHide = platform.scheduler.after(0.2) { [weak self] in self?.waitToHide() }
            return
        }
        transientHide = platform.scheduler.after(1.0) { [weak self] in
            self?.transientHide = nil
            self?.hideOverlay()
        }
    }

    /// `isShakeToDetachEnabled` and `isHelpiiCursorEnabled` written from outside: applies at once, through the setter
    /// so turning shake off reattaches.
    public func syncFlagsFromDefaults() {
        if defaults.object(forKey: CursorDefaultsKeys.shakeToDetach) != nil {
            let shake = defaults.bool(forKey: CursorDefaultsKeys.shakeToDetach)
            if shake != model.state.isShakeToDetachEnabled { model.setShakeToDetachEnabled(shake) }
        }
        if defaults.object(forKey: CursorDefaultsKeys.cursorEnabled) != nil {
            let enabled = defaults.bool(forKey: CursorDefaultsKeys.cursorEnabled)
            if enabled != model.state.isHelpiiCursorEnabled { model.mutate { $0.isHelpiiCursorEnabled = enabled } }
        }
    }

    /// `SurfacesInterface.setAnnotationHold`: a nil argument leaves that field as it is.
    public func setAnnotationHold(held: Bool?, displayFrame: CGRect??) {
        model.mutate { state in
            if let held { state.shouldHoldAnnotationVisuals = held }
            if let displayFrame { state.activeAnnotationDisplayFrame = displayFrame }
        }
    }

    /// Global AppKit points. Nil clears. `SurfacesInterface.setGuidedTarget`. `radius` and `elementFrame` are global and
    /// draw the ring, `label` is the element's.
    public func setDetectedElement(screenLocation: CGPoint?, displayFrame: CGRect?, bubbleText: String?) {
        model.mutate {
            $0.detectedElementBubbleText = screenLocation == nil ? nil : bubbleText
            $0.detectedElementDisplayFrame = screenLocation == nil ? nil : displayFrame
            $0.detectedElementScreenLocation = screenLocation
        }
    }

    /// Nil clears every shape at once.
    public func setAnnotationShape(kind: AnnotationShapeKind?, globalPoints: [CGPoint], label: String?, displayFrame: CGRect?) {
        guard let kind, let first = globalPoints.first, let last = globalPoints.last, globalPoints.count >= 2 else {
            for controller in controllers {
                controller.updateContent {
                    $0.annotationShape = nil
                    $0.retainedAnnotationShapes = []
                    $0.annotationDrawnMarksOpacity = 1
                }
                controller.machine.annotationShapeChanged(nil)
            }
            return
        }
        let id = UUID()
        model.mutate { $0.activeAnnotationDisplayFrame = displayFrame }
        for controller in controllers {
            let display = controller.machine.display
            let here = display.contains(global: first)
            let local = globalPoints.map { display.local(fromGlobal: $0) }
            controller.updateContent { content in
                if let current = content.annotationShape, !content.retainedAnnotationShapes.contains(where: { $0.id == current.id }) {
                    content.retainedAnnotationShapes.append(current)
                }
                content.annotationDrawnMarksOpacity = 1
                content.annotationShape = here ? AnnotationShapeVisual(id: id, kind: kind, localPoints: local, label: label) : nil
            }
            let flight = AnnotationShapeFlight(
                id: id, firstPoint: display.local(fromGlobal: first), lastPoint: display.local(fromGlobal: last), usesEaseOutReveal: kind.usesEaseOutReveal)
            controller.machine.annotationShapeChanged(here ? flight : nil)
        }
    }

    /// The box on the display holding its centre, swept by that display's cursor; the other displays clear theirs. Nil
    /// takes it down everywhere.
    public func setAnnotationHighlight(globalRect: CGRect?, label: String?, displayFrame: CGRect?) {
        guard let globalRect else {
            model.mutate { $0.activeAnnotationHighlightID = nil }
            for controller in controllers {
                controller.updateContent { $0.annotationHighlight = nil }
                controller.machine.annotationHighlightChanged(nil)
            }
            return
        }
        let id = UUID()
        model.mutate {
            $0.activeAnnotationHighlightID = id
            $0.activeAnnotationDisplayFrame = displayFrame
        }
        let centre = CGPoint(x: globalRect.midX, y: globalRect.midY)
        for controller in controllers {
            let display = controller.machine.display
            let here = display.contains(global: centre)
            let a = display.local(fromGlobal: CGPoint(x: globalRect.minX, y: globalRect.minY))
            let b = display.local(fromGlobal: CGPoint(x: globalRect.maxX, y: globalRect.maxY))
            let local = CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
            controller.updateContent { $0.annotationHighlight = here ? AnnotationHighlightVisual(id: id, localRect: local) : nil }
            controller.machine.annotationHighlightChanged(here ? AnnotationHighlightFlight(id: id, localRect: local) : nil)
        }
    }

    public func setGuidedTarget(id: UUID?, screenLocation: CGPoint?, radius: CGFloat, elementFrame: CGRect?, label: String?) {
        guard let id, let screenLocation else {
            currentGuidedFlight = nil
            model.mutate { $0.activeGuidedTargetID = nil }
            updateContent { $0.guidedTarget = nil }
            controllers.forEach { $0.machine.guidedTargetChanged(nil) }
            return
        }
        let flight = GuidedTargetFlight(id: id, globalPoint: screenLocation)
        currentGuidedFlight = flight
        model.mutate { $0.activeGuidedTargetID = id }
        for controller in controllers {
            let here = controller.machine.display.contains(global: screenLocation)
            controller.machine.guidedTargetChanged(here ? flight : nil)
            let display = controller.machine.display
            let local = display.local(fromGlobal: elementFrame.map { CGPoint(x: $0.midX, y: $0.midY) } ?? screenLocation)
            let localFrame = elementFrame.map { frame -> CGRect in
                let a = display.local(fromGlobal: CGPoint(x: frame.minX, y: frame.minY))
                let b = display.local(fromGlobal: CGPoint(x: frame.maxX, y: frame.maxY))
                return CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
            }
            controller.updateContent {
                $0.guidedTarget = here ? GuidedTargetVisual(id: id, center: local, elementFrame: localFrame, radius: radius, label: label) : nil
            }
        }
    }
}

/// Reports its teardown, so the composition lets go of the controller it made for this window.
@MainActor
private final class PruningOverlayEntry: OverlayWindowEntry {
    private let inner: any OverlayWindowEntry
    private let onTearDown: () -> Void

    init(_ inner: any OverlayWindowEntry, onTearDown: @escaping () -> Void) {
        self.inner = inner
        self.onTearDown = onTearDown
    }

    func orderFrontRegardless() { inner.orderFrontRegardless() }
    func orderOut() { inner.orderOut() }
    func fadeOut(duration: TimeInterval, completion: @escaping () -> Void) { inner.fadeOut(duration: duration, completion: completion) }
    func tearDown(isRebuildingForDisplayChange: Bool) {
        inner.tearDown(isRebuildingForDisplayChange: isRebuildingForDisplayChange)
        onTearDown()
    }
}

/// `SurfacesInterface.cursorSettingsServices` over the one cursor model.
@MainActor
final class SurfacesCursorSettings: CursorSettingsServices {
    private unowned let cursor: CursorCoordinator
    private let defaults: UserDefaults

    init(cursor: CursorCoordinator, defaults: UserDefaults) {
        self.cursor = cursor
        self.defaults = defaults
    }

    var isCursorDocked: Bool { cursor.model.state.isHelpiiCursorDocked }

    func setCursorDocked(_ docked: Bool) {
        docked ? cursor.model.dock() : cursor.model.undock()
    }

    func cursorColorDidChange(hex: String) {
        cursor.model.mutate { $0.cursorColor = .matching(hex: hex) }
    }
}

/// Late-bound slot values. `drawnShapes` comes from Companion's annotation view, `onboardingVideo` from the player.
@MainActor
public final class CursorSlotContent: ObservableObject {
    @Published public var onboardingVideo: AnyView?
    @Published public var drawnShapes: AnyView?
    public init() {}
}

struct CursorSlotHost: View {
    @ObservedObject var content: CursorSlotContent
    let keyPath: KeyPath<CursorSlotContent, AnyView?>

    var body: some View { content[keyPath: keyPath] ?? AnyView(EmptyView()) }
}
