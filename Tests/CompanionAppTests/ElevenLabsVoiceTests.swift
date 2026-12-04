import DeepgramKit
import ElevenLabsKit
import FishAudioKit
import Foundation
import HostedVoicesKit
import AppCore
import Testing
import VoiceKit
@testable import CompanionApp

@MainActor private final class RecordedLine: LineSynthesizer {
    var script: [LineSynthesisEvent] = [.finished]
    var requests: [LineSynthesisRequest] = []
    func synthesize(_ request: LineSynthesisRequest, events: @escaping @MainActor (LineSynthesisEvent) -> Void) {
        requests.append(request)
        script.forEach(events)
    }
    func stop() {}
}

/// ElevenLabs as a speaking provider, after the four that were there.
@MainActor @Suite struct ElevenLabsVoiceTests {
    private let rachel = "eleven-21m00Tcm4TlvDq8ikWAM"

    private func defaults() throws -> (UserDefaults, String) {
        let name = "eleven-voice-\(UUID().uuidString)"
        return (try #require(UserDefaults(suiteName: name)), name)
    }

    @Test func savingAKeyStartsOnAnElevenLabsVoiceAndRemovingItGivesTheVoiceBack() throws {
        let (store, name) = try defaults()
        defer { store.removePersistentDomain(forName: name) }
        let catalog = ElevenLabsVoiceCatalog()
        let keys = CompanionElevenLabsKeyStore(ring: APIKeyRing(defaults: store, secrets: InMemoryKeyRingSecretStore()), defaults: store, catalog: catalog)
        #expect(!keys.hasKey && keys.key() == nil)
        store.set("aura-2-thalia-en", forKey: VoiceDefaultsKey.selectedVoice)
        try keys.save("  xi-key-0000  ")
        #expect(keys.hasKey && keys.key() == "xi-key-0000")
        #expect(store.bool(forKey: CompanionElevenLabsKeyStore.presenceKey))
        // No voice list yet: "the first voice on the account".
        #expect(store.string(forKey: VoiceDefaultsKey.selectedVoice) == ElevenLabsAPI.firstVoice)
        #expect(keys.model == "eleven_flash_v2_5")
        catalog.keep(ElevenLabsVoice(id: rachel, name: "Rachel", subtitle: ""))
        try keys.remove()
        #expect(!keys.hasKey && store.string(forKey: VoiceDefaultsKey.selectedVoice) == nil)
        #expect(catalog.voices.isEmpty)  // Another account's voices are not kept.
    }

    @Test func anElevenLabsVoiceGoesToElevenLabsAndTheOlderProvidersStandInForOneAnotherAsBefore() {
        let fish = RecordedLine(), deepgram = RecordedLine(), eleven = RecordedLine(), system = RecordedLine()
        func router(elevenKey: Bool) -> RoutingLineSynthesizer {
            RoutingLineSynthesizer(
                routes: [
                    .init(synthesizer: fish, usable: { true }, owns: { FishAudioAPI.isFishVoice($0) }, defaultVoice: FishAudioAPI.firstVoice),
                    .init(synthesizer: deepgram, usable: { true }, owns: { DeepgramAPI.isDeepgramVoice($0) }, defaultVoice: DeepgramAPI.defaultVoice),
                    .init(synthesizer: eleven, usable: { elevenKey }, owns: { ElevenLabsAPI.isElevenLabsVoice($0) }, defaultVoice: ElevenLabsAPI.firstVoice),
                ],
                system: system, geminiFallback: GeminiVoiceFallback())
        }
        router(elevenKey: true).synthesize(LineSynthesisRequest(text: "Hi", voiceIdentifier: rachel)) { _ in }
        #expect(eleven.requests.map(\.voiceIdentifier) == [rachel] && fish.requests.isEmpty)
        // Without its key, its voice is spoken by the first keyed provider on that provider's default, as for any other provider.
        router(elevenKey: false).synthesize(LineSynthesisRequest(text: "Hi", voiceIdentifier: rachel)) { _ in }
        #expect(fish.requests.map(\.voiceIdentifier) == [FishAudioAPI.firstVoice] && eleven.requests.count == 1)
        // A Fish failure still goes to Deepgram first; ElevenLabs is asked only after the providers that were already there.
        fish.script = [.failed("429")]
        deepgram.script = [.audio(Data([1, 2])), .finished]
        router(elevenKey: true).synthesize(LineSynthesisRequest(text: "Hi", voiceIdentifier: FishAudioAPI.firstVoice)) { _ in }
        #expect(deepgram.requests.count == 1 && eleven.requests.count == 1)
    }
}
