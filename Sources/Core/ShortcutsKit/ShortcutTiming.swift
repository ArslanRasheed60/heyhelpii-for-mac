import Foundation

public enum ShortcutTiming {
    /// Longest hold that still counts as a tap, detector and Control counter.
    public static let tapMaximumHold: TimeInterval = 0.4
    /// Longest gap from the previous release to the next press start.
    public static let tapMaximumGap: TimeInterval = 0.5
    /// Longest Shift+Option chord that fires the tap.
    public static let shiftOptionTapMaximum: TimeInterval = 0.4

    /// Recorder timeout, re-armed on every modifier change.
    public static let recorderTimeout: TimeInterval = 7.0
    /// Recorder tap hold and gap limits.
    public static let recorderTapMaximumHold: TimeInterval = 0.4
    public static let recorderTapMaximumGap: TimeInterval = 0.5
    /// A lone quick tap settles into a press-to-fire combo after this long.
    public static let recorderLoneTapSettle: TimeInterval = 0.5

    /// Shortest push-to-talk hold that sends.
    public static let pushToTalkMinimumHold: TimeInterval = 0.5

    /// Double Escape window for the reveal abort and video skip.
    public static let escapeDoublePressWindow: TimeInterval = 2.0
    /// The skip arm clears itself after this long unless re-armed.
    public static let escapeSkipDisarm: TimeInterval = 2.0

    /// Synchronous tap to main decision limit.
    public static let interruptDecisionTimeout: TimeInterval = 0.04
    /// Run loop slice of the dedicated interrupt tap thread.
    public static let interruptTapRunLoopSlice: TimeInterval = 10.0
}
