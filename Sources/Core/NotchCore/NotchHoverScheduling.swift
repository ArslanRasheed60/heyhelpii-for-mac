import CoreGraphics
import Foundation

/// Pure parts of the hover detection.
public enum NotchHoverGeometry {
    public static let dwell: TimeInterval = 0.45
    public static let exitGrace: TimeInterval = 0.35
    /// An open notch the pointer has stayed off for this long closes by itself.
    public static let awayClose: TimeInterval = 3
    public static let hysteresis: CGFloat = 24
    public static let topExtra: CGFloat = 4

    /// The 4 extends above the rect's top; the intersection clips it at the screen edge.
    public static func hitRect(
        lastAppliedFrame: CGRect,
        sticky: CGRect?,
        suppress: Bool,
        hoverHere: Bool,
        screenFrame: CGRect
    ) -> CGRect {
        var r = lastAppliedFrame
        if !suppress, let sticky { r = sticky.union(lastAppliedFrame) }
        let e = !suppress && hoverHere ? hysteresis : 0
        let candidate = CGRect(x: r.minX - e, y: r.minY - e, width: r.width + 2 * e, height: r.height + topExtra + e)
        return candidate.intersection(screenFrame)
    }

    /// Inclusive on all edges and false for a null rect.
    public static func hitRectContains(_ rect: CGRect, point: CGPoint) -> Bool {
        guard !rect.isNull else { return false }
        return point.x >= rect.minX && point.x <= rect.maxX && point.y >= rect.minY && point.y <= rect.maxY
    }
}

/// Hover state of the window manager.
public struct NotchHoverTracker: Equatable, Sendable {
    public static let fullscreenHostProbeInterval: TimeInterval = 0.75
    public static let envelopeDriftProbeInterval: TimeInterval = 1.0

    public var stickyHoverHitRect: CGRect?
    public var hoverDwellPendingDisplayIdentifier: NotchDisplayIdentifier?
    public var hoverDwellStartedAt: Date?
    public var hoverExitStartedAt: Date?
    /// When the pointer was first seen off the open notch. Nil while it is on the notch or nothing is open.
    public var pointerAwayFromOpenNotchSince: Date?
    /// The pointer has been on the open notch since it opened. Only then does leaving it start the close: a notch opened
    /// from the keyboard or by finished work waits for the pointer, or an outside click.
    public var pointerWasOnOpenNotch = false
    /// A `NotchHoverDwellState` is published, so a clear has something to do.
    public var isHoverDwellPublished = false
    public var lastHoverTickFoundPointerOverNotch = false
    public var lastObservedFullscreenHostProbeSample: NotchDisplayIdentifier??
    public var nextFullscreenHostProbeDeadline = Date.distantPast
    public var nextEnvelopeDriftProbeDeadline = Date.distantPast

    public init() {}

    /// Earliest of the dwell end, the collapse suppression end, the exit grace end and the pointer-away close.
    public func nextDeadline(hovered: Bool, collapseSuppressedUntil: Date, now: Date) -> Date? {
        var deadlines: [Date] = []
        if let pointerAwayFromOpenNotchSince {
            deadlines.append(pointerAwayFromOpenNotchSince.addingTimeInterval(NotchHoverGeometry.awayClose))
        }
        if let hoverDwellStartedAt {
            deadlines.append(hoverDwellStartedAt.addingTimeInterval(NotchHoverGeometry.dwell))
        }
        if hovered, collapseSuppressedUntil > now {
            deadlines.append(collapseSuppressedUntil)
        }
        if hovered, let hoverExitStartedAt {
            deadlines.append(hoverExitStartedAt.addingTimeInterval(NotchHoverGeometry.exitGrace))
        }
        return deadlines.min()
    }

    public func housekeepingInterval(
        pressedMouseButtons: Int,
        textInputOpenedByFileDrag: Bool,
        isFileDropTargetingNotch: Bool,
        suppress: Bool,
        hovered: Bool,
        isTextInputActive: Bool,
        responseInProgress: Bool,
        overlayEngaged: Bool
    ) -> TimeInterval {
        if pressedMouseButtons != 0 || textInputOpenedByFileDrag || isFileDropTargetingNotch { return 0.05 }
        if suppress, !lastHoverTickFoundPointerOverNotch { return 0.05 }
        if hovered || isTextInputActive || responseInProgress || overlayEngaged { return 0.15 }
        return 1.0
    }
}

/// Not a fixed poll: the host owns the real timers and asks this what to arm. Coalesced `requestTick` goes through
/// `requestTick()` and `runTick()`.
public struct NotchHoverTickScheduler: Equatable, Sendable {
    public static let pointerSubscriptionRate = 20.0
    public static let trailingTickDelay: TimeInterval = 0.2
    public static let deadlineSlack: TimeInterval = 0.002
    public static let housekeepingToleranceFactor = 0.1

    /// What the host's timers should now look like after a tick.
    public struct Plan: Equatable, Sendable {
        /// Non-nil when the repeating housekeeping timer must be replaced by one with this interval.
        public var newHousekeepingInterval: TimeInterval?
        public var housekeepingTolerance: TimeInterval?
        public var deadlineChange: DeadlineChange

        public enum DeadlineChange: Equatable, Sendable {
            case keep
            case cancel
            /// One-shot after this delay, which clears itself and runs a tick.
            case schedule(after: TimeInterval)
        }
    }

    public private(set) var isRunning = false
    public private(set) var housekeepingTimerInterval: TimeInterval?
    public private(set) var scheduledDeadline: Date?
    public private(set) var isRequestedTickPending = false

    public init() {}

    public static var pointerMinimumInterval: TimeInterval { 1 / max(1, pointerSubscriptionRate) }

    public mutating func start() {
        isRunning = true
    }

    public mutating func stop() {
        isRunning = false
        housekeepingTimerInterval = nil
        scheduledDeadline = nil
        isRequestedTickPending = false
    }

    /// True when the host must `DispatchQueue.main.async` one tick.
    public mutating func requestTick() -> Bool {
        guard isRunning, !isRequestedTickPending else { return false }
        isRequestedTickPending = true
        return true
    }

    /// The async hop landed. True when the tick should run.
    public mutating func requestedTickDelivered() -> Bool {
        isRequestedTickPending = false
        return isRunning
    }

    /// Fire date for the trailing tick after a pointer event: guarantees one tick after motion stops.
    public func trailingTickFireDate(pointerEventAt now: Date) -> Date {
        now.addingTimeInterval(Self.trailingTickDelay)
    }

    /// After every tick.
    public mutating func reschedule(housekeepingInterval: TimeInterval, nextDeadline: Date?, now: Date) -> Plan {
        var newInterval: TimeInterval?
        var tolerance: TimeInterval?
        if housekeepingTimerInterval != housekeepingInterval {
            housekeepingTimerInterval = housekeepingInterval
            newInterval = housekeepingInterval
            tolerance = housekeepingInterval * Self.housekeepingToleranceFactor
        }

        let future = nextDeadline.flatMap { $0 > now ? $0 : nil }
        var change = Plan.DeadlineChange.keep
        if future != scheduledDeadline {
            scheduledDeadline = future
            if let future {
                change = .schedule(after: future.timeIntervalSince(now) + Self.deadlineSlack)
            } else {
                change = .cancel
            }
        }
        return Plan(newHousekeepingInterval: newInterval, housekeepingTolerance: tolerance, deadlineChange: change)
    }

    /// The deadline one-shot fired and cleared itself.
    public mutating func deadlineFired() {
        scheduledDeadline = nil
    }
}
