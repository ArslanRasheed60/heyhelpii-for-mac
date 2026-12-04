import Foundation

/// What the consuming tap asks the main thread. `EscapeInterruptCoordinator` is the implementation.
@MainActor
public protocol InterruptKeyDecisionHandling: AnyObject {
    func decideEscape() -> Bool
    func decideArrow(direction: Int) -> Bool
    func noteScreenshotShortcut()
}

/// Glue between the pure chain and the app shell: reads surfaces, runs effects and owns the arm timer.
/// `surfaces` and `perform` are the only two things the shell supplies.
@MainActor
public final class EscapeInterruptCoordinator: InterruptKeyDecisionHandling {
    private let clock: () -> TimeInterval
    private let timers: ShortcutTimerScheduling
    private let surfaces: () -> EscapeSurfaceState
    private let perform: (EscapeEffect) -> Void

    public weak var deck: DeckArrowKeyHandling?
    /// Notes the shortcut for the picker yield and the stale watch, then enters screenshot compatibility mode.
    public var onScreenshotShortcut: () -> Void = {}
    /// Mirrors the published `isOnboardingSkipEscapeArmed`.
    public var onSkipArmedChanged: (Bool) -> Void = { _ in }

    public private(set) var arms = EscapeArmState()
    /// For a shell without its own press machine: voice press and release go through this, and Escape then cancels
    /// the hold and suppresses its release here. A shell using VoiceKit's `VoicePressMachine` leaves this alone.
    public var pushToTalk = PushToTalkHoldTracker()

    private var skipDisarmTimer: (any ShortcutTimerHandle)?

    public init(
        clock: @escaping () -> TimeInterval = { Date().timeIntervalSinceReferenceDate },
        timers: ShortcutTimerScheduling = MainQueueShortcutTimers(),
        surfaces: @escaping () -> EscapeSurfaceState,
        perform: @escaping (EscapeEffect) -> Void
    ) {
        self.clock = clock
        self.timers = timers
        self.surfaces = surfaces
        self.perform = perform
    }

    private func currentSurfaces() -> EscapeSurfaceState {
        var state = surfaces()
        if pushToTalk.isHeld { state.isPushToTalkHeld = true }
        return state
    }

    public func decideEscape() -> Bool {
        let previousSkipArm = arms.onboardingSkipEscapeArmedAt
        let decision = EscapePriorityChain.decide(currentSurfaces(), arms: &arms, now: clock())
        if arms.onboardingSkipEscapeArmedAt != previousSkipArm { skipArmChanged() }
        for effect in decision.effects {
            for resolved in effect.resolved(against: currentSurfaces()) {
                if resolved == .cancelPushToTalk, pushToTalk.isHeld { pushToTalk.cancelForEscape() }
                perform(resolved)
            }
        }
        return decision.consumed
    }

    public func decideArrow(direction: Int) -> Bool {
        deck?.handleArrowKey(direction: direction) ?? false
    }

    public func noteScreenshotShortcut() {
        onScreenshotShortcut()
    }

    /// Mirrors the arm, then restarts the 2.0 s disarm for the new date.
    private func skipArmChanged() {
        onSkipArmedChanged(arms.isOnboardingSkipEscapeArmed)
        skipDisarmTimer?.cancel()
        skipDisarmTimer = nil
        guard let armedAt = arms.onboardingSkipEscapeArmedAt else { return }
        skipDisarmTimer = timers.schedule(after: ShortcutTiming.escapeSkipDisarm) { [weak self] in
            guard let self else { return }
            self.arms.disarmSkip(ifArmedAt: armedAt)
            if !self.arms.isOnboardingSkipEscapeArmed { self.onSkipArmedChanged(false) }
        }
    }
}
