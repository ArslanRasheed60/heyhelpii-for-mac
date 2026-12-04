import AppKit
import HelpiiSound
import Combine
import CursorLayers
import CursorMotionKit
import EdgeDeckKit
import Foundation
import NotchChatUI
import NotchCore
import NotchUI
import OnboardingKit
import AppCore
import SwiftUI
import Testing
@testable import SurfacesApp

@MainActor
@Suite(.serialized)
struct CursorPathTests {
    @Test func startMakesOneOverlayPerDisplayAndRegistersThePen() {
        let h = Harness()
        defer { h.cleanUp() }
        h.startCursorAndNotch()
        #expect(h.overlays.count == 1)
        #expect(h.overlays[0].ordered == 1)
        #expect(h.surfaces.cursor.controllers.count == 1)
        // The pen reaches this machine through the relay: a registered overlay answers a borrow.
        let borrowed = h.surfaces.penHandoff.borrow(frame: Harness.screenFrame, hint: nil)
        #expect(borrowed != nil)
        let unknown = h.surfaces.penHandoff.borrow(frame: CGRect(x: 9000, y: 0, width: 10, height: 10), hint: nil)
        #expect(unknown == nil)
    }

    @Test func companionStateReachesTheMachineThroughTheModel() {
        let h = Harness()
        defer { h.cleanUp() }
        h.startCursorAndNotch()
        let state = h.environment.companionState
        state.voiceState = .listening
        state.recordingSource = .inlineAgentFollowUp
        h.surfaces.cursor.apply(state)
        let machine = h.surfaces.cursor.controllers[0].machine
        #expect(machine.companion.voiceState == .listening)
        #expect(machine.companion.lastRecordingStartSource == .inlineAgentFollowUp)
        #expect(h.surfaces.cursor.controllers[0].surface.snapshot.visibility.companion.voiceState == .listening)
    }

    @Test func compatibilityModeHidesTheOverlay() {
        let h = Harness()
        defer { h.cleanUp() }
        h.startCursorAndNotch()
        h.environment.companionState.isSecureCommerceCompatibilityModeActive = true
        h.surfaces.cursor.apply(h.environment.companionState)
        #expect(h.surfaces.cursor.lifecycle.isCompatibilityModeActive)
        h.surfaces.cursor.lifecycle.refresh()
        #expect(h.surfaces.cursor.manager.entries.isEmpty)
    }

    @Test func detachedClickStartsAndStopsVoiceThroughTheInterface() {
        let h = Harness()
        defer { h.cleanUp() }
        h.startCursorAndNotch()
        let model = h.surfaces.cursor.model
        model.detach(globalRect: CGRect(x: 100, y: 100, width: 40, height: 40))
        #expect(h.detached.shown == CGRect(x: 90, y: 90, width: 60, height: 60))
        h.detached.onClick?()
        #expect(h.companion.captures == [.detachedCursorClick])
        h.environment.companionState.voiceState = .listening
        h.surfaces.cursor.apply(h.environment.companionState)
        h.detached.onClick?()
        #expect(h.companion.ends == 1)
    }

    @Test func goodbyeBubbleRunsToItsEnd() {
        let h = Harness()
        defer { h.cleanUp() }
        h.startCursorAndNotch()
        let model = h.surfaces.cursor.model
        model.dock()
        #expect(model.state.isHelpiiCursorSayingGoodbye)
        #expect(!h.surfaces.cursor.content.streamedCursorBubbleText.isEmpty)
        h.advance(20)
        #expect(!model.state.isHelpiiCursorSayingGoodbye)
        #expect(h.surfaces.cursor.content.streamedCursorBubbleText.isEmpty)
    }

    @Test func guidedTargetFlowsToTheDisplayHoldingIt() {
        let h = Harness()
        defer { h.cleanUp() }
        h.startCursorAndNotch()
        let id = UUID()
        h.surfaces.setGuidedTarget(id: id, screenLocation: CGPoint(x: 300, y: 300), radius: 74, elementFrame: nil, label: "here")
        #expect(h.surfaces.cursor.model.state.activeGuidedTargetID == id)
        #expect(h.surfaces.cursor.model.state.detectedElementBubbleText == nil)
        let visual = h.surfaces.cursor.controllers[0].surface.snapshot.surface.guidedTarget
        #expect(visual?.id == id)
        h.surfaces.setGuidedTarget(id: nil, screenLocation: nil, radius: 0, elementFrame: nil, label: nil)
        #expect(h.surfaces.cursor.model.state.activeGuidedTargetID == nil)
        #expect(h.surfaces.cursor.controllers[0].surface.snapshot.surface.guidedTarget == nil)
    }

    @Test func settingsServicesDriveTheOneModel() {
        let h = Harness()
        defer { h.cleanUp() }
        let services = h.surfaces.cursorSettingsServices
        services.cursorColorDidChange(hex: OverlayCursorColorChoice.green.hex)
        #expect(h.surfaces.cursor.model.state.cursorColor == .green)
        #expect(!services.isCursorDocked)
    }

    @Test func noticeBubbleSurvivesAVoiceStateChangeAndClearsOnTime() {
        let h = Harness()
        defer { h.cleanUp() }
        h.startCursorAndNotch()
        h.surfaces.showNotice(SurfaceNotice(text: "saved", duration: 2))
        h.environment.companionState.voiceState = .processing
        h.surfaces.cursor.apply(h.environment.companionState)
        #expect(h.surfaces.cursor.model.state.showStreamedCursorBubble)
        #expect(h.surfaces.cursor.content.streamedCursorBubbleText == "saved")
        h.advance(3)
        #expect(!h.surfaces.cursor.model.state.showStreamedCursorBubble)
    }
}

@MainActor
@Suite(.serialized)
struct NotchPathTests {
    @Test func startCreatesAPanelPerScreenAtTheNotchLevel() {
        let h = Harness()
        defer { h.cleanUp() }
        h.onboard()
        h.startCursorAndNotch()
        let host = h.notchHosts[Harness.screenID]
        #expect(host != nil)
        #expect(host?.level == NotchSystemOverlayLevels.notch)
        #expect(host?.silhouette.isEmpty == false)
        #expect(host?.store.state.visibleSize.width ?? 0 > 0)
    }

    @Test func hoverOpensThePeekAndAttachesTheApprovalCard() async {
        let h = Harness()
        defer { h.cleanUp() }
        h.onboard()
        h.startCursorAndNotch()
        #expect(!h.environment.approvals.hasSurface)
        h.hoverOpenPeek()
        #expect(h.surfaces.notch.root.presentation.isAgentPeek)
        #expect(h.environment.approvals.hasSurface)
        #expect(h.sound.chimes.contains { $0.0 == .textOpen })

        let center = h.environment.approvals
        let card = h.surfaces.notch.approvalCard
        let answer = Task { @MainActor in await center.request(ApprovalRequest(kind: .command, title: "run", payload: "rm -i x")) }
        for _ in 0..<2000 where center.pending.isEmpty { await Task.yield() }
        // A declined request leaves nothing to resolve, and awaiting it would never end.
        guard !center.pending.isEmpty else {
            Issue.record("the request never reached the center")
            return
        }
        #expect(card.current?.payload == "rm -i x")
        card.resolve(.allowOnce)
        #expect(await answer.value == .allowOnce)

        h.surfaces.notch.mutatePresenter { $0.collapse(now: $1) }
        #expect(!h.environment.approvals.hasSurface)
    }

    @Test func peekTabsStayOneStateWithThePresenter() {
        let h = Harness()
        defer { h.cleanUp() }
        h.onboard()
        h.startCursorAndNotch()
        h.surfaces.notch.peek.select(.settings)
        #expect(h.surfaces.notch.shell.presenter.tabs.selected == .settings)
        h.surfaces.notch.mutatePresenter { presenter, _ in presenter.tabs.select(.chat) }
        #expect(h.surfaces.notch.peek.tabs.selected == .chat)
    }

    @Test func composerSendGoesThroughTheCompanionSeamAndCloses() {
        let h = Harness()
        defer { h.cleanUp() }
        h.onboard()
        h.startCursorAndNotch()
        let notch = h.surfaces.notch
        notch.mutatePresenter { $0.openTextInput(agentFollowUp: false, now: $1) }
        #expect(notch.root.presentation == .textInput)
        notch.takeoverComposer.setText("  hello  ")
        notch.takeoverComposer.send()
        #expect(h.companion.submitted.first?.0 == "hello")
        // The companion's submit plays the send chime; the notch does not play it again.
        #expect(!h.sound.chimes.contains { $0.0 == .textSend })
        #expect(notch.root.presentation != .textInput)
    }

    @Test func composerLineCountResizesThePanel() {
        let h = Harness()
        defer { h.cleanUp() }
        h.onboard()
        h.startCursorAndNotch()
        let notch = h.surfaces.notch
        notch.mutatePresenter { $0.openTextInput(agentFollowUp: false, now: $1) }
        let before = h.notchHosts[Harness.screenID]!.store.state.visibleSize.height
        notch.composerHost.setExtraLineCount(3, context: .notchTakeover)
        let after = h.notchHosts[Harness.screenID]!.store.state.visibleSize.height
        #expect(after > before)
    }

    @Test func streamedReplyDrivesTheResponseSurfaceBeforeOnboardingEnds() {
        let h = Harness()
        defer { h.cleanUp() }
        h.defaults.set(true, forKey: OnboardingCoordinator.providerConnectedKey)
        h.defaults.set(true, forKey: OnboardingDefaultsKey.introDismissed)
        h.startCursorAndNotch()
        let state = h.environment.companionState
        state.isTextResponseInProgress = true
        state.textResponseStreamingText = "answer"
        h.surfaces.notch.refresh()
        #expect(h.surfaces.notch.responseModel.text == "answer")
        #expect(h.surfaces.notch.shell.presenter.world.notchTextResponseInProgress)
        state.textResponseHasFinishedStreaming = true
        h.surfaces.notch.refresh()
        #expect(h.surfaces.notch.responseModel.hasFinishedStreaming)
    }

    @Test func voiceStateMapsOntoActivityPresentation() {
        let h = Harness()
        defer { h.cleanUp() }
        h.onboard()
        h.startCursorAndNotch()
        h.environment.companionState.voiceState = .listening
        h.surfaces.notch.refresh()
        #expect(h.surfaces.notch.root.presentation == .liveEvent(.activityListening))
        h.environment.companionState.voiceState = .processing
        h.surfaces.notch.refresh()
        #expect(h.surfaces.notch.root.presentation == .liveEvent(.activityThinking))
    }

    @Test func noticesShowAndExpireOnTheirTimers() {
        let h = Harness()
        defer { h.cleanUp() }
        h.onboard()
        h.startCursorAndNotch()
        let notch = h.surfaces.notch
        notch.ownInputs.clipboardNoticeTitle = "Copied"
        #expect(notch.root.presentation == .liveEvent(.dictationCopiedToClipboard(title: "Copied")))
        h.advance(NotchNotices.clipboardLifetime + 0.1)
        notch.refresh()
        #expect(notch.ownInputs.clipboardNoticeTitle == nil)
        #expect(notch.root.presentation != .liveEvent(.dictationCopiedToClipboard(title: "Copied")))
    }

    @Test func replayFromTheNotchGoesToLessonsNotAWindowKey() {
        let h = Harness()
        defer { h.cleanUp() }
        h.surfaces.notch.chatServices.replayDrawing(lessonID: "L1", onWhiteBoard: true)
        #expect(h.work.replayed.first?.0 == "L1")
        #expect(h.work.replayed.first?.1 == true)
        #expect(h.work.openedHome.isEmpty)
    }

    @Test func expandToWindowCarriesTheNotchRectWhenLaidOut() {
        let h = Harness()
        defer { h.cleanUp() }
        h.surfaces.notch.chatServices.expandToWindow(from: "chat", key: nil)
        #expect(h.work.openedHome == [nil])
        #expect(h.work.homeSourceRects.count == 1)
    }

    @Test func chatServicesRouteToTheRightLane() throws {
        let h = Harness()
        defer { h.cleanUp() }
        let services = h.surfaces.notch.chatServices
        let record = ConversationRecord(title: "c")
        try h.environment.conversations.save(record)
        try h.environment.conversations.setSelectedID(record.id)
        services.submitChat(text: "main", attachments: [])
        #expect(h.companion.submitted.last?.2 == record.threadKey)
        let job = HeyHelpiiChatHandOff(kind: .started, jobID: "j1", title: "T", createdAt: Date())
        services.submitFollowUp(entry: job, text: "go", attachments: [], note: "")
        #expect(h.work.followUps.first?.0 == "j1")
        let thread = HeyHelpiiChatHandOff(kind: .text, title: "T", createdAt: Date())
        services.submitFollowUp(entry: thread, text: "again", attachments: [], note: "")
        #expect(h.companion.submitted.last?.0 == "again")
    }

    @Test func chatShowsTheSelectedConversationWhenOpen() throws {
        let h = Harness()
        defer { h.cleanUp() }
        h.onboard()
        var record = ConversationRecord(title: "c")
        record.messages = [
            ConversationMessage(role: .user, text: "hi"), ConversationMessage(role: .tool, text: "drop me"),
            ConversationMessage(role: .assistant, text: "hello"),
        ]
        try h.environment.conversations.save(record)
        try h.environment.conversations.setSelectedID(record.id)
        h.startCursorAndNotch()
        h.hoverOpenPeek()
        h.surfaces.notch.peek.select(.chat)
        h.surfaces.notch.refresh()
        #expect(h.surfaces.notch.chatView.messages.map(\.content) == ["hi", "hello"])
    }

    /// Seen live: switching the open peek to the chat tab showed only hand-offs until some unrelated refresh. The switch itself loads.
    @Test func switchingToTheChatTabLoadsTheConversation() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        h.onboard()
        var record = ConversationRecord(title: "c")
        record.messages = [ConversationMessage(role: .user, text: "hi"), ConversationMessage(role: .assistant, text: "hello")]
        try h.environment.conversations.save(record)
        try h.environment.conversations.setSelectedID(record.id)
        h.startCursorAndNotch()
        h.hoverOpenPeek()
        h.surfaces.notch.peek.select(.chat)  // No refresh() after it, as in the app.
        for _ in 0..<200 where h.surfaces.notch.chatView.messages.isEmpty { try? await Task.sleep(nanoseconds: 5_000_000) }
        #expect(h.surfaces.notch.chatView.messages.map(\.content) == ["hi", "hello"])
    }

    /// What was just sent shows in the open chat as soon as the voice lane saves it, with no other change of state to
    /// wait for, and once.
    @Test func aSentMessageShowsInTheOpenChatAtOnce() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        h.onboard()
        var record = ConversationRecord(title: "c")
        record.messages = [ConversationMessage(role: .user, text: "hi"), ConversationMessage(role: .assistant, text: "hello")]
        try h.environment.conversations.save(record)
        try h.environment.conversations.setSelectedID(record.id)
        h.startCursorAndNotch()
        h.hoverOpenPeek()
        h.surfaces.notch.peek.select(.chat)
        h.surfaces.notch.refresh()
        record.messages.append(ConversationMessage(role: .user, text: "right after"))
        try h.environment.conversations.save(record)
        h.environment.companionState.noteConversationSaved()
        for _ in 0..<400 where h.surfaces.notch.chatView.messages.count < 3 { try? await Task.sleep(nanoseconds: 5_000_000) }
        #expect(h.surfaces.notch.chatView.messages.map(\.content) == ["hi", "hello", "right after"])
    }

    @Test func handOffsPersistUnderTheSpinesRootWithALocalAccount() async {
        let h = Harness()
        defer { h.cleanUp() }
        h.surfaces.notch.handOffs.recordText("note", wasCopied: true)
        let url = HandOffFilePersistence(root: h.environment.paths.handOffRoot).fileURL(accountID: "local")
        for _ in 0..<200 where !FileManager.default.fileExists(atPath: url.path) { try? await Task.sleep(nanoseconds: 10_000_000) }
        #expect(FileManager.default.fileExists(atPath: url.path))
        #expect(url.path.hasPrefix(h.root.path))
    }

    @Test func everyOtherSurfaceBuildsAndOtherSlicesContentIsAsked() {
        let h = Harness()
        defer { h.cleanUp() }
        h.onboard()
        h.startCursorAndNotch()
        let notch = h.surfaces.notch
        let build = { (kind: NotchSurfaceKind, event: NotchLiveEvent) in
            _ = notch.otherSurface(kind, presentation: .liveEvent(event), top: 37)
        }
        build(.skillPinned, .skillPinned(count: 2))
        build(.sidecarLearningSuggestion, .spotifyVoiceTip)
        build(.mutedSpeakerVoiceReply, .voiceReplyMutedCopiedToClipboard(title: "x"))
        build(.documentAccess, .documentFolderAccessDenied(subtitle: "s", showsDontShowAgain: true))
        build(.helpiiUpdate, .helpiiUpdate(railKey: "k", kind: .done))
        build(.helpiiDrive, .helpiiDriveConsent(id: UUID()))
        build(.helpiiDrive, .helpiiDriving)
        build(.morningSuggestions, .morningSuggestions)
        build(.tutorialInvite, .onboardingTutorialInvite)
        #expect(h.content.driveConsent == [true, false])
        #expect(h.content.morningCalls == 1)
    }

    /// The real root over the real slots, laid out with no window: text input, response, peek and the onboarding card all evaluate.
    @Test func theRootEvaluatesEachSlotOffscreen() {
        let h = Harness()
        defer { h.cleanUp() }
        h.onboard()
        h.startCursorAndNotch()
        let notch = h.surfaces.notch
        let host = NSHostingView(rootView: h.notchHosts[Harness.screenID]!.root)
        host.frame = CGRect(x: 0, y: 0, width: 800, height: 600)
        for presentation in [NotchPresentation.textInput, .textResponse, .agentPeek, .onboardingPinned, .liveEvent(.activityListening)] {
            notch.root.presentation = presentation
            host.layoutSubtreeIfNeeded()
        }
        #expect(notch.root.presentation == .liveEvent(.activityListening))
    }

    @Test func actionsChangeTheInputsTheyOwn() {
        let h = Harness()
        defer { h.cleanUp() }
        h.onboard()
        h.startCursorAndNotch()
        let notch = h.surfaces.notch
        notch.ownInputs.microphoneNotice = MicrophoneTroubleNotice(title: "t", subtitle: "s", showsMicrophoneSettingsAction: true)
        notch.actions.openMicrophoneSettings()
        #expect(h.work.openedSettings.first == .some(.microphone))
        notch.actions.dismissMicrophoneNotice()
        #expect(notch.ownInputs.microphoneNotice == nil)
        notch.actions.readAloudToggled(true)
        #expect(h.defaults.bool(forKey: NotchPreferencesKey.libraryModeEnabled.rawValue))
    }

    @Test func pickerYieldOrdersEverythingOutAndBack() {
        let h = Harness()
        defer { h.cleanUp() }
        h.onboard()
        h.startCursorAndNotch()
        h.surfaces.setPickerYield(.windowPicker, active: true)
        #expect(h.surfaces.systemPickerYield.isYielding)
        #expect(h.notchHosts[Harness.screenID]!.orderedOut == 1)
        #expect(h.overlays[0].orderedOut == 1)
        h.surfaces.setPickerYield(.windowPicker, active: false)
        #expect(!h.surfaces.systemPickerYield.isYielding)
        #expect(h.notchHosts[Harness.screenID]!.isVisible)
    }

    @Test func lessonSurfacesReportTheVisibleNotch() {
        let h = Harness()
        defer { h.cleanUp() }
        h.onboard()
        h.startCursorAndNotch()
        #expect(h.surfaces.lessonNotchSurfaces.visibleSurface(onScreenFrame: Harness.screenFrame) != nil)
        #expect(h.surfaces.lessonNotchSurfaces.visibleSurface(onScreenFrame: CGRect(x: 9000, y: 0, width: 10, height: 10)) == nil)
    }
}

@MainActor
@Suite(.serialized)
struct EdgeDeckPathTests {
    private func job(_ id: String) -> DeckItem {
        DeckItem(subject: .job(id: id, isOffered: false), title: "Job", state: .ready, isPinned: false)
    }

    @Test func itemsComeFromWorkThroughTheLateBinding() {
        let h = Harness()
        defer { h.cleanUp() }
        #expect(h.surfaces.edge.work.rebuildItems().isEmpty)
        h.work.shelf.items = [job("a")]
        h.surfaces.edge.engine.setItems(h.surfaces.edge.work.rebuildItems())
        #expect(h.surfaces.edge.engine.model.items.map(\.key) == ["job:a"])
        h.environment.features.work = nil
        #expect(h.surfaces.edge.work.rebuildItems().isEmpty)
    }

    @Test func cardActionsReachWorkAndHoverNeverMarksSeen() {
        let h = Harness()
        defer { h.cleanUp() }
        let actions = h.surfaces.edge.cardActions(for: job("a"))
        #expect(h.work.seen.isEmpty)
        actions.chooseAnswer("Yes", nil)
        #expect(h.work.followUps.first?.0 == "a")
        #expect(h.work.seen == ["a"])
        #expect(h.sound.chimes.last?.0 == .textSend)
        #expect(h.sound.chimes.last?.1 == 0.2)
        actions.voiceFollowUp(true)
        #expect(h.companion.captures == [.inlineAgentFollowUp])
        #expect(h.sound.chimes.last?.0 == .textOpen)
        actions.voiceFollowUp(false)
        #expect(h.companion.ends == 1)
    }

    @Test func notchStateFollowsThePresenterAndTheFanHoldsTheNotch() {
        let h = Harness()
        defer { h.cleanUp() }
        h.onboard()
        h.startCursorAndNotch()
        let state = EdgeNotchState(notch: h.surfaces.notch)
        #expect(state.isTabHome)
        #expect(!state.isLiveEventAgentPeek)
        h.hoverOpenPeek()
        #expect(state.isLiveEventAgentPeek)
        #expect(state.isHeldOpen)
        h.surfaces.edge.engine.model.isOpen = true
        #expect(h.surfaces.notch.shell.presenter.isNotchHeldOpenByArc)
    }

    @Test func theVoicePillFeedFollowsThePeekAndTheArcHold() {
        let h = Harness()
        defer { h.cleanUp() }
        h.onboard()
        h.startCursorAndNotch()
        let feed = h.surfaces.notch.voicePillFeed
        #expect(!feed.isAgentPeek)
        h.hoverOpenPeek()
        #expect(feed.isAgentPeek)
        #expect(!feed.isHeldOpenByArc)
        h.surfaces.edge.engine.model.isOpen = true
        #expect(feed.isHeldOpenByArc)
        #expect(feed.phase == h.surfaces.notch.shell.presenter.voicePillPhase)
        #expect(h.surfaces.edge.voicePill != nil)
    }

    @Test func aPointedElementSendsTheCursorThere() {
        let h = Harness()
        defer { h.cleanUp() }
        h.onboard()
        h.startCursorAndNotch()
        let point = CGPoint(x: 600, y: 400)
        h.surfaces.setDetectedElement(screenLocation: point, displayFrame: Harness.screenFrame, bubbleText: "Save")
        let state = h.surfaces.cursor.model.state
        #expect(state.detectedElementScreenLocation == point)
        #expect(state.detectedElementDisplayFrame == Harness.screenFrame)
        #expect(state.detectedElementBubbleText == "Save")
        #expect(h.surfaces.cursor.controllers.contains { $0.machine.state.buddyNavigationMode == .navigatingToTarget })
        h.surfaces.setDetectedElement(screenLocation: nil, displayFrame: nil, bubbleText: nil)
        #expect(h.surfaces.cursor.model.state.detectedElementScreenLocation == nil)
        #expect(h.surfaces.cursor.model.state.detectedElementBubbleText == nil)
    }

    @Test func aHighlightShowsItsBoxAndTheCursorSweeps() {
        let h = Harness()
        defer { h.cleanUp() }
        h.onboard()
        h.startCursorAndNotch()
        h.surfaces.setAnnotationHighlight(globalRect: CGRect(x: 100, y: 500, width: 200, height: 80), label: "menu", displayFrame: Harness.screenFrame)
        #expect(h.surfaces.cursor.model.state.activeAnnotationHighlightID != nil)
        #expect(h.surfaces.cursor.controllers.contains { $0.machine.state.isSelectingAnnotationRegion && $0.machine.state.annotationHighlightScale == 1 })
        h.surfaces.setAnnotationHighlight(globalRect: nil, label: nil, displayFrame: nil)
        #expect(h.surfaces.cursor.model.state.activeAnnotationHighlightID == nil)
        #expect(h.surfaces.cursor.controllers.allSatisfy { !$0.machine.state.isSelectingAnnotationRegion })
    }

    @Test func aShapeIsTracedAndTheEarlierOneKept() {
        let h = Harness()
        defer { h.cleanUp() }
        h.onboard()
        h.startCursorAndNotch()
        let points = [CGPoint(x: 100, y: 500), CGPoint(x: 300, y: 400)]
        h.surfaces.setAnnotationShape(kind: "arrow", globalPoints: points, label: "here", displayFrame: Harness.screenFrame)
        #expect(h.surfaces.cursor.controllers.contains { $0.machine.state.isTracingAnnotationShape })
        h.surfaces.setAnnotationShape(kind: "circle", globalPoints: points, label: nil, displayFrame: Harness.screenFrame)
        h.surfaces.setAnnotationShape(kind: nil, globalPoints: [], label: nil, displayFrame: nil)
        #expect(h.surfaces.cursor.controllers.allSatisfy { !$0.machine.state.isTracingAnnotationShape })
    }

    @Test func theNotchChatShowsConsentLabels() {
        let message = ConversationMessage(role: .user, text: "[Helpii handled this step on your screen] done")
        #expect(NotchCoordinator.chatMessage(message)?.content == "HeyHelpii did this on your Mac")
        #expect(NotchCoordinator.chatMessage(ConversationMessage(role: .user, text: "hello"))?.content == "hello")
    }

    @Test func launchFlightPlaysOnItsHostWithItsChime() async {
        let h = Harness()
        defer { h.cleanUp() }
        h.surfaces.edge.playLaunchFlight(
            start: CGPoint(x: 10, y: 10), end: CGPoint(x: 200, y: 200), screenFrame: Harness.screenFrame, color: CGColor(gray: 1, alpha: 1))
        #expect(h.flight.prepared == Harness.screenFrame)
        #expect(h.flight.ordered == 1)
        #expect(h.sound.chimes.contains { $0.0 == .agentLaunch })
        h.surfaces.edge.flightPlayer.cancelAll()
    }

    @Test func aNewJobsFlightStartsAtTheCursorOnItsScreen() async {
        let h = Harness()
        defer { h.cleanUp() }
        let other = LaunchFlight.Screen(frame: CGRect(x: 5000, y: 0, width: 800, height: 600), visibleFrame: CGRect(x: 5000, y: 0, width: 800, height: 570))
        h.surfaces.edge.playLaunchFlightForNewJob(screens: [other], main: nil, mouse: .zero, cursor: CGPoint(x: 5100, y: 100), colorHex: "#FFFFFF")
        #expect(h.flight.prepared == other.frame)
        h.surfaces.edge.flightPlayer.cancelAll()
    }

    @Test func theFileCardCueKeepsItsDistance() {
        var last = CFTimeInterval(-CGFloat.infinity)
        #expect(EdgeDeckHost.mayPlayFileCue(now: 10, last: &last))
        #expect(!EdgeDeckHost.mayPlayFileCue(now: 10.2, last: &last))
        #expect(EdgeDeckHost.mayPlayFileCue(now: 10.6, last: &last))
    }
}

@MainActor
@Suite(.serialized)
struct OnboardingPathTests {
    @Test func everyChimeMapsOntoHelpiiSoundInOrder() {
        for chime in OnboardingChime.allCases {
            #expect(OnboardingCoordinator.chime(chime)?.rawValue == chime.rawValue)
        }
    }

    /// No media file is bundled, so every name is nil.
    @Test func mediaWithNoBundledFileIsNil() {
        let h = Harness()
        defer { h.cleanUp() }
        let media = h.surfaces.onboarding.media
        #expect(media.url(forMediaNamed: OnboardingMediaName.introVideo) == nil)
        #expect(media.url(forMediaNamed: "no-such-file") == nil)
    }

    /// A media file that is there is found by its full name or by its base name.
    @Test func aMediaFileThatIsThereIsFound() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("media-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let fileName = OnboardingMediaName.introVideo + ".mp4"
        try Data([0]).write(to: folder.appendingPathComponent(fileName))
        let media = ReferenceMediaLoader(assets: BundledAssets(roots: [folder]))
        #expect(media.url(forMediaNamed: fileName)?.lastPathComponent == fileName)
        #expect(media.url(forMediaNamed: OnboardingMediaName.introVideo)?.lastPathComponent == fileName)
    }

    @Test func phasesMapAcrossBothEnums() {
        for step in OnboardingKit.OnboardingTutorialStep.allCases {
            let mapped = OnboardingCoordinator.notchPhase(.running(step))
            #expect(mapped == .running(NotchCore.OnboardingTutorialStep(rawValue: UInt8(step.rawValue))!))
        }
    }

    /// A waiting request brings the peek up with no one looking, collapsing can't lose it, and an answer lets the notch
    /// go.
    @Test func aWaitingApprovalHoldsThePeekAndItsCardUp() async {
        let h = Harness()
        defer { h.cleanUp() }
        h.onboard()
        h.startCursorAndNotch()
        let notch = h.surfaces.notch
        let approvals = h.environment.approvals
        #expect(!notch.shell.presenter.presentation.isAgentPeek)
        let task = Task { await approvals.request(ApprovalRequest(kind: .command, title: "Run", payload: "ls")) }
        func settle(_ done: () -> Bool) async {
            for _ in 0..<400 where !done() { try? await Task.sleep(nanoseconds: 2_000_000) }
        }
        await settle { notch.approvalCard.isAttached }
        #expect(notch.shell.presenter.presentation.isAgentPeek)
        #expect(approvals.hasSurface)

        notch.mutatePresenter { $0.collapse(now: $1) }
        await settle { notch.approvalCard.isAttached && notch.shell.presenter.presentation.isAgentPeek }
        #expect(notch.shell.presenter.presentation.isAgentPeek)
        #expect(approvals.pending.count == 1)
        guard approvals.pending.count == 1 else { return }  // Nothing to resolve: awaiting the task would never end.

        notch.approvalCard.resolve(.allowOnce)
        #expect(await task.value == .allowOnce)
        await settle { !notch.shell.presenter.presentation.isAgentPeek }
        #expect(!notch.shell.presenter.presentation.isAgentPeek)
    }

    /// The intro on screen is told about the key in the same session, and stays on its page: the person walks the model
    /// page and the voice page themselves.
    @Test func theIntroRecordsTheConnectionAndStaysOnItsPage() {
        let h = Harness()
        defer { h.cleanUp() }
        let onboarding = h.surfaces.onboarding
        let model = onboarding.makeIntroModel()
        #expect(!model.isConnected)
        let step = model.flow.step
        onboarding.markProviderConnected()
        #expect(model.isConnected)
        #expect(model.flow.step == step)
        onboarding.markProviderConnected(false)
        #expect(!model.isConnected)
        #expect(model.flow.step == step)
        #expect(onboarding.flags.notchBlock(pending: nil) == .signedOut)
    }

    /// Quitting the app closes the intro panel. That must not count as finishing the intro: it shows again at the
    /// next launch.
    @Test func quittingWithTheIntroOpenDoesNotMarkItFinished() {
        let h = Harness()
        defer { h.cleanUp() }
        let onboarding = h.surfaces.onboarding
        let model = onboarding.makeIntroModel()
        #expect(onboarding.introModel === model)
        #expect(onboarding.flags.shouldShowIntro)
        onboarding.introWindow.windowWillClose(Notification(name: NSWindow.willCloseNotification))
        // The model is still held here, so it is the close that made the coordinator let go of it.
        withExtendedLifetime(model) { #expect(onboarding.introModel == nil) }
        #expect(!onboarding.flags.hasDismissedIntro)
        #expect(onboarding.flags.shouldShowIntro)
    }

    /// The intro's model page and voice page act through the models Settings uses. They are asked for when the person
    /// leaves the welcome page, not when the intro is made.
    @Test func theIntroSetupPagesShareSettingsModelsOnceThePersonStarts() throws {
        let h = Harness()
        defer { h.cleanUp() }
        let onboarding = h.surfaces.onboarding
        // Work offers none: the pages have nothing to act through.
        #expect(onboarding.introSetupModels() == nil)

        h.work.offerSetupModels()
        let offered = try #require(h.work.setupModels)
        h.work.voiceModelAsks = 0
        let model = onboarding.makeIntroModel()
        #expect(model.setup == nil)
        #expect(h.work.voiceModelAsks == 0)

        model.continueFromWelcome()
        #expect(model.flow.step == .modelSetup)
        #expect(h.work.voiceModelAsks == 1)
        let setup = try #require(model.setup)
        #expect(setup.modelKeys === offered.modelKeys)
        #expect(setup.voiceKeys === offered.voiceKeys)
        #expect(setup.voices === offered.voices)
        // Starting the setup opens no Settings window: the pages are in the intro itself.
        #expect(h.work.openedSettings.isEmpty)
    }

    /// The intro panel is the step list plus the page, and the mark flies off from where it sits: the middle of the
    /// page, right of the step list. The coordinator takes that point from `HatchFlight.startPoint` with the panel's
    /// frame.
    @Test func theMarkFliesOffFromTheMiddleOfTheIntrosPage() {
        #expect(IntroWindowMetrics.width == OnboardingPanelSpec.intro.contentSize.width)
        let panel = CGRect(origin: CGPoint(x: 200, y: 100), size: OnboardingPanelSpec.intro.contentSize)
        let start = HatchFlight.startPoint(panelFrame: panel, railWidth: IntroWindowMetrics.railWidth)
        // 150 of step list, then half of the 450-point page; half of the panel's 320 up.
        #expect(start == CGPoint(x: 200 + 150 + 225, y: 100 + 160))
    }

    /// A press refused for Screen Recording re-reads permissions and posts the show-panel notification, which pins the
    /// notch's card.
    @Test func theRefusedPressDrivesThePermissionPanel() {
        let h = Harness()
        defer { h.cleanUp() }
        h.onboard()
        h.startCursorAndNotch()
        h.permissions.granted.remove(.screenRecording)
        h.surfaces.onboarding.driveScreenRecordingPermissionFlow()
        #expect(h.surfaces.notch.shell.presenter.hoveredOverNotch)
    }

    @Test func noVideoMeansNoTimedDemoWork() {
        let h = Harness()
        defer { h.cleanUp() }
        h.startCursorAndNotch()
        h.surfaces.onboarding.startOnboarding()
        #expect(h.video.observedTimes.isEmpty)
    }

    @Test func firstRunWalksCardsVideoGateAndInvite() async {
        let h = Harness()
        defer { h.cleanUp() }
        h.defaults.set(true, forKey: OnboardingDefaultsKey.introDismissed)
        h.startCursorAndNotch()
        let onboarding = h.surfaces.onboarding
        #expect(onboarding.flags.notchBlock(pending: nil) == .signedOut)
        onboarding.markProviderConnected()
        #expect(onboarding.flags.notchBlock(pending: nil) == .permissionIntro)
        onboarding.acknowledgePermissionIntro()
        #expect(onboarding.flags.notchBlock(pending: nil) == .meetHelpii)

        onboarding.startOnboarding()
        #expect(h.defaults.bool(forKey: OnboardingDefaultsKey.onboardingCompleted))
        // No intro video: nothing plays, no timed demo work, and the sequence moves on to the tour invite.
        #expect(h.video.played.isEmpty)
        let overlay = h.surfaces.cursor.controllers[0].surface.snapshot
        #expect(!overlay.surface.isOnboardingVideoShown)
        #expect(!h.surfaces.cursor.model.state.hasOnboardingVideoPlayer)
        #expect(h.surfaces.cursor.slotContent.onboardingVideo == nil)

        #expect(!onboarding.sequence.showOnboardingVideo)
        #expect(onboarding.tour.machine.phase == .inactive)
        h.advance(OnboardingSequence.videoEndToGate + 0.1)
        #expect(onboarding.tour.machine.phase == .invitePresented)
        h.surfaces.notch.refresh()
        #expect(h.surfaces.notch.shell.presenter.world.tutorialPhase == .invitePresented)
    }

    @Test func skipKeyFallsThroughToTheTypedLegacyPrompt() {
        let h = Harness()
        defer { h.cleanUp() }
        h.defaults.set(true, forKey: OnboardingDefaultsKey.introDismissed)
        h.defaults.set(true, forKey: OnboardingDefaultsKey.skipOnboardingVideo)
        h.startCursorAndNotch()
        let onboarding = h.surfaces.onboarding
        onboarding.markProviderConnected()
        onboarding.startOnboarding()
        onboarding.skipVideo()
        h.advance(OnboardingSequence.videoEndToGate + 0.1)
        #expect(onboarding.tour.machine.phase == .inactive)
        #expect(h.surfaces.cursor.model.state.showOnboardingPrompt)
        h.advance(1)
        #expect(!h.surfaces.cursor.content.onboardingPromptText.isEmpty)
        let full = OnboardingSequence.legacyPrompt(keys: onboarding.tour.shortcuts.voiceDisplay)
        #expect(full.hasPrefix(h.surfaces.cursor.content.onboardingPromptText))
    }

    @Test func tourEffectsReachTheirOwners() {
        let h = Harness()
        defer { h.cleanUp() }
        h.startCursorAndNotch()
        let onboarding = h.surfaces.onboarding
        onboarding.perform(.chime(.agentDone, volume: 0.35))
        #expect(h.sound.chimes.last?.0 == .agentDone)
        let line = TourLines.skip(shortcut: "Control + Option")
        onboarding.perform(.cursorBubble(line, duration: 3))
        #expect(!h.surfaces.cursor.content.streamedCursorBubbleText.isEmpty)
        for _ in 0..<(line.split(separator: " ").count) { h.advance(0.33) }  // The bubble streams in, each token's pause at most 0.32.
        #expect(h.surfaces.cursor.content.streamedCursorBubbleText == line)
        h.advance(3.1 + 0.31)  // The hold after the text, then the 0.3 fade.
        #expect(h.surfaces.cursor.content.streamedCursorBubbleText.isEmpty)
        onboarding.perform(.voiceInterrupt)
        #expect(h.companion.interrupts == 1)
        onboarding.perform(.writeTutorialCompletedAt)
        #expect(h.defaults.object(forKey: OnboardingDefaultsKey.tutorialCompletedAt) != nil)
    }

    @Test func aBlockedTourWindowEndsTheTour() {
        let h = Harness()
        defer { h.cleanUp() }
        h.startCursorAndNotch()
        h.environment.companionState.isSecureCommerceCompatibilityModeActive = true
        let tour = h.surfaces.onboarding.tour
        tour.presentInvite()
        tour.start()
        #expect(tour.machine.runningStep == nil)
        #expect(h.surfaces.onboarding.tourWindow.panel == nil)
    }

    @Test func aLockedStepRefusesTheComposerSend() {
        let h = Harness()
        defer { h.cleanUp() }
        h.startCursorAndNotch()
        h.environment.companionState.isSecureCommerceCompatibilityModeActive = true  // The tour panel refuses to open.
        let tour = h.surfaces.onboarding.tour
        tour.debugJump(to: .micCheck)
        #expect(tour.machine.runningStep != nil)
        #expect(h.surfaces.onboarding.tourWindow.panel == nil)
        h.surfaces.notch.composerHost.submitText("no", attachments: [], context: .notchTakeover)
        #expect(h.companion.submitted.isEmpty)
    }

    @Test func permissionsRequestOnlyOnClickAndPollingFollowsGrants() {
        let h = Harness()
        defer { h.cleanUp() }
        h.permissions.granted = []
        h.surfaces.onboarding.refreshPermissions()
        #expect(h.permissions.requested.isEmpty)
        #expect(h.surfaces.onboarding.permissions.active == .microphone)
        h.surfaces.onboarding.requestPermission(.microphone)
        #expect(h.permissions.requested == [.microphone])
        h.permissions.granted = [.microphone]
        h.advance(1)
        #expect(h.surfaces.onboarding.permissions.status(.microphone) == .granted)
    }

    @Test func revealOpensAndFoldsTheNotchAndSpeaksThroughTheVoiceLane() async {
        let h = Harness()
        defer { h.cleanUp() }
        h.onboard()
        h.startCursorAndNotch()
        let onboarding = h.surfaces.onboarding
        onboarding.revealOpenNotchOnHome()
        #expect(h.surfaces.notch.shell.presenter.tabs.selected == .home)
        #expect(h.surfaces.notch.root.presentation.isAgentPeek)
        onboarding.revealFoldNotch()
        #expect(!h.surfaces.notch.root.presentation.isAgentPeek)
        var began = false
        let ok = await onboarding.speakReveal(RevealBeat.plan(starterNames: [], extraCount: 0, helpiis: [])[0], line: "fixed line") { began = true }
        #expect(ok)
        #expect(began)
        #expect(h.companion.spoken == ["fixed line"])
    }
}
