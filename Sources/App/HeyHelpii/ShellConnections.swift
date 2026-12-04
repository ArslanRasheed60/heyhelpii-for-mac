import AppKit
import HelpiiModel
import Combine
import CompanionApp
import SurfacesApp
import WorkApp
import DictationKit
import DictationKitUI
import EdgeDeckKit
import HomeWindowKit
import Foundation
import JobsKit
import LessonsKit
import NotchCore
import OnboardingKit
import AppCore
import ProactiveKit
import ShortcutsKit
import SwiftUI
import TakeoverKit
import VoiceKit

/// The announcement window's shortcut row: it edits the dictation slot through the Companion's recorder.
@MainActor
final class ShellAnnouncementEditor: DictationAnnouncementShortcutEditing {
    private weak var companion: CompanionFeature?
    init(companion: CompanionFeature) { self.companion = companion }
    func startRecordingDictationShortcut() { companion?.hotkeyRecorder.start(.dictationHold) }
    func cancelRecording() { companion?.hotkeyRecorder.cancel() }
}

/// The features between features that aren't one area's alone. Built by `connect()`, opens nothing, starts no timer.
@MainActor
final class ShellConnections {
    private unowned let shell: AppShell
    private var companion: CompanionFeature { shell.companion }
    private var surfaces: SurfacesFeature { shell.surfaces }
    private var work: WorkFeature { shell.work }
    private let backend: ShellOnboardingBackend
    private let announcementWindow = DictationAnnouncementWindowController()
    private var announcementEditor: ShellAnnouncementEditor?
    private var subscriptions: Set<AnyCancellable> = []
    private var tourWasActive = false
    private var driveOverlay: ShellDriveOverlay?
    private var dictationTutorialGate: ShellDictationTutorial?

    init(shell: AppShell, surfaceEffects: ShellSurfaceEffects, backend: ShellOnboardingBackend, lessonCanvases: ShellLessonCanvases) {
        self.shell = shell
        self.backend = backend
        surfaceEffects.playCue = { [weak companion = shell.companion] in companion?.playCue($0) }
        connectFinishedJobs()
        connectDeck()
        connectTour()
        connectSuggestions()
        connectSkills()
        connectLessons(lessonCanvases)
        connectDictationAnnouncement()
        connectSettings()
        companion.permissionStatusSink = { [weak surfaces = shell.surfaces] _ in surfaces?.onboarding.refreshPermissions() }
    }

    // MARK: Finished jobs. One voice path: the Companion's, so a press cancels a waiting cue.

    private func connectFinishedJobs() {
        work.jobs.onUserFollowUp = { [weak companion = shell.companion] jobID in companion?.userSpokeToJob(jobID: jobID) }
        let access = shell.companion.laneAccess
        work.jobs.requestJobName = { prompt, namesInUse in
            let user = LabelsPrompt.userMessage(userPrompt: prompt, isFreshThread: true, namesInUse: namesInUse)
            guard let result = try? await access.run(access.configuration(for: .labels), user: user), let response = result.finalResponse else { return nil }
            return LabelsPrompt.labels(from: response)?.title
        }
        work.finisher.announce = { [weak companion = shell.companion] finished in
            companion?.agentFinished(
                CompanionAgentFinishedCue(
                    jobID: finished.jobID, name: finished.name, finalReplyText: finished.text, didOpenArtifact: finished.didOpen, isScheduledRoutineRun: finished.isRoutineRun,
                    hasMoreQueuedWork: finished.hasMoreQueuedWork))
        }
        work.finisher.handOff = { [weak notch = shell.surfaces.notch] event in
            let outcome: String? = switch event.outcome {
            case nil: nil
            case .finished: "finished"
            case .failed: "failed"
            case .stopped: "stopped"
            case .needsYou: "needsYou"
            }
            notch?.recordWork(jobID: event.jobID, helpiiSlug: event.helpiiSlug, title: event.title, threadID: event.threadID, taskTitle: event.taskTitle,
                              isRoutineRun: event.isRoutineRun, outcome: outcome, reply: event.reply, fullReply: event.fullReply,
                              artifacts: event.artifacts, followUps: event.followUps, sitesRead: event.sitesRead)
        }
        // The window's main thread shows the same hand-offs as the notch chat.
        work.home.handOffSource = { [weak notch = surfaces.notch] in
            notch?.workHandOffs().map { HeyHelpiiWindowHandOff(id: $0.id, date: $0.date, workKey: $0.workKey, name: $0.name, stamp: $0.stamp, isWorking: $0.isWorking, task: $0.task, reply: $0.reply) } ?? []
        }
        surfaces.notch.handOffsChanged.receive(on: DispatchQueue.main).sink { [weak home = work.home] in home?.refresh() }.store(in: &subscriptions)
        // Once, the last 7 days of jobs join the text thread.
        let backfillKey = "heyhelpii.handOffs.backfilled.v1"
        if !shell.environment.defaults.bool(forKey: backfillKey) {
            shell.environment.defaults.set(true, forKey: backfillKey)
            let past = work.jobs.store.jobs.filter { !$0.isDismissed }.flatMap { job -> [NotchCoordinator.PastWork] in
                let runs = job.runs ?? [HelpiiJob.Run(threadID: job.threadID, startedAt: job.createdAt, ask: job.prompt, finishedAt: job.finishedAt, outcome: job.outcome, summary: job.summary)]
                return runs.map { run in
                    let outcome: String? = switch run.outcome {
                    case .working: nil
                    case .done: "finished"
                    case .failed: "failed"
                    case .stopped: "stopped"
                    }
                    return NotchCoordinator.PastWork(jobID: job.id, helpiiSlug: nil, title: job.displayName, threadID: run.threadID ?? job.threadID, taskTitle: run.ask,
                                                     startedAt: run.startedAt, finishedAt: run.finishedAt, outcome: outcome, reply: run.summary)
                }
            }
            surfaces.notch.backfillWork(past)
        }
        for cut in work.jobs.takeRestartInterruptions() {
            surfaces.notch.recordInterrupted(jobID: cut.jobID, helpiiSlug: cut.helpiiSlug, title: cut.title, threadID: cut.threadID)
        }
        companion.shellHooks.finishedCueBubble = { [weak work = shell.work] text in work?.showNotice?(text, WorkJobFinisher.bubbleSeconds) }
        work.jobs.onCommentary = { [weak companion = shell.companion] request, line in
            companion?.relayAgentCommentary(key: request.threadKey, name: request.title, helpiiSlug: request.helpiiSlug, text: line)
        }
        work.jobs.onExtraUsageAsked = { [weak companion = shell.companion] request in
            companion?.relayExtraUsageAsk(jobName: request.title, helpiiSlug: request.helpiiSlug)
        }
        let turnEnded = work.jobs.onTurnEnded
        work.jobs.onTurnEnded = { [weak companion = shell.companion] request, task, outcome in
            companion?.clearAgentCommentary(key: request.threadKey)
            turnEnded?(request, task, outcome)
        }
    }

    // MARK: Deck

    private func connectDeck() {
        var late = surfaces.edge.lateActions
        late.armJobFollowUp = { [weak companion = shell.companion] in companion?.armJobFollowUpPress(jobID: $0) }
        late.performRequest = { [weak self] request, jobID, title in self?.performRequest(request, jobID: jobID, title: title) ?? false }
        late.answerHelpiiExtraUsage = { [weak work = shell.work] railKey, title in work?.shelf.answerExtraUsage(railKey: railKey, title: title) }
        surfaces.edge.lateActions = late
    }

    /// `mac_step` answers go to the coordinator; Retry and I'm done to Work. The rest stay with `requestOutcome`.
    func performRequest(_ request: HelpiiCardFooterRequest, jobID: String, title: String) -> Bool {
        switch request {
        case .computerUse:
            work.jobs.tasks[jobID]?.pendingComputerUseRequest = nil
            // Restored from the last run: its turn is gone, so the answer goes on to the job.
            guard let id = MacStepJobIdentity.uuid(jobID: jobID), companion.pendingMacStep(jobID: id) != nil else {
                work.jobs.followUp(jobID: jobID, text: title == request.buttons.first?.title ? "Yes, go ahead." : "No, don't do that.")
                return true
            }
            if title == request.buttons.first?.title {
                _ = companion.approveMacStep(jobID: id)
            } else {
                companion.declineMacStep(jobID: id)
            }
            return true
        case .failed, .stopped, .userStep:
            work.shelf.performRequest(jobID: jobID, title: title)
            return true
        case .extraUsage:
            work.shelf.answerExtraUsage(railKey: "job:\(jobID)", title: title)
            return true
        case .ready:
            return false
        }
    }

    // MARK: Tour

    private func connectTour() {
        let tour = surfaces.onboarding.tour
        let onboarding = surfaces.onboarding
        let hooks = companion.shellHooks
        hooks.voicePressAllowed = { [weak tour] in tour?.pushToTalkStart() ?? true }
        // The tour keeps the gate shut, and its steps open the voice session themselves.
        hooks.isTourActive = { [weak tour] in tour?.machine.phase.isActive ?? false }
        tour.$machine
            .map(\.phase)
            .removeDuplicates()
            .filter(\.isActive)
            .sink { [weak companion] _ in MainActor.assumeIsolated { companion?.voiceTourPrewarm() } }
            .store(in: &subscriptions)
        hooks.voiceReleaseConsumed = { [weak tour] held in tour?.pushToTalkRelease(heldFor: held) ?? false }
        hooks.textOpenAllowed = { [weak tour] in tour?.textOpenRequested() ?? true }
        hooks.dictationAllowed = { [weak tour] in tour?.dictationRequested() ?? true }
        hooks.toolLockResult = { [weak onboarding] in onboarding?.toolLockResult() }
        hooks.takeVoiceAnswer = { [weak tour] transcript in
            guard let tour, tour.interview.active else { return false }
            tour.submitVoiceAnswer(transcript)
            return true
        }
        hooks.isNewHelpiiInterviewActive = { [weak tour] in tour?.interview.active ?? false }
        // The typed answer's picture row: the `image_search` tool's photos, under the answer in the notch.
        hooks.showTypedAnswerImages = { [weak notch = surfaces.notch] hits in
            notch?.showTypedAnswerImages(hits.map { (thumbnail: $0.thumbnail ?? $0.full, full: $0.full) })
        }
        // Talk straight to the open chat: a press over an agent's chat in the Home window sends the words there.
        hooks.windowDirectVoiceKey = { [weak home = work.home] in home?.directVoiceKey() }
        hooks.sendVoiceToWindowChat = { [weak home = work.home] key, transcript in home?.sendVoice(key: key, transcript: transcript) ?? false }
        // Tool labels for the notch; the label is shown only while processing.
        hooks.voiceToolStatusChanged = { [weak notch = surfaces.notch] tool, input in
            notch?.ownInputs.customStatusLabel = tool.map { NotchToolStatus.label(forTool: $0, inputJSON: input ?? "{}") }
        }
        // A spoken answer that moves onto the drawing closes the notch chat with the drawing_caption reason.
        hooks.isNotchChatSessionOpen = { [weak notch = surfaces.notch] in notch?.shell.presenter.isNotchChatSessionOpen ?? false }
        hooks.closeNotchChatForDrawingCaption = { [weak notch = surfaces.notch] in
            notch?.mutatePresenter { $0.closeChatSession(reason: .drawingCaption, now: $1) }
        }
        // A refused document shows the notch notice; suppressed, the turn leaves the refusal out.
        hooks.presentDocumentAccessDenied = { [weak notch = surfaces.notch] path in notch?.presentDocumentAccessDenied(filePath: path) ?? true }
        // "Reading your document…" while the turn waits for the open document's text.
        hooks.readingDocumentStatus = { [weak notch = surfaces.notch] reading in notch?.readingDocument(reading) }
        // The turn's stream state: web search shows "Searching the web…".
        hooks.toolStreamStatus = { [weak notch = surfaces.notch] status in
            guard let status else { notch?.resetToolStatusStream(); return }
            notch?.toolStreamStatus(status)
        }
        onboarding.tourDirector.canvasTourLevel = { [weak companion] in companion?.canvas.setTourLevel($0) }
        hooks.tourMark = { [weak onboarding] name, payload in
            guard let onboarding, let role = SurfacesTourDirector.role(name: name, json: payload) else { return }
            onboarding.tourDirector.handle(role)
        }
        hooks.drawingTextDelivered = { [weak notch = surfaces.notch] text, app, copied in
            notch?.handOffs.recordText(text, deliveredToApp: app, wasCopied: copied)
        }
        hooks.isDriveDemoRunning = { [weak onboarding] in onboarding?.isDriveDemoRunning ?? false }
        hooks.escapeDriveDemo = { [weak onboarding] in onboarding?.escapeDriveDemo() }
        companion.setDictationTutorialSink { [weak tour] in tour?.dictationTranscript($0) ?? false }
        dictationTutorialGate = ShellDictationTutorial(tour: tour, surfaces: surfaces)
        companion.setDictationTutorialGate(dictationTutorialGate)
        backend.interviewSpoken = { [weak tour] text in tour?.interviewSpoken(text, audible: text.count) }
        backend.skipInterviewTool = { [weak tour] in tour?.skipInterviewTool() ?? false }
        onboarding.introLanguages = VoiceLanguageCatalog.all.map { (code: $0.code, name: $0.name) }
        hooks.turnNote = { [weak self] context in self?.tourTurnNote(context) }
        hooks.aboutTheUserNote = { [weak tour] in
            guard let tour, tour.machine.phase.isActive, tour.session.hasUserLine else { return nil }
            return RosterNotes.aboutTheUser(answers: tour.session.transcript.filter { $0.role == .user }.map(\.text))
        }
        work.jobs.userMemory = { [weak companion] in companion?.savedMemoryText() }
        // A job started from what they're looking at takes a live screenshot.
        work.jobs.captureScreens = { [weak companion] in try await companion?.captureScreensForJob() ?? [] }
        let overlay = ShellDriveOverlay(state: companion.driveNotch, driver: { [unowned shell] in shell.inputHoldDriver }) { [weak onboarding] in onboarding?.escapeDriveDemo() }
        driveOverlay = overlay
        onboarding.driveOverlay = overlay

        // What a tutorial held back opens once it ends (`auto_open HELD for tutorial`).
        tour.$machine
            .map(\.phase.isActive)
            .removeDuplicates()
            .sink { [weak self] active in
                guard let self else { return }
                if self.tourWasActive, !active { self.work.finisher.releaseHeldArtifacts() }
                self.tourWasActive = active
            }
            .store(in: &subscriptions)

        onboarding.tourDirector.moveToSuggestions = { [weak self] jobs in
            guard let self else { return }
            for job in jobs {
                self.work.proactive.offerTourJob(title: job.title, description: job.pitch ?? job.title, prompt: job.task ?? job.pitch ?? job.title)
            }
        }
    }

    /// Only on these steps. The program variant of the draw step.
    func tourTurnNote(_ context: CompanionTurnNoteContext = CompanionTurnNoteContext()) -> ContextNote? {
        let tour = surfaces.onboarding.tour
        switch tour.machine.runningStep {
        case .voiceHello: return TourPrompt.firstTalk()
        case .drawDemo:
            // The interview goes into the step note itself. Their lines and the questions, in order.
            let interview = tour.session.transcript.map { ($0.role == .user ? "They said: " : "You asked: ") + $0.text }
            var note = TourPrompt.drawingStep(interview: interview, holdShortcut: tour.shortcuts.voiceDisplay)
            // The card's rect in the screenshot's pixels; left out when the card is hidden or off that screen.
            if let frame = context.displayFrame, let size = context.imagePixelSize,
               let line = surfaces.onboarding.tourCardScreenshotNote(displayFrame: frame, imagePixelSize: size) {
                note.text += line
            }
            return note
        case .drawToAsk:
            // The ink's centre against a visible card; no ink or no card, neither card sentence.
            return TourPrompt.highlight(markIsOnTourCard: surfaces.onboarding.highlightIsOnTourCard(context.inkCenter.map { CGRect(origin: $0, size: .zero) }))
        case .textMode: return TourPrompt.firstTyped()
        default: return nil
        }
    }

    // MARK: Suggestions into drawing buttons

    private func connectSuggestions() {
        let suggestions = work.proactive.coordinator.suggestions
        // The registry is the morning drawing's cards, `c1` to `c4`, set when it plays.
        work.proactive.coordinator.brief.onSuggestionCards = { [weak companion = shell.companion] registry in companion?.suggestionCards = registry }
        companion.canvasSurfaces.startSuggestion = { [weak suggestions] id in suggestions?.approve(cardID: id) != nil }
    }

    // MARK: Skills

    private func connectSkills() {
        let skillsBridge = work.skillsBridge
        skillsBridge.onActiveSkillsChanged = { [weak self] count, grew in
            guard let self else { return }
            let notch = self.surfaces.notch
            notch.ownInputs.activeSkillCount = count
            notch.ownInputs.powerUpPulse += 1
            notch.ownInputs.powerUpDirection = grew ? .up : .down
            self.surfaces.cursor.powerUpPulse(direction: grew ? .added : .removed)
            // The ping under the notch: shown, bumped, settled, then gone 5 s after the last switch.
            notch.playIntroSkillPing(added: grew)
        }
        surfaces.notch.ownInputs.activeSkillCount = skillsBridge.skills.activePowerUpIDs.count
    }

    // MARK: Lessons. Dormant unless Work's flags are on.

    private func connectLessons(_ canvases: ShellLessonCanvases) {
        let lessons = work.lessons
        companion.lessonPrintHandler = { [weak lessons] job in lessons?.printHeld(job) }
        companion.shellHooks.lessonRecorderForTurn = { [weak lessons] question, jpeg, width, height, frame in
            lessons?.beginRecording(question: question, screenJPEG: jpeg, canvasWidth: width, canvasHeight: height, displayFrame: frame)
        }
        backend.drawnTourRunning = { [weak canvases] in canvases?.canvases.isDrawnTourRunning = $0 }
        // A drawing kept in the chat becomes a poster row.
        canvases.canvases.insertChat = { [weak notch = surfaces.notch] id, title in notch?.recordDrawing(title: title, lessonID: id.uuidString) }
    }

    // MARK: Dictation announcement

    private func connectDictationAnnouncement() {
        let editor = ShellAnnouncementEditor(companion: companion)
        announcementEditor = editor
        companion.dictationAnnouncementPresenter = { [weak self] in self?.presentAnnouncement() }
    }

    /// One chip per key, as `KeyCapChipLayout`: symbols, doubled for a pair.
    private static func chipSymbols(_ shortcut: VoiceHoldShortcut) -> [String]? {
        let symbols = KeyCapChipLayout(shortcut: shortcut).chips.map(\.symbol)
        return symbols.isEmpty ? nil : symbols
    }

    private func presentAnnouncement() {
        guard let editor = announcementEditor else { return }
        let defaults = shell.environment.defaults
        let model = DictationAnnouncementModel(
            settings: DictationLanguageSettings(store: defaults), editor: editor, shortcutSymbols: Self.chipSymbols(companion.hotkeyConfiguration.bindings.dictation))
        let transparent = defaults.object(forKey: "HelpiiTransparentPanesEnabled") as? Bool ?? true
        announcementWindow.show(model: model, accentChoice: companion.cursorColorChoiceIndex, transparentPanesEnabled: transparent)
    }

    // MARK: Settings

    private func connectSettings() {
        work.late.launchesAtLogin = { [weak companion = shell.companion] in companion?.isLoginItemEnabled ?? false }
        work.late.setLaunchesAtLogin = { [weak companion = shell.companion] enabled in try? companion?.setLoginItemEnabled(enabled) }
        work.late.collapseNotchPeek = { [weak surfaces = shell.surfaces] in surfaces?.notch.mutatePresenter { $0.notchFoldedAway(now: $1) } }
        work.late.startFreshVoiceSession = { [weak companion = shell.companion] in companion?.startFreshSession() }
    }

}

/// `DictationTutorialGating` over the tour. Phase names match; the throttle stays in the controller.
@MainActor
final class ShellDictationTutorial: DictationTutorialGating {
    private weak var tour: OnboardingTourController?
    private weak var surfaces: SurfacesFeature?

    init(tour: OnboardingTourController, surfaces: SurfacesFeature) {
        self.tour = tour
        self.surfaces = surfaces
    }

    var tutorialPhase: DictationTutorialPhase {
        switch tour?.machine.phase ?? .inactive {
        case .inactive: return .inactive
        case .invitePresented: return .invitePresented
        case .running(let step): return Self.dictationStep(step).map(DictationTutorialPhase.running) ?? .inactive
        }
    }

    var isOnboardingRevealInProgress: Bool { tour?.machine.sendOffInProgress ?? false }

    func endInviteForDictation() { _ = tour?.dictationRequested() }

    /// The throttle's 6 s keeps one up until the next can show.
    func showShortcutRefusalBubble(_ text: String) { surfaces?.showNotice(SurfaceNotice(text: text, duration: DictationRevealRefusalThrottle.interval)) }

    static func dictationStep(_ step: OnboardingKit.OnboardingTutorialStep) -> DictationTutorialStep? {
        DictationTutorialStep.allCases.first { String(describing: $0) == String(describing: step) }
    }
}

/// The scripted drive's overlay: the driving notch, and the 45 s input hold that scripted steps use. The tap starts
/// only after the intro line.
@MainActor
final class ShellDriveOverlay: SurfacesDriveOverlaying {
    private let state: DriveNotchState
    private let driver: () -> any InputHoldTapDriving
    private lazy var blocker = UserInputBlocker(driver: driver(), currentModifierFlags: { CGEventSource.flagsState(.combinedSessionState).rawValue })
    private let onEscape: () -> Void
    private var token: UUID?

    init(state: DriveNotchState, driver: @escaping () -> any InputHoldTapDriving, onEscape: @escaping () -> Void) {
        self.state = state
        self.driver = driver
        self.onEscape = onEscape
    }

    func begin(status: String) {
        token = state.beginDriving(status: status, accent: ScreenAnnotationManager.cursorColors[0])
    }

    func beginInputHold() {
        let escape = UncheckedEscape(run: onEscape)
        blocker.start(maxSeconds: UserInputBlocker.onboardingMaximumSeconds) {
            DispatchQueue.main.async { MainActor.assumeIsolated { escape.run() } }
        }
    }

    func update(status: String) {
        if let token { state.updateStatus(status, token: token) }
    }

    func end() {
        blocker.stop()
        if let token { state.endDriving(token: token) }
        token = nil
    }

    private struct UncheckedEscape: @unchecked Sendable { let run: () -> Void }
}
