import Foundation
import SwiftUI

/// Shortcuts as the app has them configured.
public struct TourShortcuts: Sendable, Equatable {
    public var voiceKeys: Set<TutorialModifierKey>
    public var voiceDisplay: String
    public var textKeys: Set<TutorialModifierKey>
    public var textDisplay: String
    public var textIsDoubleTap: Bool
    public var dictationKeys: Set<TutorialModifierKey>
    public var dictationDisplay: String

    public init(
        voiceKeys: Set<TutorialModifierKey> = [.control, .option], voiceDisplay: String = "Control + Option",
        textKeys: Set<TutorialModifierKey> = [.control], textDisplay: String = "Control", textIsDoubleTap: Bool = true,
        dictationKeys: Set<TutorialModifierKey> = [.fn], dictationDisplay: String = "fn"
    ) {
        self.voiceKeys = voiceKeys
        self.voiceDisplay = voiceDisplay
        self.textKeys = textKeys
        self.textDisplay = textDisplay
        self.textIsDoubleTap = textIsDoubleTap
        self.dictationKeys = dictationKeys
        self.dictationDisplay = dictationDisplay
    }
}

/// What the app must provide to run the tour. Exhaustive `perform` keeps integration compile-checked.
@MainActor public protocol OnboardingTourHost: AnyObject {
    func perform(_ effect: TutorialEffect)
    /// System output volume; nil reads as 1.0.
    func outputVolume() -> Float?
    func setOutputVolume(_ volume: Float)
    func tourWindowPresented() -> Bool
    func setTourWindowHidden(_ hidden: Bool, fade duration: Double)
    func drawSnapshot() -> DrawStageSnapshot
    func setCapturePolicyForDrawStage(_ active: Bool)
    /// Voice idle and no notch text response or text input.
    func isVoiceIdle() -> Bool
    func isNotchTextBusy() -> Bool

    func startInterviewSession(opener: String)
    func sendInterviewAnswer(_ text: String, note: String)
    func endInterviewSession()
    func interviewLeft()
    /// `(replyDone, quietSeconds)` for the watchers.
    func interviewReplyState() -> (replyDone: Bool, quiet: Double)

    // Plan and finale.
    func starterPlanRequest(transcript: [OnboardingInterviewTranscriptLine]) -> OnboardingStarterPlanRequest
    /// Founds the Helpiis and stores suggestions; returns founded slugs.
    func applyStarterPlan(_ plan: OnboardingStarterPlanResponse) -> [String]
    func hasStarterCast() -> Bool
    func beginDrawnTour(noteJSON: String)
    /// Show me's drawn tour. `prefetched` is true when the held finale turn was adopted, so no fresh turn starts.
    func beginDrawnTour(noteJSON: String, prefetched: Bool)
    /// Starts the finale's turn ahead of Show me with its program held. False when the lane can't hold one.
    func startDrawnTourPrefetch(noteJSON: String) -> Bool
    /// With the observer's reason ("the tour ended"). Called only for a live turn that was not adopted.
    func discardDrawnTourPrefetch(reason: String)
    func drawnTourPrefetchContext() -> (signedIn: Bool, activeVoiceTurn: Bool)
    func drawnTourSnapshot() -> (liveDrawing: Bool, streaming: Bool, voiceIdle: Bool)
    /// Awaited: the end's card tuck finishes before the tour goes on.
    func endDrawnTour(outcome: DrawnTourWaitLoop.Outcome) async
    func revealBeats() -> [RevealBeat]
    /// Plays the beat from the line book or its fallback. False when audio never arrived or played.
    func speakReveal(_ beat: RevealBeat, line: String?, onAudioBegins: @escaping @MainActor () -> Void) async -> Bool
    func revealOpenNotchOnHome()
    func revealFoldNotch()
    /// The slug a plan's Helpii was founded under, so `reveal_line` is stored per slug.
    func starterSlug(for helpii: OnboardingStarterHelpii) -> String
    /// `planned_cards`: suggestion cards with source planned.
    func plannedTourCards() -> [DrawnTourNote.PlannedCard]
}

public extension OnboardingTourHost {
    func interviewLeft() {}
    func starterSlug(for helpii: OnboardingStarterHelpii) -> String { helpii.key }
    func plannedTourCards() -> [DrawnTourNote.PlannedCard] { [] }
    func beginDrawnTour(noteJSON: String, prefetched: Bool) { beginDrawnTour(noteJSON: noteJSON) }
    func startDrawnTourPrefetch(noteJSON: String) -> Bool { false }
    func discardDrawnTourPrefetch(reason: String) {}
    /// Not signed in by default, so a host without a lane never prefetches.
    func drawnTourPrefetchContext() -> (signedIn: Bool, activeVoiceTurn: Bool) { (false, false) }
}

/// Runs the tour: holds the pure machine, interprets its timer effects, forwards the rest.
@MainActor public final class OnboardingTourController: ObservableObject {
    @Published public private(set) var machine = OnboardingTutorialMachine()
    @Published public private(set) var session = InterviewSessionState()
    @Published public var interview = InterviewPageInputs()
    @Published public private(set) var greetingReactionID = 0
    @Published public private(set) var isRevealed = false
    @Published public private(set) var foundedSlugs: [String] = []
    @Published public private(set) var planInFlight = false
    @Published public private(set) var planBuilt = false
    @Published public private(set) var finaleWaitingForPlan = false
    @Published public private(set) var holdingHome = false
    @Published public private(set) var revealAborted = false
    @Published public private(set) var goalLine: String?
    @Published public private(set) var userKnowsAgents = false
    @Published public private(set) var revealLinesBySlug: [String: String] = [:]
    /// `DrawnOnboardingFinalePrefetch` of this run.
    @Published public private(set) var finalePrefetch = DrawnTourFinalePrefetch()
    /// `notchTextResponseInProgress`: the text step's status word.
    @Published public var notchTextResponseInProgress = false
    /// `hotkeyConfiguration`: a rebinding updates the interview's hold label.
    @Published public var shortcuts: TourShortcuts { didSet { interview.holdKeys = shortcuts.voiceDisplay } }

    public weak var host: OnboardingTourHost?
    public let defaults: OnboardingDefaults
    public let clock: OnboardingClock
    public let planBuilder: OnboardingStarterPlanBuilding
    public var firstName: String?
    private var composerTask: Task<Void, Never>?
    private var drawTask: Task<Void, Never>?
    private var watchTask: Task<Void, Never>?
    private var hasShownGreeting = false
    private var revealEscapeArmedAt: Date?
    /// Live draw loop, so a Stage Manager handoff can mark it.
    private var drawLoop: DrawStageLoop?
    private var background: [UUID: Task<Void, Never>] = [:]

    public init(
        host: OnboardingTourHost?, defaults: OnboardingDefaults, clock: OnboardingClock = SystemOnboardingClock(),
        planBuilder: OnboardingStarterPlanBuilding, shortcuts: TourShortcuts = TourShortcuts()
    ) {
        self.host = host
        self.defaults = defaults
        self.clock = clock
        self.planBuilder = planBuilder
        self.shortcuts = shortcuts
        interview.holdKeys = shortcuts.voiceDisplay
    }

    /// Awaits detached timers. Used by tests with a clock that returns immediately.
    public func settle() async {
        while let task = background.values.first { await task.value }
    }

    private func spawn(_ body: @escaping @MainActor () async -> Void) -> Task<Void, Never> {
        let id = UUID()
        // Each entry removes itself, so the list stays the tasks still running.
        let task = Task { @MainActor [weak self] in
            await body()
            self?.background[id] = nil
        }
        background[id] = task
        return task
    }

    // MARK: Effects

    func run(_ effects: [TutorialEffect]) {
        for effect in effects {
            switch effect {
            case .scheduleAdvance(let step, let delay):
                _ = spawn { [weak self] in
                    guard let self else { return }
                    try? await self.clock.sleep(seconds: delay)
                    if self.machine.runningStep == step { self.advance(from: step) }
                }
            case .scheduleComposerDismiss(let armedAt, let delay):
                composerTask = spawn { [weak self] in
                    guard let self, (try? await self.clock.sleep(seconds: delay)) != nil, !Task.isCancelled else { return }
                    let active = self.machine.composerInputActive
                    self.run(self.machine.composerDismissFired(armedAt: armedAt, inputActive: active))
                }
            case .cancelComposerDismiss:
                composerTask?.cancel()
                composerTask = nil
            case .writeTutorialCompletedAt:
                defaults.set(clock.now().timeIntervalSince1970, forKey: OnboardingDefaultsKey.tutorialCompletedAt)
            case .startDrawStage:
                startDrawStage()
            case .cancelDrawStage:
                drawTask?.cancel()
                drawTask = nil
                drawLoop = nil
                host?.perform(effect)
            case .interviewEntered:
                enterInterview()
            case .interviewLeft:
                leaveInterview()
            case .composerTurnEnded:
                runComposerTurnEnd()
            case .drawTurnEnded:
                runDrawTurnEnd()
            case .startFinalePrefetch:
                startFinalePrefetch()
            case .discardFinalePrefetch(let reason):
                if finalePrefetch.discard() { host?.discardDrawnTourPrefetch(reason: reason) }
            default:
                host?.perform(effect)
            }
        }
    }

    // MARK: Public tour actions

    public func presentInvite() { run(machine.presentInvite()) }

    /// Show me on the notch.
    public func start() {
        session.reset()
        foundedSlugs = []
        revealLinesBySlug = [:]
        goalLine = nil
        userKnowsAgents = false
        isRevealed = false
        planBuilt = false
        holdingHome = false
        revealAborted = false
        revealEscapeArmedAt = nil
        if finalePrefetch.discard() { host?.discardDrawnTourPrefetch(reason: "the tour ended") }
        run(machine.start())
        guard machine.runningStep == .micCheck else { return }
        let presented = host?.tourWindowPresented() ?? false
        run(machine.windowPresented(presented, now: clock.now(), shortcut: shortcuts.voiceDisplay))
    }

    public func resetForFirstRun() {
        if machine.phase != .inactive { run(machine.end(.skipped, now: clock.now(), shortcut: shortcuts.voiceDisplay, reveal: true)) }
        machine.sendOffInProgress = false
        holdingHome = false
    }

    public func advance(from step: OnboardingTutorialStep) {
        let started = step == .finale ? beginFinale() : false
        run(machine.advance(
            from: step, volume: host?.outputVolume(), now: clock.now(), shortcut: shortcuts.voiceDisplay,
            revealStarted: { started }
        ))
    }

    /// Footer Continue and finale's Show me.
    public func continuePressed() { advance(from: machine.displayedStep) }
    public func back() { run(machine.back()) }
    public func jump(to step: OnboardingTutorialStep) { run(machine.jump(to: step)) }
    public func skip() { run(machine.skip(now: clock.now(), shortcut: shortcuts.voiceDisplay)) }
    public func resumeFromNotch() { run(machine.resumeFromNotch()) }
    public func complete(_ step: OnboardingTutorialStep) { run(machine.complete(step)) }

    public func pushToTalkStart() -> Bool { apply(machine.pushToTalkStart(now: clock.now())) }
    public func pushToTalkRelease(heldFor seconds: Double) -> Bool { apply(machine.pushToTalkRelease(heldFor: seconds)) }
    public func textOpenRequested() -> Bool { apply(machine.textOpenRequested(now: clock.now())) }
    public func dictationRequested() -> Bool { apply(machine.dictationRequested(now: clock.now())) }
    public func composerSendRequested() -> Bool { apply(machine.composerSendRequested(now: clock.now())) }
    public func composerOpened() { run(machine.composerOpened(now: clock.now())) }
    public func composerTyped(_ text: String) { run(machine.composerTyped(text: text)) }
    public func composerDismissedByUser() { run(machine.composerDismissedByUser()) }
    public func turnEnded() { run(machine.turnEnded()) }

    private func apply(_ gate: OnboardingTutorialMachine.GateResult) -> Bool {
        run(gate.effects)
        return gate.allowed
    }

    public func micHeardSustainedInput() { run(machine.micHeardSustainedInput()) }

    public func speakerTick() {
        guard let volume = host?.outputVolume() else { return }
        run(machine.speakerPoll(volume: volume))
    }

    public func setVolumeToHalf() {
        host?.setOutputVolume(TourTiming.speakerButtonVolume)
        run(machine.speakerButtonPressed())
    }

    /// True when the transcript belongs to the tour and must not be pasted elsewhere.
    public func dictationTranscript(_ text: String) -> Bool {
        let result = machine.dictationTranscript(text)
        run(result.effects)
        return result.consumed
    }

    public func dictationTextChanged(_ text: String) { run(machine.dictationTextChanged(text)) }
    public func enteredDictationStep() { machine.enteredDictationStep() }
    public func setDriveDemoDriving(_ driving: Bool) { machine.driveDemoIsDriving = driving }
    public func setComposerInputActive(_ active: Bool) { machine.composerInputActive = active }
    public func drawDidPresent() { machine.drawDidPresent = true }
    /// Hidden developer jump. Only developer builds should call it.
    public func debugJump(to step: OnboardingTutorialStep) { run(machine.debugJump(to: step)) }
    func testDebugJump(_ step: OnboardingTutorialStep) -> [TutorialEffect] { machine.debugJump(to: step) }
    /// Hidden new-agents demo: hides the draw steps.
    public func setDemoRun(_ demo: Bool) { machine.isDemoRun = demo }

    // MARK: Draw stage

    private func startDrawStage() {
        machine.drawDidPresent = false
        host?.setCapturePolicyForDrawStage(true)
        drawLoop = DrawStageLoop(startedAt: clock.now())
        drawTask = spawn { [weak self] in await self?.runDrawStage() }
    }

    private func runDrawStage() async {
        var presented = false
        while let host, machine.runningStep == .drawDemo, !Task.isCancelled, var loop = drawLoop {
            let action = loop.tick(now: clock.now(), snapshot: host.drawSnapshot())
            drawLoop = loop
            if case .fadePanel(let duration) = action { host.setTourWindowHidden(true, fade: duration) }
            if case .finish(let didPresent) = action {
                presented = didPresent
                break
            }
            guard (try? await clock.sleep(seconds: DrawStageLoop.tick)) != nil else { return }
        }
        guard !Task.isCancelled, let host else { return }
        let steppedAside = drawLoop?.steppedAside ?? false
        // Without this the step sticks.
        if machine.drawDidPresent { presented = true }
        if presented {
            machine.drawDidPresent = true
            if machine.runningStep == .drawDemo { host.perform(.clearCanvasIfDrawingVisible) }
        }
        drawTask = nil
        machine.drawStageExists = false
        host.setCapturePolicyForDrawStage(false)
        if machine.runningStep == .drawDemo && presented {
            machine.clearTurn()
            run(machine.complete(.drawDemo))
            advance(from: .drawDemo)
        }
        if steppedAside {
            if drawLoop?.activatedUsersApp == true {
                host.perform(.bringTourWindowForward)
            } else {
                host.setTourWindowHidden(false, fade: 0)
            }
        }
        drawLoop = nil
    }

    /// Before a screenshot on the draw step. Returns the wait; the caller activates the user's app.
    public func stageManagerHandoff(stageManagerEnabled: Bool, appActive: Bool, knowsLiveUserApp: Bool) -> Double? {
        guard machine.runningStep == .drawDemo, var loop = drawLoop else { return nil }
        guard let wait = loop.stageManagerHandoff(stageManagerEnabled: stageManagerEnabled, appActive: appActive, knowsLiveUserApp: knowsLiveUserApp) else { return nil }
        drawLoop = loop
        host?.setTourWindowHidden(true, fade: DrawStageLoop.stageManagerFade)
        return wait
    }

    private func runDrawTurnEnd() {
        _ = spawn { [weak self] in
            guard let self else { return }
            while let host = self.host, !host.isVoiceIdle() {
                guard (try? await self.clock.sleep(seconds: TourTiming.drawTurnPoll)) != nil else { return }
            }
            try? await self.clock.sleep(seconds: TourTiming.drawTurnSettle)
            guard self.machine.runningStep == .drawDemo, self.host?.isVoiceIdle() == true else { return }
            self.complete(.drawDemo)
            self.advance(from: .drawDemo)
        }
    }

    private func runComposerTurnEnd() {
        _ = spawn { [weak self] in
            guard let self else { return }
            while let host = self.host, host.isNotchTextBusy() {
                guard (try? await self.clock.sleep(seconds: TourTiming.textTurnPoll)) != nil else { return }
            }
            try? await self.clock.sleep(seconds: TourTiming.textTurnSettle)
            guard self.machine.runningStep == .textMode, self.host?.isNotchTextBusy() == false else { return }
            if let line = OnboardingTutorialStep.textMode.completionLine {
                self.host?.perform(.cursorBubble(line, duration: TourTiming.completionBubble))
            }
            self.advance(from: .textMode)
        }
    }

    // MARK: Interview

    private func enterInterview() {
        if planBuilt || planInFlight {
            isRevealed = true
            return
        }
        foundedSlugs = []
        isRevealed = false
        session.reset()
        guard !interview.active else { return }
        hasShownGreeting = false
        interview.active = true
        interview.spokenText = ""
        interview.audibleCharacterCount = 0
        interview.hasHeardFirstQuestion = false
        interview.wrappingUp = false
        interview.stepCompleted = false
        session.recordAssistant(InterviewSessionState.opener)
        host?.startInterviewSession(opener: InterviewSessionState.opener)
    }

    private func leaveInterview() {
        watchTask?.cancel()
        guard interview.active, !planBuilt else { return }
        if machine.isDemoRun || session.hasUserLine {
            endInterview(markComplete: false)
        } else {
            finishSession(keepSpoken: false)
        }
    }

    /// Spoken text and audible count from the voice pipeline.
    public func interviewSpoken(_ text: String, audible: Int) {
        interview.spokenText = text
        interview.audibleCharacterCount = audible
        if !text.isEmpty { interview.hasHeardFirstQuestion = true }
    }

    public func interviewVoiceChanged(_ voice: InterviewPageInputs.Voice) {
        interview.voice = voice
        if voice == .responding && interview.active && !hasShownGreeting {
            hasShownGreeting = true
            greetingReactionID += 1
        }
    }

    public func submitTypedAnswer() {
        let text = interview.typedText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        interview.typedText = ""
        answer(text)
    }

    /// Voice answer once capture ends.
    public func submitVoiceAnswer(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        answer(trimmed)
    }

    private func answer(_ text: String) {
        guard interview.active, !interview.wrappingUp else { return }
        let last = session.recordAnswer(text)
        host?.sendInterviewAnswer(text, note: session.turnNote())
        if last {
            interview.wrappingUp = true
            startWatch(.fourthAnswer) { $0.endInterview(markComplete: true) }
        }
    }

    /// Tool `skip_onboarding_interview`. The skip watcher advances directly.
    @discardableResult
    public func skipInterviewTool() -> Bool {
        guard machine.runningStep == .helpiiInterview, interview.active, !planInFlight, !planBuilt else { return false }
        interview.wrappingUp = true
        startWatch(.skipTool) { $0.advance(from: .helpiiInterview) }
        return true
    }

    private func startWatch(_ watcher: InterviewEndWatcher, then finish: @escaping @MainActor (OnboardingTourController) -> Void) {
        watchTask?.cancel()
        let started = clock.now()
        watchTask = spawn { [weak self] in
            while let self, let host = self.host, !Task.isCancelled {
                let state = host.interviewReplyState()
                if watcher.shouldEnd(replyDone: state.replyDone, quiet: state.quiet, elapsed: self.clock.now().timeIntervalSince(started)) {
                    finish(self)
                    return
                }
                guard (try? await self.clock.sleep(seconds: watcher.poll)) != nil else { return }
            }
        }
    }

    func endInterview(markComplete: Bool) {
        guard !planInFlight, !planBuilt else { return }
        watchTask?.cancel()
        guard session.hasUserLine || machine.isDemoRun else {
            finishSession(keepSpoken: false)
            return
        }
        planInFlight = true
        interview.starterInFlight = true
        finishSession(keepSpoken: true)
        if markComplete {
            interview.stepCompleted = true
            run(machine.complete(.helpiiInterview))
        }
        let request = host?.starterPlanRequest(transcript: session.transcript)
            ?? OnboardingStarterPlanRequest(interview: session.transcript)
        _ = spawn { [weak self] in
            guard let self else { return }
            let plan = await StarterPlanRunner.run(request, builder: self.planBuilder, clock: self.clock)
            self.finishPlan(plan)
        }
    }

    private func finishSession(keepSpoken: Bool) {
        interview.active = false
        interview.wrappingUp = false
        if !keepSpoken {
            interview.spokenText = ""
            host?.interviewLeft()
        } else if interview.spokenText.isEmpty {
            interview.spokenText = TourLines.interviewExitThanks
        }
        host?.endInterviewSession()
    }

    private func finishPlan(_ plan: OnboardingStarterPlanResponse?) {
        if let plan {
            goalLine = plan.goalLine
            userKnowsAgents = plan.userKnowsAgents
            foundedSlugs = host?.applyStarterPlan(plan) ?? []
            for helpii in plan.helpiis {
                if let line = helpii.revealLine { revealLinesBySlug[host?.starterSlug(for: helpii) ?? helpii.key] = line }
            }
        }
        planInFlight = false
        interview.starterInFlight = false
        planBuilt = true
        if machine.runningStep == .helpiiInterview {
            host?.perform(.chime(.agentDone, volume: 0.35))
            isRevealed = true
        }
    }

    // MARK: Finale

    /// Note for prefetch or fresh start, from `DrawnTourNote`.
    public func drawnTourNote(plannedCards: [DrawnTourNote.PlannedCard] = [], notchShowcase: Bool = true) -> DrawnTourNote {
        DrawnTourNote(
            notchShowcase: notchShowcase, firstName: firstName,
            talkKeys: TutorialModifierKey.keycapOrder(for: shortcuts.voiceKeys).map(\.name),
            interview: session.transcript, plannedCards: plannedCards
        )
    }

    /// Behind the gate. The note is the one a fresh start would build.
    private func startFinalePrefetch() {
        guard let host else { return }
        let context = host.drawnTourPrefetchContext()
        let gate = DrawnTourFinalePrefetch.GateInputs(
            runningStep: machine.runningStep, sendOffInProgress: machine.sendOffInProgress, debugInterviewOnlyRun: machine.isDebugInterviewOnlyRun,
            signedIn: context.signedIn, transcriptHasUserLine: session.hasUserLine, planBuilt: planBuilt, planInFlight: planInFlight,
            activeVoiceTurn: context.activeVoiceTurn)
        guard DrawnTourFinalePrefetch.canStart(gate), finalePrefetch.begin(now: clock.now()) else { return }
        let note = (try? drawnTourNote(plannedCards: host.plannedTourCards()).json()) ?? "{}"
        finalePrefetch.started(host.startDrawnTourPrefetch(noteJSON: note))
    }

    /// True when a reveal took over, so advance does not end the tour.
    private func beginFinale() -> Bool {
        guard !machine.sendOffInProgress, let host else { return machine.sendOffInProgress }
        let decision = FinaleDecision.decide(
            sendOffInProgress: false, transcriptHasUserLine: session.hasUserLine,
            planBuilt: planBuilt, planInFlight: planInFlight, hasStarterCast: host.hasStarterCast()
        )
        switch decision {
        case .endPlainly:
            return false
        case .drawnTour:
            startSendOff()
            let note = (try? drawnTourNote(plannedCards: host.plannedTourCards()).json()) ?? "{}"
            _ = spawn { [weak self] in await self?.runDrawnTour(note: note) }
        case .waitForPlanThenReveal:
            machine.sendOffInProgress = true
            holdingHome = true
            finaleWaitingForPlan = true
            _ = spawn { [weak self] in await self?.waitForPlan() }
        case .homeReveal:
            startSendOff()
            _ = spawn { [weak self] in await self?.runHomeReveal() }
        }
        return true
    }

    private func startSendOff() {
        machine.sendOffInProgress = true
        holdingHome = true
        host?.perform(.chime(.textOpen, volume: 0.4))
        host?.setTourWindowHidden(true, fade: TourTiming.showMeFade)
    }

    private func waitForPlan() async {
        let started = clock.now()
        let limit = FinaleDecision.planWaitLimit(longLimit: true)
        while planInFlight, clock.now().timeIntervalSince(started) < limit {
            guard (try? await clock.sleep(seconds: FinaleDecision.planWaitPoll)) != nil else { return }
        }
        finaleWaitingForPlan = false
        if !planBuilt, host?.hasStarterCast() != true {
            machine.sendOffInProgress = false
            holdingHome = false
            run(machine.end(.finished, now: clock.now(), shortcut: shortcuts.voiceDisplay))
            return
        }
        host?.perform(.chime(.textOpen, volume: 0.4))
        host?.setTourWindowHidden(true, fade: TourTiming.showMeFade)
        await runHomeReveal()
    }

    private func runDrawnTour(note: String) async {
        guard let host else { return }
        let prefetched = finalePrefetch.adopt()
        host.beginDrawnTour(noteJSON: note, prefetched: prefetched)
        host.perform(.event(.init("drawn_tour_started", [
            "has_interview": String(session.hasUserLine), "interview_answer_count": String(session.transcript.filter { $0.role == .user }.count),
            "prefetched": String(prefetched),
        ])))
        var loop = DrawnTourWaitLoop(startedAt: clock.now())
        var outcome: DrawnTourWaitLoop.Outcome?
        while outcome == nil {
            let s = host.drawnTourSnapshot()
            outcome = loop.tick(now: clock.now(), liveDrawing: s.liveDrawing, streaming: s.streaming, voiceIdle: s.voiceIdle)
            if outcome == nil { guard (try? await clock.sleep(seconds: DrawnTourTiming.poll)) != nil else { return } }
        }
        await host.endDrawnTour(outcome: outcome!)
        if loop.drew { try? await clock.sleep(seconds: DrawnTourTiming.endPause) }
        finishReveal()
    }

    private func runHomeReveal() async {
        guard let host else { return }
        var outcome = "completed"
        for beat in host.revealBeats() {
            if revealAborted { outcome = "aborted"; break }
            let line = beat.key.hasPrefix("helpii:") ? revealLinesBySlug[String(beat.key.dropFirst(7))] : nil
            let played = await host.speakReveal(beat, line: line) { [weak self] in
                if beat.opensNotch {
                    self?.host?.perform(.chime(.homeReveal, volume: 0.7))
                    self?.host?.revealOpenNotchOnHome()
                }
                if beat.foldsNotch {
                    self?.holdingHome = false
                    self?.host?.revealFoldNotch()
                }
            }
            if !played { outcome = "cancelled"; break }
        }
        host.perform(.event(.init("onboarding_reveal_ended", ["outcome": outcome])))
        let aborted = revealAborted
        finishReveal()
        if !aborted {
            let keys = shortcuts.voiceDisplay.lowercased()
            host.perform(.cursorBubble(TourLines.revealEnd(keys: keys), duration: RevealBeat.endBubbleDuration))
        }
    }

    private func finishReveal() {
        machine.sendOffInProgress = false
        holdingHome = false
        run(machine.end(.finished, now: clock.now(), shortcut: shortcuts.voiceDisplay, reveal: true))
    }

    /// For a test of what reads the send-off without running one.
    public func setSendOffForTesting() { machine.sendOffInProgress = true }

    /// The Escape chain already confirmed the double press.
    public func abortReveal() {
        guard machine.sendOffInProgress else { return }
        revealAborted = true
        holdingHome = false
        host?.revealFoldNotch()
    }

    public func revealEscapePressed() {
        guard machine.sendOffInProgress else { return }
        let now = clock.now()
        if let armed = revealEscapeArmedAt, now.timeIntervalSince(armed) <= RevealBeat.defaultAbortEscapeWindow {
            revealAborted = true
            holdingHome = false
            host?.revealFoldNotch()
        } else {
            revealEscapeArmedAt = now
        }
    }
}
