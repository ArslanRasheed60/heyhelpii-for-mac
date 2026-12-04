import AppKit
import HelpiiModel
import HelpiiSound
import Combine
import CursorMotionKit
import DictationKit
import DrawingHost
import DrawingRender
import EdgeDeckKit
import LessonsKit
import NotchChatUI
import SettingsKit
import Foundation
import GuidanceKit
import ImageIO
import AppCore
import ShortcutsKit
import SystemContext
import TakeoverKit
import UniformTypeIdentifiers
import VoiceKit

@testable import CompanionApp

/// The model keys over in-memory secrets. A given key is already saved for Anthropic, and nothing has read it yet.
func fakeKeys(_ key: String?, defaults: UserDefaults, secrets: InMemoryKeyRingSecretStore = InMemoryKeyRingSecretStore()) -> CachedAPIKeyProvider {
    if let key { _ = try? APIKeyRing(defaults: defaults, secrets: secrets).add(key, to: .anthropic) }
    return CachedAPIKeyProvider(ring: APIKeyRing(defaults: defaults, secrets: secrets))
}

final class FakeMic: MicrophoneCaptureBackend, @unchecked Sendable {
    var onPCM16: (@Sendable (Data) -> Void)?
    var onRuntimeError: (@Sendable (String) -> Void)?
    var starts = 0
    var stops = 0
    func start(deviceOverrideID: String?) throws -> MicrophoneDevice? {
        starts += 1
        return MicrophoneDevice(id: "m", name: "Mic", transport: "bltn")
    }
    func stop() { stops += 1 }
    func availableDevices() -> [MicrophoneDevice] { [MicrophoneDevice(id: "m", name: "Mic", transport: "bltn")] }
}

@MainActor final class FakeEars: SpeechEars {
    var onPartial: ((String) -> Void)?
    var transcript: String
    var cancelled = 0
    init(_ transcript: String) { self.transcript = transcript }
    func start() throws {}
    func append(pcm16 data: Data) {}
    func finish() async -> EarsResult { EarsResult(transcript: transcript, failed: false) }
    func cancel() { cancelled += 1 }
}

struct InstantSleeper: VoiceSleeper {
    func sleep(seconds: TimeInterval) async {
        // A long wait, such as a notice's 10 s, stays long enough for a test's polling to see what it holds up. Press-end waits are instant.
        if seconds >= 5 { try? await Task.sleep(nanoseconds: 100_000_000) }
        await Task.yield()  // A polling loop on the main actor must not starve the others.
    }
}

@MainActor final class FakeSink: VoiceAudioSink {
    var outstandingBufferCount = 0
    var rates: [Double] = []
    var stops = 0
    func setPlaybackRate(_ rate: Double) { rates.append(rate) }
    var totalScheduledFrames: Int64 = 0
    var totalPlayedFrames: Int64 = 0
    var isEngineRunning = true
    func prepare() {}
    func enqueue(pcm16 data: Data) {
        totalScheduledFrames += Int64(data.count / 2)
        totalPlayedFrames = totalScheduledFrames
    }
    func setDrain(_ callback: (@MainActor () -> Void)?) {
        guard let callback else { return }
        Task { @MainActor in callback() }
    }
    func addTail(_ callback: @escaping @MainActor () -> Void) {
        Task { @MainActor in callback() }
    }
    func stop() { stops += 1 }
}

/// Says each line at once.
@MainActor final class FakeLines: LineSynthesizer {
    var said: [String] = []
    var voices: [String?] = []
    /// The next lines this many never answer, like a dead synthesizer.
    var silentLines = 0
    /// Real audio starts well after a line's statement lands. A test whose next statement must arrive first holds the audio on this; bounded, so it cannot hang.
    var holdAudioUntil: (@MainActor () -> Bool)?
    func synthesize(_ request: LineSynthesisRequest, events: @escaping @MainActor (LineSynthesisEvent) -> Void) {
        said.append(request.text)
        voices.append(request.voiceIdentifier)
        if silentLines > 0 {
            silentLines -= 1
            return
        }
        let hold = holdAudioUntil
        Task { @MainActor in
            if let hold {
                for _ in 0..<2500 where !hold() { try? await Task.sleep(nanoseconds: 2_000_000) }
            }
            events(.audio(VoiceAudioMath.silence(seconds: 0.02)))
            events(.finished)
        }
    }
    func stop() {}
}

/// Models, then one canned SSE reply per request, recording bodies.
final class FakeTransport: ModelTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var replies: [[String]]
    private(set) var bodies: [JSONValue] = []
    private(set) var modelListCalls = 0

    init(replies: [[String]]) { self.replies = replies }

    static func sse(_ payloads: [JSONValue]) -> [String] {
        payloads.flatMap { ["data: \($0.compactString)", ""] }
    }
    static let start: JSONValue = ["type": "message_start", "message": ["id": "msg_1", "model": "claude-test", "usage": ["input_tokens": 1, "output_tokens": 0]]]
    static func stop(_ reason: String) -> [JSONValue] {
        [["type": "message_delta", "delta": ["stop_reason": .string(reason)], "usage": ["output_tokens": 1]], ["type": "message_stop"]]
    }
    static func text(_ text: String) -> [String] {
        sse([start] + [
            ["type": "content_block_start", "index": 0, "content_block": ["type": "text", "text": ""]],
            ["type": "content_block_delta", "index": 0, "delta": ["type": "text_delta", "text": .string(text)]],
            ["type": "content_block_stop", "index": 0],
        ] + stop("end_turn"))
    }
    static func tool(id: String, name: String, input: String) -> [String] {
        sse([start] + [
            ["type": "content_block_start", "index": 0, "content_block": ["type": "tool_use", "id": .string(id), "name": .string(name), "input": [:]]],
            ["type": "content_block_delta", "index": 0, "delta": ["type": "input_json_delta", "partial_json": .string(input)]],
            ["type": "content_block_stop", "index": 0],
        ] + stop("tool_use"))
    }

    func response(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        lock.withLock { modelListCalls += 1 }
        let body = #"{"data":[{"id":"claude-opus-5-5","display_name":"Opus"}],"has_more":false}"#
        return (Data(body.utf8), HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
    }

    func stream(for request: URLRequest) async throws -> ModelEventStream {
        let lines: [String] = lock.withLock {
            if let data = request.httpBody, let body = try? JSONDecoder().decode(JSONValue.self, from: data) { bodies.append(body) }
            return replies.isEmpty ? Self.text("") : replies.removeFirst()
        }
        return ModelEventStream(statusCode: 200, lines: AsyncThrowingStream { continuation in
            for line in lines { continuation.yield(line) }
            continuation.finish()
        })
    }
}

@MainActor final class FakeChimes: CompanionChimePlaying {
    var played: [ChimeTrigger] = []
    var micRunning = 0
    func play(_ trigger: ChimeTrigger) { played.append(trigger) }
    func microphoneDidStartRunning() { micRunning += 1 }
    func prepareAtLaunch() {}
}

func tinyJPEG(gray: UInt8 = 200) -> Data {
    let context = CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 32, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.setFillColor(CGColor(gray: CGFloat(gray) / 255, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
    let data = NSMutableData()
    let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(destination, context.makeImage()!, nil)
    CGImageDestinationFinalize(destination)
    return data as Data
}

@MainActor final class FakeCapture: ScreenCaptureBackend {
    var mouseLocation = CGPoint(x: 100, y: 100)
    var ownBundleIdentifier: String? = "dev.test"
    var captures = 0
    var fails = false
    let frame = CGRect(x: 0, y: 0, width: 1280, height: 800)
    func shareableContent() async throws -> ShareableSnapshot {
        if fails { throw CompanionCaptureError.noDisplay }
        return ShareableSnapshot(displays: [CaptureDisplayInfo(displayID: 1, frame: frame, width: 1280, height: 800, screenFrame: frame, backingScale: 1, isMainScreen: true)], windows: [])
    }
    func captureJPEG(_ request: CaptureRequest, in content: ShareableSnapshot, quality: Double) async throws -> CapturedJPEG {
        captures += 1
        return CapturedJPEG(data: tinyJPEG(), pixelWidth: 1280, pixelHeight: 800)
    }
    func captureGray(_ request: CaptureRequest, in content: ShareableSnapshot) async throws -> GrayFrame? {
        GrayFrame(width: 2, height: 2, bytes: [1, 2, 3, 4])
    }
}

/// Never shown. Keeps the state a real panel would.
@MainActor final class FakePanel: CanvasPanelHosting {
    var exists = false
    var isVisible = false
    var frame = CGRect.zero
    var ordered = 0
    func ensure(frame: CGRect) {
        exists = true
        self.frame = frame
    }
    func orderFrontRegardless() {
        ordered += 1
        isVisible = true
    }
    func orderOut() { isVisible = false }
    func destroy() {
        exists = false
        isVisible = false
    }
    func setTourLevel(_ isTour: Bool) {}
    var nsWindow: NSWindow? { nil }
}

final class NoStaleTimer: StaleTimer { func invalidate() {} }

@MainActor final class FakeStale: StaleWatchSystem {
    var frontmostPID: Int32? = 1
    var ownBundleID: String? = "dev.test"
    var isTakeOverActive = false
    var lastScreenshotShortcut: Double?
    var now = 0.0
    var firstScreenHeight: CGFloat = 800
    func install(appActivated: @escaping @MainActor (Int32, String?, String?) -> Void, spaceChanged: @escaping @MainActor () -> Void, input: @escaping @MainActor (StaleInputEvent) -> Void) -> AnyObject { NSObject() }
    func schedulePoll(every interval: Double, _ tick: @escaping @MainActor () -> Void) -> any StaleTimer { NoStaleTimer() }
    func windowList() async -> [WatchedWindowInfo] { [] }
    func isCaptureUIUp(at location: CGPoint) async -> Bool { false }
}

/// Virtual time: a sleep moves the clock and yields, so a narration's seconds take no wall time.
final class FastDriverTime: DriverTime, @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0.0
    func now() -> Double { lock.withLock { value } }
    func sleep(_ seconds: Double) async {
        lock.withLock { value += seconds }
        try? await Task.sleep(nanoseconds: 300_000)
    }
}

final class FakeRenderTimer: RenderTimer { func cancel() {} }
@MainActor final class ImmediateRenderScheduler: RenderScheduler {
    func schedule(after delay: Double, _ work: @escaping @MainActor () -> Void) -> any RenderTimer {
        Task { @MainActor in work() }
        return FakeRenderTimer()
    }
}

@MainActor final class FakeAnnotationOverlays: AnnotationOverlayPresenting {
    func ensureOverlays() {}
    func update(strokes: [TakeoverKit.AnnotationStroke], color: DriveColor, lineWidth: CGFloat, fade: TimeInterval) {}
    func orderOutAll() {}
    func removeAll() {}
}
@MainActor final class FakePointer: AnnotationPointerSourcing, PointerLocating {
    var started = 0
    var stopped = 0
    var handler: (@MainActor (CGPoint, TimeInterval) -> Void)?
    func start(samplesPerSecond: Double, handler: @escaping @MainActor (CGPoint, TimeInterval) -> Void) {
        started += 1
        self.handler = handler
    }
    func stop() { stopped += 1 }
    var pointerLocation = CGPoint(x: 0, y: 0)
}
final class FakeFadeTimer: AnnotationFadeTimer { func deferFire(after seconds: TimeInterval) {}; func invalidate() {} }
@MainActor final class FakeFadeTimers: AnnotationFadeTimerScheduling {
    func scheduleRepeating(interval: TimeInterval, firstFireAfter: TimeInterval, handler: @escaping @MainActor () -> Void) -> any AnnotationFadeTimer { FakeFadeTimer() }
}

final class FakeCursorTask: CursorScheduledTask { func cancel() {} }
@MainActor final class NoCursorScheduler: CursorScheduling {
    var now: TimeInterval { 0 }
    func after(_ delay: TimeInterval, tolerance: TimeInterval, _ action: @escaping () -> Void) -> any CursorScheduledTask { FakeCursorTask() }
    func every(_ interval: TimeInterval, tolerance: TimeInterval, _ action: @escaping () -> Void) -> any CursorScheduledTask { FakeCursorTask() }
}

final class FakePoster: SyntheticEventPosting {
    var events: [SyntheticEvent] = []
    /// Runs as each event is posted, for checks of what had happened by then.
    var onPost: ((SyntheticEvent) -> Void)?
    func post(_ event: SyntheticEvent) {
        events.append(event)
        onPost?(event)
    }
}
@MainActor final class FakeGlow: DriveGlowPresenting {
    var presented = 0
    func present(on screen: DriveScreen, accent: DriveColor, reduceMotion: Bool) { presented += 1 }
    func setActing(_ acting: Bool) {}
    func hide(animated: Bool) {}
}
@MainActor final class FakeInputMonitor: UserInputMonitoring {
    func start(handler: @escaping @MainActor (UserInputKind, CGPoint) -> Void) {}
    func stop() {}
}
final class FastTakeoverClock: TakeoverClock, @unchecked Sendable {
    var now: Date { Date() }
    /// Waits at least this long really wait (until cancelled), so a card's own time-out does not end it under a test.
    var heldFrom: TimeInterval = .infinity
    func sleep(seconds: TimeInterval) async throws {
        try await Task.sleep(nanoseconds: seconds >= heldFrom ? UInt64(seconds * 1_000_000_000) : 1000)
    }
}
struct FastGuidanceClock: GuidanceClock {
    var now: Date { Date() }
    func sleep(seconds: TimeInterval) async throws { try await Task.sleep(nanoseconds: 100_000) }
}

@MainActor final class FakeShortcuts: CompanionShortcutSource {
    let subject = PassthroughSubject<ShortcutOutput, Never>()
    var outputs: AnyPublisher<ShortcutOutput, Never> { subject.eraseToAnyPublisher() }
    var bindings: ShortcutBindings
    var lastObservedKeyboardActivityTime: TimeInterval?
    var refreshes: [(Bool, Bool)] = []
    var stops = 0
    init(bindings: ShortcutBindings) { self.bindings = bindings }
    func refresh(accessibilityGranted: Bool, secureCommerceModeActive: Bool, escape: EscapeInterruptCoordinator) {
        refreshes.append((accessibilityGranted, secureCommerceModeActive))
    }
    func stop() { stops += 1 }
}

@MainActor final class FakeDictation: CompanionDictating {
    var transitions: [ShortcutTransition] = []
    var toggles = 0
    var cancels = 0
    var isSessionActive = false
    var isRecordingFromKeyboard = false
    var isDedicatedHandsFreeShortcutConfigured = false
    var delivered: [String] = []
    var started = 0
    var chimes: (any DictationChimePlaying)?
    func start() { started += 1 }
    func shutdown() {}
    func handleShortcutTransition(_ transition: ShortcutTransition) { transitions.append(transition) }
    func handleHandsFreeToggle() { toggles += 1 }
    func cancel() -> Bool { cancels += 1; return true }
    var lastTypedPoint: CGPoint?
    var lastTypedCapture: DictationScreenCapture?
    var typedOutcome = DictationTypedDeliveryOutcome.typed(targetAppName: "Notes")
    func deliverTyped(_ text: String, imagePoint: CGPoint, capture: DictationScreenCapture?) -> DictationTypedDeliveryOutcome {
        delivered.append(text)
        lastTypedPoint = imagePoint
        lastTypedCapture = capture
        return typedOutcome
    }
    var onUserVisibleError: ((String) -> Void)?
    var onDelivered: ((DictationDeliveryReport) -> Void)?
    var onTutorialTranscript: ((String) -> Bool)?
    let statusSubject = PassthroughSubject<CompanionDictationStatus, Never>()
    var statusPublisher: AnyPublisher<CompanionDictationStatus, Never> { statusSubject.eraseToAnyPublisher() }
    var undos = 0
    var clipboardDisplays = 0
    func undoLearnedWord() { undos += 1 }
    func clipboardNoticeDidDisplay() { clipboardDisplays += 1 }
}

@MainActor final class FakePreviewPlayer: VoicePreviewPlaying {
    var played: [URL] = []
    var stops = 0
    func play(url: URL, volume: Float, rate: Double) { played.append(url) }
    func setRate(_ rate: Double) {}
    func stop() { stops += 1 }
}
final class FakePreviewRenderer: VoicePreviewRendering {
    func renderPreview(text: String, voiceID: String) async throws -> Data { Data("RIFF....".utf8) }
}

final class SilentSoundOutput: DrawingSoundOutput, @unchecked Sendable {
    var isRunning = false
    var presentationLatency: TimeInterval = 0
    func start(render: @escaping DrawingSoundRenderBlock, onConfigurationChange: @escaping @Sendable () -> Void) throws { isRunning = true }
    func stop() { isRunning = false }
}
struct NoClips: DrawingClipSource {
    func clipFileNames() -> [String] { [] }
    func samples(forFileName fileName: String) -> [Float]? { nil }
}

/// One composition over fakes, in a temporary folder and its own defaults domain.
@MainActor final class CompanionRig {
    let folder: URL
    let suite = TestSuites.take()
    let defaults: UserDefaults
    let environment: AppContext
    let voiceClock = ManualVoiceClock()
    let takeoverClock = FastTakeoverClock()
    let mic = FakeMic()
    var earsTranscript = "what is this"
    var lastEars: FakeEars?
    let sink = FakeSink()
    let lines = FakeLines()
    let transport: FakeTransport
    let chimes = FakeChimes()
    let capture = FakeCapture()
    let panel = FakePanel()
    let stale = FakeStale()
    let pointer = FakePointer()
    let poster = FakePoster()
    let glow = FakeGlow()
    let dictation = FakeDictation()
    var shortcuts: FakeShortcuts!
    let preview = FakePreviewPlayer()
    var clipboard: [String] = []
    var opened: [URL] = []
    private(set) var composition: CompanionFeature!

    init(replies: [[String]], key: String? = "sk-test", sharedEnvironment: AppContext? = nil, configure: (inout CompanionSystem) -> Void = { _ in }) {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("companion-\(UUID().uuidString)", isDirectory: true)
        defaults = UserDefaults(suiteName: suite)!
        transport = FakeTransport(replies: replies)
        environment = sharedEnvironment ?? AppContext(
            paths: AppPaths(support: folder), defaults: defaults, assets: BundledAssets(roots: []),
            keys: fakeKeys(key, defaults: defaults), capture: CaptureRegistry(policy: WindowCapturePolicy(allWindows: { [] })))
        let voiceScheduler = MainActorVoiceScheduler()
        var system = CompanionSystem(
            microphoneBackend: mic,
            makeEars: { [unowned self] _ in
                let ears = FakeEars(self.earsTranscript)
                self.lastEars = ears
                return ears
            },
            earsFallback: nil, audioSink: sink, lineWriter: lines, lineSpeaker: nil, voiceClock: voiceClock, voiceSleeper: InstantSleeper(), voiceScheduler: voiceScheduler,
            microphoneTestBackend: nil, previewRenderer: FakePreviewRenderer(), previewPlayer: preview, modelTransport: transport, chimes: chimes, captureBackend: capture,
            mouseLocation: { CGPoint(x: 100, y: 100) }, screenFrames: { [CGRect(x: 0, y: 0, width: 1280, height: 800)] },
            frontmostApplication: { ("Notes", "com.apple.Notes") }, ownBundleIdentifier: "dev.test", drawingClockTime: { CACurrentMediaTime() },
            clockWakes: DispatchClockWakeScheduler(), renderScheduler: ImmediateRenderScheduler(), reduceMotion: { false }, driverTime: FastDriverTime(),
            soundPlayer: DrawingSoundPlayer(output: SilentSoundOutput(), clipSource: NoClips()),
            makeCanvasPanel: { [panel] _, _ in panel }, makeStaleSystem: { [stale] _ in stale }, noteScreenshotShortcut: { ($0 as? FakeStale)?.lastScreenshotShortcut = 42 },
            makeStageRegistry: { nil }, makeSurfaceAnnotation: { _ in FakeAnnotationOverlays() }, annotationPointer: pointer, annotationTimers: FakeFadeTimers(),
            annotationHarvester: nil, uptime: { 0 }, guidanceClock: FastGuidanceClock(), cursorScheduler: NoCursorScheduler(), takeoverClock: takeoverClock,
            syntheticPoster: poster, pointerLocator: pointer, driveGlow: glow, userInputMonitor: FakeInputMonitor(), settleSampling: nil,
            driveScreen: { _ in DriveScreen(frame: CGRect(x: 0, y: 0, width: 1280, height: 800)) }, fallbackDriveScreen: { DriveScreen(frame: CGRect(x: 0, y: 0, width: 1280, height: 800)) },
            primaryScreenHeight: { 800 },
            makeShortcutSource: { [unowned self] _, bindings in
                self.shortcuts = FakeShortcuts(bindings: bindings)
                return self.shortcuts
            },
            hotkeyStore: InMemoryHotkeyStore(),
            makeDictation: { [dictation] chimes, _ in
                dictation.chimes = chimes
                return dictation
            },
            makeQuiet: { _ in nil }, makeCompatibility: { _ in nil },
            writeClipboard: { [unowned self] in self.clipboard.append($0) }, openURL: { [unowned self] in
                self.opened.append($0)
                return true
            })
        configure(&system)
        composition = CompanionFeature(environment: environment, system: system)
    }

    func cleanUp() {
        composition.stop()
        TestSuites.giveBack(suite)
        try? FileManager.default.removeItem(at: folder)
    }

    func holdAndRelease(seconds: TimeInterval = 1) {
        shortcuts.subject.send(.voice(.pressed))
        voiceClock.advance(seconds)
        shortcuts.subject.send(.voice(.released))
    }

    func finishTurn() async {
        await composition.turnTask?.value
    }
}

@MainActor func waitUntil(_ timeout: TimeInterval = 5, _ condition: () -> Bool) async -> Bool {
    let start = Date()
    while !condition() {
        if Date().timeIntervalSince(start) > timeout { return false }
        try? await Task.sleep(nanoseconds: 2_000_000)
    }
    return true
}

@MainActor final class FakeSurfaces: SurfacesInterface {
    var notices: [SurfaceNotice] = []
    var targets: [(UUID?, CGPoint?)] = []
    func showNotice(_ notice: SurfaceNotice) { notices.append(notice) }
    var detectedElements: [(location: CGPoint?, frame: CGRect?, text: String?)] = []
    var highlights: [(rect: CGRect?, label: String?, display: CGRect?)] = []
    var shapes: [(kind: String?, points: [CGPoint], label: String?)] = []
    func setAnnotationShape(kind: String?, globalPoints: [CGPoint], label: String?, displayFrame: CGRect?) {
        shapes.append((kind, globalPoints, label))
    }
    func setAnnotationHighlight(globalRect: CGRect?, label: String?, displayFrame: CGRect?) {
        highlights.append((globalRect, label, displayFrame))
    }
    func setDetectedElement(screenLocation: CGPoint?, displayFrame: CGRect?, bubbleText: String?) {
        detectedElements.append((screenLocation, displayFrame, bubbleText))
    }
    func setGuidedTarget(id: UUID?, screenLocation: CGPoint?, radius: CGFloat, elementFrame: CGRect?, label: String?) { targets.append((id, screenLocation)) }
    var annotationHeld = false
    var annotationDisplayFrame: CGRect?
    func setAnnotationHold(held: Bool?, displayFrame: CGRect??) {
        if let held { annotationHeld = held }
        if let displayFrame { annotationDisplayFrame = displayFrame }
    }
    var systemPickerYield: any SystemPickerYielding { NoYield() }
    var cursorSettingsServices: any CursorSettingsServices { fatalError("not used") }
    var lessonNotchSurfaces: any LessonNotchSurfaces { fatalError("not used") }
}
@MainActor final class NoYield: SystemPickerYielding { var isYielding: Bool { false } }

@MainActor class FakeWork: WorkInterface {
    var executed: [String] = []
    var executedCalls: [StreamedToolCall] = []
    var spawnResult: ToolRunResult?
    var voiceRosterNotes: [ContextNote] = []
    var edgeShelfWork: any EdgeShelfWork { fatalError("not used") }
    var notchLiveWork: any NotchLiveWorkProviding { fatalError("not used") }
    var toolDefinitions: [ToolDefinition] { [ToolDefinition(name: "work_tool", description: "d", inputSchema: Schema.object())] }
    func execute(_ call: StreamedToolCall, threadKey: String?) async -> ToolRunResult? {
        executed.append(call.name)
        executedCalls.append(call)
        if let spawnResult, call.name == "sessions_spawn" { return spawnResult }
        return ToolRunResult(content: ToolResults.status("ok", message: "from work"))
    }
    func startJob(_ request: JobStartRequest) async -> String? {
        started.append(request)
        return "job"
    }
    var followUps: [(String, String)] = []
    var started: [JobStartRequest] = []
    func followUp(jobID: String, text: String) { followUps.append((jobID, text)) }
    func markSeen(jobID: String) {}
    func openHomeWindow(key: String?) {}
    func openSettings(section: SettingsSection?) {}
}

enum LessonClockFactory {
    @MainActor static func make() -> LessonPlaybackClock { LessonPlaybackClock(timers: SystemLessonTimers()) }
}
