import Foundation

/// Everything here is seconds or points unless the name says otherwise.
public enum TakeOverConstants {
    // Consent and shortcuts.
    public static let spokenYesWindow: TimeInterval = 30
    public static let recentYesWindow: TimeInterval = 1_800
    public static let consentTimeout: TimeInterval = 45
    public static let sayCharacterLimit = 200
    public static let cardLineCharacterLimit = 140
    public static let safetyReasonCharacterLimit = 140
    public static let endSummaryLineCharacterLimit = 160

    public static let movesIgnoredAfterStart: TimeInterval = 1.0
    public static let firstCaptureDelay: TimeInterval = 0.3

    public static let narrationWait: TimeInterval = 1.6
    public static let narrationPoll: TimeInterval = 0.05
    public static let handsOffQuiet: TimeInterval = 1.0
    public static let handsOffPoll: TimeInterval = 0.1
    public static let handsOffGiveUp: TimeInterval = 8.0
    public static let actuatingWindowDuringBatch: TimeInterval = 30
    public static let actuatingWindowAfterBatch: TimeInterval = 0.3
    public static let afterActionPause: TimeInterval = 0.12
    public static let settleMinimum: TimeInterval = 0.6
    public static let waitActionDuration: TimeInterval = 1.0
    public static let defaultMoveDuration: TimeInterval = 0.45
    public static let preScrollMoveDuration: TimeInterval = 0.3
    public static let scrollUnitsPerTick: Double = 50
    public static let typedLogCharacterLimit = 40
    public static let holdKeyDefaultSeconds: Double = 1.0

    public static let moveRunGap: TimeInterval = 0.5
    public static let nudgeDistance: Double = 24
    public static let takeBackDistance: Double = 150
    public static let takeBackRunAge: TimeInterval = 3.0
    public static let mouseHintClearDelay: TimeInterval = 1.2

    public static let consentChimeVolume: Float = 0.5
    public static let launchChimeVolume: Float = 0.5
    public static let finishChimeVolume: Float = 0.55
    public static let takeBackChimeVolume: Float = 0.5
    public static let macStepChimeVolume: Float = 0.8
    public static let macStepDeclineBlock: TimeInterval = 1_800
}

/// The app's take-over chimes. Raw values are the `Chime` enum order.
public enum TakeOverChime: Int, Sendable, Equatable {
    case agentDone = 4
    case agentClose = 5
    case agentLaunch = 6
    case agentNeedsYou = 9
}

/// Bridges to the app's chime service.
@MainActor
public protocol TakeOverChimePlaying: AnyObject {
    func play(_ chime: TakeOverChime, volume: Float)
}
