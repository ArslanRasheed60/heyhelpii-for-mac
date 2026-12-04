import CoreGraphics
import Foundation
@testable import DictationKit

/// Reference date zero, so offsets like 0.4 stay exact in a `Date` and boundary tests mean what they say.
let t0 = Date(timeIntervalSinceReferenceDate: 0)

// MARK: Time

/// Virtual time. `advance` runs due work in order, on the test's own actor.
@MainActor
final class ManualClock: DictationClock {
    final class Item: DictationWorkItem {
        var isCancelled = false
        func cancel() { isCancelled = true }
    }

    private struct Entry {
        let due: Date
        let sequence: Int
        let item: Item
        let work: @MainActor () -> Void
    }

    var now: Date
    private(set) var blockingSleeps: [TimeInterval] = []
    private var entries: [Entry] = []
    private var sequence = 0

    init(now: Date = t0) {
        self.now = now
    }

    func blockingSleep(_ seconds: TimeInterval) {
        blockingSleeps.append(seconds)
        now = now.addingTimeInterval(seconds)
    }

    @discardableResult
    func schedule(after seconds: TimeInterval, _ work: @escaping @MainActor () -> Void) -> any DictationWorkItem {
        let item = Item()
        sequence += 1
        entries.append(Entry(due: now.addingTimeInterval(seconds), sequence: sequence, item: item, work: work))
        return item
    }

    func advance(by seconds: TimeInterval) {
        let end = now.addingTimeInterval(seconds)
        while true {
            entries.removeAll { $0.item.isCancelled }
            guard let next = entries.filter({ $0.due <= end }).min(by: { ($0.due, $0.sequence) < ($1.due, $1.sequence) }) else { break }
            entries.removeAll { $0.sequence == next.sequence }
            if next.due > now { now = next.due }
            next.work()
        }
        now = end
    }

    /// Delays of work still waiting to run, from now.
    var pendingDelays: [TimeInterval] {
        entries.filter { !$0.item.isCancelled }.map { $0.due.timeIntervalSince(now) }.sorted()
    }

    var elapsed: TimeInterval { now.timeIntervalSince(t0) }
}

// MARK: Storage

final class InMemoryStore: DictationKeyValueStore {
    var values: [String: Any] = [:]

    func string(forKey key: String) -> String? { values[key] as? String }
    func bool(forKey key: String) -> Bool { values[key] as? Bool ?? false }
    func object(forKey key: String) -> Any? { values[key] }
    func set(_ value: Any?, forKey key: String) { values[key] = value }
}

// MARK: Accessibility

final class FakeElement: DictationAXElement {
    var pid: Int32?
    var strings: [String: String] = [:]
    var bools: [String: Bool] = [:]
    var ints: [String: Int] = [:]
    var ranges: [String: NSRange] = [:]
    var elements: [String: FakeElement] = [:]
    var rect: CGRect?
    var names: [String] = []
    var settable: Set<String> = []
    private(set) var timeouts: [Float] = []
    private(set) var boolWrites: [(attribute: String, value: Bool)] = []
    private(set) var stringReads: [String] = []
    var onValueRead: (() -> Void)?

    init(pid: Int32? = 100, role: String? = nil) {
        self.pid = pid
        if let role { strings[DictationAXAttribute.role] = role }
    }

    var processIdentifier: Int32? { pid }
    func setMessagingTimeout(_ seconds: Float) { timeouts.append(seconds) }
    func stringValue(_ attribute: String) -> String? {
        stringReads.append(attribute)
        return strings[attribute]
    }
    func boolValue(_ attribute: String) -> Bool? { bools[attribute] }
    func intValue(_ attribute: String) -> Int? { ints[attribute] }
    func rangeValue(_ attribute: String) -> NSRange? { ranges[attribute] }
    func elementValue(_ attribute: String) -> (any DictationAXElement)? { elements[attribute] }
    func frame() -> CGRect? { rect }
    func attributeNames() -> [String] { names }
    func isAttributeSettable(_ attribute: String) -> Bool { settable.contains(attribute) }
    @discardableResult func setBool(_ value: Bool, for attribute: String) -> Bool {
        boolWrites.append((attribute, value))
        return true
    }
    func isSameElement(as other: any DictationAXElement) -> Bool { self === (other as? FakeElement) }

    var value: String? {
        get { strings[DictationAXAttribute.value] }
        set { strings[DictationAXAttribute.value] = newValue }
    }

    func parented(by parent: FakeElement) -> FakeElement {
        elements[DictationAXAttribute.parent] = parent
        return self
    }
}

final class FakeAccessibility: DictationAccessibility {
    var isProcessTrusted = true
    let systemWide = FakeElement(pid: nil)
    var applications: [Int32: FakeElement] = [:]
    var hitTest: [CGPoint: FakeElement] = [:]
    private(set) var hitTestPoints: [CGPoint] = []

    var systemWideElement: any DictationAXElement { systemWide }

    func applicationElement(pid: Int32) -> any DictationAXElement {
        if let existing = applications[pid] { return existing }
        let created = FakeElement(pid: pid)
        applications[pid] = created
        return created
    }

    func element(atPosition point: CGPoint) -> (any DictationAXElement)? {
        hitTestPoints.append(point)
        return hitTest[point]
    }

    func focus(_ element: FakeElement?) {
        systemWide.elements[DictationAXAttribute.focusedUIElement] = element
    }
}

extension CGPoint: @retroactive Hashable {
    public func hash(into hasher: inout Hasher) {
        hasher.combine(x)
        hasher.combine(y)
    }
}

final class FakeWorkspace: DictationWorkspace {
    var ownProcessIdentifier: Int32 = 1
    var ownBundleIdentifier: String? = "com.devfamz.helpii"
    var apps: [Int32: DictationRunningApp] = [:]
    var frontmostPID: Int32?
    var windowOwners: [Int32] = []
    var screenMaxY: CGFloat? = 1000
    private(set) var activated: [Int32] = []

    func frontmostApplication() -> DictationRunningApp? { frontmostPID.flatMap { apps[$0] } }
    func runningApplication(pid: Int32) -> DictationRunningApp? { apps[pid] }
    @discardableResult func activate(pid: Int32) -> Bool {
        activated.append(pid)
        return true
    }
    func onScreenLayerZeroWindowOwnerPIDs() -> [Int32] { windowOwners }
    func firstScreenMaxY() -> CGFloat? { screenMaxY }

    func add(_ pid: Int32, bundle: String?, name: String?, regular: Bool = true, frontmost: Bool = false) {
        apps[pid] = DictationRunningApp(processIdentifier: pid, bundleIdentifier: bundle, localizedName: name, hasRegularActivationPolicy: regular)
        if frontmost { frontmostPID = pid }
    }
}

// MARK: Pasteboard and key events

final class FakePasteboard: DictationPasteboard {
    struct Write: Equatable {
        var text: String
        var source: String
        var withMarkers: Bool
    }

    var changeCount = 10
    var contents = DictationPasteboardSnapshot(items: [["public.utf8-plain-text": Data("user clipboard".utf8)]])
    var shouldFailWrite = false
    private(set) var writes: [Write] = []
    private(set) var restores: [DictationPasteboardSnapshot] = []
    private(set) var snapshotCount = 0
    private(set) var plainCopies: [String] = []

    func snapshot() -> DictationPasteboardSnapshot {
        snapshotCount += 1
        return contents
    }

    func restore(_ snapshot: DictationPasteboardSnapshot) {
        restores.append(snapshot)
        contents = snapshot
        changeCount += 1
    }

    func writeText(_ text: String, source: String, withMarkers: Bool) -> Bool {
        writes.append(Write(text: text, source: source, withMarkers: withMarkers))
        changeCount += 1
        guard !shouldFailWrite else { return false }
        contents = DictationPasteboardSnapshot(items: [["public.utf8-plain-text": Data(text.utf8)]])
        return true
    }

    func copyPlainText(_ text: String) {
        plainCopies.append(text)
        changeCount += 1
        contents = DictationPasteboardSnapshot(items: [["public.utf8-plain-text": Data(text.utf8)]])
    }

    /// Something else on the Mac changed the pasteboard.
    func userCopied(_ text: String) {
        changeCount += 1
        contents = DictationPasteboardSnapshot(items: [["public.utf8-plain-text": Data(text.utf8)]])
    }
}

final class FakeKeyEvents: DictationKeyEvents {
    enum Event: Equatable {
        case key(code: UInt16, flags: UInt64, isDown: Bool, pid: Int32)
        case character(Character, pid: Int32)
        case click(CGPoint, pid: Int32)
    }

    var canMakeSource = true
    var keyCode: UInt16 = 9
    var secureInputAnswers: [Bool] = []
    private(set) var events: [Event] = []
    private(set) var sourcesMade = 0

    func makeEventSource() -> Bool {
        sourcesMade += 1
        return canMakeSource
    }
    func pasteKeyCode() -> UInt16 { keyCode }
    func postKey(_ keyCode: UInt16, flags: UInt64, isDown: Bool, toPid pid: Int32) {
        events.append(.key(code: keyCode, flags: flags, isDown: isDown, pid: pid))
    }
    func postUnicodeCharacter(_ character: Character, toPid pid: Int32) {
        events.append(.character(character, pid: pid))
    }
    func postMouseClick(at point: CGPoint, toPid pid: Int32) {
        events.append(.click(point, pid: pid))
    }
    func isSecureEventInputActive() -> Bool {
        secureInputAnswers.isEmpty ? false : secureInputAnswers.removeFirst()
    }

    var typedText: String {
        String(events.compactMap { event -> Character? in
            if case .character(let character, _) = event { return character }
            return nil
        })
    }
}

// MARK: Audio and recognition

struct FakeError: LocalizedError {
    var message = "boom"
    var errorDescription: String? { message }
}

@MainActor
final class FakeMicrophone: DictationMicrophone {
    private(set) var startCount = 0
    private(set) var stopCount = 0
    private(set) var isRunning = false
    private var onFrame: (@MainActor (DictationAudioFrame) -> Void)?
    private var onRunning: (@MainActor () -> Void)?
    private var onFailure: (@MainActor (any Error) -> Void)?

    func start(
        onFrame: @escaping @MainActor (DictationAudioFrame) -> Void,
        onRunning: @escaping @MainActor () -> Void,
        onFailure: @escaping @MainActor (any Error) -> Void
    ) {
        startCount += 1
        isRunning = true
        self.onFrame = onFrame
        self.onRunning = onRunning
        self.onFailure = onFailure
    }

    func stop() {
        stopCount += 1
        isRunning = false
    }

    func emit(bytes: Int = 3200) {
        onFrame?(DictationAudioFrame(pcm16: Data(count: bytes)))
    }

    func reportRunning() {
        onRunning?()
    }

    func fail(_ error: any Error = FakeError(message: "mic failed")) {
        onFailure?(error)
    }
}

@MainActor
final class FakeTranscriber: DictationStreamingTranscriber {
    let providerName = "fake_stream"
    var partialTranscript = ""
    let languageCode: String
    let knownTerms: [String]
    var attachSucceeds = true
    private(set) var startCount = 0
    private(set) var attachCount = 0
    private(set) var finishCount = 0
    private(set) var shutdownCount = 0
    private(set) var prewarmCount = 0
    private(set) var frames: [DictationAudioFrame] = []
    private var events: DictationTranscriberEvents?

    init(languageCode: String, knownTerms: [String]) {
        self.languageCode = languageCode
        self.knownTerms = knownTerms
    }

    func start(events: DictationTranscriberEvents) {
        startCount += 1
        self.events = events
    }

    func attach(events: DictationTranscriberEvents) -> Bool {
        attachCount += 1
        self.events = events
        return attachSucceeds
    }

    func append(_ frame: DictationAudioFrame) { frames.append(frame) }
    func finish() { finishCount += 1 }
    func shutdown() { shutdownCount += 1 }
    func prewarm() { prewarmCount += 1 }

    func deliver(_ transcript: String, seconds: Double = 2, usedWarm: Bool = false) {
        events?.onResult(DictationStreamedTranscript(transcript: transcript, audioSeconds: seconds, usedWarmConnection: usedWarm))
    }

    func fail(_ error: any Error = FakeError(message: "stream failed")) {
        events?.onError(error)
    }
}

@MainActor
final class FakeTranscriberFactory: DictationTranscriberFactory {
    private(set) var made: [FakeTranscriber] = []
    var configure: ((FakeTranscriber) -> Void)?

    func makeTranscriber(languageCode: String, knownTerms: [String]) -> any DictationStreamingTranscriber {
        let transcriber = FakeTranscriber(languageCode: languageCode, knownTerms: knownTerms)
        configure?(transcriber)
        made.append(transcriber)
        return transcriber
    }

    var last: FakeTranscriber { made.last! }
}

@MainActor
final class FakeBatchRecognizer: DictationBatchRecognizing {
    final class Work: DictationWorkItem {
        var isCancelled = false
        func cancel() { isCancelled = true }
    }

    private(set) var requests: [DictationBatchRequest] = []
    private(set) var works: [Work] = []
    private var completions: [@MainActor (Result<String, any Error>) -> Void] = []

    @discardableResult
    func transcribe(_ request: DictationBatchRequest, completion: @escaping @MainActor (Result<String, any Error>) -> Void) -> (any DictationWorkItem)? {
        requests.append(request)
        completions.append(completion)
        let work = Work()
        works.append(work)
        return work
    }

    func complete(_ result: Result<String, any Error>) {
        completions.last?(result)
    }
}

@MainActor
final class FakeCleaner: DictationTranscriptCleaning {
    private(set) var requests: [DictationCleanupRequest] = []
    private var completion: (@MainActor (Result<String, any Error>) -> Void)?

    func clean(_ request: DictationCleanupRequest, completion: @escaping @MainActor (Result<String, any Error>) -> Void) {
        requests.append(request)
        self.completion = completion
    }

    func complete(_ result: Result<String, any Error>) {
        completion?(result)
    }
}

// MARK: The rest of the controller's world

@MainActor
final class FakeChimes: DictationChimePlaying {
    private(set) var played: [DictationChimeEvent] = []
    private(set) var microphoneRunningCount = 0

    func play(_ event: DictationChimeEvent) { played.append(event) }
    func microphoneDidStartRunning() { microphoneRunningCount += 1 }
}

@MainActor
final class FakePermissions: DictationPermissions {
    var isAccessibilityTrusted = true
    var microphoneAuthorization = DictationAuthorization.authorized
    var speechRecognitionAuthorization = DictationAuthorization.authorized
    private(set) var microphoneRequests = 0
    private(set) var speechRequests = 0

    func requestMicrophoneAccess() { microphoneRequests += 1 }
    func requestSpeechRecognitionAccess() { speechRequests += 1 }
}

@MainActor
final class FakeTutorial: DictationTutorialGating {
    var tutorialPhase = DictationTutorialPhase.inactive
    var isOnboardingRevealInProgress = false
    private(set) var invitesEnded = 0
    private(set) var bubbles: [String] = []

    func endInviteForDictation() {
        invitesEnded += 1
        tutorialPhase = .inactive
    }

    func showShortcutRefusalBubble(_ text: String) { bubbles.append(text) }
}

final class FakeArchive: DictationTranscriptArchiving {
    struct Line: Equatable {
        var text: String
        var app: String?
        var at: Date
    }

    private(set) var lines: [Line] = []
    private(set) var deleteCount = 0

    func append(text: String, app: String?, at date: Date) { lines.append(Line(text: text, app: app, at: date)) }
    func deleteAll() { deleteCount += 1 }
}

// MARK: A whole controller on fakes

/// One target app with a focused text area, permissions granted, nothing in progress.
@MainActor
final class Rig {
    let clock = ManualClock()
    let accessibility = FakeAccessibility()
    let workspace = FakeWorkspace()
    let pasteboard = FakePasteboard()
    let keyEvents = FakeKeyEvents()
    let microphone = FakeMicrophone()
    let factory = FakeTranscriberFactory()
    let batch = FakeBatchRecognizer()
    let chimes = FakeChimes()
    let permissions = FakePermissions()
    let tutorial = FakeTutorial()
    let archive = FakeArchive()
    let store = InMemoryStore()
    let field = FakeElement(pid: 200, role: DictationAXRole.textArea)
    let reader = InlineDictationFieldReader()
    let throttle = DictationRevealRefusalThrottle()
    let primitive: DictationPastePrimitive
    let capturer: DictationFocusCapturer
    let inserter: DictationInserter
    let learner: DictationCorrectionLearner
    let controller: DictationController

    private(set) var logs: [String] = []
    private(set) var labels: [(label: String?, isRecording: Bool)] = []
    private(set) var errors: [String] = []
    private(set) var learnedWords: [String] = []
    private(set) var clipboardNotices: [DictationClipboardNotice] = []
    private(set) var reports: [DictationDeliveryReport] = []
    var tutorialAccepts: ((String) -> Bool)?

    init(cleaner: FakeCleaner? = nil, focusField: Bool = true) {
        let logSink = LogSink()
        workspace.add(200, bundle: "com.example.notes", name: "Notes", frontmost: true)
        primitive = DictationPastePrimitive(pasteboard: pasteboard, keyEvents: keyEvents, fieldReader: reader, clock: clock, sourceIdentifier: "com.devfamz.helpii")
        capturer = DictationFocusCapturer(accessibility: accessibility, workspace: workspace, clock: clock)
        inserter = DictationInserter(accessibility: accessibility, workspace: workspace, keyEvents: keyEvents, primitive: primitive, clock: clock, log: { logSink.lines.append($0) })
        learner = DictationCorrectionLearner(clock: clock, fieldReader: reader)
        controller = DictationController(dependencies: DictationControllerDependencies(
            clock: clock,
            permissions: permissions,
            microphone: microphone,
            transcriberFactory: factory,
            batchRecognizer: batch,
            cleaner: cleaner,
            focusCapturer: capturer,
            inserter: inserter,
            pasteboard: pasteboard,
            learner: learner,
            chimes: chimes,
            archive: archive,
            store: store,
            tutorial: tutorial,
            refusalThrottle: throttle,
            log: { logSink.lines.append($0) }
        ))
        self.logSink = logSink
        field.bools[DictationAXAttribute.focused] = true
        field.value = ""
        if focusField { accessibility.focus(field) }
        controller.onNotchLabelChanged = { [unowned self] in labels.append(($0, $1)) }
        controller.onUserVisibleError = { [unowned self] in errors.append($0) }
        controller.onLearnedDictationWord = { [unowned self] in learnedWords.append($0) }
        controller.onDictationCopiedToClipboard = { [unowned self] in clipboardNotices.append($0) }
        controller.onDelivered = { [unowned self] in reports.append($0) }
        controller.onOnboardingTutorialDictationTranscript = { [unowned self] in tutorialAccepts?($0) ?? false }
    }

    private final class LogSink {
        var lines: [String] = []
    }
    private let logSink: LogSink

    var allLogs: [String] { logSink.lines }

    func press() { controller.handleShortcutTransition(.pressed) }
    func release() { controller.handleShortcutTransition(.released) }

    /// Holds long enough to pass the quick-tap window and waits out the tail.
    func dictateAndRelease(holding seconds: TimeInterval = 1) {
        press()
        clock.advance(by: seconds)
        release()
        clock.advance(by: DictationController.tailDelay)
    }

    var stream: FakeTranscriber { factory.last }
    var lastLabel: String? { labels.last?.label }
    var keyEventCount: Int { keyEvents.events.count }
}
