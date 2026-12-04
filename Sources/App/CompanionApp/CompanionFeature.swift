import AppKit
import HelpiiModel
import HelpiiSound
import Combine
import CursorMotionKit
import Drawing3DStage
import DictationKit
import DrawingHost
import DrawingMarks
import DrawingPen
import DrawingRender
import Foundation
import GuidanceKit
import HostedVoicesKit
import LessonsKit
import AppCore
import SettingsKit
import ShortcutsKit
import SystemContext
import TakeoverKit
import VoiceKit

/// Everything from a key press to a spoken and drawn answer. Built from the shared environment and an injected
/// `CompanionSystem`. Building it opens nothing: no tap, microphone, window, capture or Keychain read until `start()` or a press.
@MainActor
public final class CompanionFeature {
    public let environment: AppContext
    let system: CompanionSystem
    /// For the Settings row.
    public var photoKeys: CompanionPhotoKeyStore? { system.photoKeys }
    public var deepgramKeys: CompanionDeepgramKeyStore? { system.deepgramKeys }
    public var fishAudioKeys: CompanionFishAudioKeyStore? { system.fishAudioKeys }
    public var elevenLabsKeys: CompanionElevenLabsKeyStore? { system.elevenLabsKeys }
    public var geminiVoiceKeys: CompanionHostedVoiceKeyStore? { system.geminiVoiceKeys }
    public var openAIVoiceKeys: CompanionHostedVoiceKeyStore? { system.openAIVoiceKeys }
    let state: CompanionState

    // Voice
    public let microphone: MicrophoneCapture
    public let press: BrainPressSession
    public let mouth: VoiceMouth
    let narrationVoice: MouthNarrationVoice
    let preferences: VoicePreferences
    public internal(set) var machine = VoicePressMachine()
    let chimeBridge: ChimeBridge

    // Model
    let modelClient: ModelClient
    let turnRunner: TurnRunner
    var discoveredModels: [ModelInfo] = []
    /// The key `discoveredModels` came from, so a provider or key switch lists again.
    var discoveredModelsKey: String?
    var turnTask: Task<Void, Never>?
    /// The take-over's turn, which its own loop owns.
    var driveTurnTask: Task<Void, Never>?
    public internal(set) var currentThreadKey: String?
    var pendingNotes: [ContextNote] = []
    /// What this answer's timed actions have to say once it is told.
    var drawingActionLines: [String] = []
    var currentTurnID: String?
    var cutOffPending = false
    var screenCaptureTask: Task<[CompanionScreenCapture], Never>?
    var jobFollowUpPress: (jobID: String, startedAt: TimeInterval)?
    /// `HelpiiEdgeShelfModel.windowDirectVoiceKey`: the Home window chat this press speaks to, and when the press began.
    var windowDirectVoice: (key: String, startedAt: TimeInterval)?
    var pressRefused = false
    var pendingVoiceOrigin: VoiceCaptureOrigin?
    var driveCaptureForNextTurn: DriveScreenCapture?

    // Capture
    public let capture: CompanionScreenCaptureService

    // Drawing
    let drawingClock: HostClock
    let shaper: CoreTextShaper
    let caption: LiveCaptionLayer
    let surfacesBridge = CanvasSurfacesBridge()
    let staleSystem: any StaleWatchSystem
    public let canvas: DrawingCanvas
    public let driver: DrawingStreamDriver
    public internal(set) var engine: ProgramCanvasEngine?
    var painter: CanvasPainter?
    var pen: PenCursorController?
    var stage: Stage3DAdapter?
    var soundDirector: DrawingSoundDirector?
    let panel: any CanvasPanelHosting
    let stageRegistry: StageRendererRegistryBox?
    public let annotation: ScreenAnnotationManager
    /// Who consumed the last line, for the guided beat wait.
    var lastHeardLine: Int?

    // Shortcuts, dictation
    public let hotkeyConfiguration: HelpiiHotkeyConfiguration
    public let hotkeyRecorder: HelpiiHotkeyRecorder
    let shortcuts: any CompanionShortcutSource
    public private(set) lazy var escape = EscapeInterruptCoordinator(
        surfaces: { [weak self] in self?.currentEscapeSurfaces() ?? EscapeSurfaceState() },
        perform: { [weak self] in self?.perform(escape: $0) })
    public let dictation: any CompanionDictating
    var subscriptions: Set<AnyCancellable> = []

    // Guidance, take-over
    public private(set) var guidance: GuidanceCoordinator!
    public private(set) var takeOver: TakeOverController!
    public let driveNotch = DriveNotchState()
    public let flightRouter = GuidedFlightRouter()

    // System context
    public private(set) var quiet: QuietContextMonitor?
    public private(set) var compatibility: CompatibilityModes?
    public private(set) var compatibilityHost: CompanionCompatibilityHost!

    // Settings
    public private(set) var voiceSettings: CompanionVoiceSettings
    public private(set) var microphoneSettings: CompanionMicrophoneSettings!
    lazy var lessons = CompanionLessonBridge(owner: self)
    /// The voice session opened ahead of the first press and released when idle.
    public private(set) lazy var voiceKeeper = VoiceSessionKeeper(
        session: HostWarmVoiceSession(
            hosts: system.voiceWarmHosts, ping: system.voiceWarmPing, prepareOutput: { [weak self] in self?.system.audioSink.prepare() }),
        preferences: preferences, sleeper: system.voiceSleeper, keepAliveSleeper: TaskVoiceSleeper(),
        conditions: VoiceSessionKeeper.Conditions(
            isSignedIn: { [ring = environment.keys.ring] in ring.isConfigured(KeyRingProvider(ring.llmProvider)) },
            isOnboardingDone: { [defaults = environment.defaults] in defaults.bool(forKey: SharedPreferenceKey.onboardingCompleted) },
            isTourActive: { [weak self] in self?.shellHooks.isTourActive?() ?? false },
            isAlwaysOn: { [weak self] in self?.isAlwaysOnVoiceModeEnabled ?? false },
            isAgentBusy: { [weak self] in self?.isVoiceAgentBusy ?? false },
            isVoiceIdle: { [weak self] in self?.state.voiceState == .idle }),
        log: { LocalNoTelemetry.voice.log($0) })
    /// A job or Helpii is working (`isCodexAgentActiveForRealtimeKeepWarm`): the voice session stays warm. The shell sets it.
    public private(set) var isVoiceAgentBusy = false
    var keyRingObserver: NSObjectProtocol?
    /// The dictation service's hosts kept reachable while dictation is used.
    lazy var dictationWarmup = DictationNetworkWarmup(defaults: environment.defaults, hosts: system.dictationWarmHosts, ping: system.voiceWarmPing)

    // Interfaces the shell fills.
    public let shellHooks = CompanionShellHooks()
    public weak var surfaceEffects: (any CompanionSurfaceEffects)? {
        didSet { surfacesBridge.effects = surfaceEffects }
    }
    public weak var penSource: (any CompanionPenSource)?
    /// Work's `MacStepCoordinator.adoptPendingStep(matching:)`.
    public var jobStepAdopter: ((String) -> JobDriveAdoption?)?

    public var isStarted = false

    // Extras, each in its own file.
    let voiceExtras = CompanionVoiceExtrasState()
    public internal(set) var activeSilentNotice: SilentSpeakerNotice? { didSet { shellHooks.silentNoticeChanged?(activeSilentNotice) } }
    public private(set) lazy var laneAccess = CompanionLaneAccess(composition: { [weak self] in self })
    public private(set) lazy var macSteps: MacStepCoordinator = makeMacSteps()
    var macStepHost: (any MacStepHost)?
    public private(set) lazy var handsFree: CompanionHandsFree = {
        handsFreeBuilt = true
        return makeHandsFree()
    }()
    var handsFreeBuilt = false
    public private(set) lazy var canvasSurfaces = CompanionCanvasSurfaces(owner: self, factory: system.canvasSurfaceFactory)
    /// `ScreenDrawingSuggestionCards`: suggestion id by card name. Fed by the shell from ProactiveKit.
    public var suggestionCards: [String: UUID] = [:]
    let dictationCleaner: CompanionDictationCleaner
    public internal(set) var dictationStatus = CompanionDictationStatus()
    public var dictationStatusSink: ((CompanionDictationStatus) -> Void)?
    var lastDictationReport: DictationDeliveryReport?
    var latestCapture: CompanionScreenCapture?
    var permissionPoll: PermissionPollController?
    var permissionPollDidRun = false
    var lastReportedPermissions: PermissionStatus?
    public var isRequestingScreenContent = false
    public var hasPendingSystemPromptHandoff = false
    public var permissionStatusSink: ((PermissionStatus) -> Void)?
    var missionControl: MissionControlMonitor?
    var announcementGate: DictationAnnouncementGate?
    public private(set) var photoProvider: CompanionPhotoProvider?
    /// Set by the shell: Work's `lessons.answerEnded(recorder:spokenLines:)`.
    public var lessonAnswerEnded: ((HelpiiLessonRecorder?, [String]) -> Void)?
    var activeLessonRecorder: HelpiiLessonRecorder?
    var heldPrintJob: HelpiiLessonPrintJob?
    public var lessonPrintHandler: ((HelpiiLessonPrintJob) -> Void)?
    public internal(set) var lastLoginItemError: String?
    public var dictationAnnouncementPresenter: (() -> Void)?

    public init(environment: AppContext, system: CompanionSystem) {
        self.environment = environment
        self.system = system
        state = environment.companionState
        preferences = VoicePreferences(defaults: environment.defaults)

        microphone = MicrophoneCapture(backend: system.microphoneBackend, clock: system.voiceClock, telemetry: LocalNoTelemetry.voice)
        let backend = system.microphoneBackend
        press = BrainPressSession(
            microphone: microphone, makeEars: system.makeEars, fallback: system.earsFallback, availableDevices: { backend.availableDevices() },
            clock: system.voiceClock, sleeper: system.voiceSleeper, scheduler: system.voiceScheduler, preferences: preferences, telemetry: LocalNoTelemetry.voice)
        mouth = VoiceMouth(
            sink: system.audioSink, writer: system.lineWriter, speaker: system.lineSpeaker, clock: system.voiceClock, scheduler: system.voiceScheduler,
            speechSpeed: preferences.effectiveSpeechSpeed, telemetry: LocalNoTelemetry.voice)
        mouth.voiceIdentifier = preferences.selectedVoiceID
        mouth.spokenLanguageCodes = preferences.selectedLanguageCodes
        narrationVoice = MouthNarrationVoice(mouth: mouth)
        chimeBridge = ChimeBridge(chimes: system.chimes)

        modelClient = ModelClient(transport: system.modelTransport)
        turnRunner = TurnRunner(client: modelClient)

        let capturePolicy = environment.capture
        capture = CompanionScreenCaptureService(backend: system.captureBackend, exclusionIDs: { capturePolicy.ownCaptureExclusionIDs })

        drawingClock = HostClock(time: system.drawingClockTime, scheduler: system.clockWakes)
        shaper = CoreTextShaper(fonts: environment.assets)
        caption = LiveCaptionLayer()
        stageRegistry = system.makeStageRegistry()

        // Late-bound through a box because the panel, the engine and the canvas refer to each other.
        let box = LateCompanion()
        panel = system.makeCanvasPanel({ box.value?.canvasLayers() ?? [] }, environment.capture.excludeFromOwnCapture)
        staleSystem = system.makeStaleSystem({ box.takeOverIsActive })
        let staleSystem = staleSystem
        let driverTime = system.driverTime
        var services = DrawingCanvas.Services(
            makeEngine: { box.value?.makeEngine() }, panel: panel, pen: LatePen(box: box), caption: caption, surfaces: surfacesBridge, scheduler: system.renderScheduler,
            makeStaleWatch: { frame, onStale in
                DrawingStaleWatch(displayFrame: frame, system: staleSystem, log: { DrawingFlowLog.logger.notice("\($0, privacy: .public)") }, onStale: onStale)
            })
        services.log = { DrawingFlowLog.logger.notice("\($0, privacy: .public)") }
        services.printLesson = { box.value?.printHeldLesson() }
        services.screenChangedSinceCapture = { capture, _ in
            await box.value?.screenChanged(since: capture, time: driverTime)
        }
        canvas = DrawingCanvas(services: services)
        driver = DrawingStreamDriver(canvas: canvas, time: driverTime, log: { DrawingFlowLog.logger.notice("\($0, privacy: .public)") })

        annotation = ScreenAnnotationManager(
            pointer: system.annotationPointer, overlays: system.makeSurfaceAnnotation({ environment.capture.excludeFromOwnCapture($0) }), timers: system.annotationTimers,
            settings: environment.defaults, uptime: system.uptime, mouseLocation: system.mouseLocation, screens: system.screenFrames)

        hotkeyConfiguration = HelpiiHotkeyConfiguration(store: system.hotkeyStore)
        hotkeyRecorder = HelpiiHotkeyRecorder()
        shortcuts = system.makeShortcutSource(hotkeyRecorder, hotkeyConfiguration.bindings)
        let cleaner = CompanionDictationCleaner()
        dictationCleaner = cleaner
        dictation = system.makeDictation(chimeBridge, cleaner)

        voiceSettings = CompanionVoiceSettings(
            store: VoicePreviewStore(folder: environment.paths.support.appendingPathComponent("VoicePreviews", isDirectory: true), renderer: system.previewRenderer),
            player: system.previewPlayer)

        box.value = self
        wire()
    }

    private func wire() {
        driver.isAlive = { [weak self, generation = state.turnGeneration] in
            _ = generation
            return self != nil
        }
        press.onLevel = { [weak self] in self?.state.audioLevel = $0 }
        press.onPartialTranscript = { [weak self] in self?.state.cursorBubbleText = $0 }
        press.onNotice = { [weak self] notice in self?.showMicrophoneNotice(notice) }
        press.onMicrophoneRunning = { [weak self] in self?.system.chimes.microphoneDidStartRunning() }
        // Processing and responding both hold the session; idle runs the close rule, 5 s after a reply, 20 s when none
        // came.
        press.replyStatus = { [weak self] in
            guard let self else { return (false, false) }
            let busy = self.state.voiceState == .processing || self.state.voiceState == .responding
            return (busy || self.mouth.audioArrivedCount > self.voiceExtras.arrivedCountAtPress, busy || self.mouth.outstandingBufferCount > 0)
        }
        // Speed is the local playback rate, and a change applies in session.
        mouth.applyPlaybackRate = { [sink = system.audioSink] in sink.setPlaybackRate($0) }
        // OpenAI voices are generated at the chosen speed; the others are stretched on the Mac.
        mouth.serviceGeneratesSpeed = { HostedVoices.provider(of: $0) == .openAI }
        system.audioSink.setPlaybackRate(mouth.localRate)
        mouth.notePlayerRate(mouth.localRate)
        NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification, object: environment.defaults)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.syncVoiceSettings() }
            .store(in: &subscriptions)

        let test = system.microphoneTestBackend.map {
            MicrophoneTestController(backend: $0, scheduler: LiveMainScheduler(), clock: LiveSystemClock())
        }
        let backend = system.microphoneBackend
        microphoneSettings = CompanionMicrophoneSettings(
            preferences: preferences, devices: { backend.availableDevices() }, test: test,
            onSelectionChange: { [weak self] in self?.press.microphoneSelectionChanged() })

        guidance = GuidanceCoordinator(
            host: self, requester: CompanionGuidedRequester(owner: self),
            settler: GuidedScreenSettler(sampling: CompanionGuidedSampling(owner: self), clock: system.guidanceClock), clock: system.guidanceClock,
            scheduler: system.cursorScheduler)

        let takeoverClock = system.takeoverClock
        let actuator = ScreenActuator(poster: system.syntheticPoster, pointer: system.pointerLocator, clock: takeoverClock)
        let screens = CompanionDriveScreens(owner: self)
        let overlay = TakeOverOverlay(
            notch: driveNotch, glow: system.driveGlow, yield: LateSystemPickerYield(features: environment.features), reduceMotion: { [reduce = system.reduceMotion] in reduce() })
        takeOver = TakeOverController(
            dependencies: .init(
                clock: takeoverClock, screens: screens, actuator: actuator, overlay: overlay,
                consentCard: ConsentCard(notch: driveNotch, chimes: chimeBridge, clock: takeoverClock), chimes: chimeBridge, inputMonitor: system.userInputMonitor,
                settleWaiter: ScreenSettleWaiter(sampling: system.settleSampling, clock: takeoverClock), analytics: environment.surfaceTelemetry,
                accent: { [weak self] in self?.driveAccent ?? ScreenAnnotationManager.cursorColors[0] },
                log: { DrawingFlowLog.logger.notice("\($0, privacy: .public)") }),
            host: self)
        driveScreens = screens

        compatibilityHost = CompanionCompatibilityHost(owner: self)
        compatibility = system.makeCompatibility(compatibilityHost)
        quiet = system.makeQuiet(
            QuietContextEnvironment(
                ownMicrophoneUse: { [weak self] in
                    guard let self else { return OwnMicrophoneUse(isVoiceStateIdle: true, isAlwaysOnVoiceModeEnabled: false, isDictationSessionActive: false) }
                    return OwnMicrophoneUse(isVoiceStateIdle: self.state.voiceState == .idle, isAlwaysOnVoiceModeEnabled: self.handsFreeBuilt && self.handsFree.isOn, isDictationSessionActive: self.dictation.isSessionActive)
                },
                faceTimePIDs: { LiveFaceTime.processIdentifiers() },
                keyboardActivityAge: { [weak self] in
                    guard let last = self?.shortcuts.lastObservedKeyboardActivityTime else { return nil }
                    return Date().timeIntervalSinceReferenceDate - last
                },
                onQuietEnded: { [weak self] in self?.state.isQuiet = false },
                onQuietBegan: { [weak self] in self?.state.isQuiet = true }))

        hotkeyConfiguration.bindingsPublisher
            .sink { [weak self] bindings in
                self?.shortcuts.bindings = bindings
                self?.dictation.isDedicatedHandsFreeShortcutConfigured = bindings.isDedicatedHandsFreeShortcutConfigured
            }
            .store(in: &subscriptions)
        dictation.isDedicatedHandsFreeShortcutConfigured = hotkeyConfiguration.bindings.isDedicatedHandsFreeShortcutConfigured
        shortcuts.outputs.sink { [weak self] in self?.handle(shortcut: $0) }.store(in: &subscriptions)

        escape.onScreenshotShortcut = { [weak self] in self?.screenshotShortcutPressed() }
        escape.onSkipArmedChanged = { [weak self] armed in self?.surfaceEffects?.escapeSkipArmedChanged(armed) }

        surfacesBridge.surfaces = canvasSurfaces
        // A click or scroll that changed the screen is a note for the model. Guidance is not touched.
        canvas.onUserActedOnScreen = { [weak self] reason in
            guard let self, reason == .click || reason == .scroll else { return }
            let note = TurnFeedback.actedOnScreen(scrolled: reason == .scroll)
            self.pendingNotes.removeAll { $0 == note || $0 == TurnFeedback.actedOnScreen(scrolled: reason != .scroll) }
            self.pendingNotes.append(note)
        }
        wireVoiceExtras()
        wireDictation()
        if let provider = system.makePhotoProvider() { photoProvider = provider }
        // Photos start loading as soon as the streaming program asks for them. Nothing to do with no provider.
        driver.onPhotoQueries = { [weak self] queries in
            guard let provider = self?.photoProvider else { return }
            for query in queries { provider.image(for: query) { _ in } }
        }
        let pinnedPresenter = system.makePinnedCardPresenter()
        (pinnedPresenter as? LivePinnedCardPanel)?.applyCapturePolicy = { [capture = environment.capture] in capture.excludeFromOwnCapture($0) }
        canvasSurfaces.pinnedCardPresenter = pinnedPresenter
    }

    /// Edge shelf arrow keys in the tap. Surfaces' deck, through the shell.
    public func connectDeck(_ deck: any DeckArrowKeyHandling) { escape.deck = deck }

    var driveScreens: CompanionDriveScreens?
    var driveAccent: DriveColor { Self.driveColor(forChoiceIndex: cursorColorIndex) }

    /// The chosen cursor colour as a drive colour. The first four choices have fixed values; the later ones are read from
    /// the choice itself, and an unknown index is the default colour. Never out of range.
    static func driveColor(forChoiceIndex index: Int) -> DriveColor {
        let fixed = ScreenAnnotationManager.cursorColors
        if fixed.indices.contains(index) { return fixed[index] }
        let rgb = (OverlayCursorColorChoice(rawValue: index) ?? .fallback).sRGB
        return DriveColor(red: rgb.red, green: rgb.green, blue: rgb.blue)
    }

    /// Index into the four cursor colors, from the shared key.
    public var cursorColorChoiceIndex: Int { cursorColorIndex }
    var cursorColorIndex: Int {
        let hex = environment.defaults.string(forKey: SharedPreferenceKey.cursorColorHex)?.lowercased()
        let palette = OverlayCursorColorChoice.allCases
        return hex.flatMap { value in palette.firstIndex { $0.hex.lowercased() == value } } ?? 1
    }

    // MARK: Lifecycle

    /// Launch work. Asks for no permission: the taps start in `refreshPermissions`, the mic at a press.
    public func start() {
        guard !isStarted else { return }
        isStarted = true
        system.chimes.prepareAtLaunch()
        HostPreferences(defaults: environment.defaults).applyJavaScriptJITPreference { _ = NSClassFromString("JSContext") }
        dictation.start()
        registerLoginItemIfFirstLaunch()
        announcementGate = system.makeAnnouncementGate(self)
        announcementGate?.companionDidStart()
        compatibility?.start()
        quiet?.start()
        workspaceObservers = system.observeWorkspace(
            { [weak self] bundleID, name in self?.guidance.applicationDidSwitch(toBundleIdentifier: bundleID, name: name) },
            { [weak self] in self?.guidance.activeSpaceDidChange() },
            { [weak self] in
                self?.press.systemDidWake()
                self?.voiceKeeper.systemDidWake()
                AppleSpeechEars.systemDidWake()
                self?.dictationWarmup.systemDidWake()
            })
        keyRingObserver = NotificationCenter.default.addObserver(forName: APIKeyRing.didChange, object: environment.keys.ring, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.voiceKeeper.providersChanged() }
        }
        // Voice back to idle (a turn finished, a silent release, a short tap) re-arms the idle teardown.
        state.$voiceState
            .removeDuplicates()
            .dropFirst()
            .filter { $0 == .idle }
            .sink { [weak self] _ in self?.voiceKeeper.voiceBecameIdle() }
            .store(in: &subscriptions)
        voiceKeeper.launch()
        dictationWarmup.start()
    }

    /// The shell's jobs changed: whether any agent is working now.
    public func voiceAgentBusyChanged(_ busy: Bool) {
        isVoiceAgentBusy = busy
        voiceKeeper.agentBusyChanged(busy)
    }

    /// The tour's steps open the voice session without the gate.
    public func voiceTourPrewarm() {
        voiceKeeper.tourPrewarm()
    }

    public func stop() {
        if handsFreeBuilt { handsFree.stop() }
        guard isStarted else { return }
        isStarted = false
        turnTask?.cancel()
        press.cancel()
        mouth.interrupt(reason: "app stop")
        quiet?.stop()
        state.isQuiet = false
        compatibility?.stop()
        dictation.shutdown()
        shortcuts.stop()
        workspaceObservers = nil
        keyRingObserver.map(NotificationCenter.default.removeObserver)
        keyRingObserver = nil
        voiceKeeper.stop()
        dictationWarmup.stop()
    }

    /// Delivery paths ask right before deciding (SystemContext). Quiet never stops work, so this only answers.
    @discardableResult public func evaluateQuiet() async -> Bool {
        await quiet?.evaluate()
        let isQuiet = quiet?.isQuiet ?? false
        state.isQuiet = isQuiet
        return isQuiet
    }

    /// The shell calls this on its 1.5 s permission poll and on secure commerce changes.
    public func refreshPermissions(accessibilityGranted: Bool) {
        lastAccessibilityGranted = accessibilityGranted
        let secure = compatibility?.isSecureCommerceActive ?? false
        state.isSecureCommerceCompatibilityModeActive = secure
        state.isSystemCaptureCompatibilityModeActive = compatibility?.isSystemCaptureActive ?? false
        shortcuts.refresh(accessibilityGranted: accessibilityGranted, secureCommerceModeActive: secure, escape: escape)
    }

    var lastAccessibilityGranted = false
    public internal(set) var activeMicrophoneNotice: MicrophoneTroubleNotice? { didSet { shellHooks.microphoneNoticeChanged?(activeMicrophoneNotice) } }
    var workspaceObservers: AnyObject?

    // MARK: Shortcuts

    func handle(shortcut output: ShortcutOutput) {
        switch output {
        case .voice(let transition):
            handleVoiceTransition(transition)
        case .dictation(let transition):
            if transition == .pressed, shellHooks.dictationAllowed?() == false { return }
            dictation.handleShortcutTransition(transition)
        case .handsFreeDictationToggle:
            dictation.handleHandsFreeToggle()
        case .textTriggerPressed:
            handleTextTrigger()
        case .leftMouseDown(let point):
            guidance.leftMouseDown(at: CGPoint(x: point.x, y: point.y))
        case .alwaysOnVoiceModeToggle:
            if preferences.handsFreeExperimentEnabled { handsFree.toggle() }
        case .mouseDown, .optionClick, .shiftOptionTap:
            break
        @unknown default:
            break
        }
    }

    func screenshotShortcutPressed() {
        system.noteScreenshotShortcut(staleSystem)
        compatibility?.screenshotShortcutPressed()
    }

    public func showMicrophoneNotice(_ notice: MicrophoneTroubleNotice) {
        // Microphone notices stay 10 s. `activeMicrophoneNotice` carries the settings action for the notch.
        activeMicrophoneNotice = notice
        guard shellHooks.microphoneNoticeChanged == nil else { return }
        environment.features.surfaces?.showNotice(SurfaceNotice(text: notice.title + " " + notice.subtitle, duration: 10))
    }
}

/// Reaches the composition from closures made before `self` exists.
@MainActor final class LateCompanion {
    weak var value: CompanionFeature?
    nonisolated(unsafe) var takeOverIsActiveCache = false
    var takeOverIsActive: Bool { value?.takeOver?.isDriving ?? false }
}

/// Reads the yield only when needed, since Surfaces is connected after this feature is built. The canvas needs its pen
/// before the engine has built it. Hand-back and display frame reach the real one when it exists.
@MainActor final class LatePen: CanvasPenControlling {
    private let box: LateCompanion
    init(box: LateCompanion) { self.box = box }
    func setDisplayFrame(_ frame: CGRect) { box.value?.pen?.setDisplayFrame(frame) }
    func stopPen() { box.value?.pen?.requestHandBack() }
}

@MainActor final class LateSystemPickerYield: SystemPickerYielding {
    private let features: FeatureRegistry
    init(features: FeatureRegistry) { self.features = features }
    var isYielding: Bool { features.surfaces?.systemPickerYield.isYielding ?? false }
}
