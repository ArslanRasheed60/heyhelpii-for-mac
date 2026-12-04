import HelpiiSound
import DrawingHost
import Foundation
import ShortcutsKit
import TakeoverKit
import VoiceKit

/// Escape: the Companion's own flags over the surfaces' snapshot, and the effects it owns.
extension CompanionFeature {
    func currentEscapeSurfaces() -> EscapeSurfaceState {
        var surfaces = surfaceEffects?.escapeSurfaces() ?? EscapeSurfaceState()
        if takeOver.isDriving || shellHooks.isDriveDemoRunning?() == true { surfaces.takeOver = .driving } else if takeOver.isOffered { surfaces.takeOver = .offered }
        surfaces.isPushToTalkHeld = machine.isPushToTalkHeld
        surfaces.isDictationActive = dictation.isSessionActive
        surfaces.isVoiceActive = state.voiceState == .processing || state.voiceState == .responding
        surfaces.isOnboardingTurnInFlight = voiceExtras.inFlightTurnIsOnboarding  // Escape stays with the front app during it, row 12.
        surfaces.isLiveDrawingVisible = canvas.isDrawingOnScreen
        surfaces.areDrawingSoundsEnabled = environment.defaults.object(forKey: DrawingSoundPreferences.soundsKey) as? Bool ?? true
        surfaces.hasGuidedTargetOrAnnotation = guidance.target != nil || !annotation.strokes.isEmpty
        surfaces.isAlwaysOnVoiceModeActive = handsFreeBuilt && handsFree.isOn
        surfaces.isAgentFollowUpVoiceCaptureActive = state.recordingSource == .inlineAgentFollowUp && state.voiceState == .listening
        surfaces.isNotchTextResponseInProgress = surfaces.isNotchTextResponseInProgress || state.isTextResponseInProgress
        return surfaces
    }

    func perform(escape effect: EscapeEffect) {
        switch effect {
        case .takeBackFromTakeOver where !takeOver.isDriving && shellHooks.isDriveDemoRunning?() == true:
            shellHooks.escapeDriveDemo?()
        case .declineTakeOverOffer, .takeBackFromTakeOver:
            _ = takeOver.handleEscape()
        case .cancelPushToTalk:
            if let effects = machine.escapeWhileHeld() {
                press.cancel()
                perform(effects)
            }
        case .cancelDictation:
            _ = dictation.cancel()
        case .cancelCurrentResponseTask:
            turnTask?.cancel()
            turnTask = nil
        case .cancelNotchTextResponse:
            // The model request and its tools stop first, then the reply clears.
            turnTask?.cancel()
            turnTask = nil
            screenCaptureTask?.cancel()
            if let key = currentThreadKey { environment.approvals.cancelThread(key) }
            surfaceEffects?.perform(effect)
        case .playPageClear:
            engine?.playPageClear()
        case .fullInterrupt:
            fullInterrupt()
        case .stopAlwaysOnOrFollowUp:
            if handsFreeBuilt { handsFree.stop() }
            state.showsCursorBubble = false
            system.chimes.play(.voiceCaptureCancelled)
        case .cancelAgentFollowUpVoiceCapture:
            press.cancel()
            jobFollowUpPress = nil
            windowDirectVoice = nil
            pendingVoiceOrigin = nil
            setIdle()
        default:
            surfaceEffects?.perform(effect)
        }
    }

    /// In its order.
    public func fullInterrupt() {
        interruptResponse()
        cancelPendingStatusLabel()
        cancelFinishedCues()
        state.showsCursorBubble = false
        state.cursorBubbleText = ""
        clearGuidance(reason: "escape_interrupt")
        annotation.cancel()
        state.beginTurn()
        setIdle()
        surfaceEffects?.perform(VoicePressEffect.scheduleTransientHide)
    }
}
