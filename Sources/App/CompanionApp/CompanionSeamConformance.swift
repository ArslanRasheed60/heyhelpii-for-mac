import Foundation
import HelpiiModel
import DrawingHost
import LessonsKit
import AppCore
import HelpiiSound
import SettingsKit
import VoiceKit

extension CompanionFeature: CompanionInterface {
    /// Show me's `[Job result]` message, presented as an app turn: the screen, the answer first and drawn at its size.
    public func presentJobResult(_ message: String) { runAppTurn(words: message) }

    /// Closing the typed answer cancels its response task. Here a typed answer still coming ends as an interrupt would,
    /// and a voice turn is left alone.
    public func dismissTypedResponse() {
        guard state.isTextResponseInProgress, !state.textResponseHasFinishedStreaming, turnTask != nil else { return }
        interruptResponse()
        state.beginTurn()
        setIdle()
    }

    /// The drawing's text-only line step takes the request and moves that answer onto the canvas caption from its
    /// current line on.
    public func foldTypedAnswerToCaptions() {
        guard state.isTextResponseInProgress, !state.textResponseHasFinishedStreaming else { return }
        voiceExtras.typedAnswerFoldedToCaptions = true
    }

    public func submitText(_ text: String, attachments: [URL], threadKey: String?) {
        // Its order: chime, overlay, guidance, then the gate.
        system.chimes.play(.typedTextSubmitted)
        voiceKeeper.typedTurnStarted()
        if surfaceEffects?.cursorPressState().isOverlayVisible == false, !state.isCompatibilityModeActive { surfaceEffects?.perform(VoicePressEffect.showOverlayOnAllScreens) }
        clearGuidance(reason: "typed_submit")
        if screenSharingEnabled, permissionPollDidRun, permissionPoll?.status.screenRecording == false {
            surfaceEffects?.perform(VoicePressEffect.driveScreenRecordingPermissionFlow)
            return
        }
        interruptResponse()
        state.beginTurn()
        state.isTextResponseInProgress = true
        state.textResponseStreamingText = ""
        state.textResponseHasFinishedStreaming = false
        startScreenCapture(highResolution: false)
        let surface = threadKey == nil ? nil : InputSurface.appWindow
        turnTask = Task { [weak self] in
            await self?.performTurn(.init(words: text, threadKey: threadKey, isTyped: true, attachments: attachments, surface: surface))
        }
    }

    public func beginVoiceCapture(source: VoiceCaptureOrigin) {
        pendingVoiceOrigin = source
        switch source {
        case .detachedCursorClick: state.recordingSource = .detachedClick
        case .inlineAgentFollowUp: state.recordingSource = .inlineAgentFollowUp
        case .onboarding: state.recordingSource = .hotkey
        }
        handleVoiceTransition(.pressed)
    }

    public func endVoiceCapture() {
        handleVoiceTransition(.released)
        pendingVoiceOrigin = nil
    }

    public func interrupt() { fullInterrupt() }

    /// The notch's `Always on` label. Here only the hands-free experiment does.
    public var isAlwaysOnVoiceModeEnabled: Bool { handsFreeBuilt && handsFree.isOn }

    /// One fixed line outside a turn. No canvas and no model.
    public func speak(_ line: String) { say(line) }

    public var voiceSettingsServices: any VoiceSettingsServices { voiceSettings }
    public var microphoneSettingsServices: any MicrophoneSettingsServices { microphoneSettings }
    public var lessonPlaybackFactory: any LessonPlaybackFactory { lessons }
    public var lessonReplaySurface: any LessonReplaySurface { lessons }
    public var lessonAnswerCanvas: any LessonAnswerCanvas { lessons }
}
