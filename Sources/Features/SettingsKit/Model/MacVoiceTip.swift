import AVFoundation
import AppKit

/// A free way to a better voice: while lines are spoken in the Mac's own voice and none of its voices is Premium or
/// Enhanced, the voice settings offer a tip, and a button that opens the Mac's voice settings.
public enum MacVoiceTip {
    public static let title = "Mac voice"
    public static let openTitle = "Get a natural voice"
    public static let text =
        "For a natural free voice, download a Premium voice in System Settings > Accessibility > Spoken Content > System voice > Manage Voices."
    /// Spoken Content, where the system voice and its downloads are.
    public static let spokenContentURL = URL(string: "x-apple.systempreferences:com.apple.preference.universalaccess?SpokenContent")!
    /// Accessibility, if Spoken Content cannot be opened directly.
    public static let accessibilityURL = URL(string: "x-apple.systempreferences:com.apple.preference.universalaccess")!

    public static func isShown(speaksInMacVoice: Bool, hasNaturalVoice: Bool) -> Bool { speaksInMacVoice && !hasNaturalVoice }

    /// True when a Premium or Enhanced voice is installed. Reads the system's list of voices; nothing is downloaded.
    public static func naturalVoiceInstalled() -> Bool {
        AVSpeechSynthesisVoice.speechVoices().contains { $0.quality == .premium || $0.quality == .enhanced }
    }

    /// Opens Spoken Content, or Accessibility when that does not open.
    @MainActor public static func openVoiceSettings(open: (URL) -> Bool = { NSWorkspace.shared.open($0) }) {
        if !open(spokenContentURL) { _ = open(accessibilityURL) }
    }
}
