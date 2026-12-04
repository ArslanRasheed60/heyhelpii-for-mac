import DrawingHost
import Foundation
import HelpiiModel
import HelpiiSound
import CursorMotionKit
import DictationKit
import AppCore
import ShortcutsKit
import TakeoverKit
import VoiceKit

/// `VoicePressMachine`'s effects, performed. Effects that belong to another surface go to `surfaceEffects`.
extension CompanionFeature {
    func handleVoiceTransition(_ transition: ShortcutTransition) {
        let now = system.voiceClock.now()
        switch transition {
        case .pressed:
            compatibility?.voiceShortcutPressed()  // First on every voice press.
            voiceExtras.tourRefusedPress = shellHooks.voicePressAllowed?() == false
            if voiceExtras.tourRefusedPress { return }
            voiceExtras.tourPressAt = now
            perform(machine.pressed(now: now, context: pressContext()))
            // A press begins by clearing the window target, then sets it when the pointer is on the Home window over an
            // agent's chat (`window_voice_follow_up`). An armed job follow-up wins.
            windowDirectVoice = nil
            if jobFollowUpPress == nil, let key = shellHooks.windowDirectVoiceKey?() {
                windowDirectVoice = (key, system.voiceClock.now())
            }
        case .released:
            if voiceExtras.tourRefusedPress {
                voiceExtras.tourRefusedPress = false
                return
            }
            // `escapeWhileHeld` does those; its follow-up slug clear isn't in that list.
            if shellHooks.voiceReleaseConsumed?(now - voiceExtras.tourPressAt) == true {
                if let effects = machine.escapeWhileHeld() {
                    press.cancel()
                    perform(effects.filter { if case .clearVoiceFollowUpSlug = $0 { return false } else { return true } })
                }
                return
            }
            perform(machine.released(now: now, context: releaseContext()))
            if machine.lastReleaseWasShortTap { showIdleHintAfterShortTap() }
        default:
            break
        }
    }

    func pressContext() -> VoicePressMachine.PressContext {
        var context = VoicePressMachine.PressContext()
        context.isScreenshotCompatibilityActive = compatibility?.isSystemCaptureActive ?? false
        context.isDictationRecordingFromKeyboard = dictation.isRecordingFromKeyboard
        context.isAnyCompatibilityModeActive = compatibility?.isAnyActive ?? false
        context.hasUserCompletedFirstVoiceTurn = environment.defaults.bool(forKey: VoiceDefaultsKey.firstVoiceTurnCompleted)
        let surfaces = surfaceEffects?.escapeSurfaces()
        context.showOnboardingVideo = surfaces?.isOnboardingVideoShowing ?? false
        if let cursor = surfaceEffects?.cursorPressState() {
            context.isCursorDetached = cursor.isDetached
            context.isCursorEnabled = cursor.isEnabled
            context.isOverlayVisible = cursor.isOverlayVisible
        }
        return context
    }

    func beginContext() -> VoicePressMachine.BeginContext {
        var context = VoicePressMachine.BeginContext()
        context.pressTargetsJobFollowUp = jobFollowUpPress != nil
        context.isScreenHighlightDrawingEnabled = annotation.isEnabled
        context.takeOverIsRunning = takeOver.isDriving
        // Known only once the poll has run. Unknown passes: the capture path reports its own refusal.
        if permissionPollDidRun, let status = permissionPoll?.status { context.screenRecordingGatePasses = status.screenRecording }
        return context
    }

    func releaseContext() -> VoicePressMachine.ReleaseContext {
        var context = VoicePressMachine.ReleaseContext()
        context.pressWasRefused = pressRefused
        context.microphoneDidStart = press.microphoneDidStart
        return context
    }

    func perform(_ effects: [VoicePressEffect]) {
        for effect in effects { perform(effect) }
    }

    func perform(_ effect: VoicePressEffect) {
        switch effect {
        case .setVoiceState(let value):
            state.voiceState = CursorMotionKit.CompanionVoiceState(rawValue: value.rawValue) ?? .idle
            if value == .idle { state.audioLevel = 0 }
        case .playCue(let cue):
            if let trigger = ChimeTrigger(rawValue: cue.rawValue) { system.chimes.play(trigger) }
        case .begin:
            let (more, accepted) = machine.begin(beginContext())
            pressRefused = !accepted
            if !accepted { press.refuse() }
            perform(more)
        case .replacePendingStart, .cancelPendingStart:
            break  // The start runs synchronously in `.startMicrophone`, so nothing can be pending.
        case .cancelCurrentResponse:
            interruptResponse()
        case .cancelPendingStatusLabel:
            cancelPendingStatusLabel()
        case .cancelFinishedCues:
            cancelFinishedCues()
        case .clearMutedNotice:
            clearSilentNotice()
            activeMicrophoneNotice = nil
        case .warmOutput:
            system.audioSink.prepare()
        case .cancelArmedAdvance:
            guidance.cancelFollowUp()
        case .noteSessionOpened:
            voiceKeeper.pressBegan()
        case .retireIncompatibleSession, .analytics, .setAnalyticsContext, .forceExitScreenshotCompatibility:
            // The realtime session is absent; analytics stay dropped; `voiceShortcutPressed()` already left screenshot
            // compatibility.
            break
        case .hideStreamBubble, .clearLiveTranscript:
            state.showsCursorBubble = false
            state.cursorBubbleText = ""
        case .clearSpatialGuidance(let reason):
            clearGuidance(reason: reason)
        case .markFirstVoiceTurnCompleted:
            environment.defaults.set(true, forKey: VoiceDefaultsKey.firstVoiceTurnCompleted)
        case .handBackTakeOver:
            takeOver.userStartedSpeaking()
        case .supersedeInFlightToolCalls:
            state.beginTurn()
        case .stopCanvasNarration:
            canvas.cancelStream()
        case .startMicrophone:
            startMicrophone()
        case .startPageContextTask:
            startPageContextTask()
        case .startHoldToAnnotate:
            annotation.start(color: driveAccent)
        case .finishAnnotation:
            annotation.end()
        case .cancelAnnotation:
            annotation.cancel()
        case .clearVoiceFollowUpSlug:
            jobFollowUpPress = nil
        case .startScreenCapture(let highResolution):
            startScreenCapture(highResolution: highResolution)
        case .startTranscriptTask:
            startTranscriptTask()
        case .fallToRealtimeCommit:
            break  // `isBrainSession` is always true.
        case .routeToJobFollowUp:
            startMicrophone()
        case .driveScreenRecordingPermissionFlow, .notifyNotchSystemOverlay, .reattachCursor, .cancelTransientHide, .showOverlayOnAllScreens, .dismissPanel,
            .hideOnboardingPrompt, .resetNotch, .scheduleTransientHide, .onboardingStageHandOff:
            surfaceEffects?.perform(effect)
            if effect == .resetNotch || effect == .scheduleTransientHide { press.cancel() }
        @unknown default:
            break
        }
    }

    func startMicrophone() {
        syncVoiceSettings()
        askForSpeechRecognition()
        voiceExtras.arrivedCountAtPress = mouth.audioArrivedCount
        press.begin(earsRequest())
    }

    /// The Dictation effective language and the dictionary. `multi` has no local equivalent: the recognizer
    /// follows the Mac's language, as dictation does here. With Dictation on automatic, one picked voice language is
    /// the one listened for; the picked languages also decide which scripts are kept (`EarsLanguage`). Several
    /// languages and none picked keep the detection.
    func earsRequest() -> EarsRequest {
        let code = DictationLanguageSettings(store: environment.defaults).effectiveLanguageCode
        let spoken = preferences.selectedLanguageCodes
        let language = code == DictationLanguageCatalog.autoCode ? (spoken.count == 1 ? spoken.first : nil) : code
        return EarsRequest(language: language, keyterms: DictationVocabulary(store: environment.defaults).words, languages: spoken)
    }

    func syncVoiceSettings() {
        mouth.voiceIdentifier = preferences.selectedVoiceID
        mouth.spokenLanguageCodes = preferences.selectedLanguageCodes
        let speed = VoicePlaybackRate.clamped(preferences.effectiveSpeechSpeed)
        if speed != mouth.currentPlaybackRate { mouth.setSpeechSpeed(speed) }
    }

    /// Without it the Apple ears hear nothing.
    func askForSpeechRecognition() {
        switch system.speechAuthorization.status {
        case .authorized:
            break
        case .notDetermined:
            system.speechAuthorization.request()
        case .refused:
            environment.features.surfaces?.showNotice(SurfaceNotice(text: "Turn on Speech Recognition for HeyHelpii in System Settings so I can hear you.", duration: 10))
        }
    }

    func startScreenCapture(highResolution: Bool) {
        let capture = self.capture
        screenCaptureTask = Task { await capture.captureAllOrEmpty(highResolution: highResolution) }
    }

    func startTranscriptTask() {
        let generation = state.turnGeneration
        let jobFollowUp = jobFollowUpPress
        jobFollowUpPress = nil
        let windowDirect = windowDirectVoice
        windowDirectVoice = nil
        turnTask = Task { [weak self] in
            guard let self else { return }
            let outcome = await self.press.end()
            // The listening connection failed under the press.
            if outcome.earsFailed { self.voiceKeeper.transportDropped(reason: "speech recognition failed") }
            let age = jobFollowUp.map { self.system.voiceClock.now() - $0.startedAt }
            let route = VoiceTurnRouting.route(outcome: outcome, isSuperseded: !self.state.isCurrent(turn: generation), jobWindowKeyAge: age)
            switch route {
            case .dropSuperseded:
                return
            case .speakNothingHeard(let line, let cue):
                if let trigger = ChimeTrigger(rawValue: cue.rawValue) { self.system.chimes.play(trigger) }
                self.say(line)
                self.setIdle()
            case .sendToJobWindow(let transcript):
                if let jobFollowUp { self.environment.features.work?.followUp(jobID: jobFollowUp.jobID, text: transcript) }
                self.setIdle()
            case .submit(let transcript):
                if self.shellHooks.takeVoiceAnswer?(transcript) == true {
                    self.setIdle()
                    return
                }
                // Within 180 s of the press the words go to the window chat the press was made over, as a spoken
                // message to that agent; no voice turn runs.
                if let windowDirect, self.system.voiceClock.now() - windowDirect.startedAt < VoiceTurnRouting.jobWindowKeyLifetime,
                   self.shellHooks.sendVoiceToWindowChat?(windowDirect.key, transcript) == true {
                    self.setIdle()
                    return
                }
                await self.performTurn(.init(words: transcript, threadKey: self.currentThreadKey, isTyped: false))
            }
        }
    }

    func setIdle() {
        machine.setVoiceState(.idle)
        state.voiceState = .idle
        state.audioLevel = 0
    }

    /// Press or Escape over an answer. Keeps what was heard, for the model.
    func interruptResponse() {
        voiceExtras.finalReplyTask?.cancel()
        if let running = turnTask { voiceExtras.unwindingTurn = running }
        turnTask?.cancel()
        turnTask = nil
        screenCaptureTask?.cancel()
        canvas.cancelStream()
        driver.cancelProgram()
        let talking = mouth.isResponseInFlight || mouth.hasPendingLine || mouth.outstandingBufferCount > 0
        if talking {
            mouth.interrupt(reason: "press")
            pendingNotes.append(ContextNote(prefix: "[App]", body: String(VoiceCopy.userCutOffNote.dropFirst("[App] ".count))))
        }
        if let key = currentThreadKey { environment.approvals.cancelThread(key) }
    }

    func clearGuidance(reason: String) {
        guidance.cancelFollowUp()
        // The guide always disarms; only the clearing decides the canvas, and a press keeps it for the next turn to
        // build on.
        guidance.disarm()
        clearGuidedTargetSurface()
        environment.features.surfaces?.setDetectedElement(screenLocation: nil, displayFrame: nil, bubbleText: nil)
        environment.features.surfaces?.setAnnotationHighlight(globalRect: nil, label: nil, displayFrame: nil)
        // The drawn shapes go too.
        environment.features.surfaces?.setAnnotationShape(kind: nil, globalPoints: [], label: nil, displayFrame: nil)
        environment.features.surfaces?.setAnnotationHold(held: false, displayFrame: .some(nil))
        canvas.apply(DrawingClearing.forInterrupt(reason))
    }
}

extension CompanionFeature {
    /// The cursor's hold time for the hint.
    static let idleHintHoldSeconds: TimeInterval = 5

    /// The builder's own checks are kept: voice idle, no compatibility mode; it shows in the cursor bubble for 5 s,
    /// then the transient hide.
    func showIdleHintAfterShortTap() {
        guard !voiceExtras.idleHintShown, environment.defaults.bool(forKey: SharedPreferenceKey.onboardingCompleted) else { return }
        guard state.voiceState == .idle, !state.isCompatibilityModeActive else { return }
        voiceExtras.idleHintShown = true
        let text = ShortcutHint.idleHintText(voice: hotkeyConfiguration.voiceHoldShortcut, text: hotkeyConfiguration.textTriggerShortcut)
        environment.features.surfaces?.showNotice(SurfaceNotice(text: text, duration: Self.idleHintHoldSeconds))
    }
}

