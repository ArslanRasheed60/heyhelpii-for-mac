import CoreGraphics
import CursorMotionKit
import Foundation

/// The fixed numbers of the pen. Numbers shared with the cursor (the (8, 12) offset, the 20 pt clamp, the flight arc)
/// come from `CursorConstants`.
public enum PenConstants {
    // MARK: Strokes and retention

    public static let minimumStrokeDuration = 0.05
    public static let retentionSeconds = 2.0

    // MARK: Flights

    public static let minimumFlightGap = 0.12
    public static let minimumFlightHop: CGFloat = 40
    public static let flightMatchTolerance = 0.0005
    public static let minimumFlightSpan = 0.001
    public static let flyInSpeed: CGFloat = 800
    public static let flyInMinimumDuration = 0.45
    public static let flyInMaximumDuration = 1.2
    public static let turnEaseFraction = 0.2

    // MARK: Trajectory

    public static let trajectoryStep = 1.0 / 120
    public static let trajectoryRate = 120.0
    public static let trajectoryHorizonSeconds = 3.0
    public static let chaseSmoothBase: CGFloat = 0.1
    public static let chaseSmoothRange: CGFloat = 0.14
    public static let chaseSmoothDistance: CGFloat = 500
    public static let settleDistance: CGFloat = 0.3
    public static let settleSpeed: CGFloat = 4

    // MARK: Rest and hand back

    public static let restAfterSettled = 1.2
    public static let restAfterHorizon = 0.2
    public static let handBackHideDelay = 0.05

    // MARK: Hand-off

    public static let flyInInset: CGFloat = 4
    public static let arriveHomeInset: CGFloat = 20

    // MARK: Follower

    public static let followerFirstStep = 1.0 / 120
    public static let followerMaximumStep = 1.0 / 30
    public static let followerSettleDistance: CGFloat = 0.6
    public static let followerSettleSpeed: CGFloat = 8
    public static let followerDefaultCurve = PenStrokeEase(x1: 0.35, y1: 0.2, x2: 0.55, y2: 0.95)

    // MARK: Curve solver

    public static let newtonSteps = 8
    public static let bisectionSteps = 40
    public static let solveTolerance = 1e-6

    // MARK: Layers

    public static let positionAnimationKey = "pen"
    public static let turnAnimationKey = "penTurn"
    public static let shadowOpacity: Float = 1
    public static let shadowRadius: CGFloat = 8
}

/// The panel that hosts the pen, as data for the app shell, which owns the `NSPanel`.
///
/// Root layer sublayers, bottom to top: engine stage, pen container, native caption, live caption.
public enum PenCanvasPanelConfiguration {
    public static let level = 999
    /// Borderless (0) plus non-activating (0x80).
    public static let styleMaskRawValue: UInt = 0x80
    /// `canJoinAllSpaces`, `stationary`, `fullScreenAuxiliary`, `ignoresCycle`.
    public static let collectionBehaviorRawValue: UInt = 0x1 | 0x10 | 0x100 | 0x40
    public static let sharingTypeRawValue: UInt = 1
    public static let isOpaque = false
    public static let hasShadow = false
    public static let ignoresMouseEvents = true
    public static let hidesOnDeactivate = false
    public static let isReleasedWhenClosed = false
}
