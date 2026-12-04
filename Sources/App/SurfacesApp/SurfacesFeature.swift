import AppKit
import HelpiiDesign
import Combine
import CursorLayers
import CursorMotionKit
import DrawingPen
import EdgeDeckKit
import Foundation
import LessonsKit
import NotchUI
import NotchCore
import OnboardingKit
import AppCore
import SettingsKit
import SwiftUI
import SystemContext
import TakeoverKit

/// Everything floating on screen except the canvas. Building opens nothing; `start()` does. Conforms to `SurfacesInterface`.
@MainActor
public final class SurfacesFeature: SurfacesInterface {
    public let cursor: CursorCoordinator
    public let notch: NotchCoordinator
    public let edge: EdgeDeckCoordinator
    public let onboarding: OnboardingCoordinator
    public let platform: SurfacesPlatform
    /// Other features' content for the notch's slots and peek tabs. Weak, late bound by the shell.
    public weak var content: (any SurfacesContentProviding)?

    let environment: AppContext
    private let yield: NotchPickerYield
    private lazy var cursorSettings = SurfacesCursorSettings(cursor: cursor, defaults: environment.defaults)
    private lazy var lessonSurfaces = NotchLessonSurfaces(notch: notch)
    private var subscriptions: Set<AnyCancellable> = []
    private var started = false
    var occlusionObserver: NSObjectProtocol?
    var missionWatch: HelpiiMissionControlWatchRun?

    public init(
        environment: AppContext, platform: SurfacesPlatform, flightHost: (any LaunchFlightPanelHosting)? = nil,
        onboardingClock: any OnboardingClock = SystemOnboardingClock()
    ) {
        self.environment = environment
        self.platform = platform
        let cursor = CursorCoordinator(platform: platform, defaults: environment.defaults)
        cursor.features = environment.features
        cursor.capture = environment.capture
        self.cursor = cursor
        let notch = NotchCoordinator(environment: environment, platform: platform)
        self.notch = notch
        yield = NotchPickerYield(notch: notch)
        let notchState = EdgeNotchState(notch: notch)
        edge = EdgeDeckCoordinator(
            environment: environment, platform: platform, notch: notchState, pointerSource: cursor.pointerSource, flightHost: flightHost,
            isYielding: { [weak notch] in notch?.isYieldingToPicker ?? false },
            notchScreen: { [weak notch] in platform.notchSymbolScreen(notch?.shell.windows.activeExpansionDisplayIdentifier) },
            areVisualsSuppressed: { [state = environment.companionState] in state.isCompatibilityModeActive })
        onboarding = OnboardingCoordinator(environment: environment, platform: platform, cursor: cursor, notch: notch, clock: onboardingClock)
        notch.content = { [weak self] in self?.content }
        notch.pointerEvents = SharedNotchPointerEvents(source: cursor.pointerSource)
        notch.isHomeFrontCardVisible = { [weak edge] in
            guard let model = edge?.engine.model else { return false }
            return !model.items.isEmpty && !model.isTabTucked
        }
        wire(notchState: notchState)
    }

    private func wire(notchState: EdgeNotchState) {
        cursor.observe(environment.companionState)
        notch.cursorSnapshot = { [weak cursor] world in
            guard let state = cursor?.model.state else { return }
            world.isHelpiiCursorDocked = state.isHelpiiCursorDocked
            world.isHelpiiCursorFlying = state.isHelpiiCursorFlying
        }
        cursor.onModelChange = { [weak self] state in
            guard let self else { return }
            let world = self.notch.shell.presenter.world
            if world.isHelpiiCursorDocked != state.isHelpiiCursorDocked || world.isHelpiiCursorFlying != state.isHelpiiCursorFlying {
                self.notch.refresh()
            }
        }
        // The voice pill's arc copy shows over the deck while the deck's arc holds the notch.
        edge.voicePill = { [weak self] in self?.notch.voicePillView(.arc) ?? AnyView(EmptyView()) }
        // The fan holds the notch through the resolver's `held` (NotchCore `isNotchHeldOpenByArc`).
        edge.engine.model.$isOpen
            .dropFirst()
            .sink { [weak self] isOpen in
                self?.notch.mutatePresenter { presenter, now in
                    presenter.isNotchHeldOpenByArc = isOpen
                    presenter.recompute(now: now)
                }
            }
            .store(in: &subscriptions)
        notch.onHoverDwell = { [weak self] dwell in
            guard let self else { return }
            // A dwell that starts warms the agents' file index before the peek opens.
            if dwell != nil { self.environment.features.work?.refreshAgentFileIndex() }
            let scheduler = self.platform.scheduler
            let now = self.platform.now()
            self.cursor.updateContent {
                $0.notchHoverDwell = dwell.map {
                    // The dwell ring runs in the scheduler's clock.
                    NotchHoverDwellVisual(startedAt: scheduler.now - now.timeIntervalSince($0.startedAt), duration: $0.duration)
                }
            }
        }
        notch.onFullscreenHostChanged = { [weak self] id in self?.edge.controller.fullscreenDisplayChanged(id) }
        notch.onFoldedForEdge = { [weak self] reason in self?.edge.engine.close(keepArcOpen: false, animated: true, reason: reason) }
        notch.onVisibleSurfaces = { [weak self] surfaces in
            NotificationCenter.default.post(name: Notification.Name(NotchNotificationName.visibleSurfacesDidChange), object: nil, userInfo: ["surfaces": Array(surfaces.values)])
            guard let self else { return }
            let display = self.notch.shell.windows.activeExpansionDisplayIdentifier
            let frame = display.flatMap { surfaces[$0] } ?? surfaces.values.first
            let closed = NotchGeometry.closedSize(for: self.notch.shell.environment.screens.primaryNotchScreen)
            self.edge.controller.notchSurfaceChanged(frame, compactSize: closed)
            if let display { self.edge.controller.notchOpened(onDisplay: display) }
        }
        notch.onPresentationChanged = { [weak self] _ in
            guard let self else { return }
            self.edge.engine.notchTabChanged(name: self.notch.shell.presenter.tabs.selected.name)
        }
        cursor.model.mutate { $0.isNotchTextInputActive = false }
        notch.onTextInputPresentedForCursor = { [weak self] active in
            self?.cursor.model.mutate { $0.isNotchTextInputActive = active }
        }
        yield.onChange = { [weak self] in
            guard let self else { return }
            let yielding = self.notch.isYieldingToPicker
            self.cursor.lifecycle.setYieldingToWindowPicker(yielding)
            self.edge.controller.systemPickerYieldChanged()
            self.edge.flightPlayer.systemPickerYieldChanged()
        }
        NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification, object: environment.defaults)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.cursor.syncFlagsFromDefaults()
                }
            }
            .store(in: &subscriptions)
    }

    /// Shell, once after every feature is built and `environment.features` is filled. Orders overlay windows and notch panels front.
    public func start() {
        guard !started else { return }
        started = true
        notch.chatView.liveWork = environment.features.work?.notchLiveWork
        edge.controller.fileThumbnails = edge.thumbnails
        if platform.runsLiveDrivers { observeOcclusionForMissionControl() }
        cursor.start()
        showOverlayAtLaunchIfAllowed()
        notch.start()
        edge.controller.start()
        edge.membershipChanged()
        onboarding.launch()
    }

    /// Last step of `CM.start`: onboarded, permissions, cursor enabled, no compatibility mode.
    func showOverlayAtLaunchIfAllowed() {
        let state = cursor.model.state
        guard environment.defaults.bool(forKey: SharedPreferenceKey.onboardingCompleted), state.isHelpiiCursorEnabled, !state.isCompatibilityModeActive,
            [PermissionKind.microphone, .accessibility, .screenRecording].allSatisfy({ platform.permissions.isGranted($0) })
        else { return }
        cursor.showOverlay()
    }

    public func stop() {
        guard started else { return }
        started = false
        if let occlusionObserver { NotificationCenter.default.removeObserver(occlusionObserver) }
        occlusionObserver = nil
        missionWatch?.task.cancel()
        missionWatch = nil
        edge.controller.stop()
        notch.stop()
        cursor.stop()
    }

    // MARK: SurfacesInterface

    public func showJobInNotchChat(jobID: String) -> Bool { notch.showJobInChat(jobID: jobID) }
    public func showJobReportInNotch(jobID: String) -> Bool { notch.showJobReport(jobID: jobID, source: .arcCard) }

    public func showNotice(_ notice: SurfaceNotice) {
        cursor.showBubble(notice.text, hold: notice.duration)
    }

    public func setGuidedTarget(id: UUID?, screenLocation: CGPoint?, radius: CGFloat, elementFrame: CGRect?, label: String?) {
        cursor.setGuidedTarget(id: id, screenLocation: screenLocation, radius: radius, elementFrame: elementFrame, label: label)
    }

    public func setDetectedElement(screenLocation: CGPoint?, displayFrame: CGRect?, bubbleText: String?) {
        cursor.setDetectedElement(screenLocation: screenLocation, displayFrame: displayFrame, bubbleText: bubbleText)
    }

    public func setAnnotationHighlight(globalRect: CGRect?, label: String?, displayFrame: CGRect?) {
        cursor.setAnnotationHighlight(globalRect: globalRect, label: label, displayFrame: displayFrame)
    }

    public func setAnnotationShape(kind: String?, globalPoints: [CGPoint], label: String?, displayFrame: CGRect?) {
        cursor.setAnnotationShape(kind: kind.flatMap(AnnotationShapeKind.init(name:)), globalPoints: globalPoints, label: label, displayFrame: displayFrame)
    }

    public func setAnnotationHold(held: Bool?, displayFrame: CGRect??) {
        cursor.setAnnotationHold(held: held, displayFrame: displayFrame)
    }

    public var systemPickerYield: any SystemPickerYielding { yield }

    /// Yield to a system window picker or Mission Control: notch panels, overlays, the deck and flights all order out.
    public func setPickerYield(_ reason: HelpiiSystemWindowPickerYield.Reason, active: Bool) { yield.set(reason, active: active) }

    private var pickerWatch: (watch: HelpiiSystemWindowPickerWatch, task: any CursorScheduledTask)?

    /// `HelpiiSystemWindowPickerWatch`. Called by whoever starts a capture picker. A start during a watch extends it.
    public func beginWindowPickerWatch() {
        if var current = pickerWatch {
            current.watch.restart(at: platform.now())
            pickerWatch = current
            return
        }
        let task = platform.scheduler.every(HelpiiSystemWindowPickerWatch.pollInterval) { [weak self] in self?.pollPickerWatch() }
        pickerWatch = (HelpiiSystemWindowPickerWatch(startedAt: platform.now()), task)
    }

    func pollPickerWatch() {
        guard var current = pickerWatch else { return }
        let seen = platform.captureUIState()
        let result = current.watch.observe(present: seen.isCaptureUIOnScreen, picker: seen.isWindowSelectionActive, now: platform.now())
        if result.yieldOn { yield.set(.windowPicker, active: true) }
        if result.step == .stop {
            current.task.cancel()
            pickerWatch = nil
            yield.set(.windowPicker, active: false)
        } else {
            pickerWatch = current
        }
    }
    public var cursorSettingsServices: any CursorSettingsServices { cursorSettings }
    public var lessonNotchSurfaces: any LessonNotchSurfaces { lessonSurfaces }

    /// One-way: a pen stroke publisher sink for Companion's `PenCursorController.Environment(publishFollowerStroke:)`.
    public func publishPenStroke(_ stroke: PenStrokeMessage) { cursor.penStrokes.send(stroke) }
    public var penHandoff: PenHandoff { cursor.penHandoff }
}

@MainActor
final class NotchPickerYield: SystemPickerYielding {
    private unowned let notch: NotchCoordinator
    var onChange: () -> Void = {}

    init(notch: NotchCoordinator) { self.notch = notch }

    nonisolated var isYielding: Bool { MainActor.assumeIsolated { notch.isYieldingToPicker } }

    func set(_ reason: HelpiiSystemWindowPickerYield.Reason, active: Bool) {
        notch.setPickerYield(reason, active: active)
        onChange()
    }
}

/// `EdgeShelfNotchState` over the presenter.
@MainActor
final class EdgeNotchState: EdgeShelfNotchState {
    private unowned let notch: NotchCoordinator

    init(notch: NotchCoordinator) { self.notch = notch }

    var isTabHome: Bool { notch.shell.presenter.tabs.selected == .home }
    var isLiveEventAgentPeek: Bool { notch.shell.presenter.presentation.isAgentPeek }
    var isHeldOpen: Bool { notch.shell.presenter.isHeldOpen }
    func shelfDidClose(reason: String) {
        notch.mutatePresenter { presenter, now in presenter.isNotchHeldOpenByArc = false; presenter.recompute(now: now) }
    }
}

/// `LessonNotchSurfaces`: the visible notch surface on a screen frame.
@MainActor
final class NotchLessonSurfaces: LessonNotchSurfaces {
    private unowned let notch: NotchCoordinator

    init(notch: NotchCoordinator) { self.notch = notch }

    func visibleSurface(onScreenFrame frame: CGRect) -> CGRect? {
        notch.shell.windows.instances.values.map(\.lastAppliedFrame).first { !$0.isNull && frame.intersects($0) }
    }
}
