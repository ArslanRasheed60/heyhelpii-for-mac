import DeepgramKit
import Foundation
import HostedVoicesKit
import AppCore
import Testing
import VoiceKit
@testable import CompanionApp

/// The voice stores over one shared ring with in-memory secrets. No Keychain.
@MainActor @Suite struct VoiceKeyRingTests {
    private func defaults() -> UserDefaults {
        let name = "voice-ring-tests-\(UUID().uuidString)"
        let store = UserDefaults(suiteName: name)!
        store.removePersistentDomain(forName: name)
        return store
    }

    @Test func aKeySavedForTheModelSpeaksAndItsRemovalMovesTheVoiceBack() throws {
        let values = defaults()
        let ring = APIKeyRing(defaults: values, secrets: InMemoryKeyRingSecretStore())
        let openAI = CompanionHostedVoiceKeyStore(provider: .openAI, ring: ring, defaults: values)
        #expect(!openAI.hasKey)
        let entry = try ring.add("sk-o", to: .openai)  // From the model card: the shared ring.
        #expect(openAI.hasKey)
        #expect(openAI.key() == "sk-o")
        #expect(values.bool(forKey: CompanionHostedVoiceKeyStore.openAIPresenceKey))
        values.set(HostedVoices.defaultOpenAI, forKey: VoiceDefaultsKey.selectedVoice)
        try ring.remove(id: entry.id, provider: .openai)
        #expect(!values.bool(forKey: CompanionHostedVoiceKeyStore.openAIPresenceKey))
        #expect(values.string(forKey: VoiceDefaultsKey.selectedVoice) == nil)
    }

    /// Saving again replaces the one key; removing it moves the voice back.
    @Test func aSecondSaveReplacesTheKeyAndRemovingItMovesTheVoiceBack() throws {
        let values = defaults()
        let ring = APIKeyRing(defaults: values, secrets: InMemoryKeyRingSecretStore())
        let store = CompanionDeepgramKeyStore(ring: ring, defaults: values)
        try store.save("one")
        try store.save("two", name: "Spare")
        #expect(store.key() == "two")
        #expect(ring.entries(.deepgram).count == 1)
        #expect(values.string(forKey: VoiceDefaultsKey.selectedVoice) == DeepgramAPI.defaultVoice)
        try store.remove()
        #expect(!store.hasKey)
        #expect(values.string(forKey: VoiceDefaultsKey.selectedVoice) != DeepgramAPI.defaultVoice)
    }

    @Test func pickingAProviderMovesTheVoiceToIt() throws {
        let values = defaults()
        let ring = APIKeyRing(defaults: values, secrets: InMemoryKeyRingSecretStore())
        let gemini = CompanionHostedVoiceKeyStore(provider: .gemini, ring: ring, defaults: values)
        let deepgram = CompanionDeepgramKeyStore(ring: ring, defaults: values)
        try ring.add("g", to: .gemini)
        try deepgram.save("d")
        #expect(values.string(forKey: VoiceDefaultsKey.selectedVoice) == DeepgramAPI.defaultVoice)
        gemini.adoptAsSpeakingProvider()
        #expect(values.string(forKey: VoiceDefaultsKey.selectedVoice) == HostedVoices.defaultGemini)
    }
}
