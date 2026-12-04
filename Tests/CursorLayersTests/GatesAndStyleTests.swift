import CoreGraphics
import CursorMotionKit
import Foundation
import Testing

@testable import CursorLayers

private let display = CursorDisplay(frame: CGRect(x: 0, y: 0, width: 1440, height: 900))

private func gates(
    mode: BuddyNavigationMode = .followingCursor, onScreen: Bool = true, coach: Bool = false, pen: Bool = false,
    holding: Bool = false, extras: CursorBodyExtras = CursorBodyExtras(), _ change: (inout CompanionCursorState) -> Void = { _ in }
) -> CursorBodyGates {
    var companion = CompanionCursorState()
    change(&companion)
    return CursorBodyGates(
        inputs: CursorVisibilityInputs(
            companion: companion, mode: mode, display: display, isCursorOnThisScreen: onScreen,
            isScreenDrawingPenOnCanvas: pen, isShowingPermissionCoach: coach, isThinkingDotsHoldingCursorBody: holding),
        extras: extras)
}

@Suite struct CursorBodyGatesTests {
    @Test func idleFollowingDrawsOnlyTheTriangle() {
        let g = gates()
        #expect(g.triangleOpacity == 1)
        #expect(!g.waveformShows)
        #expect(!g.dotsShow)
        #expect(!g.pillShows)
        #expect(!g.dwellRingShows)
    }

    @Test func listeningReplacesTheTriangleWithBars() {
        let g = gates { $0.voiceState = .listening }
        #expect(g.triangleOpacity == 0)
        #expect(g.waveformShows)
        #expect(g.waveformScale == 1)
    }

    @Test func detachedClickListeningScalesBarsAndShowsThePill() {
        let g = gates {
            $0.voiceState = .listening
            $0.lastRecordingStartSource = .detachedClick
        }
        #expect(g.waveformScale == 1.3)
        #expect(g.pillShows)
        #expect(!g.stopHover)
        let hovered = gates {
            $0.voiceState = .listening
            $0.lastRecordingStartSource = .detachedClick
            $0.isDetachedCursorHovered = true
        }
        #expect(hovered.stopHover)
    }

    @Test func alwaysOnVoiceShowsBarsWhileIdle() {
        let g = gates { $0.isAlwaysOnVoiceModeEnabled = true }
        #expect(g.alwaysOnBars)
        #expect(g.waveformShows)
        #expect(g.triangleOpacity == 0)
        let typing = gates {
            $0.isAlwaysOnVoiceModeEnabled = true
            $0.isNotchTextInputActive = true
        }
        #expect(!typing.alwaysOnBars)
        #expect(typing.triangleOpacity == 1)
    }

    @Test func processingShowsDotsNotTheTriangle() {
        let g = gates { $0.voiceState = .processing }
        #expect(g.dotsThinking)
        #expect(g.dotsShow)
        #expect(g.triangleOpacity == 0)
        #expect(g.mergesIntoTriangleWhenDone)
    }

    @Test func dotsStayWhileHoldingAfterThinkingEnds() {
        let g = gates(holding: true)
        #expect(!g.dotsThinking)
        #expect(g.dotsShow)
        #expect(g.triangleOpacity == 0)
    }

    @Test func dotsYieldToStreamedBubbleFlightAndNavigation() {
        #expect(!gates { $0.voiceState = .processing; $0.showStreamedCursorBubble = true }.dotsThinking)
        #expect(!gates { $0.voiceState = .processing; $0.isHelpiiCursorFlying = true }.dotsThinking)
        #expect(!gates(mode: .navigatingToTarget) { $0.voiceState = .processing }.dotsThinking)
        #expect(!gates(coach: true) { $0.voiceState = .processing }.dotsThinking)
    }

    @Test func respondingDrawsTheTriangleAndNoBars() {
        let g = gates { $0.voiceState = .responding }
        #expect(g.triangleOpacity == 1)
        #expect(!g.waveformShows)
        #expect(!g.dotsShow)
    }

    @Test func mergeIsVetoedByEachCondition() {
        #expect(!gates(coach: true).mergesIntoTriangleWhenDone)
        #expect(!gates(pen: true).mergesIntoTriangleWhenDone)
        #expect(!gates(mode: .pointingAtTarget).mergesIntoTriangleWhenDone)
        #expect(!gates { $0.isHelpiiCursorFlying = true }.mergesIntoTriangleWhenDone)
        #expect(!gates { $0.isAlwaysOnVoiceModeEnabled = true }.mergesIntoTriangleWhenDone)
        #expect(!gates { $0.voiceState = .listening }.mergesIntoTriangleWhenDone)
        #expect(!gates { $0.isHelpiiCursorDocked = true }.mergesIntoTriangleWhenDone)
    }

    @Test func dockedAfterFirstTurnDrawsNothing() {
        let g = gates {
            $0.isHelpiiCursorDocked = true
            $0.hasUserCompletedFirstVoiceTurn = true
        }
        #expect(g.triangleOpacity == 0)
        #expect(!g.waveformShows)
    }

    @Test func dockedHiddenListeningShowsBarsOnlyWithAlwaysOn() {
        let hidden = gates {
            $0.isHelpiiCursorDocked = true
            $0.voiceState = .listening
        }
        #expect(hidden.dockedHidden)
        #expect(!hidden.waveformShows)
        let alwaysOn = gates {
            $0.isHelpiiCursorDocked = true
            $0.voiceState = .listening
            $0.isAlwaysOnVoiceModeEnabled = true
        }
        #expect(alwaysOn.waveformShows)
    }

    @Test func dwellRingReplacesTheTriangleOnlyWhenIdleFollowing() {
        let dwell = CursorBodyExtras(isNotchHoverDwelling: true)
        #expect(gates(extras: dwell).dwellRingShows)
        #expect(!gates(extras: dwell) { $0.isCursorDetached = true }.dwellRingShows)
        #expect(!gates(extras: dwell) { $0.voiceState = .listening }.dwellRingShows)
        let sendOff = CursorBodyExtras(isNotchHoverDwelling: true, isOnboardingInterviewSendOffInProgress: true)
        #expect(gates(extras: sendOff) { $0.voiceState = .listening }.dwellRingShows)
        #expect(!gates(mode: .pointingAtTarget, extras: dwell).dwellRingShows)
        #expect(!gates(coach: true, extras: dwell).dwellRingShows)
    }

    @Test func absentFromThisScreenDrawsNothing() {
        let g = gates(onScreen: false) { $0.voiceState = .listening }
        #expect(!g.active)
        #expect(!g.waveformShows)
        #expect(g.triangleOpacity == 0)
    }

    @Test func dotsScaleIsDetachedTimesHover() {
        #expect(gates().dotsScale == 1)
        #expect(gates { $0.isCursorDetached = true }.dotsScale == 1.2)
        #expect(close(gates { $0.isCursorDetached = true; $0.isDetachedCursorHovered = true }.dotsScale, 1.2 * 1.083))
    }
}

@Suite struct CursorTriangleStyleTests {
    @Test func restingStyle() {
        let style = CursorTriangleStyle(rotationDegrees: -35, flightScale: 1, isDetached: false, isHovered: false)
        #expect(style.rotationDegrees == -35)
        #expect(style.glowRadius == 8)
        #expect(style.bloomOpacity == 0)
        #expect(style.bloomRadius == 0)
        #expect(style.scale == 1)
        #expect(CursorTriangleStyle.frameSide == 16)
    }

    @Test func glowRadiusBranches() {
        #expect(close(CursorTriangleStyle.glowRadius(flightScale: 1.3, isDetached: false), 14))
        #expect(close(CursorTriangleStyle.glowRadius(flightScale: 0.6875, isDetached: false), 1.75))
        #expect(CursorTriangleStyle.glowRadius(flightScale: 1, isDetached: true) == 14)
    }

    @Test func detachedAndHoverStack() {
        let detached = CursorTriangleStyle(rotationDegrees: -35, flightScale: 1, isDetached: true, isHovered: false)
        #expect(detached.scale == 1.2)
        #expect(detached.bloomOpacity == 0.45)
        #expect(detached.bloomRadius == 28)
        #expect(detached.rotationDegrees == -35)
        let hovered = CursorTriangleStyle(rotationDegrees: -35, flightScale: 1, isDetached: true, isHovered: true)
        #expect(hovered.rotationDegrees == -29)
        #expect(close(hovered.scale, 1.2 * 1.083))
        let hoverIgnoredWhenAttached = CursorTriangleStyle(
            rotationDegrees: -35, flightScale: 1, isDetached: false, isHovered: true)
        #expect(hoverIgnoredWhenAttached.rotationDegrees == -35)
        #expect(hoverIgnoredWhenAttached.scale == 1)
    }

    @Test func rotationAnimationTable() {
        typealias S = CursorTriangleStyle
        #expect(S.rotationAnimation(isIdentityJump: true, isHelpiiDockSettleActive: true, mode: .followingCursor) == .none)
        #expect(S.rotationAnimation(isIdentityJump: false, isHelpiiDockSettleActive: true, mode: .navigatingToTarget) == .easeInOut(0.28))
        #expect(S.rotationAnimation(isIdentityJump: false, isHelpiiDockSettleActive: false, mode: .navigatingToTarget) == .none)
        #expect(S.rotationAnimation(isIdentityJump: false, isHelpiiDockSettleActive: false, mode: .followingCursor) == .easeInOut(0.3))
        #expect(S.rotationAnimation(isIdentityJump: false, isHelpiiDockSettleActive: false, mode: .pointingAtTarget) == .easeInOut(0.3))
    }

    @Test func tintIsExactInSRGB() {
        let (r, g, b) = OverlayCursorColorChoice.blue.sRGB
        let color = OverlayCursorColorChoice.blue.cgColor
        #expect(color.components == [CGFloat(r), CGFloat(g), CGFloat(b), 1])
        #expect(color.colorSpace?.name == CGColorSpace.sRGB)
    }
}

@Suite struct PowerUpWiggleTests {
    @Test func addedTracks() {
        let t = PowerUpWiggle.tracks(.added)
        #expect(t.scale.map(\.value) == [0.82, 1.45, 1.12, 1])
        #expect(t.scale.map(\.duration) == [0.04, 0.14, 0.18, 0.30])
        #expect(t.angle.map(\.value) == [0, -7, 5, -2, 0])
        #expect(t.angle.map(\.duration) == [0.04, 0.10, 0.12, 0.10, 0.26])
        #expect(t.yOffset.map(\.value) == [-7, -11, 5, 0])
        #expect(t.yOffset.map(\.duration) == [0.04, 0.12, 0.26, 0.24])
        #expect(t.xOffset.map(\.value) == [0, 2, -1, 0])
        #expect(t.xOffset.map(\.duration) == [0.04, 0.10, 0.14, 0.28])
    }

    @Test func removedTracks() {
        let t = PowerUpWiggle.tracks(.removed)
        #expect(t.scale.map(\.value) == [1, 0.84, 0.94, 1])
        #expect(t.scale.map(\.duration) == [0.04, 0.12, 0.12, 0.22])
        #expect(t.angle.map(\.value) == [0, 7, -8, 3, 0])
        #expect(t.angle.map(\.duration) == [0.04, 0.08, 0.10, 0.08, 0.18])
        #expect(t.yOffset.map(\.value) == [0, -2, 2, 0])
        #expect(t.yOffset.map(\.duration) == [0.04, 0.10, 0.14, 0.20])
        #expect(t.xOffset.map(\.value) == [0, -2, 2, 0])
        #expect(t.xOffset.map(\.duration) == [0.04, 0.08, 0.10, 0.20])
    }

    @Test func everyTrackEndsAtRest() {
        for direction in [PowerUpWiggle.Direction.added, .removed] {
            let t = PowerUpWiggle.tracks(direction)
            #expect(t.scale.last?.value == 1)
            #expect(t.angle.last?.value == 0)
            #expect(t.yOffset.last?.value == 0)
            #expect(t.xOffset.last?.value == 0)
        }
        let values = PowerUpWiggle.Values()
        #expect(values.scale == 1)
        #expect(values.angle == 0)
    }

    @Test func biasStepsAndClamps() {
        #expect(close(PowerUpWiggle.nextBias(0, direction: .added), 0.09))
        #expect(close(PowerUpWiggle.nextBias(0, direction: .removed), -0.1))
        #expect(PowerUpWiggle.nextBias(0.4, direction: .added) == 0.42)
        #expect(PowerUpWiggle.nextBias(-0.15, direction: .removed) == -0.18)
    }
}
