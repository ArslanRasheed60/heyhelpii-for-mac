import Foundation

public enum DictationTutorialStep: Int, Sendable, CaseIterable {
    case micCheck = 0
    case speakerCheck
    case voiceHello
    case helpiiInterview
    case drawDemo
    case drawToAsk
    case helpiiDrive
    case textMode
    case emailDraft
    case dictation
    case finale
}

/// The parts of `OnboardingTutorialPhase` the press gate reads.
public enum DictationTutorialPhase: Sendable, Equatable {
    case inactive
    case invitePresented
    case running(DictationTutorialStep)

    /// `isOnboardingTutorialActive`: a tutorial is running and the step is neither `finale` nor `helpiiInterview`.
    public var isOnboardingTutorialActive: Bool {
        guard case .running(let step) = self else { return false }
        return step != .finale && step != .helpiiInterview
    }

    public var isDictationStepActive: Bool {
        self == .running(.dictation)
    }
}

public enum DictationPressGateDecision: Sendable, Equatable {
    case allow
    /// Dictating while the invite shows dismisses the invite (`invite_bypassed_by_dictation`). The phase becomes
    /// `inactive` and voice stops.
    case endInviteThenAllow
    case refuseDuringReveal
    case refuseTutorialStep
}

public enum DictationPressGate {
    public static func decide(phase: DictationTutorialPhase, isRevealInProgress: Bool) -> DictationPressGateDecision {
        if isRevealInProgress { return .refuseDuringReveal }
        switch phase {
        case .inactive:
            return .allow
        case .invitePresented:
            return .endInviteThenAllow
        case .running(.dictation), .running(.finale):
            return .allow
        case .running:
            return .refuseTutorialStep
        }
    }
}

/// `onboardingRevealShortcutRefusalLastShownAt`. Exact 6.0 s.
public final class DictationRevealRefusalThrottle {
    public static let interval: TimeInterval = 6.0

    public private(set) var lastShownAt: Date?

    public init() {}

    public func shouldShow(now: Date) -> Bool {
        if let lastShownAt, now.timeIntervalSince(lastShownAt) < Self.interval { return false }
        lastShownAt = now
        return true
    }
}

/// What the app's onboarding owner supplies to the gate.
@MainActor
public protocol DictationTutorialGating: AnyObject {
    var tutorialPhase: DictationTutorialPhase { get }
    /// The published Bool at key path.
    var isOnboardingRevealInProgress: Bool { get }
    /// Phase becomes `inactive`, voice stops.
    func endInviteForDictation()
    func showShortcutRefusalBubble(_ text: String)
}

/// For an app, or a test, with no tutorial.
public final class DictationNoTutorial: DictationTutorialGating {
    public nonisolated init() {}
    public var tutorialPhase: DictationTutorialPhase { .inactive }
    public var isOnboardingRevealInProgress: Bool { false }
    public func endInviteForDictation() {}
    public func showShortcutRefusalBubble(_ text: String) {}
}
