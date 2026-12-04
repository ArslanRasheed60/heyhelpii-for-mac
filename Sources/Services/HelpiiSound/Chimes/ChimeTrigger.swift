/// How a chime call reaches the player.
public enum ChimeEntryPoint: String, Sendable, CaseIterable {
    /// For sounds that can wait for the output: warm it only on a lead-in, always prime first.
    case a = "A"
    /// For prominent sounds: a chime not yet primed asks for a warm-up, and a lead-in stops the active player first.
    case b = "B"
    /// The microphone start cue: held until the microphone runs or a timeout passes, then played through A.
    case c = "C"
}

/// Volume belongs to the call site: the same chime plays anywhere from 0.18 to 0.95. The volume and entry point are
/// literal.
public enum ChimeTrigger: String, Sendable, CaseIterable {
    // textOpen
    case controlDoubleTapOpenedTextInput
    case notchClosureTextOpen
    case pushToTalkStarted
    case jobCardVoiceFollowUpStarted
    case dictationSessionStarted
    case companionManagerTextOpen
    case dictationKeyPressed
    case notchPresenterTextOpen
    case drawnTourNotchShown
    case tourRevealStarting
    case tutorialStarted
    case tutorialDebugJump
    // textSend
    case typedTextSubmitted
    case drawingActionButtonPressed
    case dictationTranscriptDelivered
    case realtimeVoiceTextSend
    case oneBrainVoiceEnded
    case realtimePushToTalkEnded
    case jobStartedFromWaitingWindow
    case tourJobCardClicked
    case jobCardAnswerTapped
    case jobCardNextStep
    case noteAction
    case chatSurfaceAction
    case heyHelpiiWindowSend
    // textReceive
    case replyTextArrived
    case realtimePushToTalkEndedAlternate
    case dictationTranscribing
    case tourJobCardsMoved
    case unknownTextReceive
    case lessonPrinterTextReceive
    case tutorialStepCompleted
    // textClose
    case notchClosed
    case controlDoubleTapClosedTextInput
    case escapeClosedTextInput
    case dictationEndedQuietly
    case dictationStoppedFromEscape
    case voiceCaptureCancelled
    case tutorialStepTextClose
    // agentDone
    case jobReportWithChime
    case responsePipelineFinished
    case artifactOpened
    case takeOverFinished
    case onboardingDriveRowChecked
    case tutorialFinishedOrSkipped
    case interviewFinished
    // agentClose
    case userStoppedAgent
    case takeOverEnded
    case takeOverUserTookBackControl
    case onboardingDriveEscaped
    // agentLaunch
    case launchFlightLayer
    case launchingAgentMode
    case takeOverBegan
    case onboardingDriveBegan
    // hatching
    case preSignInHatch
    case newHelpiiFounded
    // helpiiQuestion
    case preSignInQuestion
    case onboardingTutorialQuestion
    case suggestionsInvitationShown
    // agentNeedsYou
    case pausedForMoreAgentMessages
    case macStepRequested
    case takeOverOverlay
    // helpiiSurprised
    case preSignInSurprised
    case agentFailedOrInterrupted
    case oneBrainCouldNotSeeScreen
    case couldNotHear
    case realtimeVoiceError
    // connectionQuestion
    case integrationSuggestion
    case spotifyVoiceTip
    case meetingEndedConnectionQuestion
    // skillUp, skillDown
    case powerUpPanelSkillOn
    case powerUpPanelSkillOff
    case preSignInSkillOn
    case preSignInSkillOff
    case edgeShelfPinned
    case edgeShelfUnpinned
    case paywallCardToggledOn
    case paywallCardToggledOff
    case lessonPrinterSkillUp
    case preSignInPick
    // steerTapback
    case steerAcknowledged
    // homeReveal
    case tourRevealNotchOpenedOnHome
    // integrationPop
    case drawnTourIntegrationPop

    public var chime: Chime { spec.chime }
    public var volume: Float { spec.volume }
    public var entry: ChimeEntryPoint { spec.entry }
    public var context: String { spec.context }

    private struct Spec {
        var chime: Chime
        var volume: Float
        var entry: ChimeEntryPoint
        var context: String
    }

    private var spec: Spec {
        switch self {
        case .controlDoubleTapOpenedTextInput:
            Spec(chime: .textOpen, volume: 0.70, entry: .b, context: "Text input opened by double-tapping Control")
        case .notchClosureTextOpen:
            Spec(chime: .textOpen, volume: 0.70, entry: .b, context: "Notch view closures")
        case .pushToTalkStarted:
            Spec(chime: .textOpen, volume: 0.35, entry: .c, context: "Push-to-talk start (ptt_start)")
        case .jobCardVoiceFollowUpStarted:
            Spec(chime: .textOpen, volume: 0.35, entry: .c, context: "Voice follow-up on a job card")
        case .dictationSessionStarted:
            Spec(chime: .textOpen, volume: 0.35, entry: .c, context: "Dictation session started")
        case .companionManagerTextOpen:
            Spec(chime: .textOpen, volume: 0.35, entry: .b, context: "CompanionManager")
        case .dictationKeyPressed:
            Spec(chime: .textOpen, volume: 0.22, entry: .a, context: "Dictation key pressed")
        case .notchPresenterTextOpen:
            Spec(chime: .textOpen, volume: 0.22, entry: .a, context: "Notch presenter")
        case .drawnTourNotchShown:
            Spec(chime: .textOpen, volume: 0.30, entry: .a, context: "Drawn tour: notch shown")
        case .tourRevealStarting:
            Spec(chime: .textOpen, volume: 0.40, entry: .a, context: "Tour reveal starting")
        case .tutorialStarted:
            Spec(chime: .textOpen, volume: 0.35, entry: .a, context: "Tutorial start")
        case .tutorialDebugJump:
            Spec(chime: .textOpen, volume: 0.35, entry: .a, context: "Tutorial debug_jump")

        case .typedTextSubmitted:
            Spec(chime: .textSend, volume: 0.70, entry: .b, context: "Typed text submitted (notch_text_box, notch_chat, hud_text_follow_up)")
        case .drawingActionButtonPressed:
            Spec(chime: .textSend, volume: 0.50, entry: .a, context: "Drawing action button pressed")
        case .dictationTranscriptDelivered:
            Spec(chime: .textSend, volume: 0.50, entry: .b, context: "Dictation transcript delivered")
        case .realtimeVoiceTextSend:
            Spec(chime: .textSend, volume: 0.50, entry: .b, context: "Realtime voice")
        case .oneBrainVoiceEnded:
            Spec(chime: .textSend, volume: 0.35, entry: .b, context: "Voice end: one-brain path")
        case .realtimePushToTalkEnded:
            Spec(chime: .textSend, volume: 0.35, entry: .b, context: "Realtime PTT end")
        case .jobStartedFromWaitingWindow:
            Spec(chime: .textSend, volume: 0.35, entry: .a, context: "Job started from waiting window")
        case .tourJobCardClicked:
            Spec(chime: .textSend, volume: 0.35, entry: .a, context: "Tour job card clicked")
        case .jobCardAnswerTapped:
            Spec(chime: .textSend, volume: 0.20, entry: .a, context: "Job card answer tapped (result_card_answer)")
        case .jobCardNextStep:
            Spec(chime: .textSend, volume: 0.20, entry: .a, context: "Job card next step (next_step)")
        case .noteAction:
            Spec(chime: .textSend, volume: 0.20, entry: .a, context: "Note action (note_)")
        case .chatSurfaceAction:
            Spec(chime: .textSend, volume: 0.20, entry: .a, context: "Chat surface action (from_full_reply, from_document)")
        case .heyHelpiiWindowSend:
            Spec(chime: .textSend, volume: 0.20, entry: .a, context: "HeyHelpii window send")

        case .replyTextArrived:
            Spec(chime: .textReceive, volume: 0.70, entry: .b, context: "Reply text arrives; non-empty and once per response")
        case .realtimePushToTalkEndedAlternate:
            Spec(chime: .textReceive, volume: 0.60, entry: .a, context: "Realtime PTT end, alternate branch")
        case .dictationTranscribing:
            Spec(chime: .textReceive, volume: 0.60, entry: .a, context: "Dictation Transcribing")
        case .tourJobCardsMoved:
            Spec(chime: .textReceive, volume: 0.35, entry: .a, context: "Tour job cards moved")
        case .unknownTextReceive:
            Spec(chime: .textReceive, volume: 0.35, entry: .b, context: "Other replies")
        case .lessonPrinterTextReceive:
            Spec(chime: .textReceive, volume: 0.32, entry: .a, context: "Lesson printer")
        case .tutorialStepCompleted:
            Spec(chime: .textReceive, volume: 0.30, entry: .a, context: "Tutorial step completed")

        case .notchClosed:
            Spec(chime: .textClose, volume: 0.70, entry: .b, context: "Notch close")
        case .controlDoubleTapClosedTextInput:
            Spec(chime: .textClose, volume: 0.70, entry: .b, context: "Double-tap of Control closing")
        case .escapeClosedTextInput:
            Spec(chime: .textClose, volume: 0.70, entry: .b, context: "Esc path")
        case .dictationEndedQuietly:
            Spec(chime: .textClose, volume: 0.50, entry: .a, context: "Dictation ended quietly")
        case .dictationStoppedFromEscape:
            Spec(chime: .textClose, volume: 0.50, entry: .a, context: "Dictation stopped from the Esc path")
        case .voiceCaptureCancelled:
            Spec(chime: .textClose, volume: 0.30, entry: .b, context: "Voice capture cancelled: follow-up toggle, Esc, always-on ended")
        case .tutorialStepTextClose:
            Spec(chime: .textClose, volume: 0.30, entry: .a, context: "Tutorial steps")

        case .jobReportWithChime:
            Spec(chime: .agentDone, volume: 0.70, entry: .b, context: "Job report with playsChime (played_chime)")
        case .responsePipelineFinished:
            Spec(chime: .agentDone, volume: 0.70, entry: .b, context: "Response pipeline finished")
        case .artifactOpened:
            Spec(chime: .agentDone, volume: 0.70, entry: .b, context: "Artifact opened or held for opening")
        case .takeOverFinished:
            Spec(chime: .agentDone, volume: 0.55, entry: .b, context: "Take-over finished (chime parameter 4)")
        case .onboardingDriveRowChecked:
            Spec(chime: .agentDone, volume: 0.55, entry: .b, context: "Onboarding drive rows and checks")
        case .tutorialFinishedOrSkipped:
            Spec(chime: .agentDone, volume: 0.40, entry: .a, context: "Tutorial finished or skipped")
        case .interviewFinished:
            Spec(chime: .agentDone, volume: 0.35, entry: .a, context: "Interview finished")

        case .userStoppedAgent:
            Spec(chime: .agentClose, volume: 0.35, entry: .b, context: "User stop (\"Stopped by you.\"); agent thread cancelled")
        case .takeOverEnded:
            Spec(chime: .agentClose, volume: 0.55, entry: .b, context: "Take-over ended, for example out of agent messages (chime parameter 5)")
        case .takeOverUserTookBackControl:
            Spec(chime: .agentClose, volume: 0.50, entry: .b, context: "Take-over: user took back control")
        case .onboardingDriveEscaped:
            Spec(chime: .agentClose, volume: 0.50, entry: .b, context: "Onboarding drive escaped")

        case .launchFlightLayer:
            Spec(chime: .agentLaunch, volume: 0.55, entry: .b, context: "Launch flight layer")
        case .launchingAgentMode:
            Spec(chime: .agentLaunch, volume: 0.55, entry: .b, context: "\"Launching Agent Mode...\"")
        case .takeOverBegan:
            Spec(chime: .agentLaunch, volume: 0.50, entry: .b, context: "Take-over begins")
        case .onboardingDriveBegan:
            Spec(chime: .agentLaunch, volume: 0.50, entry: .b, context: "Onboarding drive begins")

        case .preSignInHatch:
            Spec(chime: .hatching, volume: 0.85, entry: .b, context: "Pre-sign-in intro, hatch")
        case .newHelpiiFounded:
            Spec(chime: .hatching, volume: 0.40, entry: .a, context: "A new Helpii founded (founded_new_helpii path)")

        case .preSignInQuestion:
            Spec(chime: .helpiiQuestion, volume: 0.95, entry: .b, context: "Pre-sign-in intro")
        case .onboardingTutorialQuestion:
            Spec(chime: .helpiiQuestion, volume: 0.40, entry: .a, context: "Onboarding tutorial")
        case .suggestionsInvitationShown:
            Spec(chime: .helpiiQuestion, volume: 0.28, entry: .a, context: "Suggestions invitation shown (invitation_id, suggestion_count)")

        case .pausedForMoreAgentMessages:
            Spec(chime: .agentNeedsYou, volume: 0.80, entry: .b, context: "Paused for more agent messages")
        case .macStepRequested:
            Spec(chime: .agentNeedsYou, volume: 0.80, entry: .b, context: "mac_step_requested")
        case .takeOverOverlay:
            Spec(chime: .agentNeedsYou, volume: 0.50, entry: .b, context: "Take-over overlay")

        case .preSignInSurprised:
            Spec(chime: .helpiiSurprised, volume: 0.95, entry: .b, context: "Pre-sign-in intro")
        case .agentFailedOrInterrupted:
            Spec(chime: .helpiiSurprised, volume: 0.70, entry: .b, context: "Agent failed or interrupted paths")
        case .oneBrainCouldNotSeeScreen:
            Spec(chime: .helpiiSurprised, volume: 0.30, entry: .a, context: "One-brain could not see the screen")
        case .couldNotHear:
            Spec(chime: .helpiiSurprised, volume: 0.30, entry: .a, context: "Could not hear")
        case .realtimeVoiceError:
            Spec(chime: .helpiiSurprised, volume: 0.30, entry: .a, context: "Realtime voice error")

        case .integrationSuggestion:
            Spec(chime: .connectionQuestion, volume: 0.85, entry: .b, context: "Integration suggestion")
        case .spotifyVoiceTip:
            Spec(chime: .connectionQuestion, volume: 0.85, entry: .b, context: "Spotify voice tip")
        case .meetingEndedConnectionQuestion:
            Spec(chime: .connectionQuestion, volume: 0.85, entry: .b, context: "Connection question")

        case .powerUpPanelSkillOn:
            Spec(chime: .skillUp, volume: 0.85, entry: .b, context: "Power-up panel, skill on")
        case .powerUpPanelSkillOff:
            Spec(chime: .skillDown, volume: 0.85, entry: .b, context: "Power-up panel, skill off")
        case .preSignInSkillOn:
            Spec(chime: .skillUp, volume: 0.85, entry: .b, context: "Pre-sign-in skill toggled (skill_on:)")
        case .preSignInSkillOff:
            Spec(chime: .skillDown, volume: 0.85, entry: .b, context: "Pre-sign-in skill toggled (skill_off:)")
        case .edgeShelfPinned:
            Spec(chime: .skillUp, volume: 0.22, entry: .a, context: "Edge shelf pin toggled on (pinned)")
        case .edgeShelfUnpinned:
            Spec(chime: .skillDown, volume: 0.22, entry: .a, context: "Edge shelf pin toggled off (pinned)")
        case .paywallCardToggledOn:
            Spec(chime: .skillUp, volume: 0.18, entry: .a, context: "Paywall card toggle on")
        case .paywallCardToggledOff:
            Spec(chime: .skillDown, volume: 0.18, entry: .a, context: "Paywall card toggle off")
        case .lessonPrinterSkillUp:
            Spec(chime: .skillUp, volume: 0.30, entry: .a, context: "Lesson printer")
        case .preSignInPick:
            Spec(chime: .skillUp, volume: 0.30, entry: .a, context: "Pre-sign-in pick_voice_language and pick_discovery_channel")

        case .steerAcknowledged:
            Spec(chime: .steerTapback, volume: 0.60, entry: .a, context: "Steer acknowledged (playsTapbackChime)")
        case .tourRevealNotchOpenedOnHome:
            Spec(chime: .homeReveal, volume: 0.70, entry: .a, context: "Tour reveal: notch opened on Home. The only site")
        case .drawnTourIntegrationPop:
            Spec(chime: .integrationPop, volume: 0.30, entry: .a, context: "Drawn tour, four timed closures. Plays skill-up.wav by fallback")
        }
    }
}

public enum ChimePreparationSite: String, Sendable, CaseIterable {
    case skillToggle
    case textInputOpening
    case voicePaths

    public var chimes: [Chime] {
        switch self {
        case .skillToggle: [.skillUp, .skillDown]
        case .textInputOpening: [.textOpen]
        case .voicePaths: []
        }
    }

    public var context: String {
        switch self {
        case .skillToggle: "skill-up and skill-down when a skill is switched"
        case .textInputOpening: "helpii-text-open from the notch window manager"
        case .voicePaths: "No chime, output only: six voice paths"
        }
    }
}
