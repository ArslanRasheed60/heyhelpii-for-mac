import Foundation

/// Which block the notch onboarding card shows.
public enum NotchOnboardingBlock: Equatable, Sendable {
    case signedOut, permissionIntro
    case permission(PermissionKind)
    case meetHelpii, ready
}

public struct OnboardingFlags: Sendable, Equatable {
    public var connected: Bool
    public var hasDismissedIntro: Bool
    public var hasCompletedOnboarding: Bool
    public var hasAcknowledgedPermissionIntro: Bool
    public var skipVideoKey: Bool
    public var tutorialCompletedAtPresent: Bool

    public init(defaults: OnboardingDefaults, connected: Bool) {
        self.connected = connected
        hasDismissedIntro = defaults.bool(forKey: OnboardingDefaultsKey.introDismissed)
        hasCompletedOnboarding = defaults.bool(forKey: OnboardingDefaultsKey.onboardingCompleted)
        hasAcknowledgedPermissionIntro = defaults.bool(forKey: OnboardingDefaultsKey.permissionIntroAcknowledged)
        skipVideoKey = defaults.bool(forKey: OnboardingDefaultsKey.skipOnboardingVideo)
        tutorialCompletedAtPresent = defaults.object(forKey: OnboardingDefaultsKey.tutorialCompletedAt) != nil
    }

    public var shouldShowIntro: Bool { !hasDismissedIntro && (!connected || !hasCompletedOnboarding) }

    /// `pending` is the first ungranted permission, nil when all are granted.
    public func notchBlock(pending: PermissionKind?) -> NotchOnboardingBlock {
        if !connected { return .signedOut }
        if !hasCompletedOnboarding && !hasAcknowledgedPermissionIntro { return .permissionIntro }
        if let pending { return .permission(pending) }
        return hasCompletedOnboarding ? .ready : .meetHelpii
    }

    public func launchOpensNotch(allPermissionsGranted: Bool) -> Bool {
        !shouldShowIntro && (!allPermissionsGranted || !hasCompletedOnboarding)
    }
}

public enum OnboardingSequenceEffect: Equatable, Sendable {
    case postDismissPanel, postShowPanel, clearPermissionCoach, recordFirstLaunchDate
    case showVideoOverlay, tearDownVideo, hideSkipHint, cancelVideoDemoWork
    case presentInviteOrLegacyPrompt
    case event(OnboardingEvent)
    case collapseNotch, stopVoice, closeTutorialWindow, clearPermissionState, postIntroReset
}

/// `startOnboarding`, video skipping, replay and reset. Holds the keys; performs no I/O beyond them.
public struct OnboardingSequence {
    public let defaults: OnboardingDefaults
    public private(set) var isIntroSequenceActive = false
    public private(set) var showOnboardingVideo = false
    public private(set) var isReplayFromSettings = false
    public private(set) var skipEscapeArmedAt: Date?

    /// Second Escape within this window confirms.
    public static let escapeWindow = 2.0
    /// The wait after the video ends, then the gate.
    public static let videoEndToGate = 2.0

    public init(defaults: OnboardingDefaults) { self.defaults = defaults }

    private var skipKey: Bool { defaults.bool(forKey: OnboardingDefaultsKey.skipOnboardingVideo) }

    public mutating func startOnboarding() -> [OnboardingSequenceEffect] {
        defaults.set(true, forKey: OnboardingDefaultsKey.onboardingCompleted)
        isReplayFromSettings = false
        var effects: [OnboardingSequenceEffect] = [
            .postDismissPanel, .clearPermissionCoach, .recordFirstLaunchDate, .event(.init("onboarding_started")),
        ]
        effects += beginVideo()
        return effects
    }

    private mutating func beginVideo() -> [OnboardingSequenceEffect] {
        var effects: [OnboardingSequenceEffect] = []
        if !skipKey {
            isIntroSequenceActive = true
        }
        showOnboardingVideo = true
        effects.append(.showVideoOverlay)
        return effects
    }

    public mutating func videoEnded() -> [OnboardingSequenceEffect] {
        guard showOnboardingVideo else { return [] }
        showOnboardingVideo = false
        return [.event(.init("onboarding_video_completed"))]
    }

    /// Shake or confirmed Escape.
    public mutating func skipVideo(event: String = "onboarding_skipped_by_shake") -> [OnboardingSequenceEffect] {
        guard showOnboardingVideo else { return [] }
        showOnboardingVideo = false
        skipEscapeArmedAt = nil
        return [.event(.init(event)), .hideSkipHint, .cancelVideoDemoWork]
    }

    public mutating func endIntroSequence() { isIntroSequenceActive = false }

    public mutating func escapePressed(now: Date, secondsRemaining: Double) -> [OnboardingSequenceEffect] {
        guard showOnboardingVideo else { return [] }
        if let armed = skipEscapeArmedAt, now.timeIntervalSince(armed) <= Self.escapeWindow {
            let confirmed = OnboardingSequenceEffect.event(.init("onboarding_video_escape_pressed", ["press_type": "confirmed_skip"]))
            return [confirmed] + skipVideo()
        }
        skipEscapeArmedAt = now
        return [.event(.init("onboarding_video_escape_pressed", [
            "press_type": "armed_skip", "seconds_remaining": String(format: "%.1f", secondsRemaining),
        ]))]
    }

    public mutating func disarmEscape() { skipEscapeArmedAt = nil }

    /// `busy` covers two other guards that block a replay.
    public func canReplay(connected: Bool, busy: Bool, tutorialActive: Bool) -> Bool {
        connected && defaults.bool(forKey: OnboardingDefaultsKey.onboardingCompleted) && !busy && !tutorialActive
    }

    /// No intro panel, no notch cards, no completed write.
    public mutating func replay() -> [OnboardingSequenceEffect] {
        defaults.removeObject(forKey: OnboardingDefaultsKey.tutorialCompletedAt)
        isReplayFromSettings = true
        var effects: [OnboardingSequenceEffect] = [
            .collapseNotch, .stopVoice, .postDismissPanel, .clearPermissionCoach, .event(.init("onboarding_replayed")),
        ]
        effects += beginVideo()
        return effects
    }

    public mutating func reset() -> [OnboardingSequenceEffect] {
        defaults.set(false, forKey: OnboardingDefaultsKey.onboardingCompleted)
        defaults.set(false, forKey: OnboardingDefaultsKey.permissionIntroAcknowledged)
        defaults.removeObject(forKey: OnboardingDefaultsKey.skipOnboardingVideo)
        defaults.removeObject(forKey: OnboardingDefaultsKey.tutorialCompletedAt)
        isIntroSequenceActive = false
        showOnboardingVideo = false
        return [.closeTutorialWindow, .clearPermissionState, .postIntroReset]
    }

    /// Marks the intro finished. Only the end of the intro does this: the notch's "Let's start"
    /// (`acknowledgePermissionIntro`). Closing the panel does not, so quitting part-way brings the intro back.
    public func markIntroDismissed() -> [OnboardingSequenceEffect] {
        defaults.set(true, forKey: OnboardingDefaultsKey.introDismissed)
        return [.event(.init("pre_sign_in_intro_dismissed")), .postShowPanel]
    }

    /// Returns whether `startOnboarding` should run.
    public func acknowledgePermissionIntro(introHomeWelcomeActive: Bool, allPermissionsGranted: Bool) -> (effects: [OnboardingSequenceEffect], startOnboarding: Bool) {
        defaults.set(true, forKey: OnboardingDefaultsKey.permissionIntroAcknowledged)
        var effects: [OnboardingSequenceEffect] = []
        if introHomeWelcomeActive {
            effects.append(.event(.init("intro_notch_final_setup_tapped")))
            effects += markIntroDismissed()
        }
        return (effects, skipKey && allPermissionsGranted)
    }

    /// Fallback when the invite gate is false, typed at 0.17 s per character after `easeIn(0.4)`.
    public static func legacyPrompt(keys: String) -> String { "press \(keys) and say hi in your own language" }
    public static let legacyPromptCharacterInterval = 0.17
}
