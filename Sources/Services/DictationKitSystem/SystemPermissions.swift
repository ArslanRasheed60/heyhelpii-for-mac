import ApplicationServices
import AVFoundation
import DictationKit
import Speech

/// The start gate's permission facts. Calling the request methods is what shows a system prompt, so the controller
/// only does that on a user's press.
public final class SystemDictationPermissions: DictationPermissions {
    public nonisolated init() {}

    public var isAccessibilityTrusted: Bool {
        AXIsProcessTrusted()
    }

    public var microphoneAuthorization: DictationAuthorization {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .notDetermined: .notDetermined
        case .restricted: .restricted
        case .authorized: .authorized
        case .denied: .denied
        @unknown default: .denied
        }
    }

    public func requestMicrophoneAccess() {
        AVCaptureDevice.requestAccess(for: .audio) { _ in }
    }

    public var speechRecognitionAuthorization: DictationAuthorization {
        switch SFSpeechRecognizer.authorizationStatus() {
        case .notDetermined: .notDetermined
        case .restricted: .restricted
        case .authorized: .authorized
        case .denied: .denied
        @unknown default: .denied
        }
    }

    public func requestSpeechRecognitionAccess() {
        SFSpeechRecognizer.requestAuthorization { _ in }
    }
}
