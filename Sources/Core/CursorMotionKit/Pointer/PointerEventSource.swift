import CoreGraphics
import Foundation

/// One pointer update. `timestamp` is the scheduler's clock. motion "Types and fields"
public struct HelpiiPointerSample: Sendable, Equatable {
    public enum Kind: Sendable, Equatable {
        case moved
        case buttonChanged
    }

    public var location: CGPoint
    public var kind: Kind
    public var pressedMouseButtons: Int
    public var timestamp: Double

    public init(location: CGPoint, kind: Kind, pressedMouseButtons: Int, timestamp: Double) {
        self.location = location
        self.kind = kind
        self.pressedMouseButtons = pressedMouseButtons
        self.timestamp = timestamp
    }
}

/// Which events the source listens for. Raw `NSEvent` values so the package stays free of AppKit.
public enum PointerEventMask {
    /// `mouseMoved`, `leftMouseDragged`, `rightMouseDragged`, `otherMouseDragged`
    public static let moved: UInt64 = 0x20 | 0x40 | 0x80 | 0x800_0000
    /// Left, right and other button down and up.
    public static let button: UInt64 = 0x2 | 0x4 | 0x8 | 0x10 | 0x200_0000 | 0x400_0000
    public static let all = moved | button

    /// `leftMouseDown`, `rightMouseDown`, `otherMouseDown`. The local monitor starts the bridge on these.
    public static let buttonDownEventTypes: Set<UInt> = [1, 3, 25]

    static func isButtonEvent(typeRawValue: UInt) -> Bool {
        typeRawValue < 64 && button & (UInt64(1) << UInt64(typeRawValue)) != 0
    }
}

/// The app-side of the pointer source. The host installs the real `NSEvent` monitors and notification observers,
/// forwarding them to the `PointerEventSource` methods, and reads the live values.
public protocol PointerEventSystem: AnyObject {
    var mouseLocation: CGPoint { get }
    var pressedMouseButtons: Int { get }
    var isApplicationActive: Bool { get }
    /// Global and local monitors on `mask`, plus observers for menu tracking and app activation.
    func installMonitors(mask: UInt64)
    func removeMonitors()
}

/// Fan-out of pointer events with per-subscriber throttle, rest flush and a bridge for nested tracking loops.
public final class PointerEventSource {
    public final class Subscription {
        fileprivate var cancelAction: (() -> Void)?

        public func cancel() {
            cancelAction?()
            cancelAction = nil
        }
    }

    private struct Subscriber {
        var minimumInterval: Double
        var includesButtonChanges: Bool
        var handler: (HelpiiPointerSample) -> Void
        var lastDeliveredAt = 0.0
        var heldBackSample: HelpiiPointerSample?
    }

    private let system: any PointerEventSystem
    private let scheduler: any CursorScheduling
    private var subscribers: [UUID: Subscriber] = [:]
    private var areMonitorsInstalled = false
    private var restFlushTimer: (any CursorScheduledTask)?
    private var trackingLoopBridgeTimer: (any CursorScheduledTask)?
    private var trackingLoopBridgeLastLocation: CGPoint?
    public private(set) var openMenuTrackingCount = 0
    public private(set) var lastDeliveredPressedMouseButtons = 0

    public init(system: any PointerEventSystem, scheduler: any CursorScheduling) {
        self.system = system
        self.scheduler = scheduler
    }

    public var isTrackingBridgeRunning: Bool { trackingLoopBridgeTimer != nil }
    public var isRestFlushPending: Bool { restFlushTimer != nil }
    public var subscriberCount: Int { subscribers.count }

    public func subscribe(
        rateHz: Double, includesButtonChanges: Bool, handler: @escaping (HelpiiPointerSample) -> Void
    ) -> Subscription {
        let id = UUID()
        subscribers[id] = Subscriber(
            minimumInterval: 1 / max(1, rateHz), includesButtonChanges: includesButtonChanges, handler: handler)
        installMonitorsOnce()
        let subscription = Subscription()
        subscription.cancelAction = { [weak self] in self?.remove(id) }
        return subscription
    }

    private func installMonitorsOnce() {
        guard !areMonitorsInstalled else { return }
        areMonitorsInstalled = true
        system.installMonitors(mask: PointerEventMask.all)
        if system.isApplicationActive { startTrackingBridge() }
    }

    private func remove(_ id: UUID) {
        subscribers[id] = nil
        guard subscribers.isEmpty else { return }
        system.removeMonitors()
        areMonitorsInstalled = false
        restFlushTimer?.cancel()
        restFlushTimer = nil
        stopTrackingBridge()
        openMenuTrackingCount = 0
        lastDeliveredPressedMouseButtons = 0
    }

    // MARK: Inputs from the host's monitors

    public func globalMonitorReceived(eventTypeRawValue: UInt) {
        deliver(isButton: PointerEventMask.isButtonEvent(typeRawValue: eventTypeRawValue))
    }

    /// The local monitor delivers, and on a button down starts the bridge, because a nested tracking loop may swallow
    /// later events. The host's monitor returns the event unchanged.
    public func localMonitorReceived(eventTypeRawValue: UInt) {
        deliver(isButton: PointerEventMask.isButtonEvent(typeRawValue: eventTypeRawValue))
        if PointerEventMask.buttonDownEventTypes.contains(eventTypeRawValue) { startTrackingBridge() }
    }

    public func menuDidBeginTracking() {
        openMenuTrackingCount += 1
        startTrackingBridge()
    }

    public func menuDidEndTracking() {
        openMenuTrackingCount = max(0, openMenuTrackingCount - 1)
    }

    public func applicationDidBecomeActive() {
        startTrackingBridge()
    }

    // MARK: Fan-out

    private func currentSample(kind: HelpiiPointerSample.Kind) -> HelpiiPointerSample {
        HelpiiPointerSample(
            location: system.mouseLocation, kind: kind, pressedMouseButtons: system.pressedMouseButtons,
            timestamp: scheduler.now)
    }

    private func deliver(isButton: Bool) {
        let sample = currentSample(kind: isButton ? .buttonChanged : .moved)
        if isButton { lastDeliveredPressedMouseButtons = sample.pressedMouseButtons }
        var needsFlush = false
        for id in subscribers.keys {
            guard var subscriber = subscribers[id] else { continue }
            if isButton {
                if subscriber.includesButtonChanges {
                    subscriber.heldBackSample = nil
                    subscriber.lastDeliveredAt = sample.timestamp
                    subscribers[id] = subscriber
                    subscriber.handler(sample)
                } else if subscriber.heldBackSample != nil {
                    needsFlush = true
                }
            } else if sample.timestamp - subscriber.lastDeliveredAt
                < subscriber.minimumInterval - CursorConstants.throttleSlack
            {
                subscriber.heldBackSample = sample
                subscribers[id] = subscriber
                needsFlush = true
            } else {
                subscriber.heldBackSample = nil
                subscriber.lastDeliveredAt = sample.timestamp
                subscribers[id] = subscriber
                subscriber.handler(sample)
            }
        }
        updateRestFlush(needed: needsFlush)
    }

    /// One flush fires 0.025 s after the last held move; with nothing held the timer is parked.
    private func updateRestFlush(needed: Bool) {
        restFlushTimer?.cancel()
        restFlushTimer = nil
        guard needed else { return }
        restFlushTimer = scheduler.after(CursorConstants.restFlushDelay) { [weak self] in
            self?.flushHeldSamples()
        }
    }

    /// Every subscriber with a held sample gets a fresh one with the held kind.
    private func flushHeldSamples() {
        restFlushTimer = nil
        let now = scheduler.now
        for id in subscribers.keys {
            guard var subscriber = subscribers[id], let held = subscriber.heldBackSample else { continue }
            subscriber.heldBackSample = nil
            subscriber.lastDeliveredAt = now
            subscribers[id] = subscriber
            subscriber.handler(
                HelpiiPointerSample(
                    location: system.mouseLocation, kind: held.kind, pressedMouseButtons: system.pressedMouseButtons,
                    timestamp: now))
        }
    }

    // MARK: Tracking-loop bridge

    /// A repeating 1/60 s timer, only while subscribers exist.
    private func startTrackingBridge() {
        guard trackingLoopBridgeTimer == nil, !subscribers.isEmpty else { return }
        trackingLoopBridgeLastLocation = system.mouseLocation
        trackingLoopBridgeTimer = scheduler.every(CursorConstants.trackingBridgeInterval) { [weak self] in
            self?.trackingBridgeTick()
        }
    }

    private func stopTrackingBridge() {
        trackingLoopBridgeTimer?.cancel()
        trackingLoopBridgeTimer = nil
    }

    private func trackingBridgeTick() {
        let location = system.mouseLocation
        if location != trackingLoopBridgeLastLocation {
            trackingLoopBridgeLastLocation = location
            deliver(isButton: false)
        }
        let pressed = system.pressedMouseButtons
        if pressed != lastDeliveredPressedMouseButtons { deliver(isButton: true) }
        if pressed == 0, openMenuTrackingCount == 0, !system.isApplicationActive { stopTrackingBridge() }
    }
}

/// Runs an evaluation closure on pointer movement, on a slow timer and at deadlines, coalesced to a maximum rate. The
/// cursor itself subscribes to the source directly.
public final class HelpiiPointerEvaluationDriver {
    private let source: PointerEventSource
    private let scheduler: any CursorScheduling
    private let maximumPointerRateHz: Double
    private let slowCheckIntervalSeconds: Double
    private let evaluation: () -> Void
    private var pointerSubscription: PointerEventSource.Subscription?
    private var slowCheckTimer: (any CursorScheduledTask)?
    private var deadlineTimer: (any CursorScheduledTask)?
    private var scheduledEvaluation: (any CursorScheduledTask)?
    public private(set) var scheduledDeadline: Double?
    public private(set) var isEvaluationScheduled = false
    public private(set) var lastEvaluationTime = 0.0
    public private(set) var isRunning = false

    public init(
        source: PointerEventSource, scheduler: any CursorScheduling, maximumPointerRateHz: Double,
        slowCheckIntervalSeconds: Double, evaluation: @escaping () -> Void
    ) {
        self.source = source
        self.scheduler = scheduler
        self.maximumPointerRateHz = maximumPointerRateHz
        self.slowCheckIntervalSeconds = slowCheckIntervalSeconds
        self.evaluation = evaluation
    }

    public func start() {
        guard !isRunning else { return }
        isRunning = true
        pointerSubscription = source.subscribe(rateHz: maximumPointerRateHz, includesButtonChanges: false) {
            [weak self] _ in
            self?.requestEvaluation()
        }
        slowCheckTimer = scheduler.every(slowCheckIntervalSeconds, tolerance: slowCheckIntervalSeconds / 2) {
            [weak self] in
            self?.runEvaluation()
        }
        requestEvaluation()
    }

    public func stop() {
        isRunning = false
        pointerSubscription?.cancel()
        pointerSubscription = nil
        slowCheckTimer?.cancel()
        slowCheckTimer = nil
        deadlineTimer?.cancel()
        deadlineTimer = nil
        scheduledDeadline = nil
        scheduledEvaluation?.cancel()
        scheduledEvaluation = nil
        isEvaluationScheduled = false
    }

    /// At most one pending request, delayed to keep to the maximum rate.
    public func requestEvaluation() {
        guard isRunning, !isEvaluationScheduled else { return }
        isEvaluationScheduled = true
        let delay = max(0, lastEvaluationTime + 1 / maximumPointerRateHz - scheduler.now)
        scheduledEvaluation = scheduler.after(delay) { [weak self] in
            self?.isEvaluationScheduled = false
            self?.runEvaluation()
        }
    }

    public func setDeadline(_ deadline: Double?) {
        guard deadline != scheduledDeadline else { return }
        deadlineTimer?.cancel()
        deadlineTimer = nil
        scheduledDeadline = deadline
        guard isRunning, let deadline else { return }
        deadlineTimer = scheduler.after(
            max(0, deadline - scheduler.now), tolerance: CursorConstants.evaluationDeadlineTolerance
        ) { [weak self] in
            self?.scheduledDeadline = nil
            self?.deadlineTimer = nil
            self?.runEvaluation()
        }
    }

    private func runEvaluation() {
        guard isRunning else { return }
        lastEvaluationTime = scheduler.now
        evaluation()
    }
}
