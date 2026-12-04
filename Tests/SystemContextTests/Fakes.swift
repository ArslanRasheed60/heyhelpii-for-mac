import Foundation
import CoreGraphics
import Testing
@testable import SystemContext

/// Virtual clock. Auto mode: sleeps return at once and advance time. Manual mode: sleeps wait for `advance`.
final class ManualClock: SystemClock, @unchecked Sendable {
    private let lock = NSLock()
    private var current: Date
    private var uptimeValue: TimeInterval = 1000
    private var waiting: [(id: UUID, wake: Date, continuation: CheckedContinuation<Void, Error>)] = []
    private(set) var sleeps: [Double] = []
    let auto: Bool
    /// In auto mode the task is cancelled once this many sleeps happened.
    var sleepLimit = Int.max

    init(auto: Bool, start: Date = Date(timeIntervalSince1970: 1_000_000)) {
        self.auto = auto
        current = start
    }

    func now() -> Date { lock.withLock { current } }
    func uptime() -> TimeInterval { lock.withLock { uptimeValue } }
    func setUptime(_ value: TimeInterval) { lock.withLock { uptimeValue = value } }
    var sleeperCount: Int { lock.withLock { waiting.count } }

    func sleep(seconds: Double) async throws {
        try Task.checkCancellation()
        if auto {
            let hitLimit = lock.withLock { () -> Bool in
                sleeps.append(seconds)
                current = current.addingTimeInterval(seconds)
                return sleeps.count >= sleepLimit
            }
            await Task.yield()
            if hitLimit {
                withUnsafeCurrentTask { $0?.cancel() }
                throw CancellationError()
            }
            return
        }
        let id = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
                lock.withLock {
                    sleeps.append(seconds)
                    waiting.append((id, current.addingTimeInterval(seconds), c))
                }
            }
        } onCancel: {
            let entry = lock.withLock { () -> CheckedContinuation<Void, Error>? in
                guard let index = waiting.firstIndex(where: { $0.id == id }) else { return nil }
                return waiting.remove(at: index).continuation
            }
            entry?.resume(throwing: CancellationError())
        }
    }

    func advance(by seconds: Double) {
        let due = lock.withLock { () -> [CheckedContinuation<Void, Error>] in
            current = current.addingTimeInterval(seconds)
            let target = current
            let ready = waiting.filter { $0.wake <= target }
            waiting.removeAll { $0.wake <= target }
            return ready.map(\.continuation)
        }
        due.forEach { $0.resume() }
    }
}

/// Polls real time until `condition`; fails the test after 5 s.
@MainActor
func eventually(_ condition: () -> Bool, sourceLocation: SourceLocation = #_sourceLocation) async {
    for _ in 0..<5000 {
        if condition() { return }
        await Task.yield()
        try? await Task.sleep(nanoseconds: 1_000_000)
    }
    Issue.record("condition not met", sourceLocation: sourceLocation)
}

func tempDefaults(_ name: String = UUID().uuidString) -> UserDefaults {
    let suite = "SystemContextTests." + name
    let defaults = UserDefaults(suiteName: suite)!
    defaults.removePersistentDomain(forName: suite)
    return defaults
}

struct FakeCallProbes: CallPresenceProbing {
    var camera = false
    var microphone = false
    var windows: [WindowListEntry]? = []
    var holders: [MicrophoneHolder]?
    func isCameraRunningSomewhere() -> Bool { camera }
    func isInputDeviceRunningSomewhere() -> Bool { microphone }
    func onScreenWindows() -> [WindowListEntry]? { windows }
    func microphoneHolders() -> [MicrophoneHolder]? { holders }
}

struct FakeFocusStore: FocusStoreReading {
    var assertions: [String: Any]?
    var configurations: [String: Any]?
    var readable = true
    func readAssertions() -> [String: Any]? { assertions }
    func readModeConfigurations() -> [String: Any]? { configurations }
    var isAssertionsFileReadable: Bool { readable }
}

struct FakeIdle: IdleTimeProviding {
    var ages: [Double]
    func secondsSinceLastPointerEvents() -> [Double] { ages }
}

struct FakeCaptureUI: CaptureUIReading {
    var snapshot: @Sendable () -> CaptureUISnapshot
    func read() async -> CaptureUISnapshot { snapshot() }
}

final class FakeEnvironment: ScreenshotEnvironment, @unchecked Sendable {
    var windows: [WindowListEntry] = []
    var apps: [RunningAppInfo] = []
    var frontmost: RunningAppInfo?
    func onScreenWindows() -> [WindowListEntry]? { windows }
    func runningApplication(pid: Int32) -> RunningAppInfo? { apps.first { $0.processIdentifier == pid } }
    func runningApplications() -> [RunningAppInfo] { apps }
    var frontmostProcessIdentifier: Int32? { frontmost?.processIdentifier }
    var frontmostApplication: RunningAppInfo? { frontmost }
}

@MainActor
final class FakeEvents: WorkspaceEventSource {
    var handlers: [ObjectIdentifier: WorkspaceHandlers] = [:]
    func addObservers(_ h: WorkspaceHandlers) -> AnyObject {
        let token = NSObject()
        handlers[ObjectIdentifier(token)] = h
        tokens.append(token)
        return token
    }
    private var tokens: [NSObject] = []
    func removeObservers(_ token: AnyObject) { handlers[ObjectIdentifier(token)] = nil }
    func activate(_ app: RunningAppInfo?) { handlers.values.forEach { $0.activated(app) } }
    func launch(_ app: RunningAppInfo?) { handlers.values.forEach { $0.launched(app) } }
    func terminate(_ app: RunningAppInfo?) { handlers.values.forEach { $0.terminated(app) } }
}

@MainActor
final class FakeHost: CompatibilityHost {
    var isOverlayVisible = true
    var overlayHasWindows = false
    var hasAccessibilityPermission = true
    var isOnboarded = true
    var allPermissionsGranted = true
    var isHelpiiCursorEnabled = true
    var isShowInScreenRecordingsEnabled = false
    var showOnboardingVideo = false
    var hasIntroVideoPlayer = false
    var isIntroVideoPlayingOrWaiting = false
    var calls: [String] = []
    var steps: [CompatibilityTeardownStep] = []
    func perform(_ step: CompatibilityTeardownStep) { steps.append(step) }
    func stopInputMonitors() { calls.append("stopInput") }
    func startInputMonitors() { calls.append("startInput") }
    func showOverlayOnAllScreens() { calls.append("showOverlay") }
    func restoreHandoff() { calls.append("restoreHandoff") }
    func reapplyCapturePolicyToAllWindows() { calls.append("reapply") }
    func setCapturePolicyGlobal(_ v: Bool) { calls.append("global:\(v)") }
    func startWindowPickerWatch() { calls.append("pickerWatch") }
    func noteDrawingStaleWatch() { calls.append("staleWatch") }
    func pauseIntroVideo() { calls.append("pauseVideo") }
    func playIntroVideo() { calls.append("playVideo") }
    func tearDownIntroVideo() { calls.append("teardownVideo") }
}

/// Lines from a `ContextLog`, which is `@Sendable`.
final class LockedLines: @unchecked Sendable {
    private let lock = NSLock()
    private var lines: [String] = []
    func append(_ line: String) { lock.lock(); lines.append(line); lock.unlock() }
    var all: [String] { lock.lock(); defer { lock.unlock() }; return lines }
}
