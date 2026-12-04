import Foundation

/// Numbers of the guided walkthrough.
public enum GuidanceConstants {
    /// Target expiry, evaluated only on a click or a completed rest.
    public static let targetExpiry: TimeInterval = 600
    public static let minimumRadius: CGFloat = 28
    public static let maximumRadius: CGFloat = 180
    /// Legacy `[TARGET]` without a radius. drawing-engine-host
    public static let legacyDefaultRadius: CGFloat = 74
    public static let elementFrameHitOutset: CGFloat = 8
    public static let hoverPollInterval: TimeInterval = 0.12
    public static let hoverRestDuration: TimeInterval = 2.0
    public static let postTargetGrace: TimeInterval = 1.4
    public static let settleFallbackDelay: TimeInterval = 0.9
    public static let settleFirstPause: TimeInterval = 0.25
    public static let settleCap: TimeInterval = 4.0
    /// Read for this package: sample spacing.
    public static let settleSampleInterval: TimeInterval = 0.15
    /// A difference above this is a change.
    public static let settleChangeThreshold: Double = 0.005
    /// With no change since the start, keep sampling until this much time has passed.
    public static let settleUnchangedMinimum: TimeInterval = 1.5
    /// Consecutive unchanged samples must exceed this count.
    public static let settleRequiredStableSamplesAbove = 1
    public static let beatClickTargetWait: TimeInterval = 8.0
    public static let logEntryCap = 40
    public static let logLineCharacterCap = 280
    public static let defaultMaximumRounds = 5
    /// Label fallback in logs and in prompts.
    public static let logLabelFallback = "target"
    public static let promptLabelFallback = "the target"
    /// A mapped box under this on either side is dropped for the point.
    public static let minimumBoxSide: CGFloat = 6
}
