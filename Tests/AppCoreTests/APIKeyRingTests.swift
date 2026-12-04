import HelpiiModel
import Foundation
import Testing
@testable import AppCore

/// In-memory secrets and a throwaway defaults suite only: nothing here reaches the Keychain.
@Suite struct APIKeyRingTests {
    private func defaults() -> UserDefaults {
        let name = "key-ring-tests-\(UUID().uuidString)"
        let store = UserDefaults(suiteName: name)!
        store.removePersistentDomain(forName: name)
        return store
    }

    /// One key per provider. Saving again replaces it in the same Keychain item; defaults keep only the label and the last four.
    @Test func savingReplacesTheProvidersOneKeyAndKeepsNoSecretInDefaults() throws {
        let values = defaults()
        let secrets = InMemoryKeyRingSecretStore()
        let ring = APIKeyRing(defaults: values, secrets: secrets)
        let first = try ring.add("  sk-ant-0000-first\n", to: .anthropic)
        #expect(first.id == "api-key")
        #expect(first.hint == "irst")
        let second = try ring.add("sk-ant-0000-second", to: .anthropic)
        #expect(second.id == "api-key")
        #expect(second.revision != first.revision)
        #expect(ring.entries(.anthropic) == [second])
        #expect(try ring.secret(.anthropic) == "sk-ant-0000-second")
        #expect(secrets.count == 1)
        #expect(secrets.reads == 0)
        #expect(throws: KeyRingError.emptyKey) { try ring.add("   ", to: .anthropic) }
        let stored = values.dictionaryRepresentation().values.map { "\($0)" }.joined()
        #expect(!stored.contains("sk-ant-0000-first") && !stored.contains("sk-ant-0000-second"))
        #expect(APIKeyRing.hint("short-key") == nil)
    }

    /// The custom endpoint needs only its address. With no key saved, a turn's key is built with no Keychain read at
    /// all.
    @Test func aCustomEndpointWorksWithAnAddressAndAnOptionalKey() throws {
        let secrets = InMemoryKeyRingSecretStore()
        let ring = APIKeyRing(defaults: defaults(), secrets: secrets)
        ring.llmProvider = .custom
        #expect(!ring.isConfigured(.custom))
        #expect(try ring.currentLLMKey() == nil)
        ring.customEndpoint = URL(string: "http://localhost:11434/v1")
        #expect(ring.isConfigured(.custom) && !ring.hasActiveKey(.custom))
        let keyless = try #require(try ring.currentLLMKey())
        #expect(keyless.provider == .custom && keyless.isBlank && !keyless.isMissing)
        #expect(keyless.endpoint?.absoluteString == "http://localhost:11434/v1")
        #expect(secrets.reads == 0)
        try ring.add("or-key-0000-1234", to: .custom)
        let keyed = try #require(try ring.currentLLMKey())
        #expect(!keyed.isBlank && keyed.fingerprint != keyless.fingerprint)
        // The address is kept in defaults; the key is not.
        #expect(ring.customEndpoint?.absoluteString == "http://localhost:11434/v1")
        ring.customEndpoint = nil
        #expect(!ring.isConfigured(.custom))
        #expect(try ring.currentLLMKey() == nil)
        // A named provider is unchanged: it is configured by its key.
        #expect(!ring.isConfigured(.openai))
        try ring.add("sk-openai-0000-abcd", to: .openai)
        #expect(ring.isConfigured(.openai))
    }

    @Test func removingTheKeyLeavesTheProviderWithNone() throws {
        let secrets = InMemoryKeyRingSecretStore()
        let ring = APIKeyRing(defaults: defaults(), secrets: secrets)
        let entry = try ring.add("a", to: .deepgram)
        #expect(try ring.secret(.deepgram) == "a")
        try ring.remove(id: entry.id, provider: .deepgram)
        #expect(!ring.hasActiveKey(.deepgram))
        #expect(try ring.secret(.deepgram) == nil)
        #expect(secrets.count == 0)
    }

    @Test func switchingTheModelProviderChangesTheCurrentKey() throws {
        let values = defaults()
        let provider = CachedAPIKeyProvider(ring: APIKeyRing(defaults: values, secrets: InMemoryKeyRingSecretStore()))
        try provider.save("sk-ant")
        try provider.ring.add("sk-oai", to: .openai)
        #expect(try provider.currentKey()?.provider == .anthropic)
        provider.ring.llmProvider = .openai
        #expect(values.string(forKey: APIKeyRing.DefaultsKey.llmProvider) == "openai")
        #expect(try provider.currentKey() == APIKey("sk-oai", provider: .openai))
        provider.ring.llmProvider = .gemini
        #expect(try provider.currentKey() == nil)
        try provider.save("g")
        #expect(try provider.currentKey() == APIKey("g", provider: .gemini))
        try provider.delete()
        #expect(try provider.currentKey() == nil)
        provider.ring.llmProvider = .anthropic
        #expect(try provider.currentKey() == APIKey("sk-ant"))
    }

    @Test func changesArePosted() throws {
        let ring = APIKeyRing(defaults: defaults(), secrets: InMemoryKeyRingSecretStore())
        var seen: [String] = []
        let token = NotificationCenter.default.addObserver(forName: APIKeyRing.didChange, object: ring, queue: nil) { note in
            seen.append(note.userInfo?["provider"] as? String ?? "")
        }
        defer { NotificationCenter.default.removeObserver(token) }
        let entry = try ring.add("k", to: .gemini)
        try ring.remove(id: entry.id, provider: .gemini)
        ring.voiceProvider = .deepgram
        #expect(seen == ["gemini", "gemini", "deepgram"])
        #expect(ring.voiceProvider == .deepgram)
    }
}
