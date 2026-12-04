import AppKit
import HelpiiModel
import CompanionApp
import SurfacesApp
import WorkApp
import EdgeDeckKit
import Foundation
import InkNotesUI
import JobsKit
import OnboardingKit
import AppCore
import ProactiveKit
import ShortcutsKit
import SystemContext
import Testing
import VoiceKit

@testable import CompanionApp
@testable import SurfacesApp
@testable import WorkApp
@testable import HeyHelpii

/// The Connect stage's features, through the real shell over fakes.
@MainActor @Suite(.serialized) struct ShellConnectionTests {
    private func settle() async {
        for _ in 0..<20 { await Task.yield() }
    }

    // MARK: Compatibility teardown

    @Test func compatibilityTeardownLeavesTheTextInput() {
        let rig = ShellRig(replies: [])
        defer { rig.cleanUp() }
        let host = ShellCompatibilitySurfaces(surfaces: rig.shell.surfaces)
        rig.shell.companion.surfaceEffects?.textTriggerPressed()
        #expect(rig.shell.surfaces.notch.shell.presenter.isTextInputActive)
        host.perform(.hideResponseCards)
        #expect(rig.shell.surfaces.notch.shell.presenter.isTextInputActive)
        #expect(host.isIntroVideoPlayingOrWaiting == false)
    }

    // MARK: Finished jobs

    @Test func aFinishedJobGoesToTheCompanionsCueAndAPressCancelsIt() async throws {
        let rig = ShellRig(replies: [])
        defer { rig.cleanUp() }
        rig.environment.companionState.voiceState = .responding  // The cue waits for a free voice.
        let job = rig.shell.work.jobs.store.createJob(prompt: "Ask", title: "Report", startsNow: true)
        let request = JobTurnRequest(
            jobID: job.id, helpiiSlug: nil, threadKey: "t", turnID: "1", title: "Report", prompt: "Ask", systemAdditions: [], workspace: rig.root, attachments: [])
        var task = JobTaskSnapshot(jobIdentifier: job.id, threadID: "t", lifecycle: .completed)
        task.finalSummary = "Your report is ready."
        rig.shell.work.finisher.turnEnded(request, task: task, outcome: .done)
        #expect(rig.shell.companion.pendingFinishedCueCount == 1)
        rig.shell.companion.fullInterrupt()
        #expect(rig.shell.companion.pendingFinishedCueCount == 0)
    }

    @Test func aJobThatNeedsThePersonOrHasNoTextAnnouncesNothing() {
        let rig = ShellRig(replies: [])
        defer { rig.cleanUp() }
        let job = rig.shell.work.jobs.store.createJob(prompt: "Ask", title: "Report", startsNow: true)
        let request = JobTurnRequest(
            jobID: job.id, helpiiSlug: nil, threadKey: "t", turnID: "1", title: "Report", prompt: "Ask", systemAdditions: [], workspace: rig.root, attachments: [])
        var task = JobTaskSnapshot(jobIdentifier: job.id, threadID: "t", lifecycle: .completed)
        rig.shell.work.finisher.turnEnded(request, task: task, outcome: .done)
        #expect(rig.shell.companion.pendingFinishedCueCount == 0)
        task.finalSummary = "Done"
        task.requiresExtraEffortApproval = true
        rig.shell.work.finisher.turnEnded(request, task: task, outcome: .done)
        #expect(rig.shell.companion.pendingFinishedCueCount == 0)
    }

    // MARK: Deck

    @Test func textADrawingDeliveredReachesTheChatRecord() throws {
        let rig = ShellRig(replies: [])
        defer { rig.cleanUp() }
        rig.shell.companion.shellHooks.drawingTextDelivered?("hello", "Notes", false)
        let entry = try #require(rig.shell.surfaces.notch.handOffs.entries.last)
        #expect(entry.deliveredText == "hello")
        #expect(entry.deliveredToApp == "Notes")
        #expect(entry.wasCopied == false)
    }

    @Test func workProvidesTheDeckCards() {
        let rig = ShellRig(replies: [])
        defer { rig.cleanUp() }
        #expect(rig.shell.surfaces.edge.cardProvider === rig.shell.work.shelf)
    }

    @Test func aPinnedJobsCardSaysSo() {
        let rig = ShellRig(replies: [])
        defer { rig.cleanUp() }
        let job = rig.shell.work.jobs.store.createJob(prompt: "Ask", title: "Report", startsNow: true)
        rig.shell.work.shelf.pinJob(id: job.id)
        let item = rig.shell.work.shelf.rebuildItems().first { if case .job(let id, _) = $0.subject { id == job.id } else { false } }
        #expect(item.map { rig.shell.work.shelf.cardContent(for: $0).state } == .pinning)
    }

    @Test func driveButtonsAnswerTheMacStepAndClearTheCard() throws {
        let rig = ShellRig(replies: [])
        defer { rig.cleanUp() }
        let connections = try #require(rig.shell.connections)
        let id = UUID().uuidString
        rig.shell.work.jobs.tasks[id] = JobTaskSnapshot(jobIdentifier: id, threadID: "t", lifecycle: .running)
        rig.shell.work.jobs.tasks[id]?.pendingComputerUseRequest = "Open Finder"
        let request = HelpiiCardFooterRequest.computerUse(reason: "Open Finder")
        #expect(connections.performRequest(request, jobID: id, title: "Not now"))
        #expect(rig.shell.work.jobs.tasks[id]?.pendingComputerUseRequest == nil)
    }

    @Test func aReadyCardKeepsItsOwnOutcome() throws {
        let rig = ShellRig(replies: [])
        defer { rig.cleanUp() }
        let connections = try #require(rig.shell.connections)
        #expect(!connections.performRequest(.ready(ReadyOutput.make(from: [])), jobID: "x", title: "Open"))
        // The extra-usage pair is the shell's now; with nothing paused it changes nothing.
        #expect(connections.performRequest(.extraUsage, jobID: "x", title: "Approve once"))
        #expect(rig.shell.work.jobs.extraUsageWaitingCount == 0)
    }

    @Test func adjustingASuggestionStartsTheOpeningVoiceTurn() throws {
        let rig = ShellRig(replies: [])
        defer { rig.cleanUp() }
        _ = rig.shell.work.proactive.coordinator.suggestions.addOffer(
            ProactiveSuggestedAgentCard(title: "Sort receipts", description: "d", agentPrompt: "p", checkReason: .conversation, createdAt: Date()))
        let page = rig.shell.work.suggestionsPage
        page.open()
        page.adjust(try #require(page.selectedID))
        #expect(page.page.adjustingCardID != nil)
        // The turn has begun (busy before its first token, as after a key release) with the opening note and the budget queued for it.
        #expect(rig.environment.companionState.voiceState == .processing)
        let notes = rig.shell.companion.pendingNotes.map(\.text)
        #expect(notes.contains { $0.contains("The user pressed Adjust on the suggestion now showing.") })
        #expect(notes.contains { $0.contains("Question 1 of 2: ask a single short question about what should change, then wait. Don't start yet.") })
        #expect(SuggestionTexts.adjustmentOpeningWords == "I want to change this suggestion.")
        rig.shell.companion.cancelVoiceTurn()
    }

    /// (`HelpiiInkImages`): the note paper gets the shell's image loader; a picture at a local path loads.
    @Test func theNotePaperLoadsPhotosFromDisk() async throws {
        let rig = ShellRig(replies: [])
        defer { rig.cleanUp() }
        let images = try #require(rig.shell.work.ink.images)
        #expect(rig.shell.work.ink.actions(noteID: "n", notePath: nil).images === images)
        let file = rig.root.appendingPathComponent("photo.png")
        let picture = NSImage(size: NSSize(width: 8, height: 6), flipped: false) { rect in NSColor.systemRed.setFill(); rect.fill(); return true }
        let rep = try #require(picture.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:)))
        try #require(rep.representation(using: .png, properties: [:])).write(to: file)
        let loaded = try #require(await images.image(at: file.path))
        #expect(loaded.size.width > 0)
        #expect(await images.image(at: rig.root.appendingPathComponent("missing.png").path) == nil)
        // A file card's file that isn't a picture gets a Quick Look thumbnail rather than nothing.
        let text = rig.root.appendingPathComponent("plan.txt")
        try "Day one: Lisbon.\nDay two: Sintra.".write(to: text, atomically: true, encoding: .utf8)
        #expect(await images.image(at: text.path) != nil)
    }

    @Test func holdingACardsVoiceButtonArmsTheJobFollowUp() {
        let rig = ShellRig(replies: [])
        defer { rig.cleanUp() }
        rig.shell.surfaces.edge.lateActions.armJobFollowUp("job-1")
        #expect(rig.shell.companion.isJobFollowUpPressArmed)
    }

    // MARK: Tour

    @Test func theToursLockAnswersToolsWhileItRuns() async {
        let rig = ShellRig(replies: [])
        defer { rig.cleanUp() }
        rig.shell.surfaces.onboarding.tour.debugJump(to: .textMode)
        #expect(rig.shell.surfaces.onboarding.tour.machine.isTourLocked)
        let call = StreamedToolCall(id: "1", name: "copy_to_clipboard", input: ["text": .string("x")])
        let result = await rig.shell.companion.execute(call, threadKey: "t", turnID: "1")
        #expect(result.content == ToolResults.status(OnboardingTutorialMachine.tourLockedToolResult))
    }

    @Test func eachTourStepGatesItsOwnShortcut() {
        let rig = ShellRig(replies: [])
        defer { rig.cleanUp() }
        let hooks = rig.shell.companion.shellHooks
        rig.shell.surfaces.onboarding.tour.debugJump(to: .textMode)
        #expect(hooks.textOpenAllowed?() == true)
        #expect(hooks.dictationAllowed?() == false)
        rig.shell.surfaces.onboarding.tour.debugJump(to: .dictation)
        #expect(hooks.textOpenAllowed?() == false)
        #expect(hooks.dictationAllowed?() == true)
    }

    @Test func noTourLeavesPressesAndToolsAlone() async {
        let rig = ShellRig(replies: [])
        defer { rig.cleanUp() }
        let hooks = rig.shell.companion.shellHooks
        #expect(hooks.voicePressAllowed?() == true)
        #expect(hooks.textOpenAllowed?() == true)
        #expect(hooks.dictationAllowed?() == true)
        #expect(hooks.toolLockResult?() == nil)
        #expect(hooks.takeVoiceAnswer?("hello") == false)
    }

    @Test func aTourMarkReachesTheDirector() async {
        let rig = ShellRig(replies: [])
        defer { rig.cleanUp() }
        let director = rig.shell.surfaces.onboarding.tourDirector
        var fades = 0
        director.fadeDrawing = { fades += 1 }
        rig.shell.companion.shellHooks.tourMark?("tourfade", nil)
        #expect(fades == 0)  // Refused outside a tour.
        director.begin()
        rig.shell.companion.shellHooks.tourMark?("tourfade", nil)
        rig.shell.companion.shellHooks.tourMark?("not-a-role", nil)
        #expect(fades == 1)
        director.end()
        #expect(director.handle(.fade) == " not run: neither a tour nor a morning is in progress")
    }

    @Test func parkedTourCardsBecomeOffers() {
        let rig = ShellRig(replies: [])
        defer { rig.cleanUp() }
        let job = try! JSONDecoder().decode(TourJob.self, from: Data(#"{"title":"Tidy Downloads","task":"Sort it"}"#.utf8))
        rig.shell.surfaces.onboarding.tourDirector.moveToSuggestions([job])
        let cards = rig.shell.work.proactive.coordinator.suggestions.cards
        #expect(cards.map(\.title) == ["Tidy Downloads"])
        #expect(cards.first?.agentPrompt == "Sort it")
    }

    // MARK: Suggestions

    /// The drawing's suggestion registry is the morning drawing's c1…c4, set as it plays; a card's title is not a key.
    /// A press starts the suggestion through `approve`.
    @Test func suggestionCardsFeedDrawingButtons() {
        let rig = ShellRig(replies: [])
        defer { rig.cleanUp() }
        let card = ProactiveSuggestedAgentCard(title: " Sort inbox ", description: "d", agentPrompt: "p", checkReason: .conversation, createdAt: Date())
        _ = rig.shell.work.proactive.coordinator.suggestions.addOffer(card)
        #expect(rig.shell.companion.suggestionCards["Sort inbox"] == nil)
        rig.shell.work.proactive.coordinator.brief.onSuggestionCards?(["c1": card.id])
        #expect(rig.shell.companion.suggestionCards == ["c1": card.id])
        #expect(rig.shell.companion.canvasSurfaces.startSuggestion != nil)
    }

    // MARK: Notices

    @Test func microphoneAndMutedNoticesReachTheNotchNotTheBubble() {
        let rig = ShellRig(replies: [])
        defer { rig.cleanUp() }
        let notice = VoiceKit.MicrophoneTroubleNotice.notSendingAudio(device: "USB")
        rig.shell.companion.showMicrophoneNotice(notice)
        #expect(rig.shell.surfaces.notch.ownInputs.microphoneNotice?.title == notice.title)
        #expect(rig.shell.surfaces.notch.ownInputs.microphoneNotice?.showsMicrophoneSettingsAction == true)
        #expect(rig.environment.companionState.showsCursorBubble == false)
    }

    // MARK: Skills, apps

    @Test func activeSkillChangesPulseAndCount() {
        let rig = ShellRig(replies: [])
        defer { rig.cleanUp() }
        rig.shell.work.skillsBridge.onActiveSkillsChanged(3, true)
        let inputs = rig.shell.surfaces.notch.ownInputs
        #expect(inputs.activeSkillCount == 3)
        #expect(inputs.powerUpPulse == 1)
        #expect(inputs.powerUpDirection == .up)
        rig.shell.work.skillsBridge.onActiveSkillsChanged(2, false)
        #expect(rig.shell.surfaces.notch.ownInputs.powerUpDirection == .down)
    }

    // MARK: Lessons

    @Test func withFlagsOffNoRecorderIsMadeButTheAnswerEndStillRuns() {
        let rig = ShellRig(replies: [])
        defer { rig.cleanUp() }
        let made = rig.shell.companion.shellHooks.lessonRecorderForTurn?("q", Data(), 10, 10, .zero)
        #expect(made == nil)
        var ended: [[String]] = []
        rig.shell.companion.lessonAnswerEnded = { _, lines in ended.append(lines) }
        rig.shell.companion.finishLessonRecording(spokenLines: ["one"])
        #expect(ended == [["one"]])
    }

    // MARK: Routine

    @Test func aRoutineRunIsMarkedOnItsTurn() async throws {
        let rig = ShellRig(replies: [FakeTransport.text("Done.")])
        defer { rig.cleanUp() }
        let jobs = rig.shell.work.jobs
        var seen: [JobTurnRequest] = []
        jobs.onTurnStarted = { seen.append($0) }
        let dormant = jobs.store.createJob(prompt: "Check", title: "Morning check", startsNow: true)
        jobs.routineRunByJob[dormant.id] = "routine-1"
        jobs.startJob(JobStartRequest(title: "Morning check", prompt: "Check"), offersCancelWindow: false, dormant: dormant)
        let job = try #require(await rig.workRig.finishedJob(dormant.id))
        #expect(job.outcome == .done)
        #expect(seen.map(\.isRoutineRun) == [true])
        // The sidebar dot reads "New scheduled message" for it (`HomeSpaceSidebarUnreadDot`), until the person's own turn.
        #expect(jobs.routineResultJobs == [dormant.id])
        rig.shell.work.home.refresh()
        #expect(rig.shell.work.home.viewModel.entries.first { $0.key == "job:\(dormant.id)" }?.isRoutineMessage == true)
    }

    @Test func anOrdinaryJobIsNotARoutineRun() async throws {
        let rig = ShellRig(replies: [FakeTransport.text("Done.")])
        defer { rig.cleanUp() }
        var seen: [JobTurnRequest] = []
        rig.shell.work.jobs.onTurnStarted = { seen.append($0) }
        let id = try #require(await rig.shell.work.startJob(JobStartRequest(title: "Write", prompt: "write")))
        _ = await rig.workRig.finishedJob(id)
        #expect(seen.map(\.isRoutineRun) == [false])
        #expect(rig.shell.work.jobs.routineResultJobs.isEmpty)
    }
}

/// Voice press effects from the Companion through the shell's mapping onto the notch and the cursor. Audit round 1.
@MainActor @Suite(.serialized) struct ShellPressEffectTests {
    private func openChat(_ rig: ShellRig) {
        rig.shell.surfaces.notch.mutatePresenter { $0.openChatSession(via: .chatTab, now: $1) }
    }

    @Test func dismissPanelLeavesAnOpenChatAndSuppressesHover() {
        let rig = ShellRig(replies: [])
        defer { rig.cleanUp() }
        let notch = rig.shell.surfaces.notch
        openChat(rig)
        #expect(notch.shell.presenter.isNotchChatSessionOpen)
        rig.shell.companion.surfaceEffects?.perform(VoicePressEffect.dismissPanel)
        #expect(notch.shell.presenter.isNotchChatSessionOpen)  // Collapse would close it.
    }

    @Test func resetNotchEndsTheTurnSoNoThinkingStripFollowsAShortTap() {
        let rig = ShellRig(replies: [])
        defer { rig.cleanUp() }
        let notch = rig.shell.surfaces.notch
        notch.mutatePresenter { $0.voiceStateChanged(to: .listening, now: $1) }
        rig.shell.companion.surfaceEffects?.perform(VoicePressEffect.resetNotch)
        #expect(notch.shell.presenter.voiceTurnTerminationSuppressesNextHandoffHold)
        notch.mutatePresenter { $0.voiceStateChanged(to: .idle, now: $1) }
        #expect(notch.shell.presenter.heldVoiceLiveEvent == nil)
        // Without the reset, the same change holds Thinking.
        notch.mutatePresenter { $0.voiceStateChanged(to: .listening, now: $1) }
        notch.mutatePresenter { $0.voiceStateChanged(to: .idle, now: $1) }
        #expect(notch.shell.presenter.heldVoiceLiveEvent != nil)
    }

    @Test func aPressWhileDetachedReattachesAndLeavesTheDockFlagAlone() {
        let rig = ShellRig(replies: [])
        defer { rig.cleanUp() }
        let cursor = rig.shell.surfaces.cursor
        cursor.model.detach(globalRect: CGRect(x: 10, y: 10, width: 20, height: 20))
        let press = rig.shell.companion.pressContext()
        #expect(press.isCursorDetached)
        rig.shell.companion.surfaceEffects?.perform(VoicePressEffect.reattachCursor)
        #expect(!cursor.model.state.isCursorDetached)
        #expect(!cursor.model.state.isHelpiiCursorDocked)
    }

    @Test func aPressWithACursorDisabledAndHiddenShowsTheOverlay() {
        let rig = ShellRig(replies: [])
        defer { rig.cleanUp() }
        let cursor = rig.shell.surfaces.cursor
        cursor.model.mutate { $0.isHelpiiCursorEnabled = false }
        cursor.hideOverlay()
        let press = rig.shell.companion.pressContext()
        #expect(!press.isCursorEnabled && !press.isOverlayVisible)
        rig.shell.companion.surfaceEffects?.perform(VoicePressEffect.showOverlayOnAllScreens)
        #expect(cursor.model.isOverlayVisible)
        #expect(cursor.controllers.count == 1)
    }

    @Test func thePressNotifiesTheOverlayCoordinator() {
        let rig = ShellRig(replies: [])
        defer { rig.cleanUp() }
        let notch = rig.shell.surfaces.notch
        let now = rig.shell.surfaces.platform.now()
        _ = notch.shell.overlay.noteActivation(pid: 44, bundleID: "com.apple.Spotlight", now: now)
        #expect(notch.shell.overlay.isEngaged(now: now))
        rig.shell.companion.surfaceEffects?.perform(VoicePressEffect.notifyNotchSystemOverlay)
        #expect(!notch.shell.overlay.isEngaged(now: now))
    }
}

@MainActor
struct VerifyWorkShellTests {
    @Test func parkedTourCardsBecomeOfferedJobs() throws {
        let rig = ShellRig(replies: [])
        defer { rig.cleanUp() }
        let job = try JSONDecoder().decode(TourJob.self, from: Data(#"{"title":"Tidy Downloads","task":"Sort it"}"#.utf8))
        rig.shell.surfaces.onboarding.tourDirector.moveToSuggestions([job])
        let offered = try #require(rig.shell.work.jobs.store.visibleJobs.first { $0.title == "Tidy Downloads" })
        #expect(offered.isOffered)
        #expect(offered.suggestionCardID == rig.shell.work.proactive.coordinator.suggestions.cards.first?.id)
    }

    @Test func aRestoredComputerUseAnswerFollowsUpTheJob() async throws {
        let rig = ShellRig(replies: [["Done."]])
        defer { rig.cleanUp() }
        let connections = try #require(rig.shell.connections)
        let job = rig.shell.work.jobs.store.createJob(prompt: "Do it", title: "Tidy")
        rig.shell.work.jobs.tasks[job.id] = JobTaskSnapshot(jobIdentifier: job.id, lifecycle: .interrupted)
        rig.shell.work.jobs.tasks[job.id]?.pendingComputerUseRequest = "Can I open Notes?"
        let request = HelpiiCardFooterRequest.computerUse(reason: "Can I open Notes?")
        let yes = try #require(request.buttons.first?.title)
        #expect(connections.performRequest(request, jobID: job.id, title: yes))
        #expect(rig.shell.work.jobs.tasks[job.id]?.pendingComputerUseRequest == nil)
        #expect(rig.shell.work.jobs.store.book.job(id: job.id)?.threadID != nil)
    }
}
