import DeepgramKit
import ElevenLabsKit
import FishAudioKit
import HostedVoicesKit
import CoreAudio
import ScreenCaptureKit
import AVFoundation
import AppKit
import ApplicationServices
import HelpiiModel
import HelpiiSound
import Combine
import CoreGraphics
import CursorMotionKit
import DictationKit
import DictationKitSystem
import Drawing3DStage
import DrawingHost
import DrawingRender
import Foundation
import GuidanceKit
import AppCore
import ShortcutsKit
import ShortcutsKitTap
import SystemContext
import TakeoverKit
import VoiceKit

/// The real machine, for the shell. Building this value opens no device: backends act on their first call, and permissions stay
/// with the consolidated pass. It only compiles here; no test runs it (brief, Hard rules).
extension CompanionSystem {
    public static func live(environment: AppContext) -> CompanionSystem {
        let scheduler = MainActorVoiceScheduler()
        let preferences = VoicePreferences(defaults: environment.defaults)
        let poster = CGEventSyntheticPoster()
        let captureBackend = LiveScreenCaptureBackend()
        let dictationTutorial = LateDictationTutorial()
        let microphone = AVCaptureMicrophoneBackend(preferences: preferences)
        let speechAuthorization = LiveSpeechAuthorization()
        // One ring per provider, shared with the model's: an OpenAI or Gemini key serves both. Building these reads no secret.
        let ring = environment.keys.ring
        let deepgramKeys = CompanionDeepgramKeyStore(ring: ring, defaults: environment.defaults)
        let fishKeys = CompanionFishAudioKeyStore(ring: ring, defaults: environment.defaults, checkSession: .shared)
        let elevenKeys = CompanionElevenLabsKeyStore(ring: ring, defaults: environment.defaults)
        ElevenLabsVoiceCatalog.shared.configure(cacheFile: environment.paths.dictationSupport.appendingPathComponent("ElevenLabsVoices.json"))
        FishAudioVoiceCatalog.shared.configure(cacheFile: environment.paths.dictationSupport.appendingPathComponent("FishAudioVoices.json"))
        let geminiKeys = CompanionHostedVoiceKeyStore(provider: .gemini, ring: ring, defaults: environment.defaults)
        let openAIKeys = CompanionHostedVoiceKeyStore(provider: .openAI, ring: ring, defaults: environment.defaults)
        DeepgramVoiceCatalog.shared.configure(cacheFile: environment.paths.dictationSupport.appendingPathComponent("DeepgramVoices.json"))
        var system = CompanionSystem(
            microphoneBackend: microphone,
            makeEars: { (request: EarsRequest) -> any SpeechEars in
                // After Deepgram refused for its account, the Mac's own listening for 10 minutes.
                if !ListenerAccountFallback.shared.isSkipping(), let key = deepgramKeys.key() { return DeepgramEars(key: key, request: request) }
                return AppleSpeechEars(request: request, scheduler: scheduler)
            },
            earsFallback: AppleSpeechFileFallback(),
            audioSink: VoicePlaybackEngine(backend: AVPlaybackBackend(), scheduler: scheduler, telemetry: LocalNoTelemetry.voice),
            lineWriter: RoutingLineSynthesizer(
                routes: [
                    .init(synthesizer: HostedVoiceLineSynthesizer(provider: .gemini, key: { geminiKeys.key() }), usable: { geminiKeys.hasKey },
                          owns: { HostedVoices.provider(of: $0) == .gemini }, defaultVoice: HostedVoices.defaultGemini, hosted: .gemini, name: "Gemini"),
                    .init(synthesizer: HostedVoiceLineSynthesizer(provider: .openAI, key: { openAIKeys.key() }), usable: { openAIKeys.hasKey },
                          owns: { HostedVoices.provider(of: $0) == .openAI }, defaultVoice: HostedVoices.defaultOpenAI, hosted: .openAI, name: "OpenAI"),
                    .init(synthesizer: FishAudioLineSynthesizer(key: { fishKeys.key() }, model: { fishKeys.model }, kept: { fishKeys.savedVoices.voices },
                                                                rejected: { fishKeys.markRejected() }),
                          usable: { fishKeys.isUsable }, owns: { FishAudioAPI.isFishVoice($0) }, defaultVoice: FishAudioAPI.firstVoice, name: "Fish Audio",
                          rejected: { fishKeys.isRejected }),
                    .init(synthesizer: DeepgramLineSynthesizer(key: { deepgramKeys.key() }, rejected: { deepgramKeys.markRejected() }), usable: { deepgramKeys.speaksUsable },
                          owns: { DeepgramAPI.isDeepgramVoice($0) }, defaultVoice: DeepgramAPI.defaultVoice, name: "Deepgram", rejected: { deepgramKeys.isRejected }),
                    // After the existing four, so their order of standing in for one another is unchanged.
                    .init(synthesizer: ElevenLabsLineSynthesizer(key: { elevenKeys.key() }, model: { elevenKeys.model }, rejected: { elevenKeys.markRejected() }),
                          usable: { elevenKeys.isUsable }, owns: { ElevenLabsAPI.isElevenLabsVoice($0) }, defaultVoice: ElevenLabsAPI.firstVoice, name: "ElevenLabs",
                          rejected: { elevenKeys.isRejected }),
                ],
                system: WritingLineSynthesizer(),
                // A line in the chosen voice that fell back because its provider refused the key, once per launch.
                notice: { text in environment.features.surfaces?.showNotice(SurfaceNotice(text: text, duration: 10)) }),
            lineSpeaker: SpeakingLineSynthesizer(),
            voiceClock: SystemVoiceClock(),
            voiceSleeper: TaskVoiceSleeper(),
            voiceScheduler: scheduler,
            microphoneTestBackend: LiveMicrophoneTestBackend(resolveDevice: { [preferences] in
                preferences.selectedMicrophoneID.flatMap { AVCaptureDevice(uniqueID: $0) } ?? AVCaptureDevice.default(for: .audio)
            }),
            previewRenderer: RoutingVoicePreviewRenderer(
                fishKey: { fishKeys.key() }, deepgramKey: { deepgramKeys.key() }, geminiKey: { geminiKeys.key() }, openAIKey: { openAIKeys.key() }, system: SystemVoicePreviewRenderer(),
                fishModel: { fishKeys.model }, fishSample: { fishKeys.sampleURL(voice: $0) },
                elevenKey: { elevenKeys.key() }, elevenModel: { elevenKeys.model },
                keyRejected: { provider in
                    switch provider {
                    case .fishAudio: fishKeys.markRejected()
                    case .elevenLabs: elevenKeys.markRejected()
                    case .deepgram: deepgramKeys.markRejected()
                    default: break
                    }
                }),
            previewPlayer: AVVoicePreviewPlayer(),
            modelTransport: URLSessionModelTransport(),
            chimes: LiveChimes(),
            captureBackend: captureBackend,
            mouseLocation: { NSEvent.mouseLocation },
            screenFrames: { NSScreen.screens.map(\.frame) },
            frontmostApplication: {
                let app = NSWorkspace.shared.frontmostApplication
                return (app?.localizedName, app?.bundleIdentifier)
            },
            ownBundleIdentifier: Bundle.main.bundleIdentifier,
            drawingClockTime: { CACurrentMediaTime() },
            clockWakes: DispatchClockWakeScheduler(),
            renderScheduler: RunLoopRenderScheduler(),
            reduceMotion: { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion },
            driverTime: WallDriverTime(),
            soundPlayer: .shared,
            makeCanvasPanel: { layers, register in DrawingCanvasPanel(layersBottomToTop: layers, registerCaptureExcluded: register) },
            makeStaleSystem: { LiveStaleWatchSystem(isTakeOverActive: $0) },
            noteScreenshotShortcut: { ($0 as? LiveStaleWatchSystem)?.lastScreenshotShortcut = ProcessInfo.processInfo.systemUptime },
            makeStageRegistry: {
                let registry = StageRendererRegistry(defaults: environment.defaults)
                return StageRendererRegistryBox(
                    isUnavailableForThisBuild: { registry.isUnavailableForThisBuild },
                    makeHost: { model, pixelsPerUnit in
                        registry.sharedRenderer().map { FigureStageHost(model: model, renderer: $0, pixelsPerUnit: pixelsPerUnit) }
                    },
                    warmUp: { registry.warmUp() })
            },
            makeSurfaceAnnotation: { AppKitAnnotationOverlays(excludeFromCapture: $0) },
            annotationPointer: PollingAnnotationPointerSource(),
            annotationTimers: RunLoopAnnotationTimers(),
            annotationHarvester: TakeoverKit.AnnotationAccessibilityHarvester(provider: AXAnnotationProvider()),
            uptime: { ProcessInfo.processInfo.systemUptime },
            guidanceClock: SystemGuidanceClock(),
            cursorScheduler: RunLoopCursorScheduler(),
            takeoverClock: SystemTakeoverClock(),
            syntheticPoster: poster,
            pointerLocator: poster,
            driveGlow: AppKitDriveGlowPresenter(applyCapturePolicy: { environment.capture.excludeFromOwnCapture($0) }),
            userInputMonitor: GlobalUserInputMonitor(),
            settleSampling: LiveDriveSettleSampling(capture: CompanionScreenCaptureService(backend: captureBackend, exclusionIDs: { environment.capture.ownCaptureExclusionIDs })),
            // The target app's window screen, else the frontmost app's.
            driveScreen: { LiveDriveScreenLocator.screen(targetBundleID: $0) },
            fallbackDriveScreen: { (NSScreen.screens.first ?? NSScreen.main).map { DriveScreen(frame: $0.frame, safeAreaTopInset: $0.safeAreaInsets.top) } },
            primaryScreenHeight: { NSScreen.screens.first { $0.frame.origin == .zero }?.frame.height },
            makeShortcutSource: { recorder, bindings in LiveShortcutSource(bindings: bindings, recorder: recorder) },
            hotkeyStore: environment.defaults,
            makeDictation: { chimes, cleaner in
                LiveDictation(
                    system: DictationSystem(
                        store: environment.defaults, applicationSupport: environment.paths.dictationSupport, chimes: chimes, tutorial: dictationTutorial, cleaner: cleaner,
                        selectedMicrophone: { [preferences] in preferences.selectedMicrophoneID.flatMap(LiveAudioDevices.deviceID(uid:)) },
                        transcriberFactory: RoutingDictationTranscriberFactory(key: { deepgramKeys.key() }, system: AppleSpeechDictationTranscriberFactory())))
            },
            makeQuiet: { quietEnvironment in
                QuietContextMonitor(
                    call: CallPresenceDetector(probes: LiveCallPresenceProbes(), log: SystemContextLog.live),
                    focus: FocusModeDetector(store: FileFocusStore(homeDirectory: FileManager.default.homeDirectoryForCurrentUser), controlCenter: LiveControlCenterFocus()),
                    idle: LiveIdleTimeProvider(), clock: LiveSystemClock(), environment: quietEnvironment, log: SystemContextLog.live)
            },
            makeCompatibility: { host in
                CompatibilityModes(
                    host: host, environment: LiveScreenshotEnvironment(), captureUI: LiveCaptureUIReader(), events: LiveWorkspaceEvents(), clock: LiveSystemClock())
            },
            writeClipboard: { text in
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
            },
            openURL: { NSWorkspace.shared.open($0) })
        system.copyText = { text in
            NSPasteboard.general.clearContents()
            return NSPasteboard.general.setString(text, forType: .string)
        }
        system.dictationTutorial = dictationTutorial
        system.captureCanvasWindow = { number in await LiveCanvasWindowCapture.image(windowNumber: number) }
        system.canvasWindowIsOnScreen = { number in LiveCanvasWindowCapture.isOnScreen(windowNumber: number) }
        system.outputVolume = CoreAudioOutputVolume()
        system.readActivePage = { await LiveActivePage.read() }
        system.readOpenDocument = { await LiveActivePage.reference() }
        system.audioTopology = LiveTopologySource()
        system.makeDuplexEngine = { AVDuplexEngineBackend() }
        system.controlLookup = LiveControlLookup()
        // The model's host, the speaking voice's host and Deepgram's when it listens, warmed ahead of a press.
        system.voiceWarmHosts = { [preferences] in
            let voice = preferences.selectedVoiceID
            let model = ring.llmProvider
            return CompanionVoiceWarmHosts.hosts(
                model: ring.isConfigured(KeyRingProvider(model)) ? CompanionVoiceWarmHosts.modelHost(model, customEndpoint: ring.customEndpoint) : nil,
                speech: [
                    .init(isUsable: geminiKeys.hasKey, ownsSelectedVoice: HostedVoices.provider(of: voice) == .gemini, host: GeminiWire.defaultBaseURL),
                    .init(isUsable: openAIKeys.hasKey, ownsSelectedVoice: HostedVoices.provider(of: voice) == .openAI, host: OpenAIWire.defaultBaseURL),
                    .init(isUsable: fishKeys.isUsable, ownsSelectedVoice: FishAudioAPI.isFishVoice(voice), host: CompanionVoiceWarmHosts.fishAudioHost),
                    .init(isUsable: deepgramKeys.speaksUsable, ownsSelectedVoice: DeepgramAPI.isDeepgramVoice(voice), host: CompanionVoiceWarmHosts.deepgramHost),
                    .init(isUsable: elevenKeys.isUsable, ownsSelectedVoice: ElevenLabsAPI.isElevenLabsVoice(voice), host: CompanionVoiceWarmHosts.elevenLabsHost),
                ],
                listensThroughDeepgram: deepgramKeys.hasKey)
        }
        system.voiceWarmPing = CompanionVoiceWarmHosts.livePing
        system.providerDiagnosis = .shared
        system.dictationWarmHosts = { deepgramKeys.hasKey ? [CompanionVoiceWarmHosts.deepgramHost] : [] }
        system.canvasSurfaceFactory = .live
        system.permissionReader = LivePermissionReader(store: PermissionSnapshotStore(defaults: environment.defaults))
        system.missionControlProbe = LiveMissionControlProbe()
        system.loginItem = LiveLoginItem()
        let photoKeys = CompanionPhotoKeyStore(storage: KeychainPhotoKeyStorage(), defaults: environment.defaults)
        system.photoKeys = photoKeys
        system.deepgramKeys = deepgramKeys
        system.fishAudioKeys = fishKeys
        system.elevenLabsKeys = elevenKeys
        system.geminiVoiceKeys = geminiKeys
        system.openAIVoiceKeys = openAIKeys
        system.hasPhotoKey = { [weak photoKeys] in photoKeys?.hasKey ?? false }
        system.makePhotoProvider = {
            let hasKey: @Sendable () -> Bool = { photoKeys.keyReader()() != nil }
            let search = KeyOrWebPhotoSearch(hasKey: hasKey, keyed: KeyedPhotoSearch(key: photoKeys.keyReader()), web: WebPhotoSearch())
            return CompanionPhotoProvider(search: search, webSearch: WebPhotoSearch(), loader: BoundedPhotoLoader())
        }
        system.makePinnedCardPresenter = { LivePinnedCardPanel() }
        system.makeAnnouncementGate = { owner in
            DictationAnnouncementGate(
                store: environment.defaults, clock: MainQueueDictationClock(),
                predicates: .init(
                    isOnboardingCompleted: { environment.defaults.bool(forKey: SharedPreferenceKey.onboardingCompleted) }, isCompanionReady: { [weak owner] in owner?.isStarted ?? false },
                    isCompatibilityModeActive: { [weak owner] in owner?.compatibility?.isAnyActive ?? false }, isPanelVisible: { NSApp.keyWindow != nil }),
                present: { [weak owner] in owner?.presentDictationAnnouncement() })
        }
        system.observeWorkspace = { activated, spaceChanged, didWake in
            let center = NSWorkspace.shared.notificationCenter
            let tokens = [
                center.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { note in
                    let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                    let bundleID = app?.bundleIdentifier, name = app?.localizedName
                    MainActor.assumeIsolated { activated(bundleID, name) }
                },
                center.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { _ in
                    MainActor.assumeIsolated { spaceChanged() }
                },
                center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { _ in
                    MainActor.assumeIsolated { didWake() }
                },
            ]
            return WorkspaceObserverTokens(tokens: tokens)
        }
        system.speechAuthorization = speechAuthorization
        return system
    }
}

final class WorkspaceObserverTokens {
    let tokens: [NSObjectProtocol]
    init(tokens: [NSObjectProtocol]) { self.tokens = tokens }
    deinit { for token in tokens { NSWorkspace.shared.notificationCenter.removeObserver(token) } }
}

@MainActor final class LiveChimes: CompanionChimePlaying {
    private var observer: ChimeSleepWakeObserver?
    func play(_ trigger: ChimeTrigger) { ChimePlayer.shared.play(trigger) }
    func microphoneDidStartRunning() { ChimePlayer.shared.microphoneDidStartRunning() }
    func prepareAtLaunch() {
        ChimePlayer.shared.prepareAtLaunch()
        observer = ChimeSleepWakeObserver(player: .shared)
    }
}

@MainActor final class AVVoicePreviewPlayer: VoicePreviewPlaying {
    private var player: AVAudioPlayer?
    func play(url: URL, volume: Float, rate: Double) {
        player?.stop()
        player = try? AVAudioPlayer(contentsOf: url)
        player?.enableRate = true
        player?.volume = volume
        player?.rate = Float(rate)
        player?.play()
    }
    func setRate(_ rate: Double) { player?.rate = Float(rate) }
    func stop() {
        player?.stop()
        player = nil
    }
}

/// `GlobalShortcutMonitor` and `ShortcutTapController`. The Escape tap holds its handler weakly; the composition keeps it.
@MainActor final class LiveShortcutSource: CompanionShortcutSource {
    private let monitor: GlobalShortcutMonitor
    private var taps: ShortcutTapController?

    init(bindings: ShortcutBindings, recorder: HelpiiHotkeyRecorder) {
        monitor = GlobalShortcutMonitor(bindings: bindings, recorder: recorder, syntheticEventTag: OwnEventTag.value)
    }

    var outputs: AnyPublisher<ShortcutOutput, Never> { monitor.outputs }
    var bindings: ShortcutBindings {
        get { monitor.bindings }
        set { monitor.bindings = newValue }
    }
    var lastObservedKeyboardActivityTime: TimeInterval? { monitor.lastObservedKeyboardActivityTime }

    func refresh(accessibilityGranted: Bool, secureCommerceModeActive: Bool, escape: EscapeInterruptCoordinator) {
        if taps == nil {
            taps = ShortcutTapController(
                monitor: monitor, interruptTap: EscapeInterruptTap(handler: escape, policy: InterruptKeyPolicy(syntheticEventTag: OwnEventTag.value)))
        }
        taps?.refresh(accessibilityGranted: accessibilityGranted, secureCommerceModeActive: secureCommerceModeActive)
    }

    func stop() { taps?.stop() }
}

@MainActor final class LiveDictation: CompanionDictating {
    private let system: DictationSystem
    init(system: DictationSystem) { self.system = system }

    var isSessionActive: Bool { system.notices.isDictationSessionActive }
    var isRecordingFromKeyboard: Bool { system.notices.isDictationRecording }
    var isDedicatedHandsFreeShortcutConfigured: Bool {
        get { system.controller.isDedicatedHandsFreeShortcutConfigured }
        set { system.controller.isDedicatedHandsFreeShortcutConfigured = newValue }
    }
    func start() { system.vocabulary.seedClaudeIfNeeded() }
    func shutdown() { system.controller.shutdown() }
    func handleShortcutTransition(_ transition: ShortcutTransition) {
        switch transition {
        case .pressed: system.controller.handleShortcutTransition(.pressed)
        case .released: system.controller.handleShortcutTransition(.released)
        default: break
        }
    }
    func handleHandsFreeToggle() { system.controller.handleHandsFreeToggle() }
    func cancel() -> Bool { system.controller.cancel() }
    func deliverTyped(_ text: String, imagePoint: CGPoint, capture: DictationScreenCapture?) -> DictationTypedDeliveryOutcome {
        system.typedDelivery.deliver(text, imagePoint: imagePoint, capture: capture)
    }
    var onUserVisibleError: ((String) -> Void)? {
        get { system.controller.onUserVisibleError }
        set { system.controller.onUserVisibleError = newValue }
    }
    var onDelivered: ((DictationDeliveryReport) -> Void)? {
        get { system.controller.onDelivered }
        set { system.controller.onDelivered = newValue }
    }
    var onTutorialTranscript: ((String) -> Bool)? {
        get { system.controller.onOnboardingTutorialDictationTranscript }
        set { system.controller.onOnboardingTutorialDictationTranscript = newValue }
    }
    var statusPublisher: AnyPublisher<CompanionDictationStatus, Never> {
        let notices = system.notices
        return notices.objectWillChange
            .receive(on: DispatchQueue.main)
            .map { _ in
                MainActor.assumeIsolated {
                    CompanionDictationStatus(
                        label: notices.dictationLabel, isRecording: notices.isDictationRecording, learnedWord: notices.activeLearnedWord,
                        clipboardTitle: notices.activeClipboardNotice?.title)
                }
            }
            .eraseToAnyPublisher()
    }
    func undoLearnedWord() { system.notices.undoLearnedWord() }
    func clipboardNoticeDidDisplay() { system.notices.clipboardNoticeDidDisplay() }
}

/// The active document or page, for the turn's `page` field. Accessibility only, read at a press; nil without trust. A
/// file's whole text then comes from `OpenDocumentText`, waited for at most 5 s, with no reuse across presses.
enum LiveActivePage {
    static let readTimeout: TimeInterval = 5

    /// The same window's `AXDocument`, as a page URL or an existing file, with nothing read from it.
    static func reference() async -> OpenDocumentReference? {
        guard let (_, _, location) = await frontDocument() else { return nil }
        if location.hasPrefix("http") { return .webPage(location) }
        return fileURL(location).map { .file(path: $0.path) }
    }

    /// The front app's focused (else first) window, its title and its `AXDocument`.
    private static func frontDocument() async -> (window: AXUIElement, title: String, location: String)? {
        guard AXIsProcessTrusted(), let app = await NSWorkspace.shared.frontmostApplication else { return nil }
        let element = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(element, 0.1)
        var focused: CFTypeRef?
        var window: AXUIElement?
        if AXUIElementCopyAttributeValue(element, kAXFocusedWindowAttribute as CFString, &focused) == .success, let focused {
            window = (focused as! AXUIElement)
        } else {
            var windows: CFTypeRef?
            if AXUIElementCopyAttributeValue(element, kAXWindowsAttribute as CFString, &windows) == .success {
                window = (windows as? [AnyObject])?.first.map { $0 as! AXUIElement }
            }
        }
        guard let window else { return nil }
        var title: CFTypeRef?
        var document: CFTypeRef?
        AXUIElementCopyAttributeValue(window, kAXTitleAttribute as CFString, &title)
        AXUIElementCopyAttributeValue(window, kAXDocumentAttribute as CFString, &document)
        guard let location = document as? String, !location.isEmpty else { return nil }
        return (window, title as? String ?? "", location)
    }

    static func read() async -> OpenPageContext? {
        guard let (window, name, location) = await frontDocument() else { return nil }
        if location.hasPrefix("http") {
            // The page's headings and text through the accessibility tree, at most 1.5 s.
            let page = webArea(in: window).map { PageTextCollector.collect(from: $0, access: axAccess) }
            return OpenPageContext(kind: .webPage, title: name, location: location, text: page?.text, truncated: page?.truncated ?? false, documentKind: "web_page")
        }
        guard let url = fileURL(location) else { return OpenPageContext(kind: .document, title: name, location: location) }
        let shownName = name.isEmpty ? url.lastPathComponent : name
        guard let result = await documentText(url) else {
            var timedOut = OpenPageContext(kind: .document, title: shownName, location: url.path)
            timedOut.readFinished = false
            return timedOut
        }
        return OpenPageContext(
            kind: .document, title: shownName, location: url.path, accessDenied: result.accessDenied, text: result.text,
            truncated: result.truncated, pageCount: result.pageCount, documentKind: result.kind.rawValue)
    }

    static let axAccess = PageTextCollector.Access<AXUIElement>(
        role: { axString($0, kAXRoleAttribute) }, value: { axString($0, kAXValueAttribute) }, title: { axString($0, kAXTitleAttribute) },
        children: { node in
            var value: CFTypeRef?
            guard AXUIElementCopyAttributeValue(node, kAXChildrenAttribute as CFString, &value) == .success, let list = value as? [AnyObject] else { return [] }
            return list.map { $0 as! AXUIElement }
        })

    static func webArea(in window: AXUIElement) -> AXUIElement? { PageTextCollector.webArea(in: window, access: axAccess) }

    private static func axString(_ element: AXUIElement, _ name: String) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else { return nil }
        return value as? String
    }

    /// `file://` becomes a URL, `/` a path; it must exist.
    static func fileURL(_ location: String) -> URL? {
        let url: URL?
        if location.hasPrefix("file://") {
            url = URL(string: location)
        } else if location.hasPrefix("/") {
            url = URL(fileURLWithPath: location)
        } else {
            url = nil
        }
        guard let url, FileManager.default.fileExists(atPath: url.path) else { return nil }
        return url
    }

    /// The whole text, at most 5 s. Nil when it took too long.
    @MainActor static func documentText(_ url: URL) async -> OpenDocumentResult? {
        let race = FirstAnswer<OpenDocumentResult?>()
        let reading = Task.detached(priority: .userInitiated) { race.answer(await OpenDocumentText.read(url: url)) }
        let timer = Task.detached { try? await Task.sleep(nanoseconds: UInt64(readTimeout * 1_000_000_000)); race.answer(nil) }
        let result = await race.value
        timer.cancel()
        guard let result else {
            reading.cancel()
            NSLog("📄 [ActiveDocument] extraction didn't finish in time (likely awaiting a folder-access consent dialog)")
            return nil
        }
        return result
    }
}

/// Accessibility search near the model's box for a control whose title or description holds the label.
/// `ScreenDrawingTargetSnapper`: the element under the box's centre, then its parents, until one is a control the rules
/// accept, within 0.3 s. Elements of this app are skipped. In and out in global AppKit points.
struct LiveControlLookup: CompanionControlLookup {
    func control(label: String?, near box: CGRect) async -> CGRect? {
        guard AXIsProcessTrusted(), let screen = NSScreen.screens.first(where: { $0.frame.contains(CGPoint(x: box.midX, y: box.midY)) }) ?? NSScreen.screens.first
        else { return nil }
        let primaryHeight = NSScreen.screens.first?.frame.height ?? screen.frame.height
        let deadline = Date().addingTimeInterval(GuidedSnapRules.deadline)
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, GuidedSnapRules.messagingTimeout)
        var hit: AXUIElement?
        guard AXUIElementCopyElementAtPosition(system, Float(box.midX), Float(primaryHeight - box.midY), &hit) == .success, var element = hit else { return nil }
        let ownPID = ProcessInfo.processInfo.processIdentifier
        var pid: pid_t = 0
        if AXUIElementGetPid(element, &pid) == .success, pid == ownPID { return nil }
        while Date() < deadline {
            if GuidedSnapRules.isCandidate(role: Self.string(element, kAXRoleAttribute), actions: Self.actions(element)),
                let frame = Self.frame(of: element, primaryHeight: primaryHeight),
                GuidedSnapRules.accepts(frame: frame, modelBox: box, screen: screen.frame)
            {
                return frame
            }
            var parent: CFTypeRef?
            guard AXUIElementCopyAttributeValue(element, kAXParentAttribute as CFString, &parent) == .success, let parent,
                CFGetTypeID(parent) == AXUIElementGetTypeID()
            else { return nil }
            element = parent as! AXUIElement
        }
        return nil
    }

    private static func string(_ element: AXUIElement, _ attribute: String) -> String? {
        var value: CFTypeRef?
        AXUIElementCopyAttributeValue(element, attribute as CFString, &value)
        return value as? String
    }

    private static func actions(_ element: AXUIElement) -> [String] {
        var names: CFArray?
        guard AXUIElementCopyActionNames(element, &names) == .success else { return [] }
        return (names as? [String]) ?? []
    }

    /// AX frames are top-left; the result is AppKit's bottom-left, against the first screen.
    private static func frame(of element: AXUIElement, primaryHeight: CGFloat) -> CGRect? {
        var position: CFTypeRef?
        var size: CFTypeRef?
        AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &position)
        AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &size)
        guard let position, let size else { return nil }
        var origin = CGPoint.zero
        var extent = CGSize.zero
        AXValueGetValue(position as! AXValue, .cgPoint, &origin)
        AXValueGetValue(size as! AXValue, .cgSize, &extent)
        return CGRect(x: origin.x, y: primaryHeight - origin.y - extent.height, width: extent.width, height: extent.height)
    }
}

/// Screen recording is already required.
enum LiveCanvasWindowCapture {
    static func image(windowNumber: Int) async -> CGImage? {
        guard let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true),
            let window = content.windows.first(where: { Int($0.windowID) == windowNumber })
        else { return nil }
        let configuration = SCStreamConfiguration()
        configuration.width = Int(window.frame.width * 2)
        configuration.height = Int(window.frame.height * 2)
        configuration.showsCursor = false
        return try? await SCScreenshotManager.captureImage(contentFilter: SCContentFilter(desktopIndependentWindow: window), configuration: configuration)
    }

    /// `kCGWindowIsOnscreen`: false when the window is on another Space or ordered out, which `NSWindow.isVisible` does not tell.
    static func isOnScreen(windowNumber: Int) -> Bool {
        guard let info = CGWindowListCopyWindowInfo([.optionIncludingWindow], CGWindowID(windowNumber)) as? [[String: Any]],
            let window = info.first
        else { return false }
        return (window[kCGWindowIsOnscreen as String] as? Bool) ?? false
    }
}

/// Small gray frames for the take-over's settle wait. The same facility as guided follow-ups.
@MainActor final class LiveDriveSettleSampling: ScreenSettleSampling {
    private let capture: CompanionScreenCaptureService
    init(capture: CompanionScreenCaptureService) { self.capture = capture }

    func openSampler(around point: CGPoint) async throws -> (any ScreenSettleSampler)? {
        LiveDriveSettleSampler(sampler: try await capture.makeSampler(x: point.x, y: point.y))
    }
}

@MainActor final class LiveDriveSettleSampler: ScreenSettleSampler {
    private let sampler: SettleSampling
    init(sampler: SettleSampling) { self.sampler = sampler }
    func nextSample() async -> [UInt8]? { (try? await sampler.sample())?.bytes }
}

enum LiveDriveScreenLocator {
    /// Window bounds need no Screen Recording.
    @MainActor static func screen(targetBundleID: String?) -> DriveScreen? {
        let running = targetBundleID.flatMap { NSRunningApplication.runningApplications(withBundleIdentifier: $0).first } ?? NSWorkspace.shared.frontmostApplication
        guard let pid = running?.processIdentifier else { return nil }
        let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        let topLeftBounds = info.compactMap { window -> CGRect? in
            guard window[kCGWindowOwnerPID as String] as? Int32 == pid, window[kCGWindowLayer as String] as? Int == 0,
                let raw = window[kCGWindowBounds as String] as? NSDictionary
            else { return nil }
            return CGRect(dictionaryRepresentation: raw)
        }
        guard let largest = topLeftBounds.max(by: { $0.width * $0.height < $1.width * $1.height }) else { return nil }
        let height = NSScreen.screens.first { $0.frame.origin == .zero }?.frame.height ?? 0
        let frame = CGRect(x: largest.minX, y: height - largest.maxY, width: largest.width, height: largest.height)
        let screen = NSScreen.screens.max { $0.frame.intersection(frame).area < $1.frame.intersection(frame).area }
        return screen.map { DriveScreen(frame: $0.frame, safeAreaTopInset: $0.safeAreaInsets.top) }
    }
}

extension CGRect {
    fileprivate var area: CGFloat { isNull ? 0 : width * height }
}

enum LiveAudioDevices {
    static func deviceID(uid: String) -> AudioDeviceID? {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyTranslateUIDToDevice, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var device = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var name = uid as CFString
        let status = withUnsafePointer(to: &name) {
            AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, UInt32(MemoryLayout<CFString>.size), $0, &size, &device)
        }
        return status == noErr && device != kAudioObjectUnknown ? device : nil
    }
}

/// The first of several answers wins; later ones are dropped.
final class FirstAnswer<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var answered = false
    private var waiter: CheckedContinuation<Value, Never>?
    private var early: Value?

    func answer(_ value: Value) {
        lock.lock()
        guard !answered else { return lock.unlock() }
        answered = true
        if let waiter {
            self.waiter = nil
            lock.unlock()
            waiter.resume(returning: value)
        } else {
            early = value
            lock.unlock()
        }
    }

    var value: Value {
        get async {
            await withCheckedContinuation { continuation in
                lock.lock()
                if answered, let early {
                    lock.unlock()
                    continuation.resume(returning: early)
                } else {
                    waiter = continuation
                    lock.unlock()
                }
            }
        }
    }
}

