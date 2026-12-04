import HelpiiModel
import HelpiiSound
import Drawing3DStage
import Combine
import AppKit
import CoreGraphics
import CursorMotionKit
import DictationKit
import DrawingHost
import DrawingPen
import DrawingRender
import Foundation
import GuidanceKit
import ShortcutsKit
import SystemContext
import TakeoverKit
import VoiceKit

/// Plays chimes. Live is `ChimePlayer.shared`. Injected so a test plays nothing.
@MainActor public protocol CompanionChimePlaying: AnyObject {
    func play(_ trigger: ChimeTrigger)
    func microphoneDidStartRunning()
    func prepareAtLaunch()
}

/// The global shortcut monitor and both taps, as the composition uses them. Live: `LiveShortcutSource`. No test starts a tap.
@MainActor public protocol CompanionShortcutSource: AnyObject {
    var outputs: AnyPublisher<ShortcutOutput, Never> { get }
    var bindings: ShortcutBindings { get set }
    var lastObservedKeyboardActivityTime: TimeInterval? { get }
    /// Every permission poll and every secure commerce change. Creating the tap is left to this call.
    func refresh(accessibilityGranted: Bool, secureCommerceModeActive: Bool, escape: EscapeInterruptCoordinator)
    func stop()
}

/// `DictationSystem` as the composition uses it. Live: `LiveDictation`.
@MainActor public protocol CompanionDictating: AnyObject {
    var isSessionActive: Bool { get }
    var isRecordingFromKeyboard: Bool { get }
    var isDedicatedHandsFreeShortcutConfigured: Bool { get set }
    func start()
    func shutdown()
    func handleShortcutTransition(_ transition: ShortcutTransition)
    func handleHandsFreeToggle()
    /// True means Escape was consumed.
    func cancel() -> Bool
    func deliverTyped(_ text: String, imagePoint: CGPoint, capture: DictationScreenCapture?) -> DictationTypedDeliveryOutcome
    var onUserVisibleError: ((String) -> Void)? { get set }
    var onDelivered: ((DictationDeliveryReport) -> Void)? { get set }
    var onTutorialTranscript: ((String) -> Bool)? { get set }
    var statusPublisher: AnyPublisher<CompanionDictationStatus, Never> { get }
    func undoLearnedWord()
    func clipboardNoticeDidDisplay()
}

/// Everything the feature asks of the machine. `live` gives the real one; tests pass fakes. Building it opens nothing.
@MainActor public struct CompanionSystem {
    // Voice
    public var microphoneBackend: any MicrophoneCaptureBackend
    public var makeEars: @MainActor (EarsRequest) -> any SpeechEars
    public var earsFallback: (any EarsFallback)?
    public var speechAuthorization: any SpeechAuthorizing = NoSpeechAuthorizationNeeded()
    public var audioSink: any VoiceAudioSink
    public var lineWriter: any LineSynthesizer
    public var lineSpeaker: (any LineSynthesizer)?
    public var voiceClock: any VoiceClock
    public var voiceSleeper: any VoiceSleeper
    /// The hosts a spoken turn reaches, warmed ahead of the first press (`CompanionVoiceWarmHosts`). None in tests.
    public var voiceWarmHosts: @MainActor () -> [URL] = { [] }
    /// Why OpenAI could not answer. Tests get one whose probe reaches nothing; the app uses the live probe.
    public var providerDiagnosis = ProviderAvailabilityDiagnosis(probe: { .failed(code: 0) })
    /// The hosts dictation reaches (Deepgram with a key), warmed every 55 s while used lately. None in tests.
    public var dictationWarmHosts: @MainActor () -> [URL] = { [] }
    /// A keyless reach of one host. True when it answered.
    public var voiceWarmPing: @Sendable (URL) async -> Bool = { _ in false }
    public var voiceScheduler: any VoiceScheduler
    public var microphoneTestBackend: (any MicrophoneTestBackend)?
    public var previewRenderer: any VoicePreviewRendering
    public var previewPlayer: any VoicePreviewPlaying
    // Model
    public var modelTransport: any ModelTransport
    public var chimes: any CompanionChimePlaying
    // Screen
    public var captureBackend: any ScreenCaptureBackend
    public var mouseLocation: @MainActor () -> CGPoint
    public var screenFrames: @MainActor () -> [CGRect]
    public var frontmostApplication: @MainActor () -> (name: String?, bundleID: String?)
    public var ownBundleIdentifier: String?
    // Drawing
    public var drawingClockTime: @Sendable () -> Double
    public var clockWakes: any ClockWakeScheduling
    public var renderScheduler: any RenderScheduler
    public var reduceMotion: () -> Bool
    public var driverTime: any DriverTime
    public var soundPlayer: DrawingSoundPlayer
    public var makeCanvasPanel: @MainActor (_ layers: @escaping () -> [CALayer], _ register: @escaping (NSWindow) -> Void) -> any CanvasPanelHosting
    public var makeStaleSystem: @MainActor (_ isTakeOverActive: @escaping () -> Bool) -> any StaleWatchSystem
    public var noteScreenshotShortcut: @MainActor (any StaleWatchSystem) -> Void
    public var makeStageRegistry: @MainActor () -> StageRendererRegistryBox?
    public var makeSurfaceAnnotation: @MainActor (_ exclude: @escaping @MainActor (NSWindow) -> Void) -> any AnnotationOverlayPresenting
    public var annotationPointer: any AnnotationPointerSourcing
    public var annotationTimers: any AnnotationFadeTimerScheduling
    public var annotationHarvester: TakeoverKit.AnnotationAccessibilityHarvester?
    public var uptime: @MainActor () -> TimeInterval
    // Guidance
    public var guidanceClock: any GuidanceClock
    public var cursorScheduler: any CursorScheduling
    // Take-over
    public var takeoverClock: any TakeoverClock
    public var syntheticPoster: any SyntheticEventPosting
    public var pointerLocator: any PointerLocating
    public var driveGlow: any DriveGlowPresenting
    public var userInputMonitor: any UserInputMonitoring
    public var settleSampling: (any ScreenSettleSampling)?
    public var driveScreen: @MainActor (_ targetBundleID: String?) -> DriveScreen?
    public var fallbackDriveScreen: @MainActor () -> DriveScreen?
    public var primaryScreenHeight: @MainActor () -> CGFloat?
    // Shortcuts and dictation
    public var makeShortcutSource: @MainActor (HelpiiHotkeyRecorder, ShortcutBindings) -> any CompanionShortcutSource
    public var hotkeyStore: any HotkeyStore
    /// Late-bound: Surfaces owns the tour and is connected after Dictation is built. Nil keeps no tutorial.
    public var dictationTutorial: LateDictationTutorial?
    public var makeDictation: @MainActor (_ chimes: any DictationChimePlaying, _ cleaner: (any DictationTranscriptCleaning)?) -> any CompanionDictating
    // System context. Nil leaves the monitor out; a nil monitor means not active.
    public var makeQuiet: @MainActor (QuietContextEnvironment) -> QuietContextMonitor?
    public var makeCompatibility: @MainActor (any CompatibilityHost) -> CompatibilityModes?
    // Side effects of tools.
    public var writeClipboard: @MainActor (String) -> Void
    public var openURL: @MainActor (URL) -> Bool
    /// `NSWorkspace` activation, active Space change and wake. Guidance wiring 2, BrainPressSession `systemDidWake`. Returns a token to keep.
    // Companion extras. Defaults leave each one out, so a build or a test with none behaves as if the device were absent.
    public var outputVolume: (any OutputVolumeDevice)?
    public var readActivePage: @Sendable () async -> OpenPageContext? = { nil }
    /// The open file or page alone, without its text, for a job started from a turn with no mark.
    public var readOpenDocument: @Sendable () async -> OpenDocumentReference? = { nil }
    public var audioTopology: any CompanionTopologySource = NoTopologySource()
    public var makeDuplexEngine: @MainActor () -> (any CompanionDuplexEngine)? = { nil }
    public var controlLookup: (any CompanionControlLookup)?
    public var canvasSurfaceFactory = CompanionCanvasSurfaceFactory.none
    public var permissionReader: (any PermissionReading)?
    public var systemClock: any SystemClock = LiveSystemClock()
    public var missionControlProbe: (any MissionControlProbing)?
    public var loginItem: (any CompanionLoginItem)?
    public var makePhotoProvider: @MainActor () -> CompanionPhotoProvider? = { nil }
    public var hasPhotoKey: @MainActor () -> Bool = { false }
    /// `setString(_:forType:)` with its answer. Nil falls back to `writeClipboard`, taken as written.
    public var copyText: (@MainActor (String) -> Bool)?
    /// The canvas window by number, as. Nil renders from the layers.
    public var captureCanvasWindow: (@MainActor (Int) async -> CGImage?)?
    /// Nil counts it on screen.
    public var canvasWindowIsOnScreen: (@MainActor (Int) -> Bool)?
    /// What a Settings row binds to. Nil in tests unless a fake is set.
    public var photoKeys: CompanionPhotoKeyStore?
    public var deepgramKeys: CompanionDeepgramKeyStore?
    public var fishAudioKeys: CompanionFishAudioKeyStore?
    public var elevenLabsKeys: CompanionElevenLabsKeyStore?
    public var geminiVoiceKeys: CompanionHostedVoiceKeyStore?
    public var openAIVoiceKeys: CompanionHostedVoiceKeyStore?
    public var makePinnedCardPresenter: @MainActor () -> (any PinnedCardPresenting)? = { nil }
    public var makeAnnouncementGate: @MainActor (CompanionFeature) -> DictationAnnouncementGate? = { _ in nil }
    public var observeWorkspace: @MainActor (
        _ activated: @escaping @MainActor (_ bundleID: String?, _ name: String?) -> Void, _ spaceChanged: @escaping @MainActor () -> Void,
        _ didWake: @escaping @MainActor () -> Void
    ) -> AnyObject? = { _, _, _ in nil }

    public init(
        microphoneBackend: any MicrophoneCaptureBackend, makeEars: @escaping @MainActor (EarsRequest) -> any SpeechEars, earsFallback: (any EarsFallback)?,
        audioSink: any VoiceAudioSink, lineWriter: any LineSynthesizer, lineSpeaker: (any LineSynthesizer)?, voiceClock: any VoiceClock,
        voiceSleeper: any VoiceSleeper, voiceScheduler: any VoiceScheduler, microphoneTestBackend: (any MicrophoneTestBackend)?,
        previewRenderer: any VoicePreviewRendering, previewPlayer: any VoicePreviewPlaying, modelTransport: any ModelTransport,
        chimes: any CompanionChimePlaying, captureBackend: any ScreenCaptureBackend, mouseLocation: @escaping @MainActor () -> CGPoint,
        screenFrames: @escaping @MainActor () -> [CGRect], frontmostApplication: @escaping @MainActor () -> (name: String?, bundleID: String?),
        ownBundleIdentifier: String?, drawingClockTime: @escaping @Sendable () -> Double, clockWakes: any ClockWakeScheduling,
        renderScheduler: any RenderScheduler, reduceMotion: @escaping () -> Bool, driverTime: any DriverTime, soundPlayer: DrawingSoundPlayer,
        makeCanvasPanel: @escaping @MainActor (_ layers: @escaping () -> [CALayer], _ register: @escaping (NSWindow) -> Void) -> any CanvasPanelHosting,
        makeStaleSystem: @escaping @MainActor (_ isTakeOverActive: @escaping () -> Bool) -> any StaleWatchSystem,
        noteScreenshotShortcut: @escaping @MainActor (any StaleWatchSystem) -> Void, makeStageRegistry: @escaping @MainActor () -> StageRendererRegistryBox?,
        makeSurfaceAnnotation: @escaping @MainActor (_ exclude: @escaping @MainActor (NSWindow) -> Void) -> any AnnotationOverlayPresenting,
        annotationPointer: any AnnotationPointerSourcing, annotationTimers: any AnnotationFadeTimerScheduling,
        annotationHarvester: TakeoverKit.AnnotationAccessibilityHarvester?, uptime: @escaping @MainActor () -> TimeInterval, guidanceClock: any GuidanceClock,
        cursorScheduler: any CursorScheduling, takeoverClock: any TakeoverClock, syntheticPoster: any SyntheticEventPosting, pointerLocator: any PointerLocating,
        driveGlow: any DriveGlowPresenting, userInputMonitor: any UserInputMonitoring, settleSampling: (any ScreenSettleSampling)?,
        driveScreen: @escaping @MainActor (_ targetBundleID: String?) -> DriveScreen?, fallbackDriveScreen: @escaping @MainActor () -> DriveScreen?,
        primaryScreenHeight: @escaping @MainActor () -> CGFloat?, makeShortcutSource: @escaping @MainActor (HelpiiHotkeyRecorder, ShortcutBindings) -> any CompanionShortcutSource,
        hotkeyStore: any HotkeyStore, makeDictation: @escaping @MainActor (_ chimes: any DictationChimePlaying, _ cleaner: (any DictationTranscriptCleaning)?) -> any CompanionDictating,
        makeQuiet: @escaping @MainActor (QuietContextEnvironment) -> QuietContextMonitor?, makeCompatibility: @escaping @MainActor (any CompatibilityHost) -> CompatibilityModes?,
        writeClipboard: @escaping @MainActor (String) -> Void, openURL: @escaping @MainActor (URL) -> Bool
    ) {
        self.microphoneBackend = microphoneBackend
        self.makeEars = makeEars
        self.earsFallback = earsFallback
        self.audioSink = audioSink
        self.lineWriter = lineWriter
        self.lineSpeaker = lineSpeaker
        self.voiceClock = voiceClock
        self.voiceSleeper = voiceSleeper
        self.voiceScheduler = voiceScheduler
        self.microphoneTestBackend = microphoneTestBackend
        self.previewRenderer = previewRenderer
        self.previewPlayer = previewPlayer
        self.modelTransport = modelTransport
        self.chimes = chimes
        self.captureBackend = captureBackend
        self.mouseLocation = mouseLocation
        self.screenFrames = screenFrames
        self.frontmostApplication = frontmostApplication
        self.ownBundleIdentifier = ownBundleIdentifier
        self.drawingClockTime = drawingClockTime
        self.clockWakes = clockWakes
        self.renderScheduler = renderScheduler
        self.reduceMotion = reduceMotion
        self.driverTime = driverTime
        self.soundPlayer = soundPlayer
        self.makeCanvasPanel = makeCanvasPanel
        self.makeStaleSystem = makeStaleSystem
        self.noteScreenshotShortcut = noteScreenshotShortcut
        self.makeStageRegistry = makeStageRegistry
        self.makeSurfaceAnnotation = makeSurfaceAnnotation
        self.annotationPointer = annotationPointer
        self.annotationTimers = annotationTimers
        self.annotationHarvester = annotationHarvester
        self.uptime = uptime
        self.guidanceClock = guidanceClock
        self.cursorScheduler = cursorScheduler
        self.takeoverClock = takeoverClock
        self.syntheticPoster = syntheticPoster
        self.pointerLocator = pointerLocator
        self.driveGlow = driveGlow
        self.userInputMonitor = userInputMonitor
        self.settleSampling = settleSampling
        self.driveScreen = driveScreen
        self.fallbackDriveScreen = fallbackDriveScreen
        self.primaryScreenHeight = primaryScreenHeight
        self.makeShortcutSource = makeShortcutSource
        self.hotkeyStore = hotkeyStore
        self.makeDictation = makeDictation
        self.makeQuiet = makeQuiet
        self.makeCompatibility = makeCompatibility
        self.writeClipboard = writeClipboard
        self.openURL = openURL
    }
}

/// Plays a voice preview file. Live: AVAudioPlayer.
@MainActor public protocol VoicePreviewPlaying: AnyObject {
    func play(url: URL, volume: Float, rate: Double)
    func setRate(_ rate: Double)
    func stop()
}

// MARK: New features, for the shell to connect. Slices do not import each other (brief, Layout).

/// The pen hand-off, owned by Surfaces with its `CursorOverlayMachine`s. Interface file: "Add it when both ends exist, and report it."
@MainActor public protocol CompanionPenSource: AnyObject {
    var penHandoff: PenHandoff { get }
    func publishFollowerStroke(_ message: PenStrokeMessage)
}

/// What a press and Escape ask of surfaces the Companion does not own. Effects are named by VoicePressMachine and the
/// Escape chain. Nil means the surface is not there yet, and the effect is skipped. The cursor's flags a press reads.
public struct CursorPressState: Sendable, Equatable {
    public var isDetached: Bool
    public var isEnabled: Bool
    public var isOverlayVisible: Bool

    public init(isDetached: Bool = false, isEnabled: Bool = true, isOverlayVisible: Bool = true) {
        self.isDetached = isDetached
        self.isEnabled = isEnabled
        self.isOverlayVisible = isOverlayVisible
    }
}

@MainActor public protocol CompanionSurfaceEffects: AnyObject {
    func perform(_ effect: VoicePressEffect)
    func cursorPressState() -> CursorPressState
    /// Everything of the Escape chain that belongs to the notch, chat, onboarding, lessons or a proactive surface.
    func perform(_ effect: EscapeEffect)
    /// Fresh for each Escape decision. The Companion overlays what it owns itself.
    func escapeSurfaces() -> EscapeSurfaceState
    func textTriggerPressed()
    /// Registered action buttons and card handles die with the drawing (DrawingCanvas `CanvasSurfaces`).
    func tearDownCanvasSurfaces()
    func cleanUpCanvasSurfacesForNewTurn()
    func reevaluateCanvasCardHandles(allowed: Bool)
    /// Onboarding video: the first Escape armed the skip.
    func escapeSkipArmedChanged(_ armed: Bool)
}

extension CompanionSurfaceEffects {
    public func cursorPressState() -> CursorPressState { CursorPressState() }
    public func escapeSkipArmedChanged(_ armed: Bool) {}
}

extension CompanionCanvasSurfaceFactory {
    /// No panel at all. For builds without windows; tests pass their own.
    public static let none = CompanionCanvasSurfaceFactory(
        makeButton: { _, mark, _, _, _, _, _, _ in NoButtonPanel(markIndex: mark) },
        makeHandles: { _, _, _, _ in NoCardHandles() },
        makeFigureHandle: { _, _, _, _ in nil })
}

@MainActor final class NoButtonPanel: CompanionButtonPanel {
    var isRetired: Bool { false }
    let markIndex: Int?
    var isCoveredByNotch = false
    var isHiddenForFullScreenCard = false
    init(markIndex: Int?) { self.markIndex = markIndex }
    func show(above canvas: NSWindow?) {}
    func tearDown() {}
    var rideOrigin: CGPoint { .zero }
    func setRideOrigin(_ origin: CGPoint) {}
    var passThroughRect: CGRect { .zero }
}

@MainActor final class NoCardHandles: CompanionCardHandles {
    var buttonsRidingCard: (DraggableCard) -> [any RidingPanel] = { _ in [] }
    func update(cards: [DraggableCard], mapping: CanvasScreenMapping) {}
    func tearDown() {}
}

/// No audio topology: reads as headphones absent, so hands-free refuses.
public final class NoTopologySource: CompanionTopologySource {
    public init() {}
    public func snapshot() -> AudioTopologySnapshot {
        AudioTopologySnapshot(defaultOutputDeviceName: "", defaultOutputTransportCategory: AudioTopologyRules.unknown, defaultInputTransportCategory: AudioTopologyRules.unknown, outputIsHeadphones: false, isLaptopLidClosed: false)
    }
    public func start(onChange: @escaping @Sendable (AudioTopologySnapshot) -> Void) {}
    public func stop() {}
}

/// Holds Metal's registry so a build with no 3D still composes. `StageRendererRegistry` lives in Drawing3DStage.
@MainActor public final class StageRendererRegistryBox {
    public let isUnavailableForThisBuild: () -> Bool
    public let makeHost: (FigureStageModel, CGFloat) -> FigureStageHost?
    /// Builds the shared renderer on a background queue, once.
    public let warmUp: () -> Void

    public init(isUnavailableForThisBuild: @escaping () -> Bool, makeHost: @escaping (FigureStageModel, CGFloat) -> FigureStageHost?, warmUp: @escaping () -> Void = {}) {
        self.isUnavailableForThisBuild = isUnavailableForThisBuild
        self.makeHost = makeHost
        self.warmUp = warmUp
    }
}
