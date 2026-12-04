import AppCore
import Foundation
import SettingsKit
import Testing

@testable import HeyHelpii
@testable import OnboardingKit
@testable import WorkApp

/// The first-run setup pages over the app's real key cards, with in-memory secrets. No Keychain, no network.
@MainActor @Suite(.serialized) struct SetupShellTests {
    /// Every provider the app's two key cards offer has a line for its first-run card. A provider added to a card
    /// without one would show a name alone, on a card shorter than its neighbour.
    @Test func everyOfferedProviderHasALineForItsFirstRunCard() throws {
        let rig = ShellRig(replies: [], secrets: InMemoryKeyRingSecretStore())
        defer { rig.cleanUp() }
        let modelCard = try #require(rig.workRig.work.modelKeyCard)
        let voiceCard = try #require(rig.workRig.work.voiceKeyCard)
        #expect(modelCard.providers.count == 4 && voiceCard.providers.count == 5)
        for provider in modelCard.providers {
            #expect(!SetupCopy.modelProviderLine(id: provider.id).isEmpty, "model provider \(provider.id)")
        }
        for provider in voiceCard.providers {
            #expect(!SetupCopy.voiceProviderLine(id: provider.id).isEmpty, "voice provider \(provider.id)")
        }
    }

    /// An OpenAI key saved on the model page is also a voice key: the voice page opens with OpenAI saved and nothing
    /// to skip. On a card without a key the skip does not promise the Mac's voice, because the OpenAI key still speaks.
    @Test func aModelKeyThatCanSpeakShowsOnTheVoicePage() throws {
        let rig = ShellRig(replies: [], secrets: InMemoryKeyRingSecretStore())
        defer { rig.cleanUp() }
        let modelCard = try #require(rig.workRig.work.modelKeyCard)
        let voiceCard = try #require(rig.workRig.work.voiceKeyCard)
        #expect(!voiceCard.hasAnySavedKey)
        #expect(SetupReadiness.voiceSkip(voiceCard) == .macVoice)

        modelCard.selectProvider("openai")
        #expect(modelCard.saveKey("sk-test-openai-key-4c1d"))
        #expect(modelCard.saved?.hint == "4c1d")
        #expect(voiceCard.providerID == "openai")
        #expect(voiceCard.saved?.hint == "4c1d")
        #expect(SetupReadiness.voiceSkip(voiceCard) == nil)

        voiceCard.selectProvider("fishAudio")
        #expect(voiceCard.saved == nil && voiceCard.hasAnySavedKey)
        #expect(SetupReadiness.voiceSkip(voiceCard) == .savedVoice)
    }

    /// An Anthropic key cannot speak, so with it alone the voice page still offers the Mac's voice.
    @Test func aModelKeyThatCannotSpeakLeavesTheMacsVoice() throws {
        let rig = ShellRig(replies: [], secrets: InMemoryKeyRingSecretStore())
        defer { rig.cleanUp() }
        let modelCard = try #require(rig.workRig.work.modelKeyCard)
        let voiceCard = try #require(rig.workRig.work.voiceKeyCard)
        #expect(modelCard.providerID == "anthropic")
        #expect(modelCard.saveKey("sk-test-anthropic-key-9e2f"))
        #expect(voiceCard.saved == nil && !voiceCard.hasAnySavedKey)
        #expect(SetupReadiness.voiceSkip(voiceCard) == .macVoice)
    }
}
