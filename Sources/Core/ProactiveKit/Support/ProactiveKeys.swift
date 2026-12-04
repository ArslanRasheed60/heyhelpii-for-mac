import Foundation

/// Identifies whose scoped state a store reads.
public struct ProactiveIdentity: Equatable, Sendable {
    public var scope: String
    public var userID: String?

    public init(scope: String = ProactiveConstants.defaultStorageScope, userID: String?) {
        self.scope = scope
        self.userID = userID
    }
}

/// Defaults keys.
public enum ProactiveKeys {
    // Hidden flags
    public static let suggestionsGateOverride = "HeyHelpiiProactiveSuggestionsGateEnabled"
    public static let proactiveAgentSuggestionsEnabled = "HelpiiProactiveAgentSuggestionsEnabled"
    /// Hidden features: key defined, no reader found. Named for completeness, never read.
    public static let debugCadence = "helpii.morningSuggestions.debugCadence.v1"
    public static let morningPaperEnabled = "HelpiiMorningPaperEnabled"
    public static let upcomingMeetingsEnabled = "HelpiiUpcomingMeetingsEnabled"

    // Cards and history
    public static let suggestedCards = "helpii.agentSpace.suggestedAgents.v1"
    public static let recentSuggestions = "helpii.proactiveAgents.recentSuggestions.v1"
    public static let suggestionsRowLastSeenAt = "helpii.homeSpace.suggestionsRow.lastSeenAt.v1"

    // Onboarding clocks shared with the monitor and slots
    public static let onboardingFirstCompletedAt = "helpii.onboarding.firstCompletedAt.v1"
    public static let onboardingTutorialCompletedAt = "helpii.onboarding.tutorialCompletedAt.v1"

    public static let dismissalHistory = "helpii.morningSuggestions.dismissalHistory.v1"
    public static let settledDay = "helpii.morningSuggestions.settledDay.v1"

    public static let lastGreetedDay = "helpii.morningGreeting.lastGreetedDay.v1"
    public static let lastPresentedAt = "helpii.morningGreeting.lastPresentedAt.v1"

    public static let spotifyVoiceTipAcknowledged = "helpii.spotifyVoiceTip.acknowledged.v1"
    public static let sidecarAcknowledgedSkillIDs = "helpii.sidecarLearningSuggestions.acknowledgedSkillIDs.v1"

    public static let routines = "helpii.starterAgents.routines.v1"

    // Scoped keys
    public static func dailySlots(_ identity: ProactiveIdentity) -> String {
        "helpii.proactiveAgents.dailySlots.v1.\(identity.scope).\(identity.userID ?? ProactiveConstants.signedOutSegment)"
    }

    public static func ignoredSuggestionsBreakUntil(_ identity: ProactiveIdentity) -> String {
        dailySlots(identity) + ".ignoredSuggestionsBreakUntil"
    }

    public static func pendingSweepJob(_ identity: ProactiveIdentity) -> String {
        "helpii.agentSpace.suggestionJob.v2.\(identity.scope).\(identity.userID ?? ProactiveConstants.signedOutSegment)"
    }

    public static func approvedTaskQueue(_ identity: ProactiveIdentity) -> String {
        "helpii.approvedTaskQueue.v1.\(identity.scope).\(identity.userID ?? ProactiveConstants.signedOutSegment)"
    }
}
