import CoreGraphics
import Foundation

/// Clock, randomness and sleeping for portrait views, injected so tests stay deterministic.
public struct PortraitDependencies: Sendable {
    public var now: @Sendable () -> Double
    public var random: @Sendable (ClosedRange<Double>) -> Double
    public var sleep: @Sendable (Double) async throws -> Void

    public init(
        now: @escaping @Sendable () -> Double,
        random: @escaping @Sendable (ClosedRange<Double>) -> Double,
        sleep: @escaping @Sendable (Double) async throws -> Void
    ) {
        self.now = now
        self.random = random
        self.sleep = sleep
    }
}

/// Reaction requested by id, delivered once when the view is active.
public struct HelpiiPortraitReactionDelivery: Sendable, Equatable {
    /// How long a request waits for the view to become active.
    public static let pendingLifetime: Double = 2

    public private(set) var lastReactionID: Int
    public private(set) var pending: (reaction: HelpiiPortraitReaction, expiresAt: Double)?

    public init(lastReactionID: Int = 0) {
        self.lastReactionID = lastReactionID
    }

    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.lastReactionID == rhs.lastReactionID
            && lhs.pending?.reaction == rhs.pending?.reaction
            && lhs.pending?.expiresAt == rhs.pending?.expiresAt
    }

    public mutating func update(reactionID: Int, reaction: HelpiiPortraitReaction, motionEnabled: Bool, now: Double) {
        guard reactionID != lastReactionID else { return }
        lastReactionID = reactionID
        pending = motionEnabled ? (reaction, now + Self.pendingLifetime) : nil
    }

    /// Drops the request when motion is off or it expired. Otherwise returns it once the view is active.
    public mutating func take(isActive: Bool, motionEnabled: Bool, now: Double) -> HelpiiPortraitReaction? {
        guard let current = pending else { return nil }
        if !motionEnabled || current.expiresAt <= now {
            pending = nil
            return nil
        }
        guard isActive else { return nil }
        pending = nil
        return current.reaction
    }
}

public enum PortraitInteraction {
    /// Double click giggles, a click low on a non-face framing waves, anything else boops.
    public static func reaction(clickCount: Int, framing: HelpiiPortraitFraming, rigY: CGFloat) -> HelpiiPortraitReaction {
        if clickCount >= 2 { return .giggle }
        if framing != .faceOnly, rigY >= bodyClickThreshold { return .wave }
        return .boop
    }

    static let bodyClickThreshold: CGFloat = 250

    /// Whether idle animation, reactions and animated changes may run.
    public static func isActive(
        motionEnabled: Bool,
        isScrolling: Bool,
        windowIsVisible: Bool,
        windowIsOccluded: Bool,
        isHiddenOrHasHiddenAncestor: Bool,
        visibleRectIsEmpty: Bool
    ) -> Bool {
        motionEnabled && !isScrolling && windowIsVisible && !windowIsOccluded && !isHiddenOrHasHiddenAncestor && !visibleRectIsEmpty
    }

    /// First pause of the idle task and the pause between ticks.
    public static let firstIdleDelay: ClosedRange<Double> = 1.1...2.8
    public static let repeatIdleDelay: ClosedRange<Double> = 3.4...6.5
    /// Range of an idle glance added to the resting gaze.
    public static let idleGlanceX: ClosedRange<Double> = -0.22...0.22
    public static let idleGlanceY: ClosedRange<Double> = -0.12...0.12

    /// Idle ticks blink unless the expression keeps the eyes shut.
    public static func idleTickBlinks(expression: HelpiiPortraitExpression) -> Bool {
        !expression.closesEyes
    }

    public static let accessibilityHelp = "Their eyes follow your pointer. Click to wave hi."
}
