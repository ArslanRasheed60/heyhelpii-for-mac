import Foundation

public struct ModifierDoubleTapDetector: Hashable, Sendable {
    private var pendingPressStartTime: TimeInterval?
    private var pendingPressActivitySnapshot: ModifierTapActivitySnapshot?
    private var pendingPressReachedFullSet = false
    private var firstCompletedTapReleaseTime: TimeInterval?

    public init() {}

    /// Returns true on the release that completes a double tap.
    public mutating func process(
        current: ModifierMask,
        previous: ModifierMask,
        target: ModifierMask,
        now: TimeInterval,
        activity: ModifierTapActivitySnapshot
    ) -> Bool {
        guard !target.isEmpty else { return false }
        guard target.isSuperset(of: current) else {
            reset()
            return false
        }
        if !current.isEmpty {
            if previous.isEmpty {
                pendingPressStartTime = now
                pendingPressActivitySnapshot = activity
                pendingPressReachedFullSet = current == target
            } else if current == target {
                pendingPressReachedFullSet = true
            }
            return false
        }

        guard let start = pendingPressStartTime else { return false }
        let snapshot = pendingPressActivitySnapshot
        let reachedFullSet = pendingPressReachedFullSet
        pendingPressStartTime = nil
        pendingPressActivitySnapshot = nil
        pendingPressReachedFullSet = false

        if let snapshot, snapshot != activity {
            firstCompletedTapReleaseTime = nil
        } else if !reachedFullSet || now - start > ShortcutTiming.tapMaximumHold {
            firstCompletedTapReleaseTime = nil
        } else if let first = firstCompletedTapReleaseTime, start - first <= ShortcutTiming.tapMaximumGap {
            firstCompletedTapReleaseTime = nil
            return true
        } else {
            firstCompletedTapReleaseTime = now
        }
        return false
    }

    public mutating func reset() {
        pendingPressStartTime = nil
        pendingPressActivitySnapshot = nil
        pendingPressReachedFullSet = false
        firstCompletedTapReleaseTime = nil
    }
}

/// The Control tap counter.
///
/// `pendingControlDoubleTapTextTriggerWorkItem` is not modeled.
public struct ControlTapCounter: Hashable, Sendable {
    public enum Result: Hashable, Sendable {
        case none, secondTap, thirdTap
    }

    private var pendingPressStartTime: TimeInterval?
    private var pendingPressActivitySnapshot: ModifierTapActivitySnapshot?
    public private(set) var completedTapReleaseTimes: [TimeInterval] = []

    public init() {}

    public mutating func process(
        flags: ModifierMask,
        previous: ModifierMask,
        now: TimeInterval,
        activity: ModifierTapActivitySnapshot
    ) -> Result {
        if flags == .control, previous.isEmpty {
            pendingPressStartTime = now
            pendingPressActivitySnapshot = activity
            return .none
        }
        if flags.isEmpty, previous == .control, let start = pendingPressStartTime {
            let snapshot = pendingPressActivitySnapshot
            pendingPressStartTime = nil
            pendingPressActivitySnapshot = nil
            if let snapshot, snapshot != activity {
                reset()
                return .none
            }
            if now - start > ShortcutTiming.tapMaximumHold {
                reset()
                return .none
            }
            return record(start: start, release: now)
        }
        // Control with something still down, or empty after another chord, leaves the count alone.
        if flags != .control, !flags.isEmpty { reset() }
        return .none
    }

    private mutating func record(start: TimeInterval, release: TimeInterval) -> Result {
        if let last = completedTapReleaseTimes.last, start - last > ShortcutTiming.tapMaximumGap {
            completedTapReleaseTimes.removeAll()
        }
        completedTapReleaseTimes.append(release)
        if completedTapReleaseTimes.count >= 3 {
            completedTapReleaseTimes.removeAll()
            return .thirdTap
        }
        return completedTapReleaseTimes.count == 2 ? .secondTap : .none
    }

    public mutating func reset() {
        pendingPressStartTime = nil
        pendingPressActivitySnapshot = nil
        completedTapReleaseTimes.removeAll()
    }
}
