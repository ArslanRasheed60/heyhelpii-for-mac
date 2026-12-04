import CoreGraphics
import CursorMotionKit
import Foundation
import NotchChatUI
import NotchCore
import NotchUI
import OnboardingKit
import AppCore
import Testing

@testable import SurfacesApp

/// Cursor and notch checks, through the real compositions over fakes.
@MainActor
@Suite(.serialized)
struct CursorNotchAuditTests {
    // MARK: Guided target

    @Test func aGuidedTargetLeavesDetectedFieldsAloneAndDrawsItsOwnRing() {
        let h = Harness()
        defer { h.cleanUp() }
        h.startCursorAndNotch()
        let id = UUID()
        // Global bottom-left: 40 x 20 at (300, 900). Local top-left in a 982 tall display: y 62...82.
        h.surfaces.setGuidedTarget(
            id: id, screenLocation: CGPoint(x: 320, y: 910), radius: 74, elementFrame: CGRect(x: 300, y: 900, width: 40, height: 20), label: "Save")
        let state = h.surfaces.cursor.model.state
        #expect(state.activeGuidedTargetID == id)
        #expect(state.detectedElementScreenLocation == nil && state.detectedElementDisplayFrame == nil && state.detectedElementBubbleText == nil)
        let visual = h.surfaces.cursor.controllers[0].surface.snapshot.surface.guidedTarget
        #expect(visual?.radius == 74)
        #expect(visual?.label == "Save")
        #expect(visual?.elementFrame == CGRect(x: 300, y: 62, width: 40, height: 20))
        #expect(visual?.center == CGPoint(x: 320, y: 72))
        // Without a frame: the radius alone.
        h.surfaces.setGuidedTarget(id: id, screenLocation: CGPoint(x: 320, y: 910), radius: 90, elementFrame: nil, label: nil)
        #expect(h.surfaces.cursor.controllers[0].surface.snapshot.surface.guidedTarget?.elementFrame == nil)
        #expect(h.surfaces.cursor.controllers[0].surface.snapshot.surface.guidedTarget?.radius == 90)
    }

    @Test func aFinishedReturnClearsDetectedFields() {
        let h = Harness()
        defer { h.cleanUp() }
        h.startCursorAndNotch()
        h.surfaces.cursor.model.mutate {
            $0.detectedElementScreenLocation = CGPoint(x: 1, y: 2)
            $0.detectedElementBubbleText = "x"
        }
        h.surfaces.cursor.controllers[0].onOutput?(.returnFinished)
        #expect(h.surfaces.cursor.model.state.detectedElementScreenLocation == nil)
        #expect(h.surfaces.cursor.model.state.detectedElementBubbleText == nil)
    }

    // MARK: Overlay gates

    @Test func theOverlayWaitsForOnboardingAndPermissions() {
        let h = Harness()
        defer { h.cleanUp() }
        h.surfaces.cursor.start()
        h.surfaces.showOverlayAtLaunchIfAllowed()
        #expect(h.overlays.isEmpty)  // Not onboarded.
        h.onboard()
        h.permissions.granted = []
        h.surfaces.showOverlayAtLaunchIfAllowed()
        #expect(h.overlays.isEmpty)  // No permissions.
        h.permissions.granted = Set(PermissionKind.allCases)
        h.defaults.set(false, forKey: CursorDefaultsKeys.cursorEnabled)
        h.surfaces.cursor.syncFlagsFromDefaults()
        h.surfaces.showOverlayAtLaunchIfAllowed()
        #expect(h.overlays.isEmpty)  // Disabled.
        h.defaults.set(true, forKey: CursorDefaultsKeys.cursorEnabled)
        h.surfaces.cursor.syncFlagsFromDefaults()
        h.surfaces.showOverlayAtLaunchIfAllowed()
        #expect(h.overlays.count == 1)
        #expect(h.surfaces.cursor.model.isOverlayVisible)
    }

    @Test func startingOnboardingShowsTheOverlayForItsFirstAppearance() {
        let h = Harness()
        defer { h.cleanUp() }
        h.surfaces.cursor.start()
        #expect(!h.surfaces.cursor.lifecycle.hasShownOverlayBefore)
        h.surfaces.onboarding.startOnboarding()
        #expect(h.surfaces.cursor.lifecycle.hasShownOverlayBefore)
        #expect(h.surfaces.cursor.controllers.count == 1)
    }

    @Test func aDisabledCursorHidesOneSecondAfterATurnButNotDuringOne() {
        let h = Harness()
        defer { h.cleanUp() }
        h.startCursorAndNotch()
        let cursor = h.surfaces.cursor
        cursor.model.mutate { $0.isHelpiiCursorEnabled = false }
        cursor.showBubble("hello")
        cursor.scheduleTransientHide()
        h.advance(1.5)
        #expect(cursor.model.isOverlayVisible)  // The bubble holds it, polled each 0.2 s.
        cursor.hideBubble()
        h.advance(0.2)
        h.advance(0.9)
        #expect(cursor.model.isOverlayVisible)
        h.advance(0.2)
        #expect(!cursor.model.isOverlayVisible)
        #expect(cursor.controllers.isEmpty)
    }

    @Test func anEnabledCursorHasNoTransientHide() {
        let h = Harness()
        defer { h.cleanUp() }
        h.startCursorAndNotch()
        h.surfaces.cursor.scheduleTransientHide()
        h.advance(5)
        #expect(h.surfaces.cursor.model.isOverlayVisible)
    }

    @Test func rebuildingOverlaysDropsTheDeadControllers() {
        let h = Harness()
        defer { h.cleanUp() }
        h.startCursorAndNotch()
        let first = h.surfaces.cursor.controllers[0]
        h.surfaces.cursor.lifecycle.displayParametersChanged()
        h.surfaces.cursor.lifecycle.displayParametersChanged()
        #expect(h.surfaces.cursor.controllers.count == 1)
        #expect(h.surfaces.cursor.controllers[0] !== first)
    }

    @Test func aShakeFlagWrittenOutsideAppliesAndTurningItOffReattaches() {
        let h = Harness()
        defer { h.cleanUp() }
        h.startCursorAndNotch()
        let cursor = h.surfaces.cursor
        h.defaults.set(true, forKey: CursorDefaultsKeys.shakeToDetach)
        cursor.syncFlagsFromDefaults()
        #expect(cursor.model.state.isShakeToDetachEnabled)
        cursor.model.detach(globalRect: CGRect(x: 10, y: 10, width: 20, height: 20))
        #expect(cursor.model.state.isCursorDetached)
        h.defaults.set(false, forKey: CursorDefaultsKeys.shakeToDetach)
        cursor.syncFlagsFromDefaults()
        #expect(!cursor.model.state.isShakeToDetachEnabled)
        #expect(!cursor.model.state.isCursorDetached)
    }

    // MARK: Bubble

    @Test func aBubbleStartsAtZeroThenRisesWithItsTextStreaming() {
        let h = Harness()
        defer { h.cleanUp() }
        h.startCursorAndNotch()
        let cursor = h.surfaces.cursor
        cursor.showBubble("okay see you <3")
        #expect(cursor.model.state.streamedCursorBubbleOpacity == 0)
        #expect(cursor.content.streamedCursorBubbleText == "okay ")
        h.advance(0.02)
        #expect(cursor.model.state.streamedCursorBubbleOpacity == 1)
        h.advance(0.33)
        h.advance(0.33)
        h.advance(0.33)
        #expect(cursor.content.streamedCursorBubbleText == "okay see you <3")
    }

    @Test func theVoiceLanesBubbleRisesFromZeroToo() {
        let h = Harness()
        defer { h.cleanUp() }
        h.startCursorAndNotch()
        let state = h.environment.companionState
        state.cursorBubbleText = "hi"
        state.showsCursorBubble = true
        h.surfaces.cursor.apply(state)
        #expect(h.surfaces.cursor.model.state.streamedCursorBubbleOpacity == 0)
        h.advance(0.02)
        #expect(h.surfaces.cursor.model.state.streamedCursorBubbleOpacity == 1)
    }

    // MARK: Sizing

    private func peekSize(_ h: Harness) -> CGSize? {
        h.surfaces.notch.shell.windows.instances[Harness.screenID]?.panelState.visibleSize
    }

    @Test func anOpenFullReplySizesTheChatPeek() throws {
        let h = Harness()
        defer { h.cleanUp() }
        h.onboard()
        h.startCursorAndNotch()
        let notch = h.surfaces.notch
        notch.mutatePresenter { $0.requestPeekOpen(now: $1) }
        notch.mutatePresenter { presenter, _ in presenter.tabs.select(.chat) }
        let chatHeight = peekSize(h)?.height
        let entry = try #require(notch.handOffs.recordCameBack(jobID: "j", title: "T", outcome: .finished, fullReply: String(repeating: "x", count: 1300)))
        notch.mutatePresenter { $0.openFullReply(entryID: entry.id, source: nil, now: $1) }
        notch.mutatePresenter { presenter, _ in presenter.tabs.fullReplyContentHeight = 200 }
        #expect(notch.shell.environment.sizingInputs.peek.expandedReply?.contentHeight == 200)
        #expect(peekSize(h)?.width == 820)  // Long text is wide.
        #expect(abs((peekSize(h)?.height ?? 0) - (37 + 4 + 200 + 64 + 6)) < 0.001)
        #expect(peekSize(h)?.height != chatHeight)
        notch.mutatePresenter { presenter, _ in presenter.tabs.fullReplyContentHeight = nil }
        #expect(notch.shell.environment.sizingInputs.peek.expandedReply == nil)
    }

    @Test func homeGrowsAroundAVisibleFrontCard() {
        let h = Harness()
        defer { h.cleanUp() }
        h.onboard()
        h.startCursorAndNotch()
        let notch = h.surfaces.notch
        notch.mutatePresenter { $0.requestPeekOpen(now: $1) }
        notch.mutatePresenter { presenter, _ in presenter.tabs.select(.home) }
        let bare = peekSize(h)
        NotificationCenter.default.post(
            name: Notification.Name(NotchNotificationName.topArcFrontCardSizeChanged), object: nil, userInfo: ["size": CGSize(width: 345.8, height: 219.8)])
        #expect(peekSize(h) == bare)  // No card in the deck.
        notch.isHomeFrontCardVisible = { true }
        notch.refresh()
        #expect(abs((peekSize(h)?.height ?? 0) - (37 + 64 + 44 + 20 + 219.8 + 22)) < 0.001)
        #expect(peekSize(h)?.width == max(bare?.width ?? 0, 345.8 + 56))
    }

    @Test func liveDataReachesTheSizeInputs() {
        let h = Harness()
        defer { h.cleanUp() }
        h.startCursorAndNotch()
        let notch = h.surfaces.notch
        notch.setRunningTasks([NotchLeadingTask(seed: "a", title: "Job")])
        notch.ownInputs.driveConsentSizing = NotchDriveConsentSizing(goal: "Book it.", note: "Hands off.")
        notch.refresh()
        let inputs = notch.shell.environment.sizingInputs
        #expect(inputs.driveConsent == NotchDriveConsentSizing(goal: "Book it.", note: "Hands off."))
        notch.presentUpdate(NotchUpdateCard(railKey: "r", kind: .done, seed: "s", title: "T", body: "Body", previewPaths: ["/p"]))
        #expect(notch.shell.environment.sizingInputs.updateCard == NotchUpdateCardSizing(kind: .done, bodyText: "Body", hasPreview: true))
    }

    // MARK: Docked strip

    @Test func theCoverageProbeReachesThePresenterAndRerunsOnItsDelays() {
        let h = Harness()
        var covered = true
        var probes = 0
        h.dockedStripProbe = {
            probes += 1
            return covered
        }
        defer { h.cleanUp() }
        h.startCursorAndNotch()
        let notch = h.surfaces.notch
        #expect(notch.shell.presenter.dockedStripWouldCoverFrontmostAppMenuItems)
        covered = false
        let before = probes
        notch.scheduleDockedStripReprobes()
        h.advance(1.5)
        #expect(probes == before + 1)
        #expect(!notch.shell.presenter.dockedStripWouldCoverFrontmostAppMenuItems)
        h.advance(13.5)
        #expect(probes == before + 4)
    }

    // MARK: Overlay coordinator, resting mark, chime

    @Test func localInputEndsAnEngagement() {
        let h = Harness()
        defer { h.cleanUp() }
        h.startCursorAndNotch()
        let notch = h.surfaces.notch
        _ = notch.shell.overlay.noteActivation(pid: 44, bundleID: "com.apple.Spotlight", now: h.now)
        #expect(notch.shell.overlay.isEngaged(now: h.now))
        notch.localInputEvent()
        #expect(!notch.shell.overlay.isEngaged(now: h.now))
    }

    @Test func theRestingMarkWaitsOutTheIntroAndTheTour() {
        let h = Harness()
        defer { h.cleanUp() }
        h.onboard()
        h.startCursorAndNotch()
        let notch = h.surfaces.notch
        notch.refresh()
        #expect(notch.shell.presenter.world.isRestingMarkAllowed)
        notch.onboardingSnapshot = { $0.isOnboardingIntroSequenceActive = true }
        notch.refresh()
        #expect(!notch.shell.presenter.world.isRestingMarkAllowed)
        notch.onboardingSnapshot = { $0.tutorialPhase = .running(.textMode) }
        notch.refresh()
        #expect(!notch.shell.presenter.world.isRestingMarkAllowed)
    }

    @Test func sendingLeavesTheChimeToTheCompanionsSubmit() {
        let h = Harness()
        defer { h.cleanUp() }
        h.surfaces.notch.composerHost.submitText("hi", attachments: [], context: .notchTakeover)
        #expect(h.companion.submitted.first?.0 == "hi")
        #expect(!h.sound.chimes.contains { $0.0 == .textSend })
    }

    @Test func aMorningNarrationHoldsUntilItsVoiceTurnEnds() {
        let h = Harness()
        defer { h.cleanUp() }
        h.startCursorAndNotch()
        let notch = h.surfaces.notch
        notch.morningNarrationBegan()
        #expect(!notch.ownInputs.isMorningNoticeNarrating)  // No notice.
        notch.ownInputs.hasMorningSuggestionsNotice = true
        notch.morningNarrationBegan()
        #expect(notch.shell.presenter.world.isMorningNoticeNarrating)
        h.environment.companionState.voiceState = .responding
        notch.refresh()
        #expect(notch.shell.presenter.world.isMorningNoticeNarrating)
        h.environment.companionState.voiceState = .idle
        notch.refresh()
        #expect(!notch.ownInputs.isMorningNoticeNarrating)
    }
}

@MainActor
@Suite(.serialized)
struct CursorBubbleStreamTests {
    @Test func pausesFollowTheTokensLastCharacter() {
        typealias C = CursorCoordinator
        #expect(C.bubbleTokenPause("morning. ") == 0.32 && C.bubbleTokenPause("yes! ") == 0.32 && C.bubbleTokenPause("why? ") == 0.32)
        #expect(C.bubbleTokenPause("well, ") == 0.205 && C.bubbleTokenPause("so; ") == 0.205 && C.bubbleTokenPause("note: ") == 0.205)
        #expect(abs(C.bubbleTokenPause("hi ") - 0.132) < 1e-9)
        #expect(abs(C.bubbleTokenPause("extraordinarily ") - 0.212) < 1e-9)  // ten characters at most
        #expect(C.bubbleTokenPause(" ") == 0.06)
        #expect(C.bubbleTokens("good morning. hi") == ["good ", "morning. ", "hi"])
    }

    @Test func aHeldBubbleStaysUntilTheHoldAfterItsTextThenFades() {
        let h = Harness()
        defer { h.cleanUp() }
        h.startCursorAndNotch()
        let cursor = h.surfaces.cursor
        cursor.showBubble("good morning. hi", hold: 5, fadeOut: 0.3)
        #expect(cursor.content.streamedCursorBubbleText == "good ")
        h.advance(0.153)  // "good": 0.112 + 4 × 0.01.
        #expect(cursor.content.streamedCursorBubbleText == "good morning. ")
        h.advance(0.32)  // A full stop.
        #expect(cursor.content.streamedCursorBubbleText == "good morning. hi")
        // The last pause (0.132) ends at 0.604; the hold of 5 starts there.
        h.advance(5.0)
        #expect(cursor.model.state.showStreamedCursorBubble && cursor.model.state.streamedCursorBubbleOpacity > 0)
        h.advance(0.2)
        #expect(cursor.model.state.streamedCursorBubbleOpacity == 0)
        h.advance(0.31)
        #expect(!cursor.model.state.showStreamedCursorBubble)
    }
}
