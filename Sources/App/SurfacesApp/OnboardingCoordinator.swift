import AppKit
import HelpiiDesign
import HelpiiSound
import Combine
import CursorLayers
import CursorMotionKit
import Foundation
import NotchChatUI
import NotchCore
import NotchUI
import OnboardingKit
import os
import AppCore
import SwiftUI

/// What the tour needs from other features: the model turns behind the interview and plan, the drawing stage and voice
/// warm-up. Added by this feature, the shell connects it. With none attached the tour degrades as its safe defaults say.
@MainActor
public protocol OnboardingBackend: AnyObject {
    func startInterviewSession(opener: String)
    func sendInterviewAnswer(_ text: String, note: String)
    func endInterviewSession()
    func interviewReplyState() -> (replyDone: Bool, quiet: Double)
    /// The user's own Anthropic call (`OnboardingStarterPlanBuilding`).
    func buildStarterPlan(_ request: OnboardingStarterPlanRequest) async throws -> OnboardingStarterPlanResponse
    func starterPlanRequest(transcript: [OnboardingInterviewTranscriptLine]) -> OnboardingStarterPlanRequest
    func applyStarterPlan(_ plan: OnboardingStarterPlanResponse) -> [String]
    func hasStarterCast() -> Bool
    func beginDrawnTour(noteJSON: String)
    func drawnTourSnapshot() -> (liveDrawing: Bool, streaming: Bool, voiceIdle: Bool)
    func endDrawnTour(outcome: DrawnTourWaitLoop.Outcome)
    func revealBeats() -> [RevealBeat]
    func drawSnapshot() -> DrawStageSnapshot
    func clearAnnotations()
    func clearCanvasIfDrawingVisible()
    func voiceEffect(_ effect: TutorialEffect)
    var driveHost: (any OnboardingDriveHost)? { get }
    var firstName: String? { get }
    /// Whether nothing is playing or waiting to play. Nil when the lane gives no reading, so a reveal beat doesn't wait on it.
    func revealSpeechQuiet() -> Bool?
    /// The voice's running counts of responses whose audio arrived and whose playback began (`realtimeResponseAudioPlaybackBeganCount`). Nil when the lane gives no reading.
    func speechAudioCounts() -> (arrived: Int, began: Int)?
    func interviewLeft()
    /// Starts the one model turn that writes the beats' lines.
    func beginHomeTourBook(beats: [RevealBeat], holdShortcut: String, interview: [String])
    /// `done` once that turn ended, then the beat's line if it wrote one.
    func homeTourLine(key: String) -> (done: Bool, line: String?)
    func starterSlug(for helpii: OnboardingStarterHelpii) -> String
    func plannedTourCards() -> [DrawnTourNote.PlannedCard]
    /// Starts the finale's drawing turn with its program held until `adoptDrawnTourPrefetch`. False when the lane can't
    /// hold a turn; Show me then starts fresh.
    func startDrawnTourPrefetch(noteJSON: String) -> Bool
    /// Releases the held turn. False when it is gone; the composition then starts fresh.
    func adoptDrawnTourPrefetch() -> Bool
    /// Cancels the held turn.
    func discardDrawnTourPrefetch(reason: String)
    /// `activeOneBrainTurnCount != 0` for the prefetch gate. Nil: the composition reads the voice state instead.
    func hasActiveVoiceTurn() -> Bool?
}

public extension OnboardingBackend {
    func revealSpeechQuiet() -> Bool? { nil }
    func speechAudioCounts() -> (arrived: Int, began: Int)? { nil }
    func interviewLeft() {}
    func beginHomeTourBook(beats: [RevealBeat], holdShortcut: String, interview: [String]) {}
    func homeTourLine(key: String) -> (done: Bool, line: String?) { (true, nil) }
    func starterSlug(for helpii: OnboardingStarterHelpii) -> String { helpii.key }
    func plannedTourCards() -> [DrawnTourNote.PlannedCard] { [] }
    func startDrawnTourPrefetch(noteJSON: String) -> Bool { false }
    func adoptDrawnTourPrefetch() -> Bool { false }
    func discardDrawnTourPrefetch(reason: String) {}
    func hasActiveVoiceTurn() -> Bool? { nil }
}

/// The scripted drive's take-over surface: the driving notch and the input hold. Connected by the shell.
@MainActor
public protocol SurfacesDriveOverlaying: AnyObject {
    func begin(status: String)
    func update(status: String)
    /// The 45 s input hold, after the intro line.
    func beginInputHold()
    func end()
}

enum SurfacesOnboardingError: Error { case noBackend }

/// Resolves named reference media through the spine's assets.
struct ReferenceMediaLoader: OnboardingMediaLoading {
    let assets: BundledAssets

    func url(forMediaNamed name: String) -> URL? {
        assets.url(fileName: name) ?? assets.url(named: name, extensions: ["mp4", "m4a", "mov"])
    }
}

private final class LatePlanBuilder: OnboardingStarterPlanBuilding, @unchecked Sendable {
    @MainActor weak var backend: (any OnboardingBackend)?

    func buildPlan(_ request: OnboardingStarterPlanRequest) async throws -> OnboardingStarterPlanResponse {
        guard let backend = await MainActor.run(body: { backend }) else { throw SurfacesOnboardingError.noBackend }
        return try await backend.buildStarterPlan(request)
    }
}

/// First-run intro, video, permission cards, tour and replay.
@MainActor
public final class OnboardingCoordinator: ObservableObject, OnboardingTourHost {
    /// Reading the Keychain to check would prompt at launch, so whoever saves the key marks this.
    public static let providerConnectedKey = "heyhelpii.providerConnected"
    public static let firstLaunchDateKey = "heyhelpii.firstLaunchDate"

    public let tour: OnboardingTourController
    public private(set) var sequence: OnboardingSequence
    @Published public private(set) var permissions = PermissionFlowMachine()
    public let media: any OnboardingMediaLoading
    public weak var backend: (any OnboardingBackend)? { didSet { planBuilder.backend = backend } }
    public private(set) var video: (any OnboardingVideoPlaying)?
    public private(set) lazy var tourWindow: OnboardingTutorialWindowController = {
        let window = OnboardingTutorialWindowController()
        window.capturePolicy = environment.capture.onboardingCapturePolicy
        return window
    }()
    public private(set) lazy var introWindow: PreSignInIntroWindowController = {
        let window = PreSignInIntroWindowController()
        window.capturePolicy = environment.capture.onboardingCapturePolicy
        window.onClose = { [weak self] in self?.introClosed() }
        return window
    }()

    private let environment: AppContext
    private let platform: SurfacesPlatform
    private unowned let cursor: CursorCoordinator
    private unowned let notch: NotchCoordinator
    private let planBuilder: LatePlanBuilder
    private var subscriptions: Set<AnyCancellable> = []
    private var promptTimer: (any CursorScheduledTask)?
    private var permissionPoll: (any CursorScheduledTask)?
    private var celebrationHold: (kind: PermissionKind, task: any CursorScheduledTask)?
    private var typedTurnOpen = false
    private var gateTask: (any CursorScheduledTask)?
    private var videoTick: (any CursorScheduledTask)?
    /// Was read at digest level only (cursor-visual). Own wording, from the confirmed-skip behavior.
    static let defaultSkipHint = "press esc twice to skip"
    private var mic: TutorialMicLevelMonitor?
    private var modifiers: HelpiiModifierFlagsChangeMonitor?
    private var drive: OnboardingDriveDemo?
    private var driveState: AnyCancellable?
    public weak var driveOverlay: (any SurfacesDriveOverlaying)?
    private var introWelcomeShown = false
    private var settingsSeenFrontmost: Set<PermissionKind> = []
    private var visibilityPoll: (any CursorScheduledTask)?
    private var stopClickMonitor: (() -> Void)?
    /// Refreshed while the tour window exists.
    private var tourPanelVisible = true
    private var isTourWindowShown = false
    /// The mouse and keyboard behind the demo. Real by default; only posts once the user pressed Continue on the drive step.
    public var driveActing: any SurfacesDriveActing = LiveSurfacesDriveActing()
    private lazy var ownDriveHost = SurfacesDriveHost(
        notch: notch, sound: platform.sound, features: environment.features, acting: driveActing, overlay: { [weak self] in self?.driveOverlay },
        quiet: { [weak self, state = environment.companionState] in state.voiceState == .idle && self?.backend?.revealSpeechQuiet() != false },
        audioBegan: { [weak self] in self?.backend?.speechAudioCounts()?.began }, clock: tour.clock)
    private let hatchOverlay = IntroHatchFlightOverlay()
    public private(set) lazy var guide = SurfacesPermissionGuide(
        host: platform.makePermissionGuidePanel { [capture = environment.capture] in capture.excludeFromOwnCapture($0) }, scheduler: platform.scheduler, cursor: cursor,
        windows: platform.settingsWindows, screenFrame: { NSScreen.main?.visibleFrame ?? .zero }, isSettingsFrontmost: platform.isSystemSettingsFrontmost)
    public private(set) lazy var tourDirector: SurfacesTourDirector = {
        let director = SurfacesTourDirector(
        host: platform.makeTourPanels(environment.capture),
        sound: platform.sound, scheduler: platform.scheduler, now: platform.now, reduceMotion: platform.reduceMotion, visibleFrame: { NSScreen.main?.visibleFrame ?? .zero })
        director.cursorBubble = { [weak self] text, duration in
            // The duration is the hold after the text has streamed.
            self?.cursor.showBubble(text, hold: duration)
        }
        return director
    }()
    /// Set by `SurfacesFeature`: the Stage Manager reading goes through the platform for tests.
    func platformStageManagerEnabled() -> Bool { platform.stageManagerEnabled() }
    private var videoShown = false

    init(environment: AppContext, platform: SurfacesPlatform, cursor: CursorCoordinator, notch: NotchCoordinator, clock: OnboardingClock) {
        self.environment = environment
        self.platform = platform
        self.cursor = cursor
        self.notch = notch
        sequence = OnboardingSequence(defaults: environment.defaults)
        media = ReferenceMediaLoader(assets: environment.assets)
        let builder = LatePlanBuilder()
        planBuilder = builder
        tour = OnboardingTourController(host: nil, defaults: environment.defaults, clock: clock, planBuilder: builder)
        tour.host = self
        refreshPermissions()
        wire()
    }

    /// The intro on screen. It is told when a model provider connects or disconnects (`connectionChanged`), which it
    /// records without moving its page. The window's content owns it.
    public private(set) weak var introModel: PreSignInIntroViewModel?
    public var isConnected: Bool { environment.defaults.bool(forKey: Self.providerConnectedKey) }
    public var flags: OnboardingFlags { OnboardingFlags(defaults: environment.defaults, connected: isConnected) }

    public func markProviderConnected(_ connected: Bool = true) {
        environment.defaults.set(connected, forKey: Self.providerConnectedKey)
        introModel?.connectionChanged(connected)
        notch.refresh()
    }

    private func wire() {
        notch.onboardingSnapshot = { [weak self] world in self?.fill(&world) }
        notch.onboardingCard = { [weak self] _ in
            guard let self else { return AnyView(EmptyView()) }
            return AnyView(self.card)
        }
        notch.tutorialInvite = { [weak self] isResume, _ in
            guard let self else { return AnyView(EmptyView()) }
            return AnyView(
                NotchTutorialInviteSurface(mode: isResume ? .resume : .invite, showsContinueCTA: self.resumeShowsContinue) { [weak self] in
                    Self.flowLog.notice("invite pressed resume=\(isResume, privacy: .public)")
                    isResume ? self?.tour.resumeFromNotch() : self?.tour.start()
                })
        }
        notch.handFocusToTutorial = { [weak self] in self?.tourWindow.bringForward() }
        notch.takeoverComposer.$draft
            .dropFirst()
            .sink { [weak self] draft in self?.tour.composerTyped(draft.text) }
            .store(in: &subscriptions)
        notch.composerHost.sendGate = { [weak self] in self?.tour.composerSendRequested() ?? true }
        notch.onTextInputPresented = { [weak self] presented in
            guard let self else { return }
            self.tour.setComposerInputActive(presented)
            if presented { self.tour.composerOpened() }
        }
        notch.onTutorialComposerClosed = { [weak self] in self?.tour.composerDismissedByUser() }
        tour.$machine
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.notch.refresh() } }
            .store(in: &subscriptions)
        cursor.onManagerTeardown = { [weak self] in self?.stopVideo() }
        environment.companionState.$voiceState
            .scan((CompanionVoiceState.idle, CompanionVoiceState.idle)) { ($0.1, $1) }
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] pair in MainActor.assumeIsolated { self?.voiceChanged(from: pair.0, to: pair.1) } }
            .store(in: &subscriptions)
        cursor.welcomeAllowed = { [weak self] in self?.flags.hasCompletedOnboarding ?? false }
        cursor.onShake = { [weak self] in
            guard let self, self.sequence.showOnboardingVideo else { return false }
            self.skipVideo()
            return true
        }
        environment.companionState.$isTextResponseInProgress
            .sink { [weak self] busy in
                guard let self else { return }
                self.tour.notchTextResponseInProgress = busy
                if busy { self.typedTurnOpen = true } else { self.typedTurnEnded() }
            }
            .store(in: &subscriptions)
        environment.companionState.$textResponseHasFinishedStreaming
            .filter { $0 }
            .sink { [weak self] _ in self?.typedTurnEnded() }
            .store(in: &subscriptions)
        let center = NotificationCenter.default
        center.publisher(for: OnboardingNotification.requestIntroAttention)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.introWindow.bringForward() } }
            .store(in: &subscriptions)
        center.publisher(for: OnboardingNotification.introReset)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.introWasReset() } }
            .store(in: &subscriptions)
    }

    // MARK: Snapshot for the presenter

    private func fill(_ world: inout NotchCompanionSnapshot) {
        let flags = flags
        world.isAuthenticated = flags.connected
        world.hasCompletedOnboarding = flags.hasCompletedOnboarding
        world.hasAcknowledgedPermissionIntro = flags.hasAcknowledgedPermissionIntro
        world.hasDismissedPreSignInIntro = flags.hasDismissedIntro
        world.permissionsGranted = permissions.allGranted
        world.tutorialPhase = Self.notchPhase(tour.machine.phase)
        world.tutorialComposerCountdownArmedAt = tour.machine.composerArmedAt
        world.isOnboardingIntroSequenceActive = sequence.isIntroSequenceActive
        world.isOnboardingIntroActive = sequence.isIntroSequenceActive || sequence.showOnboardingVideo
        world.isOnboardingRevealHoldingHome = tour.holdingHome
        world.isTutorialPanelVisible = isTourWindowShown && tourPanelVisible
    }

    /// `showsContinueCTA` is the negation of the visibility heuristic.
    private var resumeShowsContinue: Bool {
        if case .onboardingTutorialResume(let shows)? = notch.root.presentation.liveEvent { return shows }
        return true
    }

    /// The same raw values on both sides; NotchCore and OnboardingKit each declare the enum.
    static func notchPhase(_ phase: OnboardingKit.OnboardingTutorialPhase) -> NotchCore.OnboardingTutorialPhase {
        switch phase {
        case .inactive: return .inactive
        case .invitePresented: return .invitePresented
        case .running(let step):
            guard let mapped = NotchCore.OnboardingTutorialStep(rawValue: UInt8(step.rawValue)) else { return .inactive }
            return .running(mapped)
        }
    }

    // MARK: Launch

    public func launch() {
        let flags = flags
        if flags.shouldShowIntro {
            showIntro()
        } else if flags.launchOpensNotch(allPermissionsGranted: permissions.allGranted) {
            perform(.postShowPanel)
        }
    }

    private func showIntro() {
        let model = makeIntroModel()
        let colors = OverlayCursorColorChoice.allCases.map { Self.color($0) }
        let accent = Self.color(cursor.model.state.cursorColor)
        introWindow.show(
            content: PreSignInIntroModalView(model: model, colors: colors, accent: accent) { [weak self] height in
                self?.introWindow.contentHeightChanged(height)
            })
    }

    func makeIntroModel() -> PreSignInIntroViewModel {
        let defaults = environment.defaults
        let model = PreSignInIntroViewModel(
            flow: PreSignInIntroFlow(languageStepEnabled: defaults.bool(forKey: OnboardingDefaultsKey.languageStepEnabled)), isConnected: isConnected, clock: tour.clock)
        introModel = model
        model.displayName = backend?.firstName
        model.reducesMotion = platform.reduceMotion
        model.languages = introLanguages
        model.onSaveLanguages = { [weak self] codes in self?.environment.defaults.set(codes, forKey: "selectedVoiceLanguageCodes") }
        let sound = platform.sound
        model.loadSetup = { [weak self] in self?.introSetupModels() }
        model.requestFlight = { [weak self] landed in self?.flyHatch(landed: landed) ?? landed() }
        model.onChime = { chime, volume in Self.chime(chime).map { sound.playThroughB($0, volume: volume) } }
        model.onPickColor = { [weak self] index in
            guard let self, let choice = OverlayCursorColorChoice(rawValue: index) else { return }
            self.environment.defaults.set(choice.hex, forKey: SharedPreferenceKey.cursorColorHex)
            self.cursor.model.mutate { $0.cursorColor = choice }
        }
        model.onSaveDiscovery = { [weak self] channel, detail in
            self?.environment.defaults.set(channel.rawValue, forKey: OnboardingDefaultsKey.discoveryChannel)
            self?.environment.defaults.set(detail, forKey: OnboardingDefaultsKey.discoveryChannelOther)
        }
        model.onHandoffToNotch = { [weak self] in
            self?.handOffIntroToNotch()
        }
        return model
    }

    /// The models behind the intro's model page and voice page: the ones Settings > API Keys and Voice use, so a key
    /// saved in the intro is the key Settings shows and the voice picked there is the voice that speaks. Nil unless Work
    /// offers all three. The intro asks when the person leaves its welcome page, not when its window opens: making the
    /// voice model makes every Settings page model, and that looks at the saved model key.
    func introSetupModels() -> OnboardingSetupModels? {
        guard let work = environment.features.work,
              let modelKeys = work.modelKeyCard, let voiceKeys = work.voiceKeyCard, let voices = work.voiceSettingsModel else { return nil }
        return OnboardingSetupModels(modelKeys: modelKeys, voiceKeys: voiceKeys, voices: voices)
    }

    /// The language catalog, set by the shell.
    public var introLanguages: [(code: String, name: String)] = []

    /// Dismissal waits for the permission intro's button.
    func handOffIntroToNotch() {
        introWindow.orderOutForHandoff()
        introWelcomeShown = true
        notch.mutatePresenter { presenter, now in
            presenter.introHomeWelcomeActive = true
            presenter.introHomeWelcomeAutoShownPin = true
            presenter.recompute(now: now)
        }
    }

    /// The panel has no close control, so it only closes when the app quits. Quitting is not finishing: the intro comes
    /// back at the next launch until the person has walked it to its end (`acknowledgePermissionIntro` marks that).
    private func introClosed() {
        introModel = nil
    }

    private func introWasReset() {
        guard flags.shouldShowIntro else { return }
        showIntro()
    }

    /// True when it acted; Home's own path stays with the shell.
    public func handleReopen() -> Bool {
        let flags = flags
        if flags.shouldShowIntro, !notch.shell.presenter.introHomeWelcomeActive {
            NotificationCenter.default.post(name: OnboardingNotification.requestIntroAttention, object: nil)
            return true
        }
        if isTourWindowShown {
            tourWindow.bringForward()
            return true
        }
        return false
    }

    /// The mark flies from where it sits in the intro panel (`HatchFlight.startPoint`) to the notch. Peek follows the
    /// events.
    func flyHatch(landed: @escaping @MainActor () -> Void) {
        guard platform.runsLiveDrivers, let screen = NSScreen.main else {
            handleHatchEvent(.landed, landed: landed)
            handleHatchEvent(.completed, landed: {})
            return
        }
        let start = introWindow.panel.map { HatchFlight.startPoint(panelFrame: $0.frame, railWidth: IntroWindowMetrics.railWidth) }
            ?? CGPoint(x: screen.frame.midX, y: screen.frame.midY)
        let notchWidth = screen.auxiliaryTopLeftArea.map { screen.frame.width - $0.width * 2 } ?? 0
        let landing = HatchFlight.landingPoint(screen: screen.frame, hardwareNotchWidth: notchWidth, hasHardwareNotch: screen.safeAreaInsets.top > 0)
        hatchOverlay.fly(color: Self.color(cursor.model.state.cursorColor), start: start, landing: landing, screen: screen, clock: tour.clock) { [weak self] event in
            self?.handleHatchEvent(event, landed: landed)
        }
    }

    func handleHatchEvent(_ event: HatchFlight.Event, landed: @MainActor () -> Void) {
        switch event {
        case .notchShouldExpand:
            notch.mutatePresenter { presenter, now in
                presenter.introHelpiiPeekActive = true
                presenter.recompute(now: now)
            }
        case .landed:
            landed()
        case .peekFinishing, .completed:
            notch.mutatePresenter { presenter, now in
                presenter.introHelpiiPeekActive = false
                presenter.recompute(now: now)
            }
        }
    }

    static func color(_ choice: OverlayCursorColorChoice) -> Color {
        Color(nsColor: NSColor(hexString: choice.hex))
    }

    // MARK: Notch card

    private var card: NotchOnboardingCardSurface {
        NotchOnboardingCardSurface(
            block: flags.notchBlock(pending: permissions.active), permissionCard: permissions.card,
            permissionIntroButtonTitle: notch.shell.presenter.introHomeWelcomeActive ? "Let's start" : "Got it",
            actions: .init(
                connect: { [weak self] in self?.environment.features.work?.openSettings(section: .apiKeys) },
                acknowledgePermissionIntro: { [weak self] in self?.acknowledgePermissionIntro() },
                primaryPermission: { [weak self] in self?.requestPermission($0) },
                meet: { [weak self] in self?.startOnboarding() }))
    }

    public func acknowledgePermissionIntro() {
        let result = sequence.acknowledgePermissionIntro(
            introHomeWelcomeActive: notch.shell.presenter.introHomeWelcomeActive, allPermissionsGranted: permissions.allGranted)
        if notch.shell.presenter.introHomeWelcomeActive {
            introModel = nil
            notch.mutatePresenter { presenter, now in
                presenter.introHomeWelcomeActive = false
                presenter.introHomeWelcomeAutoShownPin = false
                presenter.recompute(now: now)
            }
        }
        perform(result.effects)
        if result.startOnboarding { startOnboarding() }
        notch.refresh()
    }

    /// A typed turn sets no voice state, so its end is the reply finishing or being cleared, once per turn.
    private func typedTurnEnded() {
        guard typedTurnOpen else { return }
        typedTurnOpen = false
        tour.turnEnded()
    }

    /// Polling never prompts. A permission revoked in System Settings goes back to not determined; the machine alone only moves forward.
    public func refreshPermissions() {
        for kind in permissions.order {
            let granted = platform.permissions.isGranted(kind)
            if granted, permissions.status(kind) != .granted {
                permissions.observed(kind, granted: true, needsRestart: false)
                guide.granted(kind)
            } else if !granted, permissions.status(kind) == .granted {
                var statuses: [PermissionKind: PermissionStatus] = [:]
                for other in permissions.order where other != kind { statuses[other] = permissions.status(other) }
                permissions = PermissionFlowMachine(entryContext: permissions.entryContext, statuses: statuses)
            } else if !granted {
                settleUngranted(kind)
            }
        }
        holdCelebration()
    }

    /// "Got it!" holds 1.2 s between steps, whichever path granted, a launch included. A new step restarts the hold.
    private func holdCelebration() {
        guard let kind = permissions.celebrating else {
            celebrationHold?.task.cancel()
            celebrationHold = nil
            return
        }
        guard celebrationHold?.kind != kind else { return }
        celebrationHold?.task.cancel()
        let task = platform.scheduler.after(1.2) { [weak self] in
            guard let self else { return }
            self.celebrationHold = nil
            self.permissions.celebrationFinished()
            self.notch.refresh()
        }
        celebrationHold = (kind, task)
    }

    /// Transitions the poll can see. A denied dialog offers Open.
    private func settleUngranted(_ kind: PermissionKind) {
        switch permissions.status(kind) {
        case .prompting where platform.permissions.isDenied(kind):
            guide.clear()
            permissions.promptEnded(kind)
        case .waitingInSettings:
            // The toggle can't be read until relaunch, so once the person leaves Settings with it unconfirmed, the row
            // offers what its copy says: "On in Settings already? Reopen so it takes effect."
            if platform.isSystemSettingsFrontmost() {
                settingsSeenFrontmost.insert(kind)
            } else if settingsSeenFrontmost.contains(kind) {
                settingsSeenFrontmost.remove(kind)
                permissions.observed(kind, granted: false, needsRestart: true)
            }
        default:
            break
        }
    }

    /// A press refused for Screen Recording: the coordinator re-reads the permissions, then `helpiiShowPanel` brings
    /// the notch's permission card up. Asks nothing by itself: the system prompt stays on the card's click.
    public func driveScreenRecordingPermissionFlow() {
        refreshPermissions()
        notch.refresh()  // The presenter's gate reads the snapshot: it must see the revoked permission first.
        perform(.postShowPanel)
    }

    /// Only from the user's click on the card. Polls while System Settings is open; no prompt comes from polling.
    public func requestPermission(_ kind: PermissionKind) {
        if permissions.status(kind) == .restartRequired, kind != .accessibility {
            guide.clear()
            quitAndReopen()
            return
        }
        if kind == .screenContent {
            verifyScreenContent()
            return
        }
        guide.onSettingsOpened = { [weak self] opened in
            self?.permissions.apply(.openedSystemSettings, to: opened)
            self?.notch.refresh()
        }
        guide.onHandoffExpired = { [weak self] expired in
            self?.permissions.promptEnded(expired)
            self?.notch.refresh()
        }
        let transition = platform.permissions.request(kind)
        permissions.apply(transition, to: kind)
        holdCelebration()
        guide.transitioned(transition, kind: kind)
        startPermissionPoll()
        notch.refresh()
    }

    /// Quit & Reopen. A test replaces it, so nothing quits there.
    public var quitAndReopen: () -> Void = { SurfacesPermissionGuide.relaunch() }

    /// Prompting while the test screenshot runs, then granted or denied ("Try Again"). Only from the card's click.
    private func verifyScreenContent() {
        permissions.apply(.promptedBySystem, to: .screenContent)
        notch.refresh()
        let service = platform.permissions
        Task { [weak self] in
            let ok = await service.probeScreenContent()
            guard let self else { return }
            if ok {
                self.permissions.observed(.screenContent, granted: true, needsRestart: false)
                self.holdCelebration()
            } else {
                self.permissions.promptEnded(.screenContent)
            }
            self.startPermissionPoll()
            self.notch.refresh()
        }
    }

    private func startPermissionPoll() {
        permissionPoll?.cancel()
        permissionPoll = platform.scheduler.every(PermissionGuideTiming.trackingInterval * 4) { [weak self] in
            guard let self else { return }
            self.refreshPermissions()
            if self.permissions.allGranted {
                self.permissionPoll?.cancel()
                if self.flags.hasCompletedOnboarding, self.cursor.model.state.isHelpiiCursorEnabled { self.cursor.showOverlayIfHidden() }
            }
            self.notch.refresh()
        }
    }

    // MARK: Sequence

    /// Shows the overlay for the sequence (cursor first shows here on a first run).
    public func startOnboarding() {
        cursor.showOverlayIfHidden()
        perform(sequence.startOnboarding())
    }

    private static let flowLog = Logger(subsystem: "com.devfamz.helpii", category: "TourFlow")

    public func replay() {
        Self.flowLog.notice("replay asked: phase=\(String(describing: self.tour.machine.phase), privacy: .public) voice=\(String(describing: self.environment.companionState.voiceState), privacy: .public)")
        guard sequence.canReplay(connected: isConnected, busy: environment.companionState.voiceState != .idle, tutorialActive: tour.machine.phase != .inactive) else { return }
        perform(sequence.replay())
    }

    public func abortReveal() { tour.abortReveal() }
    public var isRevealSendOffInProgress: Bool { tour.machine.sendOffInProgress }

    public func reset() {
        tour.resetForFirstRun()
        perform(sequence.reset())
    }

    /// Escape during the video. The Companion's key tap calls this, since this feature installs no event tap.
    public func escapePressed() {
        perform(sequence.escapePressed(now: platform.now(), secondsRemaining: video?.remainingSeconds ?? 0))
        videoFinishedIfNeeded()
    }

    public var isDriveDemoRunning: Bool { tour.machine.driveDemoIsDriving }
    public func escapeDriveDemo() { drive?.escape() }

    /// Shake during the video, or a confirmed skip.
    public func skipVideo() {
        perform(sequence.skipVideo())
        videoFinishedIfNeeded()
    }

    func videoEnded() {
        perform(sequence.videoEnded())
        videoFinishedIfNeeded()
    }

    private func videoFinishedIfNeeded() {
        guard videoShown, !sequence.showOnboardingVideo else { return }
        stopVideo()
        gateTask = platform.scheduler.after(OnboardingSequence.videoEndToGate) { [weak self] in self?.perform(.presentInviteOrLegacyPrompt) }
    }

    private func stopVideo() {
        videoShown = false
        video?.stop()
        videoTick?.cancel()
        cursor.slotContent.onboardingVideo = nil
        cursor.model.mutate { $0.hasOnboardingVideoPlayer = false }
        cursor.updateContent {
            $0.isOnboardingVideoShown = false
            $0.onboardingVideoOpacity = 0
        }
    }

    private func perform(_ effects: [OnboardingSequenceEffect]) { effects.forEach(perform) }

    private func perform(_ effect: OnboardingSequenceEffect) {
        switch effect {
        case .postDismissPanel:
            notch.mutatePresenter { $0.dismiss(now: $1) }
        case .postShowPanel:
            let now = platform.now()
            notch.showPanelNotification(now: now)
        case .clearPermissionCoach:
            cursor.clearPermissionCoach()
        case .recordFirstLaunchDate:
            if environment.defaults.object(forKey: Self.firstLaunchDateKey) == nil {
                environment.defaults.set(platform.now().timeIntervalSince1970, forKey: Self.firstLaunchDateKey)
            }
        case .showVideoOverlay:
            showVideo()
        case .tearDownVideo:
            stopVideo()
        case .hideSkipHint:
            cursor.updateContent { $0.showSkipOnboardingHint = false }
        case .cancelVideoDemoWork:
            gateTask?.cancel()
        case .presentInviteOrLegacyPrompt:
            presentGate()
        case .event:
            break
        case .collapseNotch:
            notch.mutatePresenter { $0.collapse(now: $1) }
        case .stopVoice:
            environment.features.companion?.interrupt()
        case .closeTutorialWindow:
            closeTourWindow()
        case .clearPermissionState:
            permissions = PermissionFlowMachine()
            refreshPermissions()
        case .postIntroReset:
            NotificationCenter.default.post(name: OnboardingNotification.introReset, object: nil)
        }
        notch.refresh()
    }

    /// There is no intro video, so nothing is timed to one. The sequence goes straight from the intro to the tour invite.
    private func showVideo() {
        videoShown = true
        videoEnded()
    }

    /// The invite, else the typed legacy prompt.
    private func presentGate() {
        sequence.endIntroSequence()
        let flags = flags
        if OnboardingTutorialMachine.shouldOffer(skipKey: flags.skipVideoKey, connected: flags.connected, completedAtPresent: flags.tutorialCompletedAtPresent) {
            tour.presentInvite()
            return
        }
        typeLegacyPrompt(OnboardingSequence.legacyPrompt(keys: tour.shortcuts.voiceDisplay))
    }

    private func typeLegacyPrompt(_ line: String) {
        cursor.model.mutate { $0.showOnboardingPrompt = true }
        cursor.updateContent {
            $0.onboardingPromptText = ""
            $0.onboardingPromptOpacity = 1
        }
        var remaining = Array(line)[...]
        promptTimer?.cancel()
        promptTimer = platform.scheduler.every(OnboardingSequence.legacyPromptCharacterInterval) { [weak self] in
            guard let self, let next = remaining.popFirst() else {
                self?.promptTimer?.cancel()
                return
            }
            self.cursor.updateContent { $0.onboardingPromptText.append(next) }
        }
    }

    // MARK: OnboardingTourHost

    static func chime(_ chime: OnboardingChime) -> Chime? { Chime(rawValue: chime.rawValue) }

    public func perform(_ effect: TutorialEffect) {
        Self.flowLog.notice("effect \(String(String(describing: effect).prefix(60)), privacy: .public) phase=\(String(describing: self.tour.machine.phase), privacy: .public)")
        switch effect {
        case .event:
            break
        case .chime(let chime, let volume):
            if let mapped = Self.chime(chime) { platform.sound.play(mapped, volume: volume) }
        case .cursorBubble(let text, let duration):
            // The duration is the hold after the text has streamed.
            cursor.showBubble(text, hold: duration)
        case .voiceTeardown, .voicePrewarm, .voiceResetPrewarmedState:
            backend?.voiceEffect(effect)
        case .voiceInterrupt:
            environment.features.companion?.interrupt()
        case .postBringNotchToFront:
            notch.manager.bringToFront()
        case .notchSuppressHoverUntilReentry:
            notch.mutatePresenter { $0.collapse(now: $1) }
        case .notchAfterResume:
            notch.refresh()
        case .showTourWindow:
            showTourWindow()
        case .closeTourWindow:
            closeTourWindow()
        case .bringTourWindowForward:
            tourWindow.bringForward()
        case .closeComposer:
            notch.mutatePresenter { $0.closeTextInput(now: $1) }
        case .writeTutorialCompletedAt:
            environment.defaults.set(platform.now().timeIntervalSince1970, forKey: OnboardingDefaultsKey.tutorialCompletedAt)
        case .clearAnnotations:
            backend?.clearAnnotations()
        case .clearCanvasIfDrawingVisible:
            backend?.clearCanvasIfDrawingVisible()
        case .driveDemoRelease:
            startDriveDemo()
        case .interviewEntered, .interviewLeft, .startFinalePrefetch, .discardFinalePrefetch, .releaseConsumed, .composerTurnEnded, .drawTurnEnded:
            backend?.voiceEffect(effect)
        case .revealFinished:
            closeTourWindow()
        case .scheduleAdvance, .scheduleComposerDismiss, .cancelComposerDismiss, .startDrawStage, .cancelDrawStage:
            break  // The controller interprets these itself.
        }
        notch.refresh()
    }

    private func makeDriveDemo() -> OnboardingDriveDemo {
        let demo = OnboardingDriveDemo(host: backend?.driveHost ?? ownDriveHost, clock: tour.clock)
        drive = demo
        driveState = demo.$state.sink { [weak self] state in self?.tour.setDriveDemoDriving(state == .driving) }
        demo.onFinished = { [weak self] _ in self?.tour.complete(.helpiiDrive) }
        return demo
    }

    /// The page's object: its mock window registers the targets the script flies to.
    private func startDriveDemo() {
        (drive ?? makeDriveDemo()).start(firstName: backend?.firstName)
    }

    private func showTourWindow() {
        HelpiiUsersFrontApp.shared.start()
        let mic = mic ?? TutorialMicLevelMonitor(source: AVCaptureMicLevelSource())
        self.mic = mic
        let modifiers = modifiers ?? HelpiiModifierFlagsChangeMonitor()
        self.modifiers = modifiers
        let accentChoice = cursor.model.state.cursorColor
        let color = NSColor(hexString: accentChoice.hex)
        tour.firstName = backend?.firstName
        let view = OnboardingTutorialView(
            tour: tour, mic: mic, modifiers: modifiers, drive: makeDriveDemo(),
            environment: tourPageEnvironment(accent: Color(nsColor: color), accentCG: color.cgColor),
            // `classicAppearance` of the cursor colour.
            interviewAppearance: InterviewAppearanceSource(cursorColorIndex: accentChoice.rawValue)
        )
        isTourWindowShown = tourWindow.show(content: view, compatibilityBlocked: environment.companionState.isCompatibilityModeActive)
        Self.flowLog.notice("tour window shown=\(self.isTourWindowShown, privacy: .public) compatibility=\(self.environment.companionState.isCompatibilityModeActive, privacy: .public)")
        startVisibilityPoll()
    }

    func tourPageEnvironment(accent: Color, accentCG: CGColor) -> TourPageEnvironment {
        let devices = platform.microphones()
        let selected = environment.defaults.string(forKey: OnboardingDefaultsKey.selectedMicrophone) ?? ""
        let current = devices.first { $0.id == selected }
        return TourPageEnvironment(
            accent: accent, accentCG: accentCG, microphoneName: current?.name ?? (selected.isEmpty ? TourCopy.micDefaultRow : TourCopy.micDisconnected),
            microphones: devices, selectedMicrophoneMissing: !selected.isEmpty && current == nil,
            // The key the voice pipeline reads (`VoiceDefaults.selectedMicrophone`).
            onSelectMicrophone: { [defaults = environment.defaults] id in defaults.set(id, forKey: OnboardingDefaultsKey.selectedMicrophone) },
            firstName: backend?.firstName)
    }

    /// Resume's Continue only shows when the panel is covered.
    private func startVisibilityPoll() {
        visibilityPoll?.cancel()
        guard isTourWindowShown else { return }
        visibilityPoll = platform.scheduler.every(1) { [weak self] in self?.refreshTourVisibility() }
    }

    /// Read at the moment a note is built: the panel on screen (a draw-step fade orders it out), its occlusion state,
    /// then the covered-fraction heuristic.
    public func isTourCardVisibleNow() -> Bool {
        guard let panel = tourWindow.panel, panel.isVisible, panel.occlusionState.contains(.visible) else { return false }
        return TourWindowVisibility.isVisible(panelFrame: panel.frame, windowsAbove: platform.tourWindowsAbove(panel))
    }

    /// Nil leaves it out. `displayFrame` is the captured display in AppKit points, `imagePixelSize` the screenshot the
    /// model sees.
    public func tourCardScreenshotNote(displayFrame: CGRect, imagePixelSize: CGSize) -> String? {
        guard tour.machine.runningStep == .drawDemo else { return nil }
        let rect = TutorialDrawCard.rectInScreenshot(
            panelFrame: tourWindow.panel?.frame, panelVisible: isTourCardVisibleNow(), displayFrame: displayFrame, imagePixelSize: imagePixelSize)
        return rect.map(TutorialDrawCard.cardRectNote)
    }

    /// Step 5 note test: the drawn highlight's centre on the tour card. Nil when the card is not visible or no
    /// highlight exists, and then the note is left out.
    public func highlightIsOnTourCard(_ highlight: CGRect?) -> Bool? {
        guard tour.machine.runningStep == .drawToAsk else { return nil }
        return TutorialDrawCard.highlightIsOnCard(highlight: highlight, panelFrame: tourWindow.panel?.frame, panelVisible: isTourCardVisibleNow())
    }

    func refreshTourVisibility() {
        guard let panel = tourWindow.panel else { return }
        let visible = TourWindowVisibility.isVisible(panelFrame: panel.frame, windowsAbove: platform.tourWindowsAbove(panel))
        guard visible != tourPanelVisible else { return }
        tourPanelVisible = visible
        notch.refresh()
    }

    private func closeTourWindow() {
        visibilityPoll?.cancel()
        visibilityPoll = nil
        tourPanelVisible = true
        isTourWindowShown = false
        tourWindow.close()
    }

    public func outputVolume() -> Float? { TutorialSystemVolume.read() }
    public func setOutputVolume(_ volume: Float) { TutorialSystemVolume.write(volume) }
    public func tourWindowPresented() -> Bool { isTourWindowShown }
    public func setTourWindowHidden(_ hidden: Bool, fade duration: Double) { tourWindow.setHidden(hidden, fade: duration) }

    public func drawSnapshot() -> DrawStageSnapshot {
        if let snapshot = backend?.drawSnapshot() { return snapshot }
        var snapshot = DrawStageSnapshot()
        snapshot.liveDrawingVisible = environment.companionState.isCanvasPresented
        snapshot.voiceIdle = environment.companionState.voiceState == .idle
        return snapshot
    }

    public func setCapturePolicyForDrawStage(_ active: Bool) {
        if let panel = tourWindow.panel { environment.capture.onboardingCapturePolicy(panel, active ? nil : 1) }
    }

    public func isVoiceIdle() -> Bool { environment.companionState.voiceState == .idle }

    public func isNotchTextBusy() -> Bool {
        notch.shell.presenter.isTextInputActive || environment.companionState.isTextResponseInProgress
    }

    public func startInterviewSession(opener: String) {
        if let backend { backend.startInterviewSession(opener: opener) } else { environment.features.companion?.speak(opener) }
    }

    public func sendInterviewAnswer(_ text: String, note: String) {
        if let backend { backend.sendInterviewAnswer(text, note: note) } else { environment.features.companion?.submitText(text, attachments: [], threadKey: nil) }
    }

    public func interviewLeft() { backend?.interviewLeft() }
    public func endInterviewSession() { backend?.endInterviewSession() }
    public func interviewReplyState() -> (replyDone: Bool, quiet: Double) { backend?.interviewReplyState() ?? (isVoiceIdle(), 0) }

    public func starterPlanRequest(transcript: [OnboardingInterviewTranscriptLine]) -> OnboardingStarterPlanRequest {
        backend?.starterPlanRequest(transcript: transcript) ?? OnboardingStarterPlanRequest(interview: transcript)
    }

    public func applyStarterPlan(_ plan: OnboardingStarterPlanResponse) -> [String] { backend?.applyStarterPlan(plan) ?? [] }
    public func hasStarterCast() -> Bool { backend?.hasStarterCast() ?? false }
    public func starterSlug(for helpii: OnboardingStarterHelpii) -> String { backend?.starterSlug(for: helpii) ?? helpii.key }
    public func plannedTourCards() -> [DrawnTourNote.PlannedCard] { backend?.plannedTourCards() ?? [] }
    public func beginDrawnTour(noteJSON: String) { beginDrawnTour(noteJSON: noteJSON, prefetched: false) }

    public func beginDrawnTour(noteJSON: String, prefetched: Bool) {
        notch.mutatePresenter { $0.collapse(now: $1) }
        tourDirector.begin()
        // Its window is the notch's band at the top of the screen.
        stopClickMonitor?()
        stopClickMonitor = platform.mouseDownMonitor { [weak self] point in self?.tourMouseDown(at: point) }
        if prefetched, backend?.adoptDrawnTourPrefetch() == true { return }
        backend?.beginDrawnTour(noteJSON: noteJSON)
    }

    public func startDrawnTourPrefetch(noteJSON: String) -> Bool { backend?.startDrawnTourPrefetch(noteJSON: noteJSON) ?? false }
    public func discardDrawnTourPrefetch(reason: String) { backend?.discardDrawnTourPrefetch(reason: reason) }

    /// Signed in reads as the person's key being connected. The voice turn count is the lane's when it gives one.
    public func drawnTourPrefetchContext() -> (signedIn: Bool, activeVoiceTurn: Bool) {
        (isConnected, backend?.hasActiveVoiceTurn() ?? !isVoiceIdle())
    }

    /// The notch's hit rect isn't exposed here.
    func tourMouseDown(at point: CGPoint) {
        guard let screen = platform.notchScreens().screens.first(where: { $0.frame.contains(point) }) else { return }
        let band = CGRect(x: screen.frame.midX - 120, y: screen.frame.maxY - 40, width: 240, height: 40)
        if band.contains(point) { tourDirector.notchClicked() }
    }
    public func drawnTourSnapshot() -> (liveDrawing: Bool, streaming: Bool, voiceIdle: Bool) {
        backend?.drawnTourSnapshot() ?? (false, false, isVoiceIdle())
    }
    public func endDrawnTour(outcome: DrawnTourWaitLoop.Outcome) async {
        stopClickMonitor?()
        stopClickMonitor = nil
        await withCheckedContinuation { (finished: CheckedContinuation<Void, Never>) in
            var resumed = false
            tourDirector.end {
                guard !resumed else { return }
                resumed = true
                finished.resume()
            }
            backend?.endDrawnTour(outcome: outcome)
        }
        // The notch is brought up to date as soon as the tuck is over.
        notch.refresh()
    }
    public func revealBeats() -> [RevealBeat] {
        let beats = backend?.revealBeats() ?? []
        backend?.beginHomeTourBook(beats: beats, holdShortcut: tour.shortcuts.voiceDisplay, interview: tour.session.transcript.filter { $0.role == .user }.map(\.text))
        return beats
    }

    /// Audio arrives within 60 s and plays within 30 s, else the run ends. Then `onAudioBegins`, then the beat's wait;
    /// the ending needs 0.2 s of quiet. The line book's turn writes the lines; a beat it missed, or a turn that failed
    /// or passed the limit, speaks its fallback, which carries the plan's `reveal_line`.
    public func speakReveal(_ beat: RevealBeat, line: String?, onAudioBegins: @escaping @MainActor () -> Void) async -> Bool {
        guard let companion = environment.features.companion else { return false }
        var written: String?
        if beat.key != "opener" {  // The opener is said before the book exists.
            var lookup = backend?.homeTourLine(key: beat.key) ?? (done: true, line: nil)
            var waited = 0.0
            while !lookup.done, waited < RevealBeat.audioArrivalLimit, !tour.revealAborted, (try? await tour.clock.sleep(seconds: RevealBeat.endPoll)) != nil {
                waited += RevealBeat.endPoll
                lookup = backend?.homeTourLine(key: beat.key) ?? (done: true, line: nil)
            }
            written = lookup.line
        }
        let countsBefore = backend?.speechAudioCounts()
        companion.speak(written ?? (beat.key.hasPrefix("helpii:") ? beat.fallback : line ?? beat.fallback))
        if let countsBefore {
            guard await waitForRevealAudio(after: countsBefore) else { return false }
            if tour.revealAborted { return true }
        }
        onAudioBegins()
        guard backend?.revealSpeechQuiet() != nil else { return true }
        var waited = 0.0
        var quiet = 0.0
        while waited < beat.wait {
            if tour.revealAborted {
                companion.interrupt()
                return true
            }
            quiet = backend?.revealSpeechQuiet() == false ? 0 : quiet + RevealBeat.endPoll
            if quiet >= RevealBeat.endQuiet { break }
            guard (try? await tour.clock.sleep(seconds: RevealBeat.endPoll)) != nil else { return false }
            waited += RevealBeat.endPoll
        }
        return true
    }

    /// False when the audio never arrived or never played. The reveal goes on and doesn't wait out the limit.
    private func waitForRevealAudio(after before: (arrived: Int, began: Int)) async -> Bool {
        var waited = 0.0
        var arrived = false
        var heardBusy = false
        while let counts = backend?.speechAudioCounts(), counts.began == before.began, !tour.revealAborted {
            if !arrived, counts.arrived != before.arrived {
                arrived = true
                waited = 0
            }
            if backend?.revealSpeechQuiet() == false {
                heardBusy = true
            } else if heardBusy {
                return true
            }
            guard waited < (arrived ? RevealBeat.audioPlayLimit : RevealBeat.audioArrivalLimit), (try? await tour.clock.sleep(seconds: RevealBeat.endPoll)) != nil else { return false }
            waited += RevealBeat.endPoll
        }
        return true
    }

    public func revealOpenNotchOnHome() {
        notch.mutatePresenter { presenter, now in
            presenter.tabs.select(.home)
            presenter.setHeldOpenForPresentation(true, now: now)
            presenter.requestPeekOpen(now: now)
        }
    }

    public func revealFoldNotch() {
        notch.mutatePresenter { presenter, now in
            presenter.setHeldOpenForPresentation(false, now: now)
            presenter.collapse(now: now)
        }
    }
}

extension NSColor {
    convenience init(hexString: String) {
        let digits = hexString.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        var value: UInt64 = 0
        Scanner(string: digits).scanHexInt64(&value)
        self.init(
            srgbRed: CGFloat((value >> 16) & 0xFF) / 255, green: CGFloat((value >> 8) & 0xFF) / 255,
            blue: CGFloat(value & 0xFF) / 255, alpha: 1)
    }
}
