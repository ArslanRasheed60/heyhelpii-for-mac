import CoreGraphics
import Foundation

/// The pointer-run bookkeeping that decides when moving the mouse earns a nudge or takes the screen back. Movement
/// alone is tolerated: only a long, large run after Helpii has acted hands back.
public struct MovementTracker: Sendable, Equatable {
    public private(set) var lastUserMoveAt: Date?
    public private(set) var lastUserMovePoint: CGPoint?
    public private(set) var userMoveRunStartedAt: Date?
    public private(set) var userMoveRunDistance: Double = 0
    public private(set) var hasNudgedThisUserMoveRun = false

    public struct Outcome: Sendable, Equatable {
        public var takeBack: Bool
        public var startNudge: Bool
        public init(takeBack: Bool = false, startNudge: Bool = false) {
            self.takeBack = takeBack
            self.startNudge = startNudge
        }
    }

    public init() {}

    public mutating func observeMove(to point: CGPoint, at now: Date, hasHelpiiActed: Bool) -> Outcome {
        var continuesRun = false
        if let lastAt = lastUserMoveAt, let lastPoint = lastUserMovePoint, userMoveRunStartedAt != nil,
            now.timeIntervalSince(lastAt) <= TakeOverConstants.moveRunGap
        {
            continuesRun = true
            userMoveRunDistance += hypot(point.x - lastPoint.x, point.y - lastPoint.y)
        }
        if !continuesRun {
            userMoveRunStartedAt = now
            userMoveRunDistance = 0
            hasNudgedThisUserMoveRun = false
        }
        lastUserMoveAt = now
        lastUserMovePoint = point

        if hasHelpiiActed, let started = userMoveRunStartedAt,
            now.timeIntervalSince(started) >= TakeOverConstants.takeBackRunAge,
            userMoveRunDistance >= TakeOverConstants.takeBackDistance
        {
            return Outcome(takeBack: true)
        }
        if !hasNudgedThisUserMoveRun, userMoveRunDistance >= TakeOverConstants.nudgeDistance {
            hasNudgedThisUserMoveRun = true
            return Outcome(startNudge: true)
        }
        return Outcome()
    }

    /// After a batch: the run the actuator's own movement could have polluted is forgotten, but the time of the last
    /// real move stays so hands-off still sees it.
    public mutating func forgetRunAfterBatch() {
        lastUserMovePoint = nil
        userMoveRunStartedAt = nil
        hasNudgedThisUserMoveRun = false
    }

    public mutating func reset() {
        self = MovementTracker()
    }
}

/// What the global input monitor saw.
public enum UserInputKind: Sendable, Equatable {
    case mouseMoved
    case leftMouseDragged
    case leftMouseDown
    case rightMouseDown
    case keyDown
    /// `isPassive` when the scroll is momentum or a may-begin phase, which never means the user reached for it.
    case scrollWheel(isPassive: Bool)
    case other
}

/// Why a drive was taken back. Raw values are the analytics and log reasons.
public enum TakeBackReason: String, Sendable, Equatable {
    case click
    case mouseMove = "mouse_move"
    case key
    case scroll
    case other
    case escape
    case voice
}

public enum InputRouteDecision: Sendable, Equatable {
    case ignore
    case feedTracker
    case takeBack(TakeBackReason)
}

public func routeUserInput(_ kind: UserInputKind, isDriving: Bool, now: Date, actuatingUntil: Date?, movesIgnoredUntil: Date?) -> InputRouteDecision {
    guard isDriving else { return .ignore }
    if let actuatingUntil, now < actuatingUntil { return .ignore }
    let pastMoveGrace = movesIgnoredUntil.map { now > $0 } ?? true
    switch kind {
    case .leftMouseDown, .rightMouseDown:
        return pastMoveGrace ? .takeBack(.click) : .ignore
    case .mouseMoved, .leftMouseDragged:
        return pastMoveGrace ? .feedTracker : .ignore
    case .keyDown:
        return .takeBack(.key)
    case .scrollWheel(let isPassive):
        return isPassive ? .ignore : .takeBack(.scroll)
    case .other:
        return .takeBack(.other)
    }
}

/// The monitor behind the take-back. The real one is `GlobalUserInputMonitor`. Tests feed `UserInputKind`s directly.
@MainActor
public protocol UserInputMonitoring: AnyObject {
    func start(handler: @escaping @MainActor (UserInputKind, CGPoint) -> Void)
    func stop()
}
