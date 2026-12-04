import Foundation

/// Everything the proactive features read about the running app, as one value the app builds on demand.
public struct ProactiveAppSnapshot: Equatable, Sendable {
    public var isSignedIn: Bool
    public var userID: String?
    public var firstName: String?
    public var accessibilityGranted: Bool
    public var onboardingComplete: Bool
    public var corePermissionsGranted: Bool
    public var compatibilityMode: Bool
    public var onboardingTutorialEngaged: Bool
    public var onboardingIntroActive: Bool
    public var onboardingVideoActive: Bool
    public var secureCommerceMode: Bool
    public var screenCaptureMode: Bool
    public var screenContentProbeActive: Bool
    public var notchExpanded: Bool
    public var textResponseInProgress: Bool
    public var textInputActive: Bool
    /// Voice state is idle. The greeting and monitor both read it.
    public var voiceIdle: Bool
    public var voiceBubbleShowing: Bool
    /// The notch has no higher priority event.
    public var notchFree: Bool
    public var callPresenceReason: MorningCallPresenceReason?
    public var focusModeIsDoNotDisturb: Bool
    public var quietContext: Bool

    public init(
        isSignedIn: Bool = true,
        userID: String? = "local",
        firstName: String? = nil,
        accessibilityGranted: Bool = true,
        onboardingComplete: Bool = true,
        corePermissionsGranted: Bool = true,
        compatibilityMode: Bool = false,
        onboardingTutorialEngaged: Bool = false,
        onboardingIntroActive: Bool = false,
        onboardingVideoActive: Bool = false,
        secureCommerceMode: Bool = false,
        screenCaptureMode: Bool = false,
        screenContentProbeActive: Bool = false,
        notchExpanded: Bool = false,
        textResponseInProgress: Bool = false,
        textInputActive: Bool = false,
        voiceIdle: Bool = true,
        voiceBubbleShowing: Bool = false,
        notchFree: Bool = true,
        callPresenceReason: MorningCallPresenceReason? = nil,
        focusModeIsDoNotDisturb: Bool = false,
        quietContext: Bool = false
    ) {
        self.isSignedIn = isSignedIn
        self.userID = userID
        self.firstName = firstName
        self.accessibilityGranted = accessibilityGranted
        self.onboardingComplete = onboardingComplete
        self.corePermissionsGranted = corePermissionsGranted
        self.compatibilityMode = compatibilityMode
        self.onboardingTutorialEngaged = onboardingTutorialEngaged
        self.onboardingIntroActive = onboardingIntroActive
        self.onboardingVideoActive = onboardingVideoActive
        self.secureCommerceMode = secureCommerceMode
        self.screenCaptureMode = screenCaptureMode
        self.screenContentProbeActive = screenContentProbeActive
        self.notchExpanded = notchExpanded
        self.textResponseInProgress = textResponseInProgress
        self.textInputActive = textInputActive
        self.voiceIdle = voiceIdle
        self.voiceBubbleShowing = voiceBubbleShowing
        self.notchFree = notchFree
        self.callPresenceReason = callPresenceReason
        self.focusModeIsDoNotDisturb = focusModeIsDoNotDisturb
        self.quietContext = quietContext
    }

    /// Guards common to slots and sweeps, in the order of.
    public var sweepGuardsPass: Bool {
        isSignedIn && onboardingComplete && corePermissionsGranted && !onboardingTutorialEngaged && !onboardingIntroActive
    }
}

public enum MorningPresentability {
    public struct Inputs: Sendable {
        public var notice: MorningSuggestionsNotice
        public var liveCardCount: Int
        public var snapshot: ProactiveAppSnapshot
        /// When set, every block opens.
        public var suggestionsOn: Bool
        public var postOnboardingQuiet: Bool
        public var settledToday: Bool
        public var claimedNoticeID: UUID?
        public var alreadyShowingThisNotice: Bool
        public var idleSeconds: TimeInterval
        public var now: Date

        public init(
            notice: MorningSuggestionsNotice,
            liveCardCount: Int,
            snapshot: ProactiveAppSnapshot,
            suggestionsOn: Bool,
            postOnboardingQuiet: Bool,
            settledToday: Bool,
            claimedNoticeID: UUID?,
            alreadyShowingThisNotice: Bool,
            idleSeconds: TimeInterval,
            now: Date
        ) {
            self.notice = notice
            self.liveCardCount = liveCardCount
            self.snapshot = snapshot
            self.suggestionsOn = suggestionsOn
            self.postOnboardingQuiet = postOnboardingQuiet
            self.settledToday = settledToday
            self.claimedNoticeID = claimedNoticeID
            self.alreadyShowingThisNotice = alreadyShowingThisNotice
            self.idleSeconds = idleSeconds
            self.now = now
        }
    }

    public static func isPresentable(_ inputs: Inputs, calendar: Calendar) -> Bool {
        let app = inputs.snapshot
        guard inputs.suggestionsOn else { return false }
        guard inputs.liveCardCount > 0 else { return false }
        guard calendar.isDate(inputs.notice.createdAt, inSameDayAs: inputs.now) else { return false }
        guard app.isSignedIn, app.onboardingComplete, app.corePermissionsGranted else { return false }
        guard !app.compatibilityMode, !app.onboardingTutorialEngaged, !app.onboardingIntroActive else { return false }
        guard !app.notchExpanded, !app.textResponseInProgress else { return false }
        guard !inputs.postOnboardingQuiet, !inputs.settledToday else { return false }
        guard inputs.now > inputs.notice.presentNotBefore else { return false }
        guard app.callPresenceReason == nil, !app.focusModeIsDoNotDisturb, !app.quietContext else { return false }
        guard inputs.claimedNoticeID == inputs.notice.id else { return false }
        guard app.notchFree || inputs.alreadyShowingThisNotice else { return false }
        return inputs.idleSeconds <= ProactiveConstants.idleLimit
    }

    /// Nil lets the readiness loop report `notch_busy`.
    public static func holdReason(_ app: ProactiveAppSnapshot, postOnboardingQuiet: Bool) -> MorningInvitationHoldReason? {
        if app.secureCommerceMode { return .secureCommerceMode }
        if app.screenCaptureMode { return .screenCaptureMode }
        if app.onboardingTutorialEngaged || app.onboardingIntroActive { return .onboarding }
        if app.notchExpanded { return .notchExpanded }
        if app.textResponseInProgress { return .textResponse }
        if postOnboardingQuiet { return .postOnboardingQuietHour }
        if app.quietContext { return .quietContext }
        return nil
    }

    /// One pass of the readiness loop.
    public enum ReadinessStep: Equatable, Sendable {
        case waitUntil(Date)
        case hold(MorningInvitationHoldReason)
        case claim
        case present
    }

    public static func readinessStep(_ inputs: Inputs, liveEventIsMorningNotice: Bool, calendar: Calendar) -> ReadinessStep {
        if !liveEventIsMorningNotice {
            if inputs.notice.presentNotBefore > inputs.now { return .waitUntil(inputs.notice.presentNotBefore) }
            if inputs.idleSeconds > ProactiveConstants.idleLimit { return .hold(.userAway) }
            if let call = inputs.snapshot.callPresenceReason { return .hold(call.holdReason) }
            if inputs.snapshot.focusModeIsDoNotDisturb { return .hold(.doNotDisturb) }
        }
        if inputs.claimedNoticeID != inputs.notice.id { return .claim }
        if isPresentable(inputs, calendar: calendar) { return .present }
        return .hold(holdReason(inputs.snapshot, postOnboardingQuiet: inputs.postOnboardingQuiet) ?? .notchBusy)
    }
}
