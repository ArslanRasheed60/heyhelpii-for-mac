import Foundation

/// `kCGEventSourceUserData` (field 42) tag on the app's own synthetic events.
public enum SyntheticEventTag {
    public static let appDefault: Int64 = 0x4F48_4344
}

/// Raw values of the two tap-disabled pseudo events, both of which re-enable the tap.
public enum TapDisabledEventType {
    public static let byTimeout: UInt32 = 0xFFFF_FFFE
    public static let byUserInput: UInt32 = 0xFFFF_FFFF

    public static func contains(_ rawType: UInt32) -> Bool {
        rawType == byTimeout || rawType == byUserInput
    }
}

/// The values a keyDown tap reads from `CGEvent`, so routing stays testable without creating events.
public struct InterruptKeyEvent: Hashable, Sendable {
    public var keyCode: Int64
    public var flags: UInt64
    /// `CGEventField.keyboardEventAutorepeat`, field 8.
    public var autorepeat: Int64
    public var sourceUserData: Int64

    public init(keyCode: Int64, flags: UInt64 = 0, autorepeat: Int64 = 0, sourceUserData: Int64 = 0) {
        self.keyCode = keyCode
        self.flags = flags
        self.autorepeat = autorepeat
        self.sourceUserData = sourceUserData
    }
}

public enum InterruptKeyRoute: Hashable, Sendable {
    case passThrough
    /// Cmd+Shift+4 or 5: async note on main, the event always passes.
    case screenshotShortcut
    /// Left or right with no modifiers: synchronous offer to the deck. Step -1 or +1.
    case arrow(direction: Int)
    /// Synchronous priority chain, whatever the modifiers.
    case escape
}

/// Routing table of the consuming tap's callback.
public struct InterruptKeyPolicy: Hashable, Sendable {
    public var syntheticEventTag: Int64

    public init(syntheticEventTag: Int64 = SyntheticEventTag.appDefault) {
        self.syntheticEventTag = syntheticEventTag
    }

    public func route(_ event: InterruptKeyEvent) -> InterruptKeyRoute {
        guard event.sourceUserData != syntheticEventTag else { return .passThrough }
        let flags = ModifierMask(rawValue: UInt(truncatingIfNeeded: event.flags))
        switch event.keyCode {
        case 21, 23:
            let isScreenshotChord = flags.contains(.command) && flags.contains(.shift)
                && !flags.contains(.option) && !flags.contains(.function) && event.autorepeat == 0
            return isScreenshotChord ? .screenshotShortcut : .passThrough
        case 123, 124: // left, right
            guard flags.isDisjoint(with: [.command, .control, .option, .shift]) else { return .passThrough }
            return .arrow(direction: event.keyCode == 124 ? 1 : -1)
        case 53:
            return .escape
        default:
            return .passThrough
        }
    }
}

/// The synchronous 0.04 s decision. The tap thread blocks while the main thread decides. When the main thread gets to
/// it after the limit the decision is not run at all, so its effects never happen. On timeout the event passes, even if
/// a decision that started in time is still running.
public struct TimedMainDecision: Sendable {
    private final class Box: @unchecked Sendable {
        var value = false
    }

    public typealias Schedule = @Sendable (@escaping @Sendable () -> Void) -> Void

    private let timeout: TimeInterval
    private let now: @Sendable () -> TimeInterval
    private let schedule: Schedule

    /// `schedule` must run its work on the thread that may decide; the real one is `DispatchQueue.main.async`.
    public init(
        timeout: TimeInterval = ShortcutTiming.interruptDecisionTimeout,
        now: @escaping @Sendable () -> TimeInterval = { Date().timeIntervalSinceReferenceDate },
        schedule: @escaping Schedule
    ) {
        self.timeout = timeout
        self.now = now
        self.schedule = schedule
    }

    /// Returns true only if `decision` ran in time, finished in time and said true.
    public func decide(_ decision: @escaping @Sendable () -> Bool) -> Bool {
        let started = now()
        let box = Box()
        let finished = DispatchSemaphore(value: 0)
        let timeout = timeout
        let now = now
        schedule {
            if now() - started <= timeout { box.value = decision() }
            finished.signal()
        }
        guard finished.wait(timeout: .now() + timeout) == .success else { return false }
        return box.value
    }
}

/// When both taps should exist: checked on every permission refresh, not on edges.
public enum ShortcutTapLifecycle {
    public static func shouldRunTaps(accessibilityGranted: Bool, secureCommerceModeActive: Bool) -> Bool {
        accessibilityGranted && !secureCommerceModeActive
    }
}

/// Implemented by whatever owns the job deck. Arrow keys are offered here.
@MainActor
public protocol DeckArrowKeyHandling: AnyObject {
    /// Returns true when the deck took the key; the event is then swallowed.
    func handleArrowKey(direction: Int) -> Bool
}

public enum DeckArrowKeyRule {
    public enum Outcome: Hashable, Sendable {
        case notHandled
        /// Consumed. `turnTo` is nil when the index did not change; the key is still swallowed.
        case handled(turnTo: Int?)
    }

    public static func outcome(
        hasTopArcMetrics: Bool,
        isOpen: Bool,
        isPeekShowing: Bool,
        windowCount: Int,
        currentIndex: Int,
        direction: Int
    ) -> Outcome {
        guard hasTopArcMetrics, isOpen, isPeekShowing, windowCount >= 2 else { return .notHandled }
        let next = min(max(currentIndex + direction, 0), windowCount - 1)
        return .handled(turnTo: next == currentIndex ? nil : next)
    }
}
