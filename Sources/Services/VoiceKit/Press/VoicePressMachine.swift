import Foundation

public enum CompanionVoiceState: Int, Sendable, Equatable, CaseIterable {
    case idle = 0
    case listening = 1
    case processing = 2
    case responding = 3

    public var isActive: Bool { self != .idle }
}

public enum PushToTalkTransition: Sendable, Equatable {
    case none, pressed, released
}

public enum RecordingStartSource: Sendable, Equatable {
    case hotkey, detachedClick, inlineAgentFollowUp
}

/// Named after `HelpiiSound`'s `ChimeTrigger` so the app can map by raw value.
public enum VoiceCue: String, Sendable, Equatable {
    /// `textOpen` at 0.35, entry C: flushed by the "mic running" callback, or after 0.25 s.
    case pushToTalkStarted
    /// `textSend` at 0.35, entry B.
    case oneBrainVoiceEnded
    /// `helpiiSurprised` at 0.30, entry A.
    case couldNotHear
    /// `textClose` at 0.30, entry B.
    case voiceCaptureCancelled

    public var volume: Double {
        switch self {
        case .pushToTalkStarted, .oneBrainVoiceEnded: 0.35
        case .couldNotHear, .voiceCaptureCancelled: 0.30
        }
    }
}

public enum VoicePressEffect: Sendable, Equatable {
    case forceExitScreenshotCompatibility
    case notifyNotchSystemOverlay
    case analytics(String)
    case reattachCursor
    case cancelTransientHide
    case showOverlayOnAllScreens
    case dismissPanel
    case setAnalyticsContext(String)
    case cancelCurrentResponse
    case cancelPendingStatusLabel
    case cancelFinishedCues
    case hideStreamBubble
    case clearSpatialGuidance(reason: String)
    case setVoiceState(CompanionVoiceState)
    case markFirstVoiceTurnCompleted
    case hideOnboardingPrompt
    case playCue(VoiceCue)
    case replacePendingStart
    /// Call `VoicePressMachine.begin(_:)` next, and start annotation from its answer.
    case begin
    case startHoldToAnnotate

    // Begin
    case routeToJobFollowUp
    case driveScreenRecordingPermissionFlow
    case clearMutedNotice
    case clearLiveTranscript
    case handBackTakeOver
    case cancelArmedAdvance
    case supersedeInFlightToolCalls
    case stopCanvasNarration
    case noteSessionOpened
    /// Cue 0x13: warm the output, no chime.
    case warmOutput
    case retireIncompatibleSession
    case startMicrophone
    case startPageContextTask

    // Release
    case cancelPendingStart
    case clearVoiceFollowUpSlug
    case resetNotch
    case cancelAnnotation
    case scheduleTransientHide
    case finishAnnotation
    case onboardingStageHandOff
    /// High resolution false: the 1280 long edge.
    case startScreenCapture(highResolution: Bool)
    case startTranscriptTask
    case fallToRealtimeCommit
}

/// `handleShortcutTransition` and `Begin` and the brain press and release, as a state machine with no side effects.
public struct VoicePressMachine: Sendable, Equatable {
    public static let minimumHoldSeconds = 0.5

    /// Read at each press.
    public struct PressContext: Sendable, Equatable {
        public var isAlwaysOnVoiceModeEnabled = false
        public var isScreenshotCompatibilityActive = false
        public var isDictationRecordingFromKeyboard = false
        public var isRealtimeFollowUpVoiceCaptureActive = false
        public var showOnboardingVideo = false
        public var onboardingInviteRefuses = false
        public var isCursorDetached = false
        public var isCursorEnabled = true
        public var isOverlayVisible = true
        public var isAnyCompatibilityModeActive = false
        public var isOnboardingPromptShown = false
        public var hasUserCompletedFirstVoiceTurn = true

        public init() {}
    }

    /// Read at `begin`.
    public struct BeginContext: Sendable, Equatable {
        /// A job window's voice follow-up takes this press.
        public var pressTargetsJobFollowUp = false
        public var screenRecordingGatePasses = true
        public var isScreenHighlightDrawingEnabled = true
        public var sessionKindIsIncompatible = false
        /// `true` when the press lands while a take-over runs.
        public var takeOverIsRunning = false

        public init() {}
    }

    /// Read at release.
    public struct ReleaseContext: Sendable, Equatable {
        public var onboardingConsumesRelease = false
        public var pressWasRefused = false
        public var microphoneDidStart = true
        /// `false` when there is no brain session, so the release falls to the realtime commit.
        public var isBrainSession = true

        public init() {}
    }

    public private(set) var voiceState = CompanionVoiceState.idle
    public private(set) var pushToTalkPressStartTime: TimeInterval?
    public private(set) var suppressPushToTalkReleaseAfterEscape = false
    public private(set) var hasPlayedVoiceRecordingStartChimeForCurrentSession = false
    public private(set) var lastRecordingStartSource: RecordingStartSource?

    public init() {}

    public mutating func setVoiceState(_ state: CompanionVoiceState) {
        voiceState = state
    }

    public mutating func transition(
        _ transition: PushToTalkTransition, now: TimeInterval, press: PressContext, release: ReleaseContext
    ) -> [VoicePressEffect] {
        switch transition {
        case .none:
            return []
        case .pressed:
            return pressed(now: now, context: press)
        case .released:
            if press.isAlwaysOnVoiceModeEnabled { return [] }
            return released(now: now, context: release)
        }
    }

    // MARK: Press

    public mutating func pressed(now: TimeInterval, context: PressContext) -> [VoicePressEffect] {
        var effects: [VoicePressEffect] = []
        if context.isScreenshotCompatibilityActive { effects.append(.forceExitScreenshotCompatibility) }
        effects.append(.notifyNotchSystemOverlay)
        if context.isAlwaysOnVoiceModeEnabled { return effects }
        if context.isDictationRecordingFromKeyboard || context.isRealtimeFollowUpVoiceCaptureActive
            || context.showOnboardingVideo
        {
            return effects
        }
        if context.onboardingInviteRefuses {
            effects.append(.analytics("invite_bypassed_by_ptt"))
            return effects
        }

        if context.isCursorDetached { effects.append(.reattachCursor) }
        effects.append(.cancelTransientHide)
        if !context.isCursorEnabled && !context.isOverlayVisible && !context.isAnyCompatibilityModeActive {
            effects.append(.showOverlayOnAllScreens)
        }
        effects += [
            .dismissPanel,
            .setAnalyticsContext("voice"),
            .cancelCurrentResponse,
            .cancelPendingStatusLabel,
            .cancelFinishedCues,
            .hideStreamBubble,
            .clearSpatialGuidance(reason: "ptt_start"),
        ]
        if voiceState.isActive { effects.append(.setVoiceState(.idle)) }
        voiceState = .listening
        effects.append(.setVoiceState(.listening))
        if !context.hasUserCompletedFirstVoiceTurn { effects.append(.markFirstVoiceTurnCompleted) }
        if context.isOnboardingPromptShown { effects.append(.hideOnboardingPrompt) }
        lastRecordingStartSource = .hotkey
        suppressPushToTalkReleaseAfterEscape = false
        pushToTalkPressStartTime = now
        hasPlayedVoiceRecordingStartChimeForCurrentSession = true
        effects += [.playCue(.pushToTalkStarted), .replacePendingStart, .begin]
        return effects
    }

    /// The second half of a press. Returns the effects and whether the press was accepted.
    public mutating func begin(_ context: BeginContext) -> (effects: [VoicePressEffect], accepted: Bool) {
        var effects: [VoicePressEffect] = []
        if context.pressTargetsJobFollowUp {
            effects.append(.routeToJobFollowUp)
            if context.isScreenHighlightDrawingEnabled { effects.append(.startHoldToAnnotate) }
            return (effects, true)
        }
        guard context.screenRecordingGatePasses else {
            voiceState = .idle
            effects += [.driveScreenRecordingPermissionFlow, .setVoiceState(.idle)]
            return (effects, false)
        }
        effects += [.clearMutedNotice, .clearLiveTranscript]
        if context.takeOverIsRunning { effects.append(.handBackTakeOver) }
        effects += [
            .cancelArmedAdvance,
            .supersedeInFlightToolCalls,
            .stopCanvasNarration,
            .noteSessionOpened,
            .warmOutput,
        ]
        if context.sessionKindIsIncompatible { effects.append(.retireIncompatibleSession) }
        voiceState = .listening
        effects += [.setVoiceState(.listening), .startMicrophone, .startPageContextTask]
        if context.isScreenHighlightDrawingEnabled { effects.append(.startHoldToAnnotate) }
        return (effects, true)
    }

    // MARK: Release

    /// The last release came under 0.5 s, so nothing was sent. Read by the app for its "how to talk" hint.
    public private(set) var lastReleaseWasShortTap = false

    public mutating func released(now: TimeInterval, context: ReleaseContext) -> [VoicePressEffect] {
        if suppressPushToTalkReleaseAfterEscape {
            suppressPushToTalkReleaseAfterEscape = false
            return []
        }
        guard let start = pushToTalkPressStartTime else { return [] }
        pushToTalkPressStartTime = nil

        if now - start < Self.minimumHoldSeconds {
            lastReleaseWasShortTap = true
            return shortTap()
        }
        lastReleaseWasShortTap = false
        var effects: [VoicePressEffect] = [.cancelPendingStart]
        if context.onboardingConsumesRelease { return effects }
        effects.append(.finishAnnotation)
        guard context.isBrainSession else {
            effects.append(.fallToRealtimeCommit)
            return effects
        }
        if context.pressWasRefused || !context.microphoneDidStart {
            voiceState = .idle
            effects.append(.setVoiceState(.idle))
            return effects
        }
        voiceState = .processing
        effects += [
            .playCue(.oneBrainVoiceEnded),
            .setVoiceState(.processing),
            .onboardingStageHandOff,
            .startScreenCapture(highResolution: false),
            .startTranscriptTask,
        ]
        return effects
    }

    /// Held under 0.5 s: nothing is sent.
    private mutating func shortTap() -> [VoicePressEffect] {
        var effects: [VoicePressEffect] = [.cancelPendingStart, .clearVoiceFollowUpSlug]
        if voiceState.isActive {
            voiceState = .idle
            effects += [.resetNotch, .setVoiceState(.idle)]
        }
        hasPlayedVoiceRecordingStartChimeForCurrentSession = false
        effects += [.cancelAnnotation, .scheduleTransientHide]
        return effects
    }

    // MARK: Escape

    public var isPushToTalkHeld: Bool { pushToTalkPressStartTime != nil }

    /// Step 7 of the Escape chain. `nil` when no press is held, so the chain moves on.
    public mutating func escapeWhileHeld() -> [VoicePressEffect]? {
        guard pushToTalkPressStartTime != nil else { return nil }
        suppressPushToTalkReleaseAfterEscape = true
        pushToTalkPressStartTime = nil
        voiceState = .idle
        hasPlayedVoiceRecordingStartChimeForCurrentSession = false
        return [
            .cancelPendingStart, .clearVoiceFollowUpSlug, .resetNotch, .setVoiceState(.idle), .cancelAnnotation,
            .scheduleTransientHide,
        ]
    }
}

/// `CM.ScreenDrawingClearing`, from the reason given to clear spatial guidance.
public enum ScreenDrawingClearing: Int, Sendable, Equatable {
    case keep = 0
    case fadeOut = 1
    case removeAtOnce = 2

    public static func forReason(_ reason: String) -> ScreenDrawingClearing {
        switch reason {
        case "ptt_start", "typed_submit", "detached_cursor_click_start": .keep
        case "escape_interrupt": .fadeOut
        default: .removeAtOnce
        }
    }
}

/// Where a finished press's words go.
public enum VoiceTurnRoute: Sendable, Equatable {
    case speakNothingHeard(line: String, cue: VoiceCue)
    /// The person pressed again before the transcript was ready, so this press is dropped.
    case dropSuperseded
    case sendToJobWindow(transcript: String)
    case submit(transcript: String)
}

public enum VoiceTurnRouting {
    public static let jobWindowKeyLifetime: TimeInterval = 180

    public static func route(
        outcome: PressOutcome, isSuperseded: Bool, jobWindowKeyAge: TimeInterval?
    ) -> VoiceTurnRoute {
        if isSuperseded { return .dropSuperseded }
        guard let transcript = outcome.transcript, !transcript.isEmpty else {
            return .speakNothingHeard(line: VoiceCopy.nothingHeard(earsFailed: outcome.earsFailed), cue: .couldNotHear)
        }
        if let age = jobWindowKeyAge, age < jobWindowKeyLifetime {
            return .sendToJobWindow(transcript: transcript)
        }
        return .submit(transcript: transcript)
    }
}
