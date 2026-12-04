import Foundation

/// Something the tour wants done. Timer-shaped cases are run by `OnboardingTourController`; the rest go to the host.
public enum TutorialEffect: Hashable, Sendable {
    case event(OnboardingEvent)
    case chime(OnboardingChime, volume: Float)
    case cursorBubble(String, duration: Double)
    // Voice.
    case voiceTeardown
    case voicePrewarm
    case voiceResetPrewarmedState
    case voiceInterrupt
    // Notch.
    case postBringNotchToFront
    case notchSuppressHoverUntilReentry
    case notchAfterResume
    // Window.
    case showTourWindow
    case closeTourWindow
    case bringTourWindowForward
    // Timers.
    case scheduleAdvance(OnboardingTutorialStep, after: Double)
    case scheduleComposerDismiss(armedAt: Date, after: Double)
    case cancelComposerDismiss
    case closeComposer
    // Persistence.
    case writeTutorialCompletedAt
    // Drawing.
    case clearAnnotations
    case clearCanvasIfDrawingVisible
    case startDrawStage
    case cancelDrawStage
    // Interview and finale, phase observer.
    case interviewEntered
    case interviewLeft
    case startFinalePrefetch
    case discardFinalePrefetch(reason: String)
    // Drive.
    case driveDemoRelease
    case releaseConsumed(realtimeStop: Bool)
    case composerTurnEnded
    case drawTurnEnded
    /// The reveal ended; `flag` is passed through as given.
    case revealFinished(flag: Bool)
}

/// Pure tour state machine.
public struct OnboardingTutorialMachine: Sendable, Equatable {
    public private(set) var phase: OnboardingTutorialPhase = .inactive
    public private(set) var completed: Set<OnboardingTutorialStep> = []
    public private(set) var furthestRaw = 0
    public private(set) var didShowSpeakerCheck = false
    public var dictationText = ""
    public private(set) var composerArmedAt: Date?
    /// Whether the notch text input is open. The host reports changes; the machine clears it when it closes the box.
    public var composerInputActive = false
    public private(set) var turnStartedOn: OnboardingTutorialStep?
    public private(set) var startedAt: Date?
    public var isDemoRun = false
    public var isDebugInterviewOnlyRun = false
    public var drawDidPresent = false
    public var drawStageExists = false
    /// Set by the host from `isOnboardingInterviewSendOffInProgress`.
    public var sendOffInProgress = false
    /// `OnboardingDriveDemo.State` 1.
    public var driveDemoIsDriving = false
    private var lastRefusalAt: Date?

    public init() {}

    // MARK: Queries

    public var runningStep: OnboardingTutorialStep? { phase.runningStep }

    /// View's displayed step falls back to `voiceHello`.
    public var displayedStep: OnboardingTutorialStep { runningStep ?? .voiceHello }

    public var displayedStepCompleted: Bool { completed.contains(displayedStep) }

    /// Common: `completed || isFinale`.
    public var canContinue: Bool { displayedStepCompleted || displayedStep == .finale }

    /// Tour lock: tools answer `not_during_the_tour`.
    public var isTourLocked: Bool {
        guard phase.isActive else { return false }
        if let step = runningStep, step == .finale || step == .helpiiInterview { return false }
        return true
    }

    public static let tourLockedToolResult = "not_during_the_tour"

    public func nextVisible(after step: OnboardingTutorialStep) -> OnboardingTutorialStep? {
        OnboardingTutorialStep.allCases.first { $0 > step && !$0.isHidden(demoRun: isDemoRun) }
    }

    public func previousVisible(before step: OnboardingTutorialStep) -> OnboardingTutorialStep? {
        OnboardingTutorialStep.allCases.last { $0 < step && !$0.isHidden(demoRun: isDemoRun) }
    }

    /// The steps of this run, in order: the rows of the tour's step list.
    public var railSteps: [OnboardingTutorialStep] {
        OnboardingTutorialStep.allCases.filter {
            !$0.isHidden(demoRun: isDemoRun) && ($0 != .speakerCheck || didShowSpeakerCheck)
        }
    }

    /// True once the run has got as far as `step`: its row in the step list can then be picked.
    public func railReached(_ step: OnboardingTutorialStep) -> Bool { step.rawValue <= furthestRaw }

    /// Back button shows when a previous step exists, honouring the speaker rule.
    public var previousForBack: OnboardingTutorialStep? {
        guard let step = runningStep, var prev = previousVisible(before: step) else { return nil }
        if prev == .speakerCheck && !didShowSpeakerCheck {
            guard let earlier = previousVisible(before: prev) else { return nil }
            prev = earlier
        }
        return prev
    }

    public var showsSkip: Bool { displayedStep != .finale }

    // MARK: Phase

    private mutating func setPhase(_ new: OnboardingTutorialPhase, effects: inout [TutorialEffect]) {
        let old = phase
        guard new != old else { return }
        phase = new
        if let step = new.runningStep { furthestRaw = max(furthestRaw, step.rawValue) }
        effects += Self.observerEffects(new: new, old: old, sendOff: sendOffInProgress)
    }

    static func observerEffects(
        new: OnboardingTutorialPhase, old: OnboardingTutorialPhase, sendOff: Bool
    ) -> [TutorialEffect] {
        var out: [TutorialEffect] = []
        if (new.runningStep?.rawValue ?? Int.max) > 3 { out.append(.voiceResetPrewarmedState) }
        if let o = old.runningStep, o == .drawDemo || o == .drawToAsk, old != new {
            out.append(.clearCanvasIfDrawingVisible)
        }
        if new == .running(.finale) { out.append(.startFinalePrefetch) }
        if new == .inactive && !sendOff { out.append(.discardFinalePrefetch(reason: "the tour ended")) }
        if new == .running(.helpiiInterview) && old != new { out.append(.interviewEntered) }
        if old == .running(.helpiiInterview) && new != old { out.append(.interviewLeft) }
        return out
    }

    // MARK: Invite and start

    public static func shouldOffer(skipKey: Bool, connected: Bool, completedAtPresent: Bool) -> Bool {
        !skipKey && connected && !completedAtPresent
    }

    public mutating func presentInvite() -> [TutorialEffect] {
        guard phase == .inactive else { return [] }
        var effects: [TutorialEffect] = [.voiceTeardown]
        setPhase(.invitePresented, effects: &effects)
        effects += [
            .voicePrewarm, .chime(.helpiiQuestion, volume: 0.4), .postBringNotchToFront,
            .event(.init("onboarding_tutorial_invite_presented")),
        ]
        return effects
    }

    /// Up to the window request. Call `windowPresented` with the outcome.
    public mutating func start() -> [TutorialEffect] {
        guard phase == .invitePresented else { return [] }
        completed = []
        dictationText = ""
        didShowSpeakerCheck = false
        drawDidPresent = false
        turnStartedOn = nil
        isDebugInterviewOnlyRun = false
        furthestRaw = 0
        sendOffInProgress = false
        var effects: [TutorialEffect] = [.cancelDrawStage, .notchSuppressHoverUntilReentry]
        drawStageExists = false
        setPhase(.running(.micCheck), effects: &effects)
        effects += [.voicePrewarm, .chime(.textOpen, volume: 0.35), .showTourWindow]
        return effects
    }

    public mutating func windowPresented(_ presented: Bool, now: Date, shortcut: String) -> [TutorialEffect] {
        guard presented else { return end(.popupSuppressed, now: now, shortcut: shortcut) }
        startedAt = now
        return [
            .event(.init("onboarding_tutorial_started")),
            .event(.init("onboarding_tutorial_step_viewed", ["step": "mic_check", "navigation": "start"])),
        ]
    }

    public func resumeFromNotch() -> [TutorialEffect] {
        guard runningStep != nil else { return [] }
        return [.event(.init("onboarding_tutorial_resumed_from_notch")), .bringTourWindowForward, .notchAfterResume]
    }

    // MARK: Navigation

    /// `volume` is the system output read (nil reads as 1.0). `revealStarted` runs the finale decision.
    public mutating func advance(
        from step: OnboardingTutorialStep, volume: Float?, now: Date, shortcut: String,
        revealStarted: () -> Bool = { false }
    ) -> [TutorialEffect] {
        guard runningStep != nil else { return [] }
        var effects = clearComposerCountdown()
        guard var next = nextVisible(after: step) else {
            if step != .finale || !revealStarted() {
                effects += end(.finished, now: now, shortcut: shortcut)
            }
            return effects
        }
        if next == .speakerCheck {
            let v = volume ?? 1
            didShowSpeakerCheck = v <= TourTiming.speakerStepThreshold
            if !didShowSpeakerCheck, let afterSpeaker = nextVisible(after: .speakerCheck) { next = afterSpeaker }
        }
        setPhase(.running(next), effects: &effects)
        effects.append(.event(.init("onboarding_tutorial_step_viewed", ["step": next.analyticsName, "navigation": "advance"])))
        return effects
    }

    public mutating func back() -> [TutorialEffect] {
        guard let prev = previousForBack else { return [] }
        var effects = clearComposerCountdown()
        setPhase(.running(prev), effects: &effects)
        effects.append(.event(.init("onboarding_tutorial_step_viewed", ["step": prev.analyticsName, "navigation": "back"])))
        return effects
    }

    public mutating func jump(to step: OnboardingTutorialStep) -> [TutorialEffect] {
        guard let current = runningStep, step != current, step.rawValue <= furthestRaw else { return [] }
        if step == .speakerCheck && !didShowSpeakerCheck { return [] }
        var effects = clearComposerCountdown()
        setPhase(.running(step), effects: &effects)
        effects.append(.event(.init("onboarding_tutorial_step_viewed", ["step": step.analyticsName, "navigation": "jump"])))
        return effects
    }

    /// Hidden developer entry. Only call it from developer builds.
    public mutating func debugJump(to step: OnboardingTutorialStep) -> [TutorialEffect] {
        var effects: [TutorialEffect] = [.chime(.textOpen, volume: 0.35)]
        setPhase(.running(step), effects: &effects)
        effects.append(.event(.init("onboarding_tutorial_step_viewed", ["step": step.analyticsName, "navigation": "debug_jump"])))
        return effects
    }

    // MARK: Completion

    public mutating func complete(_ step: OnboardingTutorialStep) -> [TutorialEffect] {
        guard runningStep == step, !completed.contains(step) else { return [] }
        completed.insert(step)
        var effects: [TutorialEffect] = [
            .event(.init("onboarding_tutorial_step_completed", ["step": step.analyticsName])),
            .chime(.textReceive, volume: 0.3),
        ]
        if let line = step.completionLine, step != .textMode, step != .emailDraft {
            effects.append(.cursorBubble(line, duration: TourTiming.completionBubble))
        }
        if step.autoAdvances { effects.append(.scheduleAdvance(step, after: step.autoAdvanceDelay)) }
        return effects
    }

    // MARK: End

    public mutating func skip(now: Date, shortcut: String) -> [TutorialEffect] {
        end(.skipped, now: now, shortcut: shortcut)
    }

    /// `reveal` is p4, `revealFlag` is p5. The farewell always runs.
    public mutating func end(
        _ reason: TutorialEndReason, now: Date, shortcut: String, reveal: Bool = false, revealFlag: Bool = false
    ) -> [TutorialEffect] {
        var effects: [TutorialEffect] = [.cancelDrawStage]
        drawStageExists = false
        effects += clearComposerCountdown()
        effects += [.voiceInterrupt, .clearAnnotations, .writeTutorialCompletedAt]
        let lastStep = runningStep
        isDebugInterviewOnlyRun = false
        isDemoRun = false
        setPhase(.inactive, effects: &effects)
        effects += [.voiceTeardown, .closeTourWindow]
        let duration = startedAt.map { now.timeIntervalSince($0) } ?? 0
        effects.append(.event(.init("onboarding_tutorial_resolved", [
            "outcome": reason.rawValue,
            "last_step": lastStep?.analyticsName ?? "",
            "duration_seconds": String(format: "%.1f", duration),
        ])))
        startedAt = nil
        if reveal {
            effects.append(.revealFinished(flag: revealFlag))
        } else if reason == .finished {
            effects.append(.chime(.agentDone, volume: 0.4))
            effects.append(.cursorBubble(TourLines.finish(shortcut: shortcut), duration: TourTiming.endBubble))
        } else {
            effects.append(.cursorBubble(TourLines.skip(shortcut: shortcut), duration: TourTiming.endBubble))
        }
        return effects
    }

    /// Invite bypass does not write the completed key.
    private mutating func bypassInvite(_ outcome: String) -> [TutorialEffect] {
        var effects: [TutorialEffect] = []
        setPhase(.inactive, effects: &effects)
        effects += [.voiceTeardown, .event(.init("onboarding_tutorial_resolved", ["outcome": outcome]))]
        return effects
    }

    // MARK: Input gates

    public struct GateResult: Sendable, Equatable {
        public var allowed: Bool
        public var effects: [TutorialEffect]
    }

    private mutating func refusal(now: Date, line: String = TourLines.shortcutRefusal) -> GateResult {
        if let last = lastRefusalAt, now.timeIntervalSince(last) < TourTiming.refusalRateLimit {
            return GateResult(allowed: false, effects: [])
        }
        lastRefusalAt = now
        return GateResult(allowed: false, effects: [.cursorBubble(line, duration: TourTiming.completionBubble)])
    }

    public mutating func pushToTalkStart(now: Date) -> GateResult {
        if sendOffInProgress { return refusal(now: now) }
        switch phase {
        case .inactive: return GateResult(allowed: true, effects: [])
        case .invitePresented: return GateResult(allowed: true, effects: bypassInvite("invite_bypassed_by_ptt"))
        case .running(let step):
            if step == .finale { return GateResult(allowed: true, effects: []) }
            if step == .helpiiDrive && driveDemoIsDriving { return GateResult(allowed: false, effects: []) }
            guard step.allowsPushToTalk else { return GateResult(allowed: false, effects: []) }
            turnStartedOn = step
            var effects: [TutorialEffect] = []
            if step == .drawDemo { effects += startDrawStageIfNeeded() }
            return GateResult(allowed: true, effects: effects)
        }
    }

    private mutating func startDrawStageIfNeeded() -> [TutorialEffect] {
        guard runningStep == .drawDemo, !completed.contains(.drawDemo), !drawStageExists else { return [] }
        drawStageExists = true
        return [.startDrawStage]
    }

    /// Reached after a hold of at least 0.5 s. True when the release is consumed (no model call).
    public mutating func pushToTalkRelease(heldFor seconds: Double) -> GateResult {
        guard seconds >= TourTiming.pttReleaseMinimumHold, let step = runningStep, step.hasScriptedRelease else {
            return GateResult(allowed: false, effects: [])
        }
        var effects: [TutorialEffect] = [.releaseConsumed(realtimeStop: step == .helpiiDrive)]
        if step == .helpiiDrive { effects.append(.driveDemoRelease) }
        return GateResult(allowed: true, effects: effects)
    }

    public mutating func textOpenRequested(now: Date) -> GateResult {
        if sendOffInProgress { return refusal(now: now) }
        switch phase {
        case .inactive: return GateResult(allowed: true, effects: [])
        case .invitePresented: return GateResult(allowed: true, effects: bypassInvite("invite_bypassed_by_text"))
        case .running(let step): return GateResult(allowed: step == .textMode || step == .finale, effects: [])
        }
    }

    public mutating func dictationRequested(now: Date) -> GateResult {
        if sendOffInProgress { return refusal(now: now) }
        switch phase {
        case .inactive: return GateResult(allowed: true, effects: [])
        case .invitePresented: return GateResult(allowed: true, effects: bypassInvite("invite_bypassed_by_dictation"))
        case .running(let step): return GateResult(allowed: step == .dictation || step == .finale, effects: [])
        }
    }

    /// Allowed on the same steps as opening the composer.
    public mutating func composerSendRequested(now: Date) -> GateResult {
        guard let step = runningStep, step != .textMode, step != .finale else {
            return GateResult(allowed: true, effects: [])
        }
        return refusal(now: now, line: TourLines.composerRefusal)
    }

    /// Shortcut used during the reveal or send-off.
    public mutating func shortcutDuringReveal(now: Date) -> GateResult { refusal(now: now) }

    // MARK: Turn end

    public mutating func turnEnded() -> [TutorialEffect] {
        guard let step = runningStep else { return [] }
        if step == .textMode { return [.composerTurnEnded] }
        guard turnStartedOn == step else { return [] }
        if step == .drawDemo {
            guard drawDidPresent else { return [] }
            turnStartedOn = nil
            return drawStageExists ? [] : [.drawTurnEnded]
        }
        if step.completesOnTurn {
            turnStartedOn = nil
            return complete(step)
        }
        return []
    }

    public mutating func clearTurn() { turnStartedOn = nil }

    // MARK: Step 0 and 1

    public mutating func micHeardSustainedInput() -> [TutorialEffect] { complete(.micCheck) }

    /// Called every 0.5 s.
    public mutating func speakerPoll(volume: Float) -> [TutorialEffect] {
        guard runningStep == .speakerCheck, !completed.contains(.speakerCheck),
              volume > TourTiming.speakerFixThreshold else { return [] }
        return [.event(.init("onboarding_tutorial_speaker_volume_fixed", ["source": "self"]))] + complete(.speakerCheck)
    }

    /// The host has already set the volume to 0.5.
    public mutating func speakerButtonPressed() -> [TutorialEffect] {
        [.event(.init("onboarding_tutorial_speaker_volume_fixed", ["source": "button"]))] + complete(.speakerCheck)
    }

    // MARK: Step 7

    public mutating func composerOpened(now: Date) -> [TutorialEffect] {
        guard runningStep == .textMode else { return [] }
        var effects = complete(.textMode)
        composerInputActive = true
        composerArmedAt = now
        effects += [.cancelComposerDismiss, .scheduleComposerDismiss(armedAt: now, after: TourTiming.composerAutoDismiss)]
        return effects
    }

    public mutating func composerDismissFired(armedAt: Date, inputActive: Bool) -> [TutorialEffect] {
        guard runningStep == .textMode, composerArmedAt == armedAt, inputActive else { return [] }
        composerArmedAt = nil
        composerInputActive = false
        var effects: [TutorialEffect] = [.closeComposer, .chime(.textClose, volume: 0.3)]
        if let line = OnboardingTutorialStep.textMode.completionLine {
            effects.append(.cursorBubble(line, duration: TourTiming.completionBubble))
        }
        effects.append(.scheduleAdvance(.textMode, after: TourTiming.composerAdvanceDelay))
        return effects
    }

    public mutating func composerTyped(text: String) -> [TutorialEffect] {
        guard composerArmedAt != nil, !text.isEmpty else { return [] }
        composerArmedAt = nil
        return [.cancelComposerDismiss]
    }

    /// The user dismissed the composer.
    public mutating func composerDismissedByUser() -> [TutorialEffect] {
        composerArmedAt = nil
        composerInputActive = false
        var effects: [TutorialEffect] = [.cancelComposerDismiss, .closeComposer, .chime(.textClose, volume: 0.3)]
        if runningStep == .textMode {
            if let line = OnboardingTutorialStep.textMode.completionLine {
                effects.append(.cursorBubble(line, duration: TourTiming.completionBubble))
            }
            effects.append(.scheduleAdvance(.textMode, after: 0))
        }
        return effects
    }

    private mutating func clearComposerCountdown() -> [TutorialEffect] {
        var effects: [TutorialEffect] = composerArmedAt != nil ? [.cancelComposerDismiss] : []
        composerArmedAt = nil
        if runningStep == .textMode && composerInputActive {
            composerInputActive = false
            effects += [.closeComposer, .chime(.textClose, volume: 0.3)]
        }
        return effects
    }

    // MARK: Step 9

    /// Returns true when the transcript is consumed by the tour and must not be pasted elsewhere.
    public mutating func dictationTranscript(_ text: String) -> (consumed: Bool, effects: [TutorialEffect]) {
        guard runningStep == .dictation else { return (false, []) }
        dictationText += dictationText.isEmpty ? text : " " + text
        return (true, complete(.dictation))
    }

    /// Typing also completes.
    public mutating func dictationTextChanged(_ text: String) -> [TutorialEffect] {
        dictationText = text
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return [] }
        return complete(.dictation)
    }

    public mutating func enteredDictationStep() { dictationText = "" }
}
