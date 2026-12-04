import Foundation

public enum ProactiveConstants {
    // MARK: Slot scheduler
    public static let slotTimerInterval: TimeInterval = 30
    /// Idle limit before a slot, greeting or notice may act.
    public static let idleLimit: TimeInterval = 30
    /// `retryAfter` written when a job starts.
    public static let retryAfterOnJobStart: TimeInterval = 300
    public static let backoffFirst: TimeInterval = 300
    public static let backoffSecond: TimeInterval = 900
    public static let backoffThird: TimeInterval = 3600
    public static let backoffLater: TimeInterval = 10800

    // MARK: Sweep job
    public static let pollIntervalEarly: TimeInterval = 4
    public static let pollIntervalLate: TimeInterval = 30
    public static let pollSwitchAfter: TimeInterval = 900
    /// A pending job older than this is dropped; polling past it times out client-side.
    public static let pendingJobLifetime: TimeInterval = 21600
    public static let pollFailureLimit = 8

    // MARK: Cards
    public static let cardExpiryDefault: TimeInterval = 86400
    public static let cardExpiryDebug: TimeInterval = 300
    /// Deny reason is trimmed then cut to this many characters.
    public static let denyReasonLimit = 500
    public static let offerAnnounceLimit: TimeInterval = 2700
    /// Delay before a deny-thanks card is dismissed. Read during implementation.
    public static let denyThanksDismissDelay: TimeInterval = 3

    // MARK: History
    public static let historyWindow: TimeInterval = 2_592_000
    public static let historyCapacity = 80
    public static let recentDecidedLimit = 40
    public static let recentViewedLimit = 10

    // MARK: Morning invitation
    public static let restConsecutiveDays = 3
    public static let restLength: TimeInterval = 432_000
    public static let noticeAutoHideSeconds: TimeInterval = 18
    public static let noticeSnooze: TimeInterval = 300
    public static let readinessRetry: TimeInterval = 30
    public static let noticeChimeVolume: Double = 0.28
    public static let narrationTaskIdeaLimit = 3

    // MARK: Morning greeting
    public static let greetingPollFloor: TimeInterval = 15
    public static let greetingArmDelay: TimeInterval = 10
    public static let greetingBubbleHold: Double = 5
    public static let greetingFallbackDayDelay: TimeInterval = 86400

    // MARK: Morning paper
    public static let researchLimit: TimeInterval = 1200
    public static let paperNarrationTimeout: TimeInterval = 180

    // MARK: Meeting countdown
    public static let meetingTickInterval: TimeInterval = 15
    public static let meetingLead: TimeInterval = 75
    public static let calendarRefreshNormal: TimeInterval = 300
    public static let calendarRefreshNotConnected: TimeInterval = 1800
    public static let calendarRefreshForced: TimeInterval = 30
    public static let calendarFailureCooldown: TimeInterval = 60
    public static let defaultMeetingLength: TimeInterval = 3600
    public static let meetingChimeVolume: Double = 0.85

    // MARK: Frontmost-app monitor
    public static let monitorSampleClamp: TimeInterval = 30
    public static let toolkitDwell: TimeInterval = 10
    public static let spotifyDwell: TimeInterval = 7.5
    public static let appTipQuietAfterOnboarding: TimeInterval = 300
    /// Read: the monitor task sleeps 2.5 s between samples.
    public static let defaultMonitorSamplePeriod: TimeInterval = 2.5

    // MARK: Routines
    public static let routineTimerInterval: TimeInterval = 30
    public static let routineWakeHold: TimeInterval = 180
    public static let routineRetryDelay: TimeInterval = 300
    public static let routinePauseAfterFailures = 2
    public static let routineSummaryLimit = 500
    public static let routineMinimumNextAfterChange: TimeInterval = 60
    public static let routineMinimumEveryMinutes = 2
    public static let routineMaximumEveryMinutes = 10080
    public static let dailyIntervalMinutes = 1440
    public static let weeklyIntervalMinutes = 10080
    public static let keepAwakeAssertionType = "PreventUserIdleSystemSleep"
    public static let keepAwakeAssertionLevel: UInt32 = 255
    public static let keepAwakeAssertionName = "HeyHelpii scheduled routine in progress"

    /// The `<scope>` segment of the storage keys. Everything is stored under one local scope.
    public static let defaultStorageScope = "local"
    /// Key suffix when no user id exists.
    public static let signedOutSegment = "signed-out"
    /// How long a local suggestion sweep may run before it is given up.
    public static let defaultLocalSweepTimeout: TimeInterval = 900
}
