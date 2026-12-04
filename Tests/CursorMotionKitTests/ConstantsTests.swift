import CoreGraphics
import Foundation
import Testing

@testable import CursorMotionKit

@Suite("Exact constants")
struct ConstantsTests {
    @Test func coordinatesAndFollow() {
        #expect(CursorConstants.followOffset == CGVector(dx: 35, dy: 25))
        #expect(CursorSpring.follow.response == 0.2)
        #expect(CursorSpring.follow.dampingFraction == 0.6)
        #expect(CursorSpring.follow.mass == 1)
        #expect(CursorConstants.minimumFollowRateHz == 60)
    }

    @Test func pointerSource() {
        #expect(CursorConstants.throttleSlack == 0.002)
        #expect(CursorConstants.restFlushDelay == 0.025)
        #expect(CursorConstants.trackingBridgeInterval == 1.0 / 60)
    }

    @Test func visibility() {
        #expect(CursorConstants.visibilityTickInterval == 0.1)
        #expect(CursorConstants.visibilityTickTolerance == 0.02)
        #expect(CursorConstants.fullscreenProbeInterval == 1.0)
        #expect(CursorConstants.fullscreenIdleHide == 3.0)
        #expect(CursorConstants.fullscreenFrameTolerance == 2.0)
        #expect(CursorConstants.visibilityFadeDuration == 0.22)
        #expect(CursorConstants.visibilityFadeThreshold == 0.001)
    }

    @Test func flight() {
        #expect(CursorConstants.flightSpeedDivisor == 800)
        #expect(CursorConstants.flightDefaultMinimumDuration == 0.6)
        #expect(CursorConstants.flightDefaultMinimumArc == 0)
        #expect(CursorConstants.guidedFlightMinimumDuration == 0.48)
        #expect(CursorConstants.penFlightMinimumDuration == 0.35)
        #expect(CursorConstants.flightMaximumDuration == 1.4)
        #expect(CursorConstants.flightArcDistanceFactor == 0.2)
        #expect(CursorConstants.flightArcCap == 80)
        #expect(CursorConstants.flightScaleAmplitude == 0.3)
        #expect(CursorConstants.flightShadowSlope == 20)
        #expect(CursorConstants.flightShadowBase == 8)
        #expect(CursorConstants.planSampleStep == 1.0 / 120)
        #expect(CursorConstants.bubbleChaseExtraSeconds == 3.0)
        #expect(CursorConstants.bubbleChaseSettleDistance == 0.3)
        #expect(CursorConstants.bubbleChaseSettleSpeed == 4)
    }

    @Test func restAndSettle() {
        #expect(CursorConstants.restingRotationDegrees == -35)
        #expect(close(CursorConstants.restingRotationDegrees * .pi / 180, -0.6108652, tolerance: 1e-7))
        #expect(CursorConstants.settleDuration == 0.3)
        #expect(CursorConstants.standInHideDelay == 0.034)
        #expect(CursorConstants.penCanvasDelay == 0.034)
    }

    @Test func ownership() {
        #expect(CursorConstants.returnCancelDistance == 100)
        #expect(CursorConstants.unparkDistance == 40)
        #expect(CursorConstants.targetOffset == CGVector(dx: 8, dy: 12))
        #expect(CursorConstants.targetEdgeInset == 20)
        #expect(CursorConstants.pointingHold == 3.0)
        #expect(CursorConstants.pointingFadeBeforeReturn == 0.5)
        #expect(CursorConstants.annotationHold == 1.0)
        #expect(CursorConstants.annotationFadeBeforePark == 0.2)
        #expect(CursorConstants.streamedBubbleRetry == 0.5)
        #expect(CursorConstants.guidedRetryInterval == 0.08)
        #expect(CursorConstants.guidedRetryAttempts == 8)
        #expect(CursorConstants.drawnVisualFadeDelay == 2.7)
        #expect(CursorConstants.highlightAutoDismissDelay == 2.0)
        #expect(CursorConstants.guidedPulseDelay == 0.16)
        #expect(CursorConstants.firstAppearanceFadeDuration == 2.0)
        #expect(CursorConstants.typewriterDelayRange == 0.03...0.06)
    }

    @Test func undock() {
        #expect(CursorConstants.undockFrames == 84)
        #expect(CursorConstants.undockControlOffset == CGVector(dx: -70, dy: -130))
        #expect(CursorConstants.dockedBadgeRelativeScale == 0.6875)
        #expect(CursorConstants.undockSettleModulus == 120)
        #expect(CursorConstants.undockSettleWrap == 60)
        #expect(CursorConstants.undockSettleDuration == 0.22)
        #expect(CursorConstants.goodbyeBubbleHold == 1.1)
        #expect(CursorConstants.goodbyeBubbleFade == 0.6)
        #expect(CursorConstants.goodbyeFadeDuration == 0.6)
    }

    @Test func detached() {
        #expect(CursorConstants.reattachDelay == 3)
        #expect(CursorConstants.floatAmplitude == 4)
        #expect(CursorConstants.floatHalfPeriod == 1.6)
        #expect(CursorConstants.floatSettleDuration == 0.25)
        #expect(CursorConstants.floatSettleThreshold == 0.01)
        #expect(CursorSpring.standInEnter == CursorSpring(response: 0.4, dampingFraction: 0.75))
        #expect(CursorSpring.standInHover == CursorSpring(response: 0.32, dampingFraction: 0.55))
        #expect(CursorConstants.detachedHoverRotationDegrees == 6)
        #expect(CursorConstants.detachedHoverScale == 1.083)
        #expect(CursorConstants.detachedBloomScale == 1.2)
        #expect(CursorConstants.detachedBloomRadius == 28)
        #expect(CursorConstants.detachedGlowRadius == 14)
        #expect(CursorConstants.detachedPulseDuration == 0.9)
        #expect(CursorConstants.detachedPulseGlowRadius == 22)
        #expect(CursorConstants.detachedPulseBloomRadius == 36)
        #expect(CursorConstants.detachedBloomShadowAlpha == 0.45)
        #expect(CursorConstants.detachedClickPanelSide == 60)
        #expect(CursorConstants.shakeRectSide == 44)
    }

    @Test func windows() {
        #expect(CursorConstants.overlayWindowLevel == 1000)
        #expect(CursorConstants.displayRebuildReset == 1.5)
    }

    @Test func panels() {
        #expect(CursorConstants.panelOriginOffset == CGVector(dx: 10, dy: 18))
        #expect(CursorConstants.panelGap == 12)
        #expect(CursorConstants.panelMargin == 8)
        #expect(CursorConstants.panelFlipHysteresis == 24)
        #expect(CursorConstants.videoPanelSize == CGSize(width: 330, height: 214))
        #expect(CursorConstants.bubblePanelReserveWidth == 316)
    }
}
