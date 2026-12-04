import Foundation

public enum VoiceCopy {
    // MARK: Hearing

    public static let nothingHeard = "I didn't hear anything. Keep the keys down while you speak, then release them."
    public static let nothingHeardEarsFailed =
        "My speech connection cut out, so I missed that. Give it a moment and retry, or type it."
    /// Recognizer pick found nothing available.
    public static let dictationUnavailable = "speech recognition isn't available on this mac."

    public static func nothingHeard(earsFailed: Bool) -> String {
        earsFailed ? nothingHeardEarsFailed : nothingHeard
    }

    // MARK: Screen

    public static let couldNotSeeScreen = "I lost sight of your screen, so I had no answer. Give it another try in a moment."

    // MARK: Microphone

    public static let microphoneFallbackName = "Your microphone"
    public static let systemDefaultMicrophone = "System Default"
    public static let unavailableMicrophone = "Unavailable Microphone"
    public static let disconnectedMicrophone = "Disconnected"
    public static let cannotHearMicrophone = "No sound is reaching HeyHelpii"
    public static let switchedToBuiltIn = "Now using your Mac's built-in mic"
    public static let microphoneSettingsAction = "Mic settings"
    public static let microphoneSettingsHelp = "Open microphone settings"

    public static func notSendingAudio(device: String?) -> String {
        "\(device ?? microphoneFallbackName) isn't sending audio"
    }

    public static func stoppedSendingAudio(device: String?) -> String {
        "\(device ?? microphoneFallbackName) stopped sending audio"
    }

    // MARK: Settings mic test

    public static let micTestIdle = "Tap to test selected input"
    public static let micTestWaitingForPermission = "Waiting for mic access"
    public static let micTestPermissionOff = "Mic access is turned off"
    public static let micTestListening = "Listening..."
    public static let micTestReceiving = "Receiving audio"
    public static let micTestCannotHear = "HeyHelpii can't hear you. Try different microphone."
    public static let micTestFailedToStart = "The mic test didn't start"

    // MARK: Silent speaker

    public static let silentMutedTitle = "Your Mac is muted"
    public static let silentMutedAction = "Unmute"
    public static let silentZeroTitle = "Your volume is at zero"
    public static let silentZeroAction = "Set volume to 50%"
    public static let silentOtherTitle = "That reply wasn't heard"
    public static let silentSubtitle = "Answer copied. Press ⌘V to paste"

    // MARK: Interrupt

    public static let userCutOffNote = "[App] The user interrupted this answer at this point."

    // MARK: Hands-free

    public static let alwaysOnNeedsHeadphones =
        "always-on only works with headphones. connect them, then triple-tap control again. it's still experimental, so things may break."
    public static let alwaysOnEndedSpeakers =
        "always-on stopped because your audio moved to speakers. connect headphones and triple-tap control to restart it."
    public static let alwaysOnDisconnected = "always-on voice disconnected — triple-tap control to restart it."

    // MARK: Recovery

    public static let connectionDroppedTryAgain = "connection dropped mid-response — try again."
    public static let connectionDroppedPushToTalk = "connection dropped mid-response — push to talk to try again."
    public static let drawingFailedSpoken = "Sorry, that drawing didn't work. Please ask once more."
    public static let drawingDidNotComeThrough = "Sorry, the drawing got lost on the way. Please ask once more."
    public static let couldNotAnswer = "Sorry, no answer came back this time. Please ask once more."
    public static let tooManyRequests = "That's a lot of requests at once. Wait a minute and ask again."
    public static let screenChangedBeforeDrawing = "Your screen moved on before I could draw. Ask again if you still need it."
    public static let canvasCouldNotOpenToolResult =
        "The drawing canvas failed to open. Say sorry in a single short line and suggest another try."

    // MARK: Settings

    public static let voiceTileHelp = "Select and preview this voice"

    // MARK: Always-on connection

    public static let alwaysOnCouldNotConnect =
        "always-on failed to connect. make sure you're online, then triple-tap control to retry."

    // MARK: Higher-model delivery. Which branch says which was not traced, so the host picks by meaning.

    public static let draftCopiedToClipboard =
        "I drafted that for you, but I couldn't drop it straight into the field — I've copied it to your clipboard, so just press Command-V to paste it in."
    public static let draftFieldUnsafe =
        "Your draft is ready, but that field didn't look safe to fill automatically, so I didn't touch it. Should I put it on your clipboard?"
    public static let draftClipboardFailedSuffix =
        "Note: copying to the clipboard failed, so ask again if you still want the text."
}

/// A notice the notch shows for microphone trouble.
public struct MicrophoneTroubleNotice: Sendable, Equatable {
    public var title: String
    public var subtitle: String
    public var showsMicrophoneSettingsAction: Bool

    public init(title: String, subtitle: String, showsMicrophoneSettingsAction: Bool) {
        self.title = title
        self.subtitle = subtitle
        self.showsMicrophoneSettingsAction = showsMicrophoneSettingsAction
    }

    public static func notSendingAudio(device: String?) -> MicrophoneTroubleNotice {
        MicrophoneTroubleNotice(
            title: VoiceCopy.notSendingAudio(device: device), subtitle: VoiceCopy.cannotHearMicrophone,
            showsMicrophoneSettingsAction: true)
    }

    public static func switchedToBuiltIn(failingDevice: String?) -> MicrophoneTroubleNotice {
        MicrophoneTroubleNotice(
            title: VoiceCopy.stoppedSendingAudio(device: failingDevice), subtitle: VoiceCopy.switchedToBuiltIn,
            showsMicrophoneSettingsAction: false)
    }
}
