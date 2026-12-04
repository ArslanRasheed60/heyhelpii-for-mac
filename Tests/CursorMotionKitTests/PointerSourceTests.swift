import CoreGraphics
import Foundation
import Testing

@testable import CursorMotionKit

private final class FakePointerSystem: PointerEventSystem {
    var mouseLocation = CGPoint(x: 1, y: 1)
    var pressedMouseButtons = 0
    var isApplicationActive = false
    private(set) var installedMasks: [UInt64] = []
    private(set) var removeCount = 0

    func installMonitors(mask: UInt64) { installedMasks.append(mask) }
    func removeMonitors() { removeCount += 1 }
}

/// `NSEvent.EventType` raw values.
private enum Event {
    static let leftDown: UInt = 1
    static let leftUp: UInt = 2
    static let rightDown: UInt = 3
    static let moved: UInt = 5
    static let leftDragged: UInt = 6
    static let otherDown: UInt = 25
}

@Suite("Pointer event source")
struct PointerEventSourceTests {
    private let scheduler = ManualCursorScheduler()
    private let system = FakePointerSystem()

    private func source() -> PointerEventSource { PointerEventSource(system: system, scheduler: scheduler) }

    /// The moved mask plus left, right and other buttons down and up.
    @Test func masks() {
        #expect(PointerEventMask.moved == 0x20 | 0x40 | 0x80 | 0x800_0000)
        #expect(PointerEventMask.button == 2 | 4 | 8 | 0x10 | 0x200_0000 | 0x400_0000)
        #expect(PointerEventMask.buttonDownEventTypes == [1, 3, 25])
    }

    /// "then installs monitors once".
    @Test func installsOnceOnTheUnion() {
        let source = source()
        let a = source.subscribe(rateHz: 60, includesButtonChanges: false) { _ in }
        let b = source.subscribe(rateHz: 120, includesButtonChanges: false) { _ in }
        #expect(system.installedMasks == [PointerEventMask.moved | PointerEventMask.button])
        a.cancel()
        b.cancel()
    }

    /// "if `now − lastDeliveredAt < minimumInterval − 0.002`, set `heldBackSample`".
    @Test func throttleUsesTheSlack() {
        let source = source()
        var delivered: [HelpiiPointerSample] = []
        let subscription = source.subscribe(rateHz: 50, includesButtonChanges: false) { delivered.append($0) }
        source.globalMonitorReceived(eventTypeRawValue: Event.moved)
        #expect(delivered.count == 1)
        #expect(delivered[0].kind == .moved)
        #expect(delivered[0].timestamp == scheduler.now)

        // 1/50 − 0.002 = 0.018: under it is held, at it delivers.
        scheduler.advance(by: 0.017)
        source.globalMonitorReceived(eventTypeRawValue: Event.moved)
        #expect(delivered.count == 1)
        scheduler.advance(by: 0.0011)
        source.globalMonitorReceived(eventTypeRawValue: Event.leftDragged)
        #expect(delivered.count == 2)
        subscription.cancel()
    }

    @Test func rateFloorIsOneHertz() {
        let source = source()
        var delivered = 0
        let subscription = source.subscribe(rateHz: 0, includesButtonChanges: false) { _ in delivered += 1 }
        source.globalMonitorReceived(eventTypeRawValue: Event.moved)
        scheduler.advance(by: 0.9)
        source.globalMonitorReceived(eventTypeRawValue: Event.moved)
        #expect(delivered == 1)
        scheduler.advance(by: 0.1)
        source.globalMonitorReceived(eventTypeRawValue: Event.moved)
        #expect(delivered == 2)
        subscription.cancel()
    }

    /// "a one-shot timer on common modes fires 0.025 s later" and gives "a fresh sample (current location, buttons, now,
    /// held kind)".
    @Test func restFlushDeliversAFreshSample() {
        let source = source()
        var delivered: [HelpiiPointerSample] = []
        let subscription = source.subscribe(rateHz: 60, includesButtonChanges: false) { delivered.append($0) }
        source.globalMonitorReceived(eventTypeRawValue: Event.moved)
        scheduler.advance(by: 0.005)
        system.mouseLocation = CGPoint(x: 50, y: 60)
        source.globalMonitorReceived(eventTypeRawValue: Event.moved)
        #expect(delivered.count == 1)
        #expect(source.isRestFlushPending)

        system.mouseLocation = CGPoint(x: 70, y: 80)
        system.pressedMouseButtons = 2
        scheduler.advance(by: 0.024)
        #expect(delivered.count == 1)
        scheduler.advance(by: 0.002)
        #expect(delivered.count == 2)
        #expect(delivered[1].location == CGPoint(x: 70, y: 80))
        #expect(delivered[1].pressedMouseButtons == 2)
        #expect(delivered[1].kind == .moved)
        #expect(!source.isRestFlushPending)
        subscription.cancel()
    }

    /// "existing timer is rescheduled".
    @Test func anotherHeldMoveReschedulesTheFlush() {
        let source = source()
        var delivered = 0
        let subscription = source.subscribe(rateHz: 10, includesButtonChanges: false) { _ in delivered += 1 }
        source.globalMonitorReceived(eventTypeRawValue: Event.moved)
        scheduler.advance(by: 0.01)
        source.globalMonitorReceived(eventTypeRawValue: Event.moved)
        scheduler.advance(by: 0.02)
        source.globalMonitorReceived(eventTypeRawValue: Event.moved)
        scheduler.advance(by: 0.02)
        #expect(delivered == 1)
        scheduler.advance(by: 0.006)
        #expect(delivered == 2)
        subscription.cancel()
    }

    /// A delivered move with nothing held parks the timer.
    @Test func aDeliveredMoveCancelsTheFlush() {
        let source = source()
        var delivered = 0
        let subscription = source.subscribe(rateHz: 100, includesButtonChanges: false) { _ in delivered += 1 }
        source.globalMonitorReceived(eventTypeRawValue: Event.moved)
        scheduler.advance(by: 0.001)
        source.globalMonitorReceived(eventTypeRawValue: Event.moved)
        #expect(source.isRestFlushPending)
        scheduler.advance(by: 0.009)
        source.globalMonitorReceived(eventTypeRawValue: Event.moved)
        #expect(!source.isRestFlushPending)
        #expect(delivered == 2)
        scheduler.advance(by: 1)
        #expect(delivered == 2)
        subscription.cancel()
    }

    /// "Button sample: if `includesButtonChanges`, clear the held sample, set `lastDeliveredAt`, deliver."
    @Test func buttonSubscribersHearButtonsAtOnce() {
        let source = source()
        var delivered: [HelpiiPointerSample] = []
        let subscription = source.subscribe(rateHz: 10, includesButtonChanges: true) { delivered.append($0) }
        source.globalMonitorReceived(eventTypeRawValue: Event.moved)
        scheduler.advance(by: 0.01)
        source.globalMonitorReceived(eventTypeRawValue: Event.moved)
        #expect(delivered.count == 1)

        system.pressedMouseButtons = 1
        source.globalMonitorReceived(eventTypeRawValue: Event.leftDown)
        #expect(delivered.count == 2)
        #expect(delivered[1].kind == .buttonChanged)
        #expect(delivered[1].pressedMouseButtons == 1)
        #expect(source.lastDeliveredPressedMouseButtons == 1)
        // The held move was cleared and the delivery reset the clock, so nothing more arrives.
        scheduler.advance(by: 1)
        #expect(delivered.count == 2)
        subscription.cancel()
    }

    /// "Otherwise only note whether a held sample still exists."
    @Test func otherSubscribersIgnoreButtonsButKeepTheirHeldMove() {
        let source = source()
        var delivered: [HelpiiPointerSample] = []
        let subscription = source.subscribe(rateHz: 10, includesButtonChanges: false) { delivered.append($0) }
        source.globalMonitorReceived(eventTypeRawValue: Event.moved)
        source.globalMonitorReceived(eventTypeRawValue: Event.leftDown)
        #expect(delivered.count == 1)
        #expect(!source.isRestFlushPending)

        scheduler.advance(by: 0.01)
        source.globalMonitorReceived(eventTypeRawValue: Event.moved)
        scheduler.advance(by: 0.02)
        source.globalMonitorReceived(eventTypeRawValue: Event.leftUp)
        #expect(source.isRestFlushPending)
        scheduler.advance(by: 0.025)
        #expect(delivered.count == 2)
        #expect(delivered[1].kind == .moved)
        subscription.cancel()
    }

    /// `NSMenuDidBeginTracking` adds and starts the bridge, end subtracts with a floor of zero.
    @Test func menuTrackingCounts() {
        let source = source()
        let subscription = source.subscribe(rateHz: 60, includesButtonChanges: false) { _ in }
        #expect(!source.isTrackingBridgeRunning)
        source.menuDidBeginTracking()
        source.menuDidBeginTracking()
        #expect(source.openMenuTrackingCount == 2)
        #expect(source.isTrackingBridgeRunning)
        source.menuDidEndTracking()
        source.menuDidEndTracking()
        source.menuDidEndTracking()
        #expect(source.openMenuTrackingCount == 0)
        subscription.cancel()
    }

    /// "If `NSApp.isActive` already, start the bridge now."
    @Test func activeAppStartsTheBridgeOnSubscribe() {
        system.isApplicationActive = true
        let source = source()
        let subscription = source.subscribe(rateHz: 60, includesButtonChanges: false) { _ in }
        #expect(source.isTrackingBridgeRunning)
        subscription.cancel()
    }

    @Test func applicationActivationStartsTheBridge() {
        let source = source()
        let subscription = source.subscribe(rateHz: 60, includesButtonChanges: false) { _ in }
        system.isApplicationActive = true
        source.applicationDidBecomeActive()
        #expect(source.isTrackingBridgeRunning)
        subscription.cancel()
    }

    /// "only while subscribers exist".
    @Test func noBridgeWithoutSubscribers() {
        let source = source()
        source.applicationDidBecomeActive()
        source.menuDidBeginTracking()
        #expect(!source.isTrackingBridgeRunning)
    }

    /// Local monitor: after delivering, a button down starts the bridge; a move does not.
    @Test(arguments: [Event.leftDown, Event.rightDown, Event.otherDown])
    func localButtonDownStartsTheBridge(type: UInt) {
        let source = source()
        let subscription = source.subscribe(rateHz: 60, includesButtonChanges: true) { _ in }
        source.localMonitorReceived(eventTypeRawValue: Event.moved)
        #expect(!source.isTrackingBridgeRunning)
        source.localMonitorReceived(eventTypeRawValue: type)
        #expect(source.isTrackingBridgeRunning)
        subscription.cancel()
    }

    /// "a repeating timer at 1/60 s ... Each tick delivers a moved sample if the location changed, and a button sample if
    /// `pressedMouseButtons != lastDeliveredPressedMouseButtons`."
    @Test func bridgeTicks() {
        system.isApplicationActive = true
        let source = source()
        var delivered: [HelpiiPointerSample] = []
        let subscription = source.subscribe(rateHz: 60, includesButtonChanges: true) { delivered.append($0) }
        #expect(scheduler.pendingDelays.count == 1)
        #expect(close(scheduler.pendingDelays[0], 1.0 / 60))

        scheduler.advance(by: 1.0 / 60)
        #expect(delivered.isEmpty)

        system.mouseLocation = CGPoint(x: 9, y: 9)
        scheduler.advance(by: 1.0 / 60)
        #expect(delivered.map(\.kind) == [.moved])

        system.pressedMouseButtons = 4
        scheduler.advance(by: 1.0 / 60)
        #expect(delivered.map(\.kind) == [.moved, .buttonChanged])
        #expect(source.lastDeliveredPressedMouseButtons == 4)

        scheduler.advance(by: 1.0 / 60)
        #expect(delivered.count == 2)
        subscription.cancel()
    }

    /// "It stops itself when no button is pressed, no menu is tracking and the app is not active."
    @Test(arguments: [(buttons: 1, menus: 0, active: false), (0, 1, false), (0, 0, true)])
    func bridgeKeepsRunning(buttons: Int, menus: Int, active: Bool) {
        let source = source()
        let subscription = source.subscribe(rateHz: 60, includesButtonChanges: false) { _ in }
        source.menuDidBeginTracking()
        if menus == 0 { source.menuDidEndTracking() }
        system.pressedMouseButtons = buttons
        system.isApplicationActive = active
        scheduler.advance(by: 1.0 / 60)
        #expect(source.isTrackingBridgeRunning)
        subscription.cancel()
    }

    @Test func bridgeStopsItself() {
        let source = source()
        let subscription = source.subscribe(rateHz: 60, includesButtonChanges: false) { _ in }
        source.menuDidBeginTracking()
        source.menuDidEndTracking()
        #expect(source.isTrackingBridgeRunning)
        scheduler.advance(by: 1.0 / 60)
        #expect(!source.isTrackingBridgeRunning)
        #expect(scheduler.pendingTaskCount == 0)
        subscription.cancel()
    }

    /// "when the dictionary empties, monitors, observers and timers are removed and counters reset".
    @Test func teardown() {
        system.isApplicationActive = true
        let source = source()
        let a = source.subscribe(rateHz: 60, includesButtonChanges: false) { _ in }
        let b = source.subscribe(rateHz: 60, includesButtonChanges: false) { _ in }
        source.menuDidBeginTracking()
        source.globalMonitorReceived(eventTypeRawValue: Event.moved)
        source.globalMonitorReceived(eventTypeRawValue: Event.moved)
        a.cancel()
        #expect(system.removeCount == 0)
        b.cancel()
        #expect(system.removeCount == 1)
        #expect(source.subscriberCount == 0)
        #expect(source.openMenuTrackingCount == 0)
        #expect(source.lastDeliveredPressedMouseButtons == 0)
        #expect(!source.isTrackingBridgeRunning)
        #expect(!source.isRestFlushPending)
        #expect(scheduler.pendingTaskCount == 0)
    }

    @Test func reinstallsAfterTeardown() {
        let source = source()
        source.subscribe(rateHz: 60, includesButtonChanges: false) { _ in }.cancel()
        let again = source.subscribe(rateHz: 60, includesButtonChanges: false) { _ in }
        #expect(system.installedMasks.count == 2)
        again.cancel()
    }

    /// Each subscriber has its own clock.
    @Test func subscribersThrottleIndependently() {
        let source = source()
        var fast = 0
        var slow = 0
        let a = source.subscribe(rateHz: 120, includesButtonChanges: false) { _ in fast += 1 }
        let b = source.subscribe(rateHz: 10, includesButtonChanges: false) { _ in slow += 1 }
        source.globalMonitorReceived(eventTypeRawValue: Event.moved)
        scheduler.advance(by: 0.01)
        source.globalMonitorReceived(eventTypeRawValue: Event.moved)
        #expect(fast == 2)
        #expect(slow == 1)
        scheduler.advance(by: 0.025)
        #expect(fast == 2)
        #expect(slow == 2)
        a.cancel()
        b.cancel()
    }
}

@Suite("Pointer evaluation driver")
struct PointerEvaluationDriverTests {
    private let scheduler = ManualCursorScheduler()
    private let system = FakePointerSystem()

    private func make(rate: Double = 60, slow: Double = 1, evaluation: @escaping () -> Void)
        -> HelpiiPointerEvaluationDriver
    {
        HelpiiPointerEvaluationDriver(
            source: PointerEventSource(system: system, scheduler: scheduler), scheduler: scheduler,
            maximumPointerRateHz: rate, slowCheckIntervalSeconds: slow, evaluation: evaluation)
    }

    /// Slow-check timer with tolerance `interval / 2`, and an evaluation requested at start.
    @Test func startRequestsAndRunsSlowChecks() {
        var count = 0
        let driver = make { count += 1 }
        driver.start()
        #expect(scheduler.pendingTolerances.contains(0.5))
        scheduler.advance(by: 0)
        #expect(count == 1)
        #expect(driver.lastEvaluationTime == scheduler.now)
        scheduler.advance(by: 1)
        #expect(count == 2)
        driver.stop()
    }

    /// Requests coalesce and keep to the maximum rate.
    @Test func requestsCoalesce() {
        var count = 0
        let driver = make(rate: 10, slow: 100) { count += 1 }
        driver.start()
        scheduler.advance(by: 0)
        #expect(count == 1)
        driver.requestEvaluation()
        driver.requestEvaluation()
        #expect(driver.isEvaluationScheduled)
        scheduler.advance(by: 0.09)
        #expect(count == 1)
        scheduler.advance(by: 0.011)
        #expect(count == 2)
        #expect(!driver.isEvaluationScheduled)
        driver.stop()
    }

    /// "`setDeadline(t)` replaces a one-shot timer at `max(0, t − now)` with tolerance 0.01."
    @Test func deadline() {
        var count = 0
        let driver = make(slow: 100) { count += 1 }
        driver.start()
        scheduler.advance(by: 0)
        driver.setDeadline(scheduler.now + 0.5)
        #expect(scheduler.pendingTolerances.contains(0.01))
        driver.setDeadline(scheduler.now + 0.25)
        scheduler.advance(by: 0.25)
        #expect(count == 2)
        #expect(driver.scheduledDeadline == nil)
        scheduler.advance(by: 1)
        #expect(count == 2)

        driver.setDeadline(scheduler.now - 5)
        scheduler.advance(by: 0)
        #expect(count == 3)
        driver.stop()
    }

    @Test func stopCancelsEverything() {
        var count = 0
        let driver = make { count += 1 }
        driver.start()
        driver.setDeadline(scheduler.now + 1)
        driver.stop()
        #expect(!driver.isRunning)
        #expect(scheduler.pendingTaskCount == 0)
        scheduler.advance(by: 5)
        #expect(count == 0)
    }

    /// Pointer movement triggers evaluations through the source, without button changes.
    @Test func pointerMovesTriggerEvaluations() {
        var count = 0
        let source = PointerEventSource(system: system, scheduler: scheduler)
        let driver = HelpiiPointerEvaluationDriver(
            source: source, scheduler: scheduler, maximumPointerRateHz: 60, slowCheckIntervalSeconds: 100
        ) { count += 1 }
        driver.start()
        scheduler.advance(by: 0.1)
        #expect(count == 1)
        source.globalMonitorReceived(eventTypeRawValue: Event.moved)
        scheduler.advance(by: 0.001)
        #expect(count == 2)
        source.globalMonitorReceived(eventTypeRawValue: Event.leftDown)
        scheduler.advance(by: 0.1)
        #expect(count == 2)
        driver.stop()
    }
}

@Suite("Run loop scheduler")
struct RunLoopSchedulerTests {
    @MainActor @Test func oneShotFiresAndCancelStops() {
        let scheduler = RunLoopCursorScheduler(runLoop: .main)
        var fired = 0
        var cancelled = 0
        scheduler.after(0.01) { fired += 1 }
        let task = scheduler.after(0.01) { cancelled += 1 }
        task.cancel()
        let deadline = Date().addingTimeInterval(2)
        while fired == 0, Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        #expect(fired == 1)
        #expect(cancelled == 0)
        #expect(scheduler.now > 0)
    }
}

@Suite("Manual scheduler")
struct ManualSchedulerTests {
    @Test func runsInOrderAtTheirTimes() {
        let scheduler = ManualCursorScheduler(now: 10)
        var log: [(String, Double)] = []
        scheduler.after(0.2) { log.append(("b", scheduler.now)) }
        scheduler.after(0.1) { log.append(("a", scheduler.now)) }
        let repeating = scheduler.every(0.15) { log.append(("r", scheduler.now)) }
        scheduler.advance(by: 0.31)
        repeating.cancel()
        #expect(log.map(\.0) == ["a", "r", "b", "r"])
        #expect(close(log[1].1, 10.15))
        #expect(close(scheduler.now, 10.31))
        #expect(scheduler.pendingTaskCount == 0)
    }

    @Test func tasksScheduledWhileRunningRunInTheSameAdvance() {
        let scheduler = ManualCursorScheduler()
        var fired = false
        scheduler.after(0.1) { scheduler.after(0.1) { fired = true } }
        scheduler.advance(by: 0.25)
        #expect(fired)
    }
}
