import CoreGraphics
import Foundation

public enum CursorConstants {
    // MARK: Pose and coordinates

    public static let triangleSide: CGFloat = 16
    /// Where the cursor sits from the pointer.
    public static var followOffset: CGVector { FollowOffsetStore.current }
    public static let originalFollowOffset = CGVector(dx: 35, dy: 25)
    public static let preferredFollowOffset = CGVector(dx: 16, dy: 12)
    public static let restingRotationDegrees = -35.0
    public static let dockedBadgeRelativeScale: CGFloat = 0.6875

    // MARK: Targets

    public static let targetOffset = CGVector(dx: 8, dy: 12)
    public static let targetEdgeInset: CGFloat = 20
    public static let exitBand: CGFloat = 20
    public static let permissionCoachInset: CGFloat = 22

    // MARK: Pointer source

    public static let minimumFollowRateHz = 60
    public static let throttleSlack = 0.002
    public static let restFlushDelay = 0.025
    public static let trackingBridgeInterval = 1.0 / 60
    public static let evaluationDeadlineTolerance = 0.01

    // MARK: System cursor visibility

    public static let visibilityTickInterval = 0.1
    public static let visibilityTickTolerance = 0.02
    public static let fullscreenProbeInterval = 1.0
    public static let fullscreenIdleHide = 3.0
    public static let fullscreenFrameTolerance: CGFloat = 2
    public static let visibilityFadeDuration = 0.22
    public static let visibilityFadeThreshold = 0.001

    // MARK: Flight

    public static let flightSpeedDivisor: CGFloat = 800
    public static let flightDefaultMinimumDuration = 0.6
    public static let flightDefaultMinimumArc: CGFloat = 0
    public static let guidedFlightMinimumDuration = 0.48
    public static let penFlightMinimumDuration = 0.35
    public static let flightMaximumDuration = 1.4
    public static let flightFrameInterval = 1.0 / 60
    public static let flightArcDistanceFactor: CGFloat = 0.2
    public static let flightArcCap: CGFloat = 80
    public static let flightScaleAmplitude: CGFloat = 0.3
    public static let flightRotationOffsetDegrees = 90.0
    public static let flightShadowSlope: CGFloat = 20
    public static let flightShadowBase: CGFloat = 8
    public static let planSampleStep = 1.0 / 120
    /// 0.94 of a 60 Hz frame.
    public static let flightKeyframeHoldLead = 0.94 / 60
    public static let bubbleChaseExtraSeconds = 3.0
    public static let bubbleChaseSettleDistance: CGFloat = 0.3
    public static let bubbleChaseSettleSpeed: CGFloat = 4

    // MARK: Settle

    public static let settleDuration = 0.3
    public static let standInHideDelay = 0.034
    public static let triangleSymmetryDegrees = 120.0
    public static let settleNormalizeLowerBound = -90.0
    public static let settleNormalizeUpperBound = 270.0
    public static let hoverExtraRotationDegrees = 6.0
    public static let standInFadeDuration = 0.25

    // MARK: Ownership thresholds and holds

    public static let returnCancelDistance: CGFloat = 100
    public static let unparkDistance: CGFloat = 40
    public static let pointingHold = 3.0
    public static let pointingFadeBeforeReturn = 0.5
    public static let annotationHold = 1.0
    public static let annotationFadeBeforePark = 0.2
    public static let streamedBubbleRetry = 0.5
    public static let guidedRetryInterval = 0.08
    public static let guidedRetryAttempts = 8
    public static let penCanvasDelay = 0.034
    public static let drawnVisualFadeDelay = 2.7
    public static let highlightAutoDismissDelay = 2.0
    public static let guidedPulseDelay = 0.16
    public static let firstAppearanceFadeDuration = 2.0
    public static let typewriterDelayRange = 0.03...0.06
    public static let followerRateRange = 60...120

    // MARK: Undock

    public static let undockFrames = 84
    public static let undockControlOffset = CGVector(dx: -70, dy: -130)
    public static let undockSettleModulus = 120.0
    public static let undockSettleWrap = 60.0
    public static let undockSettleDuration = 0.22

    // MARK: Goodbye

    public static let goodbyeBubbleText = "okay see you <3"
    public static let goodbyeBubbleHold = 1.1
    public static let goodbyeBubbleFade = 0.6
    public static let goodbyeFadeDuration = 0.6

    // MARK: Detached

    public static let shakeRectSide: CGFloat = 44
    public static let reattachDelay = 3.0
    public static let detachedFloatOffset: CGFloat = 4
    public static let floatAmplitude: CGFloat = 4
    public static let floatHalfPeriod = 1.6
    public static let floatSettleDuration = 0.25
    public static let floatSettleThreshold: CGFloat = 0.01
    public static let detachedHoverRotationDegrees = 6.0
    public static let detachedHoverScale: CGFloat = 1.083
    public static let detachedBloomScale: CGFloat = 1.2
    public static let detachedBloomRadius: CGFloat = 28
    public static let detachedGlowRadius: CGFloat = 14
    public static let restGlowRadius: CGFloat = 8
    public static let detachedPulseDuration = 0.9
    public static let detachedPulseScale = Double(bitPattern: 0x3ff0_8888_8888_8889)
    public static let detachedPulseGlowRadius: CGFloat = 22
    public static let detachedPulseBloomRadius: CGFloat = 36
    public static let detachedBloomShadowAlpha = 0.45

    // MARK: Windows

    public static let overlayWindowLevel = 1000
    public static let detachedClickPanelSide: CGFloat = 60
    public static let displayRebuildReset = 1.5
    public static let appearanceFallbackBackingScale: CGFloat = 2

    // MARK: Panel placement

    public static let panelOriginOffset = CGVector(dx: 10, dy: 18)
    public static let panelGap: CGFloat = 12
    public static let panelMargin: CGFloat = 8
    public static let panelFlipHysteresis: CGFloat = 24
    public static let videoPanelSize = CGSize(width: 330, height: 214)
    /// Fit-test width of the prompt and streamed bubble panels, with their measured height.
    public static let bubblePanelReserveWidth: CGFloat = 316
}

extension CGPoint {
    @inlinable static func + (point: CGPoint, offset: CGVector) -> CGPoint {
        CGPoint(x: point.x + offset.dx, y: point.y + offset.dy)
    }

    @inlinable static func - (point: CGPoint, other: CGPoint) -> CGVector {
        CGVector(dx: point.x - other.x, dy: point.y - other.y)
    }
}

extension CGVector {
    @inlinable static func + (lhs: CGVector, rhs: CGVector) -> CGVector {
        CGVector(dx: lhs.dx + rhs.dx, dy: lhs.dy + rhs.dy)
    }

    @inlinable static func * (vector: CGVector, scalar: CGFloat) -> CGVector {
        CGVector(dx: vector.dx * scalar, dy: vector.dy * scalar)
    }

    @inlinable var length: CGFloat { hypot(dx, dy) }
}

/// The live follow offset. The app loads the spot saved on the Cursor page at launch and after each move of the pin.
public enum FollowOffsetStore {
    public static let xKey = "heyhelpii.cursor.offsetX"
    public static let yKey = "heyhelpii.cursor.offsetY"
    /// The Cursor page's circle: the pin can sit up to this far from the pointer in any direction.
    public static let maximumReach: CGFloat = 48

    private static let lock = NSLock()
    nonisolated(unsafe) private static var stored = CursorConstants.originalFollowOffset

    public static var current: CGVector { lock.withLock { stored } }
    public static func set(_ offset: CGVector) { lock.withLock { stored = offset } }

    /// The saved spot, kept inside the circle, else the closer default.
    public static func saved(in defaults: UserDefaults) -> CGVector {
        guard defaults.object(forKey: xKey) != nil, defaults.object(forKey: yKey) != nil else { return CursorConstants.preferredFollowOffset }
        return clamped(CGVector(dx: defaults.double(forKey: xKey), dy: defaults.double(forKey: yKey)))
    }

    public static func load(from defaults: UserDefaults) { set(saved(in: defaults)) }

    public static func save(_ offset: CGVector, to defaults: UserDefaults) {
        let kept = clamped(offset)
        defaults.set(Double(kept.dx), forKey: xKey)
        defaults.set(Double(kept.dy), forKey: yKey)
        set(kept)
    }

    public static func clamped(_ offset: CGVector) -> CGVector {
        let length = (offset.dx * offset.dx + offset.dy * offset.dy).squareRoot()
        guard length > maximumReach else { return offset }
        return CGVector(dx: offset.dx * maximumReach / length, dy: offset.dy * maximumReach / length)
    }
}
