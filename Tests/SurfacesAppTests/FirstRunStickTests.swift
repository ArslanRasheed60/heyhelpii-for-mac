import HelpiiSound
import CursorLayers
import CursorMotionKit
import EdgeDeckKit
import HelpiiModel
import Foundation
import NotchChatUI
import NotchCore
import NotchUI
import OnboardingKit
import AppCore
import SettingsKit
import SystemContext
import Testing
@testable import SurfacesApp

/// The places first run could stick, through the composition over fakes. Wiring only, nothing live.
@MainActor @Suite(.serialized) struct FirstRunStickTests {
    /// A relaunch grants through `refreshPermissions`, with no poll.
    @Test func aGrantSeenOutsideThePollStillMovesOnToTheNextCard() {
        let h = Harness()
        defer { h.cleanUp() }
        let onboarding = h.surfaces.onboarding
        h.permissions.granted = []
        onboarding.refreshPermissions()
        #expect(onboarding.permissions.celebrating == nil)
        h.permissions.granted = [.microphone, .accessibility, .screenRecording]
        onboarding.refreshPermissions()
        #expect(onboarding.permissions.card?.showsSuccessTreatment == true)
        h.advance(1.1)
        #expect(onboarding.permissions.card?.showsSuccessTreatment == true)
        h.advance(0.2)
        let card = onboarding.permissions.card
        #expect(card?.showsSuccessTreatment == false)
        #expect(card?.kind == .screenContent)
        #expect(card?.isPrimaryActionEnabled == true)
    }

    /// A launch with partial grants: the machine celebrates inside `init`.
    @Test func aCelebrationFromTheLaunchItselfEnds() {
        let h = Harness()
        defer { h.cleanUp() }
        #expect(h.surfaces.onboarding.permissions.celebrating != nil)
        h.advance(1.3)
        #expect(h.surfaces.onboarding.permissions.celebrating == nil)
    }

    private func walkToGate(_ h: Harness) {
        h.environment.defaults.set(true, forKey: OnboardingDefaultsKey.introDismissed)
        h.startCursorAndNotch()
        let onboarding = h.surfaces.onboarding
        onboarding.markProviderConnected()
        onboarding.acknowledgePermissionIntro()
        onboarding.startOnboarding()
    }

    @Test func theIntroSequenceEndsAtTheGateNotBefore() {
        let h = Harness()
        defer { h.cleanUp() }
        walkToGate(h)
        let notch = h.surfaces.notch
        #expect(notch.shell.presenter.world.isOnboardingIntroSequenceActive)
        h.video.onEnded?()
        h.advance(OnboardingSequence.videoEndToGate - 0.5)
        notch.refresh()
        #expect(notch.shell.presenter.world.isOnboardingIntroSequenceActive)
        h.advance(0.6)
        #expect(h.surfaces.onboarding.tour.machine.phase == .invitePresented)
        #expect(!notch.shell.presenter.world.isOnboardingIntroSequenceActive)
        #expect(!notch.shell.presenter.world.isOnboardingIntroActive)
    }

    @Test func aMissingVideoStillReachesTheInvite() {
        let suite = TestSuites.take()
        defer { TestSuites.giveBack(suite) }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("surfaces-\(UUID().uuidString)", isDirectory: true)
        let environment = AppContext(
            paths: AppPaths(support: root), defaults: UserDefaults(suiteName: suite)!, assets: BundledAssets(roots: []), keys: FakeKeys(),
            capture: CaptureRegistry(policy: WindowCapturePolicy(allWindows: { [] })))
        let h = Harness(sharedEnvironment: environment)
        defer {
            h.cleanUp()
            UserDefaults().removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: root)
        }
        walkToGate(h)
        #expect(h.video.played.isEmpty)
        h.advance(OnboardingSequence.videoEndToGate + 0.1)
        #expect(h.surfaces.onboarding.tour.machine.phase == .invitePresented)
    }

    /// Once into history, and the state clears with no countdown.
    @Test func aReplyWithTheChatOpenLandsOnceAndClears() {
        let h = Harness()
        defer { h.cleanUp() }
        h.onboard()
        h.startCursorAndNotch()
        let notch = h.surfaces.notch
        notch.mutatePresenter { $0.openChatSession(via: .doubleControl, now: $1) }
        #expect(notch.shell.presenter.isNotchChatSessionOpen)
        var recorded: [String] = []
        let record = notch.responseModel.onMoveToHistory
        notch.responseModel.onMoveToHistory = {
            recorded.append($0)
            record($0)
        }
        let state = h.environment.companionState
        state.isTextResponseInProgress = true
        state.textResponseStreamingText = "answer"
        notch.refresh()
        state.textResponseHasFinishedStreaming = true
        notch.refresh()
        notch.refresh()
        notch.refresh()
        #expect(recorded == ["answer"])
        #expect(!notch.handOffs.entries.contains { $0.kind == .text })  // History, not a "Typed it in" row.
        #expect(!state.isTextResponseInProgress)
        #expect(!state.textResponseHasFinishedStreaming)
        #expect(state.textResponseStreamingText.isEmpty)
    }

    @Test func aTypedTurnFinishesTheTextStep() async {
        let h = Harness()
        defer { h.cleanUp() }
        h.startCursorAndNotch()
        let tour = h.surfaces.onboarding.tour
        tour.debugJump(to: .textMode)
        let state = h.environment.companionState
        state.isTextResponseInProgress = true
        state.textResponseStreamingText = "answer"
        state.textResponseHasFinishedStreaming = true
        #expect(tour.machine.runningStep == .textMode)
        for _ in 0..<50 { await Task.yield() }
        #expect(tour.machine.runningStep == .textMode)  // The reply is still up.
        h.surfaces.notch.dismissResponse(reason: "test")
        await tour.settle()
        #expect(tour.machine.runningStep != .textMode)
    }

    /// Typing disarms it.
    @Test func theTourComposerArmsTheCloseButtonsRing() async {
        let h = Harness()
        defer { h.cleanUp() }
        h.startCursorAndNotch()
        let tour = h.surfaces.onboarding.tour
        let notch = h.surfaces.notch
        tour.debugJump(to: .textMode)
        notch.refresh()
        #expect(notch.root.isTutorialTextModeStep)
        #expect(notch.root.tutorialComposerCountdownArmedAt == nil)

        tour.setComposerInputActive(true)
        tour.composerOpened()
        let armed = tour.machine.composerArmedAt
        #expect(armed != nil)
        notch.refresh()
        #expect(notch.shell.presenter.world.tutorialComposerCountdownArmedAt == armed)
        #expect(notch.root.tutorialComposerCountdownArmedAt == armed)

        tour.composerTyped("h")
        notch.refresh()
        #expect(notch.root.tutorialComposerCountdownArmedAt == nil)
    }

    @Test func aReplyDuringTheTourIsMarkedSo() {
        let h = Harness()
        defer { h.cleanUp() }
        h.startCursorAndNotch()
        h.surfaces.onboarding.tour.debugJump(to: .textMode)
        h.surfaces.notch.refresh()
        h.environment.companionState.isTextResponseInProgress = true
        h.surfaces.notch.refresh()
        #expect(h.surfaces.notch.responseModel.startedDuringOnboardingTour)
    }

    /// It comes back after.
    @Test func anApprovalDuringATypedReplyOnTheNonChatRouteShowsItsCard() async {
        let h = Harness()
        defer { h.cleanUp() }
        h.onboard()
        h.startCursorAndNotch()
        let notch = h.surfaces.notch
        h.surfaces.onboarding.tour.debugJump(to: .finale)
        let state = h.environment.companionState
        state.isTextResponseInProgress = true
        notch.refresh()
        #expect(!notch.shell.presenter.world.routesRepliesToChatWhenOnboarded)
        #expect(!notch.shell.presenter.presentation.isAgentPeek)
        let approvals = h.environment.approvals
        let task = Task { await approvals.request(ApprovalRequest(kind: .command, title: "Run", payload: "ls")) }
        for _ in 0..<400 where !notch.approvalCard.isAttached { try? await Task.sleep(nanoseconds: 2_000_000) }
        #expect(notch.shell.presenter.presentation.isAgentPeek)
        #expect(notch.approvalCard.isAttached)
        guard approvals.pending.count == 1 else {
            Issue.record("no request to resolve")
            return
        }
        notch.approvalCard.resolve(.allowOnce)
        #expect(await task.value == .allowOnce)
        for _ in 0..<400 where notch.shell.presenter.presentation.isAgentPeek { try? await Task.sleep(nanoseconds: 2_000_000) }
        #expect(!notch.shell.presenter.presentation.isAgentPeek)
    }

    @Test func theDrawnTourStartsCollapsed() async {
        let h = Harness()
        defer { h.cleanUp() }
        h.onboard()
        h.startCursorAndNotch()
        h.hoverOpenPeek()
        #expect(h.surfaces.notch.shell.presenter.presentation.isAgentPeek)
        h.surfaces.onboarding.beginDrawnTour(noteJSON: "{}")
        #expect(!h.surfaces.notch.shell.presenter.presentation.isAgentPeek)
        await h.surfaces.onboarding.endDrawnTour(outcome: .finished)
    }
}

/// `SurfacesDriveHost` over fakes.
@MainActor @Suite struct DriveHostWaitTests {
    private func host(quiet: @escaping () -> Bool = { true }, began: @escaping () -> Int?, h: Harness) -> SurfacesDriveHost {
        SurfacesDriveHost(
            notch: h.surfaces.notch, sound: h.sound, features: h.environment.features, acting: LiveSurfacesDriveActing(), quiet: quiet, audioBegan: began, clock: InstantClock())
    }

    @Test func speakWaitsForFirstAudioUpToTheLimit() async {
        let h = Harness()
        defer { h.cleanUp() }
        var reads = 0
        await host(began: {
            reads += 1
            return reads > 4 ? 1 : 0
        }, h: h).speak("line", limit: 1.6)
        #expect(reads == 5)
        #expect(h.companion.spoken == ["line"])

        var neverReads = 0
        await host(began: {
            neverReads += 1
            return 0
        }, h: h).speak("line", limit: 1.6)
        #expect(neverReads > 30 && neverReads < 36)  // 1.6 s at 50 ms.
    }

    @Test func voiceIdleNeedsAQuarterSecondAndHasALimit() async {
        let h = Harness()
        defer { h.cleanUp() }
        var pattern = [true, true, false] + Array(repeating: true, count: 20)
        var reads = 0
        await host(quiet: {
            reads += 1
            return pattern.removeFirst()
        }, began: { nil }, h: h).waitForVoiceIdle(limit: 5)
        #expect(reads == 8)  // Two, the break, then five polls of 50 ms.

        var busyReads = 0
        await host(quiet: {
            busyReads += 1
            return false
        }, began: { nil }, h: h).waitForVoiceIdle(limit: 5)
        #expect(busyReads > 95 && busyReads < 105)
    }
}
