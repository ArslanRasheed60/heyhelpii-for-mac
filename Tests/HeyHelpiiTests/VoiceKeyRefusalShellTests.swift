import AppCore
import Foundation
import SettingsKit
import Testing

@testable import WorkApp

/// The voices card, in Settings and on the first-run voice page, says when a provider refused the saved key.
@MainActor @Suite struct VoiceKeyRefusalShellTests {
    @MainActor private final class Stores {
        var refused: Set<KeyRingProvider> = []
        var waited: [KeyRingProvider] = []
    }

    static let fishLine = "Fish Audio didn't accept this key. Copy it again from your Fish Audio account and paste it here."

    @Test func theVoicesCardShowsTheRefusalOnceTheCheckIsDone() async throws {
        let suite = TestSuites.take()
        defer { TestSuites.giveBack(suite) }
        let defaults = try #require(UserDefaults(suiteName: suite))
        let ring = APIKeyRing(defaults: defaults, secrets: InMemoryKeyRingSecretStore())
        let services = VoiceKeyRingServices(ring: ring)
        let stores = Stores()
        services.keyRefused = { stores.refused.contains($0) }
        services.keyChecked = { provider in
            stores.waited.append(provider)
            stores.refused.insert(provider)
        }
        // No key saved: nothing to show, whatever the stores say.
        stores.refused = [.fishAudio]
        #expect(services.keyProblem(provider: KeyRingProvider.fishAudio.rawValue) == nil)
        stores.refused = []

        services.selectProvider(KeyRingProvider.fishAudio.rawValue)
        let card = KeyRingCardModel(title: KeyRingCopy.voiceTitle, detail: KeyRingCopy.voiceDetail, services: services)
        #expect(card.saveKey("fish-key-0001"))
        #expect(card.failureLine == nil)
        await card.keyChecked()
        #expect(stores.waited == [.fishAudio])
        #expect(card.failureLine == Self.fishLine)
        #expect(services.keyProblem(provider: KeyRingProvider.fishAudio.rawValue) == Self.fishLine)
        // Gemini's key is shared with the model, and is never marked here.
        #expect(services.keyProblem(provider: KeyRingProvider.gemini.rawValue) == nil)
    }
}
