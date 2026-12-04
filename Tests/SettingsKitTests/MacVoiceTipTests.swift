import Foundation
import Testing
@testable import SettingsKit

/// With no provider's voices, lines are spoken in the Mac's own voice; when that voice is a plain one, the Voice page
/// offers the way to a natural free one.
@MainActor
@Suite struct MacVoiceTipTests {
    private func model(sections: [VoiceTileSection], natural: Bool) -> VoiceSettingsModel {
        let model = VoiceSettingsModel(store: InMemorySettingsStore(), services: FakeVoice(), languages: sampleLanguages, sections: sections)
        model.naturalMacVoiceCheck = { natural }
        model.currentSections = { sections }
        model.pageAppeared()
        return model
    }

    private let fishSection = VoiceTileSection(
        title: "FISH AUDIO VOICES",
        voices: [VoiceTileOption(id: "fish-1", displayName: "Guide", subtitle: "", iconSystemName: "waveform", iconRed: 1, iconGreen: 1, iconBlue: 1)])

    @Test func aPlainMacVoiceGetsTheTip() {
        #expect(model(sections: [], natural: false).showsMacVoiceTip)
    }

    @Test func aNaturalMacVoiceNeedsNoTip() {
        #expect(!model(sections: [], natural: true).showsMacVoiceTip)
    }

    @Test func aProvidersVoicesNeedNoTip() {
        #expect(!model(sections: [fishSection], natural: false).showsMacVoiceTip)
    }

    @Test func theTipIsOneCalmLine() {
        #expect(MacVoiceTip.text == "For a natural free voice, download a Premium voice in System Settings > Accessibility > Spoken Content > System voice > Manage Voices.")
        #expect(MacVoiceTip.title == "Mac voice" && MacVoiceTip.openTitle == "Get a natural voice")
        #expect(MacVoiceTip.isShown(speaksInMacVoice: true, hasNaturalVoice: false))
        #expect(!MacVoiceTip.isShown(speaksInMacVoice: false, hasNaturalVoice: false))
    }

    /// Spoken Content first; Accessibility when that does not open. Nothing is opened for real here.
    @Test func theButtonOpensSpokenContentOrAccessibility() {
        var opened: [String] = []
        MacVoiceTip.openVoiceSettings { opened.append($0.absoluteString); return true }
        #expect(opened == ["x-apple.systempreferences:com.apple.preference.universalaccess?SpokenContent"])
        opened = []
        MacVoiceTip.openVoiceSettings { opened.append($0.absoluteString); return false }
        #expect(opened == [
            "x-apple.systempreferences:com.apple.preference.universalaccess?SpokenContent",
            "x-apple.systempreferences:com.apple.preference.universalaccess",
        ])
    }
}
