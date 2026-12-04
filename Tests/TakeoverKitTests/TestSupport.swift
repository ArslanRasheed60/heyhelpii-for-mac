import CoreGraphics
import Foundation
@testable import TakeoverKit

/// A clock that only moves when a test moves it. Sleepers wake in deadline order, and everything they enqueue on the
/// main actor runs before the next one wakes.
@MainActor
final class VirtualClock: TakeoverClock {
    private struct Sleeper {
        var id: Int
        var deadline: Date
        var continuation: CheckedContinuation<Void, Error>
    }

    private(set) var now: Date
    private var sleepers: [Sleeper] = []
    private var nextID = 0
    private var scheduled: [(deadline: Date, action: @MainActor () -> Void)] = []

    init(start: Date = Date(timeIntervalSinceReferenceDate: 800_000_000)) {
        now = start
    }

    func sleep(seconds: TimeInterval) async throws {
        try Task.checkCancellation()
        let id = nextID
        nextID += 1
        let deadline = now.addingTimeInterval(max(0, seconds))
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                sleepers.append(Sleeper(id: id, deadline: deadline, continuation: continuation))
            }
        } onCancel: {
            Task { @MainActor [weak self] in self?.cancel(id: id) }
        }
    }

    private func cancel(id: Int) {
        guard let index = sleepers.firstIndex(where: { $0.id == id }) else { return }
        sleepers.remove(at: index).continuation.resume(throwing: CancellationError())
    }

    /// Runs `action` once time reaches `offset` from now.
    func schedule(after offset: TimeInterval, _ action: @escaping @MainActor () -> Void) {
        scheduled.append((now.addingTimeInterval(offset), action))
    }

    /// Lets everything already runnable on the main actor run.
    func drain() async {
        for _ in 0..<60 { await Task.yield() }
    }

    func advance(by seconds: TimeInterval) async {
        let target = now.addingTimeInterval(seconds)
        await drain()
        while true {
            let nextSleeper = sleepers.min { ($0.deadline, $0.id) < ($1.deadline, $1.id) }
            let nextScheduled = scheduled.min { $0.deadline < $1.deadline }
            let nextDeadline = [nextSleeper?.deadline, nextScheduled?.deadline].compactMap { $0 }.min()
            guard let nextDeadline, nextDeadline <= target else { break }
            now = max(now, nextDeadline)
            if let nextScheduled, nextScheduled.deadline <= nextDeadline {
                scheduled.removeAll { $0.deadline == nextScheduled.deadline }
                nextScheduled.action()
            } else if let nextSleeper {
                sleepers.removeAll { $0.id == nextSleeper.id }
                nextSleeper.continuation.resume()
            }
            await drain()
        }
        now = target
        await drain()
    }

    /// Advances to successive wakeups until the condition holds or the budget runs out.
    @discardableResult
    func run(until condition: @MainActor () -> Bool, limit: TimeInterval = 120) async -> Bool {
        let stop = now.addingTimeInterval(limit)
        await drain()
        while !condition(), now < stop {
            guard let next = sleepers.map(\.deadline).min() ?? scheduled.map(\.deadline).min() else { break }
            await advance(by: max(next.timeIntervalSince(now), 0.0005))
        }
        return condition()
    }

    var sleeperCount: Int { sleepers.count }
}

/// Records posted events with their virtual time. Nothing reaches the system.
@MainActor
final class RecordingPoster: SyntheticEventPosting, PointerLocating {
    struct Record: Equatable {
        var time: TimeInterval
        var event: SyntheticEvent
    }

    let clock: VirtualClock
    let origin: Date
    private(set) var records: [Record] = []
    var pointerLocation: CGPoint

    init(clock: VirtualClock, pointer: CGPoint = .zero) {
        self.clock = clock
        origin = clock.now
        pointerLocation = pointer
    }

    func post(_ event: SyntheticEvent) {
        records.append(Record(time: clock.now.timeIntervalSince(origin), event: event))
        if case .mouse(_, let at, _, _, _) = event {
            pointerLocation = at
        }
    }

    var events: [SyntheticEvent] { records.map(\.event) }
    func clear() { records = [] }
}

@MainActor
final class RecordingChimes: TakeOverChimePlaying {
    private(set) var plays: [(chime: TakeOverChime, volume: Float)] = []
    func play(_ chime: TakeOverChime, volume: Float) { plays.append((chime, volume)) }
    func clear() { plays = [] }
}

@MainActor
final class RecordingAnalytics: TakeOverAnalyticsRecording {
    private(set) var events: [TakeOverAnalyticsEvent] = []
    func record(_ event: TakeOverAnalyticsEvent) { events.append(event) }
    func last(_ action: String) -> TakeOverAnalyticsEvent? { events.last { $0.action == action } }
    func answers() -> [String] { events.filter { $0.action == "offer_answered" }.compactMap { $0.properties["answer"]?.stringValue } }
}

@MainActor
final class FakeInputMonitor: UserInputMonitoring {
    private(set) var handler: (@MainActor (UserInputKind, CGPoint) -> Void)?
    private(set) var startCount = 0
    private(set) var stopCount = 0
    func start(handler: @escaping @MainActor (UserInputKind, CGPoint) -> Void) {
        self.handler = handler
        startCount += 1
    }
    func stop() {
        handler = nil
        stopCount += 1
    }
}

@MainActor
final class FakeOverlay: TakeOverOverlaying {
    enum Call: Equatable {
        case show(DriveScreen?, String)
        case status(String)
        case acting(Bool)
        case waiting(Bool)
        case hide(Bool)
    }
    private(set) var calls: [Call] = []
    func show(on screen: DriveScreen?, accent: DriveColor, status: String) { calls.append(.show(screen, status)) }
    func updateStatus(_ status: String) { calls.append(.status(status)) }
    func setActing(_ acting: Bool) { calls.append(.acting(acting)) }
    func setWaitingForUserMouse(_ waiting: Bool) { calls.append(.waiting(waiting)) }
    func hide(animated: Bool) { calls.append(.hide(animated)) }
}

@MainActor
final class FakeScreens: DriveScreenProviding {
    var captures: [DriveScreenCapture]
    var mouseLocation: CGPoint = CGPoint(x: 100, y: 100)
    var primaryScreenHeight: CGFloat? = 1000
    var work: DriveScreen?
    var fallbackScreen: DriveScreen? = DriveScreen(frame: CGRect(x: 0, y: 0, width: 2000, height: 1000), safeAreaTopInset: 37)
    var zoomResult: Result<Data, Error> = .success(Data([1, 2, 3]))
    private(set) var zoomRequests: [CGRect] = []
    private(set) var captureCount = 0
    var requestedTargets: [String?] = []

    init(captures: [DriveScreenCapture]) {
        self.captures = captures
    }

    func captureAllScreens() async -> [DriveScreenCapture] {
        captureCount += 1
        return captures
    }

    func captureZoom(region: CGRect, of capture: DriveScreenCapture) async throws -> Data {
        zoomRequests.append(region)
        return try zoomResult.get()
    }

    func workScreen(targetBundleID: String?) -> DriveScreen? {
        requestedTargets.append(targetBundleID)
        return work
    }
}

@MainActor
final class FakeHost: TakeOverHost {
    var spoken: [String] = []
    var appMessages: [String] = []
    var stopVoiceCount = 0
    var stopSpeechCount = 0
    var clearDrawingCount = 0
    var cancelDrawingCount = 0
    var restoreCount = 0
    var audioPlaybackBeganCount = 0
    var asksBeforeDriving = true
    var adoption: JobDriveAdoption?
    var instructions: [(text: String, capture: DriveScreenCapture)] = []
    var order: [String] = []

    /// Runs as the brain turn. nil finishes the turn at once.
    var turnBody: (@MainActor (FakeHost) async -> Void)?
    /// When true the turn stays open until `finishTurn()`.
    var holdsTurnOpen = false
    private var turnContinuation: CheckedContinuation<Void, Never>?

    func speak(_ line: String) {
        spoken.append(line)
        order.append("speak")
    }
    func stopVoiceOutput() {
        stopVoiceCount += 1
        order.append("stopVoice")
    }
    func stopSpeech() {
        stopSpeechCount += 1
        order.append("stopSpeech")
    }
    func clearScreenDrawingForDrive() { clearDrawingCount += 1 }
    func cancelDrawingAndPointing() {
        cancelDrawingCount += 1
        order.append("cancelDrawing")
    }
    func sendBrainAppMessage(_ text: String) { appMessages.append(text) }
    func runDriveTurn(instruction: String, capture: DriveScreenCapture) async {
        instructions.append((instruction, capture))
        if let turnBody { await turnBody(self) }
        if holdsTurnOpen {
            await withCheckedContinuation { turnContinuation = $0 }
        }
    }
    func finishTurn() {
        turnContinuation?.resume()
        turnContinuation = nil
    }
    func restoreCompanionAfterDrive() {
        restoreCount += 1
        order.append("restore")
    }
    func approvedJobStep(matching goal: String) -> JobDriveAdoption? { adoption }
}

/// A complete controller on fakes. No real input, tap or window is involved.
@MainActor
final class Harness {
    let clock = VirtualClock()
    let poster: RecordingPoster
    let chimes = RecordingChimes()
    let analytics = RecordingAnalytics()
    let monitor = FakeInputMonitor()
    let overlay = FakeOverlay()
    let notch = DriveNotchState()
    let screens: FakeScreens
    let host = FakeHost()
    let actuator: ScreenActuator
    let consent: ConsentCard
    let controller: TakeOverController

    static let capture = DriveScreenCapture(
        displayID: 1, frame: CGRect(x: 0, y: 0, width: 2000, height: 1000), pixelSize: CGSize(width: 1000, height: 500),
        isPrimary: true)
    static let accent = DriveColor(red: 0.2, green: 0.4, blue: 1)

    init(captures: [DriveScreenCapture] = [Harness.capture]) {
        poster = RecordingPoster(clock: clock, pointer: CGPoint(x: 10, y: 10))
        screens = FakeScreens(captures: captures)
        actuator = ScreenActuator(poster: poster, pointer: poster, clock: clock)
        consent = ConsentCard(notch: notch, chimes: chimes, clock: clock)
        let settle = ScreenSettleWaiter(sampling: nil, clock: clock)
        controller = TakeOverController(
            dependencies: TakeOverController.Dependencies(
                clock: clock, screens: screens, actuator: actuator, overlay: overlay, consentCard: consent, chimes: chimes,
                inputMonitor: monitor, settleWaiter: settle, analytics: analytics, accent: { Harness.accent }),
            host: host)
    }

    /// Offers, accepts on the card, and runs until the brain turn begins.
    func startDriving(goal: String = "make a list") async {
        host.holdsTurnOpen = true
        _ = controller.handleTool(name: TakeOverController.offerToolName, arguments: ["goal": .string(goal)])
        notch.answerConsent(accepted: true)
        await clock.advance(by: 0.31)
    }
}
