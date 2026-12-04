import AppKit
import HelpiiSound
import CursorLayers
import CursorMotionKit
import EdgeDeckKit
import Foundation
import NotchChatUI
import NotchCore
import NotchUI
import OnboardingKit
import AppCore
import SettingsKit
import SwiftUI
import SystemContext
import LessonsKit
import HelpiiModel
@testable import SurfacesApp

final class FakeKeys: APIKeyProviding, @unchecked Sendable {
    func currentKey() throws -> APIKey? { nil }
    func save(_ raw: String) throws {}
    func delete() throws {}
    private let suite: String
    let ring: APIKeyRing

    init() {
        suite = TestSuites.take()
        ring = APIKeyRing(defaults: UserDefaults(suiteName: suite)!, secrets: InMemoryKeyRingSecretStore())
    }

    deinit { TestSuites.giveBack(suite) }
}

@MainActor
final class FakeSound: SurfaceSoundPlaying {
    var chimes: [(Chime, Float)] = []
    func play(_ chime: Chime, volume: Float) { chimes.append((chime, volume)) }
    func warm(_ chime: Chime) {}
    func prepareDrawingSounds() {}
    func playGelPop() {}
}

@MainActor
final class FakePermissions: PermissionServicing {
    var granted: Set<PermissionKind> = Set(PermissionKind.allCases)
    var requested: [PermissionKind] = []
    func isGranted(_ kind: PermissionKind) -> Bool { granted.contains(kind) }
    var denied: Set<PermissionKind> = []
    func isDenied(_ kind: PermissionKind) -> Bool { denied.contains(kind) }
    var probeSucceeds = true
    var probes = 0
    func probeScreenContent() async -> Bool {
        probes += 1
        return probeSucceeds
    }
    func request(_ kind: PermissionKind) -> PermissionRequestTransition {
        requested.append(kind)
        return .promptedBySystem
    }
}

@MainActor
final class FakeVideo: OnboardingVideoPlaying {
    var onEnded: (() -> Void)?
    var remainingSeconds = 10.0
    var view: AnyView { AnyView(EmptyView()) }
    var played: [URL] = []
    var stops = 0
    var observedTimes: [Double] = []
    var boundaryHandler: (@MainActor (Double) -> Void)?
    func play(url: URL) { played.append(url) }
    func stop() { stops += 1 }
    func observe(times: [Double], handler: @escaping @MainActor (Double) -> Void) {
        observedTimes = times
        boundaryHandler = handler
    }
}

final class FakePointerSystem: PointerEventSystem {
    var mouseLocation: CGPoint = .zero
    var pressedMouseButtons = 0
    var isApplicationActive = true
    var installs = 0
    func installMonitors(mask: UInt64) { installs += 1 }
    func removeMonitors() {}
}

final class FakeCursorEnvironment: SystemCursorEnvironment {
    var mouseLocation: CGPoint = .zero
    func probeFrontmostWindowFullscreen(completion: @escaping (Bool) -> Void) { completion(false) }
    func systemCursorIsVisible() -> Bool? { true }
}

@MainActor
final class FakeOverlayEntry: OverlayWindowEntry {
    let controller: CursorOverlayController
    var ordered = 0
    var orderedOut = 0
    init(controller: CursorOverlayController) {
        self.controller = controller
        controller.start()
    }
    func orderFrontRegardless() { ordered += 1 }
    func orderOut() { orderedOut += 1 }
    func fadeOut(duration: TimeInterval, completion: @escaping () -> Void) { completion() }
    func tearDown(isRebuildingForDisplayChange: Bool) { controller.stop(isRebuildingForDisplayChange: isRebuildingForDisplayChange) }
}

@MainActor
final class FakeDetachedPanel: DetachedClickPanelHosting {
    var onHover: ((Bool) -> Void)?
    var onClick: (() -> Void)?
    var shown: CGRect?
    func install(onHoverChanged: ((Bool) -> Void)?, onClicked: (() -> Void)?) {
        onHover = onHoverChanged
        onClick = onClicked
    }
    func show(frame: CGRect) { shown = frame }
    func hide() { shown = nil }
}

@MainActor
final class FakeNotchHost: NotchPanelHosting {
    var frame: CGRect
    var isKey = false
    var isVisible = true
    var level = 0
    var isRefusingKey = false
    let store = NotchPanelViewStore()
    var silhouette = CGRect.zero
    var orderedFront = 0
    var orderedOut = 0
    let root: AnyView
    init(frame: CGRect, root: AnyView) {
        self.frame = frame
        self.root = root
    }
    func setEnvelope(_ frame: CGRect) { self.frame = frame }
    func setSilhouetteRect(_ rect: CGRect) { silhouette = rect }
    func setLevel(_ level: Int) { self.level = level }
    func setCollectionBehavior(rawValue: UInt) {}
    func makeKeyAndOrderFront() { isKey = true }
    func orderFront() { orderedFront += 1; isVisible = true }
    func orderOut() { orderedOut += 1; isVisible = false }
}

@MainActor
final class FakeFocusRelease: NotchFocusReleasing {
    func release(from host: any NotchPanelHosting) {}
}

@MainActor
final class FakeFlightHost: LaunchFlightPanelHosting {
    let hostLayer = CALayer()
    var isYieldingToSystemPicker = false
    var prepared: CGRect?
    var ordered = 0
    func prepare(screenFrame: CGRect) { prepared = screenFrame }
    func orderFront() { ordered += 1 }
    func orderOut() {}
}

/// Returns at once, so the tour's timers settle without time passing.
struct InstantClock: OnboardingClock {
    func now() -> Date { Date(timeIntervalSince1970: 1_000_000) }
    /// Yields, so a polling loop on the main actor can't starve what it waits for.
    func sleep(seconds: Double) async throws { await Task.yield() }
}

@MainActor
final class FakeCompanion: CompanionInterface {
    var submitted: [(String, [URL], String?)] = []
    var captures: [VoiceCaptureOrigin] = []
    var ends = 0
    var interrupts = 0
    var spoken: [String] = []
    func submitText(_ text: String, attachments: [URL], threadKey: String?) { submitted.append((text, attachments, threadKey)) }
    func beginVoiceCapture(source: VoiceCaptureOrigin) { captures.append(source) }
    func endVoiceCapture() { ends += 1 }
    func interrupt() { interrupts += 1 }
    func speak(_ line: String) { spoken.append(line) }
    var voiceSettingsServices: any VoiceSettingsServices { fatalError("unused") }
    var microphoneSettingsServices: any MicrophoneSettingsServices { fatalError("unused") }
    var lessonPlaybackFactory: any LessonPlaybackFactory { fatalError("unused") }
    var lessonReplaySurface: any LessonReplaySurface { fatalError("unused") }
    var lessonAnswerCanvas: any LessonAnswerCanvas { fatalError("unused") }
}

@MainActor
final class FakeShelfWork: EdgeShelfWork, EdgeCardProviding {
    var items: [DeckItem] = []
    var handled: [String] = []
    func noteInteraction(key: String) {}
    func loadHelpii(slug: String) {}
    func startRosterStore() {}
    func refreshNotchFileIndex() {}
    func cleanUpComposing(key: String) {}
    func markHandled(key: String) { handled.append(key) }
    func stopHelpii(slug: String) {}
    func dismissJob(id: String) {}
    func openJobInChat(id: String) {}
    func pinJob(id: String) {}
    func openHome() {}
    func rebuildItems() -> [DeckItem] { items }
    func cardContent(for item: DeckItem) -> HelpiiArcCardContent {
        HelpiiArcCardContent(railKey: item.railID, title: "from work: \(item.title)", state: .new)
    }
    func prewarm(item: DeckItem) async {}
    func renderNoteImages(scale: CGFloat) async {}
}

@MainActor
final class FakeLiveWork: NotchLiveWorkProviding {
    func steps(for key: String) -> [NotchLiveWorkStep] { [] }
    func avatar(for entry: HeyHelpiiChatHandOff) -> Image? { nil }
    func displayName(for entry: HeyHelpiiChatHandOff) -> String? { nil }
    func favicon(forHost host: String) -> Image? { nil }
    func poster(forLessonID id: String) -> NSImage? { nil }
    func durationText(forLessonID id: String) -> String? { nil }
    func drawingFileURL(forLessonID id: String) -> URL? { nil }
}

@MainActor
final class FakeSurfacesWork: WorkInterface {
    let shelf = FakeShelfWork()
    let live = FakeLiveWork()
    var followUps: [(String, String)] = []
    var seen: [String] = []
    var openedSettings: [SettingsSection?] = []
    var openedHome: [String?] = []
    var edgeShelfWork: any EdgeShelfWork { shelf }
    var notchLiveWork: any NotchLiveWorkProviding { live }
    var toolDefinitions: [ToolDefinition] { [] }
    func execute(_ call: StreamedToolCall, threadKey: String?) async -> ToolRunResult? { nil }
    func startJob(_ request: JobStartRequest) async -> String? { nil }
    func followUp(jobID: String, text: String) { followUps.append((jobID, text)) }
    func markSeen(jobID: String) { seen.append(jobID) }
    var shownMe: [String] = []
    func showMe(jobID: String) { shownMe.append(jobID) }
    func openHomeWindow(key: String?) { openedHome.append(key) }
    var homeSourceRects: [CGRect?] = []
    func openHomeWindow(key: String?, sourceRect: CGRect?) {
        openedHome.append(key)
        homeSourceRects.append(sourceRect)
    }
    var replayed: [(String, Bool)] = []
    func replayDrawing(lessonID: String, onWhiteBoard: Bool) -> Bool {
        replayed.append((lessonID, onWhiteBoard))
        return true
    }
    func openSettings(section: SettingsSection?) { openedSettings.append(section) }
    /// The models the intro's setup pages share with Settings. Nil until a test offers them, and each ask is counted.
    var setupModels: (modelKeys: KeyRingCardModel, voiceKeys: KeyRingCardModel, voices: VoiceSettingsModel)?
    var voiceModelAsks = 0
    var modelKeyCard: KeyRingCardModel? { setupModels?.modelKeys }
    var voiceKeyCard: KeyRingCardModel? { setupModels?.voiceKeys }
    var voiceSettingsModel: VoiceSettingsModel? {
        voiceModelAsks += 1
        return setupModels?.voices
    }

    /// Offers setup models over services that hold everything in memory.
    func offerSetupModels() {
        setupModels = (
            KeyRingCardModel(title: KeyRingCopy.llmTitle, detail: KeyRingCopy.llmDetail, services: FakeSetupKeyServices()),
            KeyRingCardModel(title: KeyRingCopy.voiceTitle, detail: KeyRingCopy.voiceDetail, services: FakeSetupKeyServices()),
            VoiceSettingsModel(store: InMemorySettingsStore(), services: FakeSetupVoiceServices(), languages: [], sections: []))
    }
}

/// A key card's services with one provider and nothing saved.
@MainActor
final class FakeSetupKeyServices: KeyRingSettingsServices {
    var providers = [KeyRingProviderOption(id: "anthropic", name: "Anthropic", placeholder: "Anthropic API key")]
    var selectedProviderID = "anthropic"
    var keys: [String: KeyRingSavedKey] = [:]
    func selectProvider(_ id: String) { selectedProviderID = id }
    func savedKey(provider: String) -> KeyRingSavedKey? { keys[provider] }
    func saveKey(_ raw: String, provider: String) throws { keys[provider] = KeyRingSavedKey(hint: nil, revision: "r\(keys.count + 1)") }
    func removeKey(provider: String) throws { keys[provider] = nil }
}

@MainActor
final class FakeSetupVoiceServices: VoiceSettingsServices {
    func previewVoice(id: String, speed: Double) {}
    func setPreviewRate(_ rate: Double) {}
    func stopPreview() {}
    func prefetchPreviews(for voiceIDs: [String]) {}
}

@MainActor
final class FakeContent: SurfacesContentProviding {
    var driveConsent: [Bool] = []
    var morningCalls = 0
    func driveSurface(isConsent: Bool, hardwareNotchTopInset: CGFloat) -> AnyView? {
        driveConsent.append(isConsent)
        return AnyView(Text("drive"))
    }
    func morningSurface(hardwareNotchTopInset: CGFloat) -> AnyView? {
        morningCalls += 1
        return AnyView(Text("morning"))
    }
}

/// A whole composition over fakes. No window, monitor, sound, prompt or Keychain read.
@MainActor
final class Harness {
    let scheduler = ManualCursorScheduler()
    var now = Date(timeIntervalSince1970: 2_000_000)
    var mouse = CGPoint(x: 700, y: 400)
    let root: URL
    let defaults: UserDefaults
    let suite: String
    let environment: AppContext
    let sound = FakeSound()
    let permissions = FakePermissions()
    var settingsFrontmost = true
    var settingsWindowList: [PermissionGuideTracker.Window] = []
    let video = FakeVideo()
    let pointer = FakePointerSystem()
    let detached = FakeDetachedPanel()
    let flight = FakeFlightHost()
    let companion = FakeCompanion()
    let work = FakeSurfacesWork()
    let content = FakeContent()
    var overlays: [FakeOverlayEntry] = []
    var notchHosts: [NotchDisplayIdentifier: FakeNotchHost] = [:]
    var surfaces: SurfacesFeature!
    var dockIdentifiers: [String?]?
    var captureUI = CaptureUIState()
    var dockedStripProbe: () -> Bool = { false }

    static let screenFrame = CGRect(x: 0, y: 0, width: 1512, height: 982)
    static let screenID: NotchDisplayIdentifier = 7

    init(sharedEnvironment: AppContext? = nil) {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("surfaces-\(UUID().uuidString)", isDirectory: true)
        suite = TestSuites.take()
        defaults = UserDefaults(suiteName: suite)!
        let reference = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Resources/Fonts", isDirectory: true)
        environment = sharedEnvironment ?? AppContext(
            paths: AppPaths(support: root), defaults: defaults, assets: BundledAssets(roots: [reference]), keys: FakeKeys(),
            capture: CaptureRegistry(policy: WindowCapturePolicy(allWindows: { [] })))
        let display = CursorDisplay(frame: Self.screenFrame, visibleFrame: Self.screenFrame, maximumFramesPerSecond: 60, notchSize: CGSize(width: 200, height: 37))
        let screen = NotchScreenDescription(
            displayIdentifier: Self.screenID, frame: Self.screenFrame, safeAreaTop: 37,
            auxiliaryTopLeftArea: CGRect(x: 0, y: 945, width: 656, height: 37),
            auxiliaryTopRightArea: CGRect(x: 856, y: 945, width: 656, height: 37), isScreenDevice: true, statusBarThickness: 37)
        var platform = SurfacesPlatform(
            scheduler: scheduler, now: { [self] in self.now }, mouseLocation: { [self] in self.mouse },
            pressedMouseButtons: { 0 }, reduceMotion: { false }, cursorDisplays: { [display] },
            notchScreens: { NotchScreenSet(screens: [screen], mainDisplayIdentifier: Self.screenID) }, notchSymbolScreen: { _ in nil },
            measuring: NotchAppKitTextMeasuring(), pointerSystem: pointer, cursorEnvironment: FakeCursorEnvironment(), sound: sound,
            permissions: permissions, makeVideoPlayer: { [self] in self.video }, overlayHosting: { _ in NSView() },
            makeOverlayEntry: { [self] _, controller, _, _ in
                let entry = FakeOverlayEntry(controller: controller)
                self.overlays.append(entry)
                return entry
            },
            makeDetachedPanel: { [self] _ in self.detached },
            makeNotchHost: { [self] id, envelope, _, root, _ in
                let store = NotchPanelViewStore()
                let host = FakeNotchHost(frame: envelope, root: root(store))
                self.notchHosts[id] = host
                return host
            },
            notchFocusRelease: FakeFocusRelease(), fullscreenHostProbe: { nil }, overlayWindowProbe: { [] }, runsLiveDrivers: false)
        platform.dockChildIdentifiers = { [self] in self.dockIdentifiers }
        platform.captureUIState = { [self] in self.captureUI }
        platform.dockedStripCoverageProbe = { [self] _, _ in self.dockedStripProbe() }
        platform.isSystemSettingsFrontmost = { [self] in self.settingsFrontmost }
        platform.settingsWindows = { [self] in self.settingsWindowList }
        surfaces = SurfacesFeature(environment: environment, platform: platform, flightHost: flight, onboardingClock: InstantClock())
        environment.features.companion = companion
        environment.features.work = work
        environment.features.surfaces = surfaces
        surfaces.content = content
    }

    /// A fully set up user: connected, onboarded, all permissions.
    func onboard() {
        defaults.set(true, forKey: OnboardingCoordinator.providerConnectedKey)
        defaults.set(true, forKey: OnboardingDefaultsKey.onboardingCompleted)
        defaults.set(true, forKey: OnboardingDefaultsKey.permissionIntroAcknowledged)
        defaults.set(true, forKey: OnboardingDefaultsKey.introDismissed)
        defaults.set(1.0, forKey: OnboardingDefaultsKey.tutorialCompletedAt)
    }

    /// Cursor and notch only; the deck's controller makes a real panel, so its parts are driven directly.
    func startCursorAndNotch() {
        surfaces.notch.chatView.liveWork = work.live
        surfaces.cursor.start()
        surfaces.cursor.showOverlay()
        surfaces.notch.start()
    }

    func advance(_ seconds: TimeInterval) {
        now = now.addingTimeInterval(seconds)
        scheduler.advance(by: seconds)
    }

    func cleanUp() {
        surfaces.cursor.stop()
        surfaces.notch.stop()
        TestSuites.giveBack(suite)
        try? FileManager.default.removeItem(at: root)
    }

    /// Moves the pointer to the notch and ticks through the dwell.
    func hoverOpenPeek() {
        mouse = CGPoint(x: 756, y: 975)
        surfaces.notch.hoverTick()
        now = now.addingTimeInterval(1)
        surfaces.notch.hoverTick()
        now = now.addingTimeInterval(1)
        surfaces.notch.hoverTick()
    }
}
