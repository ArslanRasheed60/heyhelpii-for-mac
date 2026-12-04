import DeepgramKit
import Foundation
import AppCore
import Testing
import VoiceKit
@testable import CompanionApp

@MainActor @Suite struct DeepgramKeyStoreTests {
    private func defaults() -> UserDefaults {
        let name = "deepgram-tests-\(UUID().uuidString)"
        let store = UserDefaults(suiteName: name)!
        store.removePersistentDomain(forName: name)
        return store
    }

    private func store(_ values: UserDefaults, secrets: InMemoryKeyRingSecretStore = InMemoryKeyRingSecretStore()) -> CompanionDeepgramKeyStore {
        CompanionDeepgramKeyStore(ring: APIKeyRing(defaults: values, secrets: secrets), defaults: values)
    }

    @Test func noKeyMeansNoProviderAndNoKeychainRead() {
        let secret = InMemoryKeyRingSecretStore()
        let store = store(defaults(), secrets: secret)
        #expect(!store.hasKey)
        #expect(store.key() == nil)
        #expect(secret.reads == 0)
    }

    @Test func savingMovesTheVoiceToDeepgramAndRemovingMovesItBack() throws {
        let values = defaults()
        values.set("com.apple.voice.super-compact.el-GR.Melina", forKey: VoiceDefaultsKey.selectedVoice)
        let store = store(values)
        try store.save("  secret \n")
        #expect(store.key() == "secret")
        #expect(values.string(forKey: VoiceDefaultsKey.selectedVoice) == DeepgramAPI.defaultVoice)
        try store.remove()
        #expect(store.key() == nil)
        #expect(values.string(forKey: VoiceDefaultsKey.selectedVoice) == nil)
    }

    @Test func aChosenDeepgramVoiceSurvivesASavedKey() throws {
        let values = defaults()
        values.set("aura-2-apollo-en", forKey: VoiceDefaultsKey.selectedVoice)
        try store(values).save("k")
        #expect(values.string(forKey: VoiceDefaultsKey.selectedVoice) == "aura-2-apollo-en")
    }

    @Test func theKeychainIsReadOnceAtFirstUse() throws {
        let values = defaults()
        let secret = InMemoryKeyRingSecretStore()
        try store(values, secrets: secret).save("k")
        let store = store(values, secrets: secret)  // A new ring, as after a relaunch: nothing read yet.
        #expect(store.key() == "k")
        #expect(store.key() == "k")
        #expect(secret.reads == 1)
    }
}
