/// The fixed numbers of the live drawing session. Each one is cited to its row in
public enum PacingConstants {
    // MARK: Pacer

    public static let wordsPerSecond = 2.6
    public static let estimatedLineGap = 0.25
    public static let lead = 0.08
    public static let tail = 0.12
    public static let openLineCap = 1.3
    public static let minimumWindow = 0.2
    public static let noWorkDenominator = 0.1
    public static let availDeadZone = 0.05  // Avail dead zone
    public static let releaseTolerance = 0.004
    public static let minimumTimer = 0.001

    // MARK: Screen canvas pacing

    public static let screenMinPace = 0.8
    public static let screenMaxSlow = 1.4
    public static let screenRushPace = 0.1
    public static let screenMaxSpread = 1.25  // A multiplier on adv, not seconds
    public static let sequentialClearance = 0.03  // Sequential, adv = max(adv, dur + 0.03)

    // MARK: Engine defaults, only used by vectors V17 to V19

    public static let defaultMinPace = 0.35
    public static let defaultMaxSlow = 2.0

    // MARK: Rush, unreachable on the canvas path

    public static let rushedPace = 0.35
    public static let rushedGapFactor = 0.12

    // MARK: Painter

    public static let painterStartOffset = 0.02  // Painter start offset
    public static let painterPaceFloor = 0.35  // Painter pace floor
    public static let marqueeDuration = 0.55
    public static let marqueeAdvanceFactor = 0.8

    // MARK: Flight

    public static let firstFlight = 0.45
    public static let flightThreshold = 110.0
    public static let flightBase = 0.2
    public static let flightUnitsPerSecond = 2400.0
    public static let flightCap = 0.55

    // MARK: Buttons and sounds

    public static let buttonSettle = 0.15
    public static let fallbackSoundDelay = 0.02
    public static let fallbackSoundDuration = 0.4

    // MARK: Erase and edits

    public static let eraseDuration = 0.4
    public static let repaintPace = 0.55
    public static let glideDuration = 0.5
    public static let eraseStagger = 0.05
    public static let eraseSpread = 0.5
    public static let briskEraseStagger = 0.03
    public static let briskEraseSpread = 0.3

    // MARK: Screen classification

    public static let onCardMargin = 12.0

    // MARK: Program

    public static let markLimit = 2000
    public static let reportedWarningLimit = 5
    public static let recordedWarningLimit = 40  // the program's warning sink

    // MARK: Whole card

    public static let wholeCardStartClock = 0.15
    public static let wholeCardStepBudget = 2.6
    public static let wholeCardStepGap = 0.3
    public static let wholeCardDotAdvance = 0.5
    public static let wholeCardAdvance = 0.7

    // MARK: Debug subtitles

    public static let subtitleRefreshInterval = 0.12

    // MARK: Line length estimate

    public static let estimatedLineBase = 0.8
    public static let estimatedLinePerWord = 0.28
    public static let estimatedLineMinimum = 1.6
    public static let estimatedLineMaximum = 6.0

    // MARK: Colors

    public static let defaultInk = "#3380FF"
}
