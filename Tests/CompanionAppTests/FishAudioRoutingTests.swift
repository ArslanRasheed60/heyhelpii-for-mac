import DeepgramKit
import FishAudioKit
import HostedVoicesKit
import Foundation
import AppCore
import Testing
import VoiceKit
@testable import CompanionApp

@MainActor private final class ScriptedLine: LineSynthesizer {
    var script: [LineSynthesisEvent] = [.finished]
    var requests: [LineSynthesisRequest] = []
    var stops = 0
    func synthesize(_ request: LineSynthesisRequest, events: @escaping @MainActor (LineSynthesisEvent) -> Void) {
        requests.append(request)
        script.forEach(events)
    }
    func stop() { stops += 1 }
}

@MainActor @Suite struct FishAudioRoutingTests {
    private let narrator = "fish-0123456789abcdef0123456789abcdef"
    private let fish = ScriptedLine(), deepgram = ScriptedLine(), system = ScriptedLine()

    private let gemini = ScriptedLine()

    private func router(fishUsable: Bool = true, deepgramKey: Bool = true, geminiKey: Bool = false, log: @escaping (String) -> Void = { _ in }) -> RoutingLineSynthesizer {
        RoutingLineSynthesizer(
            routes: [
                .init(synthesizer: gemini, usable: { geminiKey }, owns: { HostedVoices.provider(of: $0) == .gemini }, defaultVoice: HostedVoices.defaultGemini),
                .init(synthesizer: fish, usable: { fishUsable }, owns: { FishAudioAPI.isFishVoice($0) }, defaultVoice: FishAudioAPI.firstVoice, name: "Fish Audio"),
                .init(synthesizer: deepgram, usable: { deepgramKey }, owns: { DeepgramAPI.isDeepgramVoice($0) }, defaultVoice: DeepgramAPI.defaultVoice, name: "Deepgram"),
            ],
            system: system, geminiFallback: GeminiVoiceFallback(), log: log)
    }

    private func said(_ router: RoutingLineSynthesizer, voice: String?) -> [LineSynthesisEvent] {
        var out: [LineSynthesisEvent] = []
        router.synthesize(LineSynthesisRequest(text: "Hi", voiceIdentifier: voice)) { out.append($0) }
        return out
    }

    /// A saved key is all Fish needs to speak, on the free model or on a paid one the person picked.
    @Test func aSavedKeyMakesFishUsableOnTheFreeModelAndOnAPaidOne() throws {
        let name = "fish-tests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let store = CompanionFishAudioKeyStore(ring: APIKeyRing(defaults: defaults, secrets: InMemoryKeyRingSecretStore()), defaults: defaults, catalog: FishAudioVoiceCatalog())
        // Without a key Fish cannot speak, on either model.
        #expect(!store.isUsable)
        try store.save("fish-key-0000")
        #expect(store.model == "s2.1-pro-free")
        // The free model speaks with no end date: a saved key is all it takes.
        #expect(store.isUsable)
        defaults.set("s2.1-pro", forKey: FishAudioAPI.modelDefaultsKey)
        #expect(store.model == "s2.1-pro" && store.isUsable)
        // The person's added voices are read from the same defaults.
        store.savedVoices.add(FishAudioVoice(id: "fish-0123456789abcdef0123456789abcdef", name: "Calm Narrator", subtitle: ""))
        #expect(store.savedVoices.voice(id: "fish-0123456789abcdef0123456789abcdef")?.name == "Calm Narrator")
        // The key gone, Fish is out again, whichever model is picked.
        try store.remove()
        #expect(!store.isUsable)
        defaults.removeObject(forKey: FishAudioAPI.modelDefaultsKey)
        #expect(store.model == "s2.1-pro-free" && !store.isUsable)
    }

    @Test func theSelectedVoicePicksTheProvider() {
        let route = router()
        _ = said(route, voice: narrator)
        #expect(fish.requests.count == 1 && deepgram.requests.isEmpty)
        _ = said(route, voice: "aura-2-thalia-en")
        #expect(fish.requests.count == 1 && deepgram.requests.count == 1)
    }

    @Test func aFishFailureBeforeAudioGoesToDeepgramSilently() {
        fish.script = [.failed("429")]
        deepgram.script = [.audio(Data([1, 2])), .finished]
        #expect(said(router(), voice: narrator) == [.audio(Data([1, 2])), .finished])
    }

    /// The listener hears nothing of a line that moved down, so the local log is its only trace: who failed, and why.
    @Test func aLineThatMovesDownIsWrittenDownWithTheProviderAndTheReason() {
        var lines: [String] = []
        fish.script = [.failed("Fish Audio refused the request (402).")]
        deepgram.script = [.failed("Deepgram returned an error (500).")]
        #expect(said(router(log: { lines.append($0) }), voice: narrator) == [.finished])
        #expect(system.requests.count == 1)
        #expect(lines == [
            "Fish Audio line failed before any sound (Fish Audio refused the request (402).); the next voice in line speaks it",
            "Deepgram line failed before any sound (Deepgram returned an error (500).); the next voice in line speaks it",
        ])

        // A line that is spoken, and one cut off after its sound started, write nothing.
        lines = []
        fish.script = [.finished]
        _ = said(router(log: { lines.append($0) }), voice: narrator)
        fish.script = [.audio(Data([1, 2])), .failed("lost")]
        _ = said(router(log: { lines.append($0) }), voice: narrator)
        #expect(lines.isEmpty)
    }

    @Test func aFishFailureWithNoOtherKeyFallsToTheMacVoiceAsTheLastResort() {
        fish.script = [.failed("429")]
        #expect(said(router(deepgramKey: false), voice: narrator) == [.finished])
        #expect(system.requests.count == 1)
    }

    @Test func aGeminiVoiceGoesToGeminiAndAFailureMovesDownOnTheNextDefault() {
        _ = said(router(geminiKey: true), voice: "gemini:Kore")
        #expect(gemini.requests.map(\.voiceIdentifier) == ["gemini:Kore"])
        gemini.script = [.failed("404")]
        _ = said(router(geminiKey: true), voice: "gemini:Kore")
        #expect(fish.requests.last?.voiceIdentifier == FishAudioAPI.firstVoice)
    }

    @Test func aVoiceWithoutItsKeyIsSpokenByTheFirstKeyedProvider() {
        _ = said(router(fishUsable: false), voice: "gemini:Puck")
        #expect(gemini.requests.isEmpty && deepgram.requests.map(\.voiceIdentifier) == [DeepgramAPI.defaultVoice])
    }

    @Test func aFailureAfterAudioIsNotSpokenTwice() {
        fish.script = [.audio(Data([1, 2])), .failed("lost")]
        #expect(said(router(), voice: narrator) == [.audio(Data([1, 2])), .failed("lost")])
        #expect(deepgram.requests.isEmpty)
    }

    @Test func aFishVoiceWithoutAFishKeyNeverReachesFish() {
        _ = said(router(fishUsable: false), voice: narrator)
        #expect(fish.requests.isEmpty && deepgram.requests.count == 1)
    }

    @Test func stopReachesEveryProvider() {
        router().stop()
        #expect(fish.stops == 1 && deepgram.stops == 1 && system.stops == 1 && gemini.stops == 1)
    }

    private func defaults() -> UserDefaults {
        let name = "fish-tests-\(UUID().uuidString)"
        let store = UserDefaults(suiteName: name)!
        store.removePersistentDomain(forName: name)
        return store
    }

    @Test func savingAKeyMovesToAFishVoiceAndRemovingMovesToDeepgram() throws {
        let values = defaults()
        values.set(true, forKey: CompanionDeepgramKeyStore.presenceKey)
        values.set("aura-2-apollo-en", forKey: VoiceDefaultsKey.selectedVoice)
        let store = CompanionFishAudioKeyStore(ring: APIKeyRing(defaults: values, secrets: InMemoryKeyRingSecretStore()), defaults: values, catalog: FishAudioVoiceCatalog())
        try store.save(" secret\n")
        #expect(store.key() == "secret")
        // No list is loaded yet: the first loaded voice, whichever that turns out to be.
        #expect(values.string(forKey: VoiceDefaultsKey.selectedVoice) == FishAudioAPI.firstVoice)
        try store.remove()
        #expect(store.key() == nil)
        #expect(values.string(forKey: VoiceDefaultsKey.selectedVoice) == DeepgramAPI.defaultVoice)
    }

    @Test func savingADeepgramKeyKeepsAChosenFishVoice() throws {
        let values = defaults()
        values.set(narrator, forKey: VoiceDefaultsKey.selectedVoice)
        try CompanionDeepgramKeyStore(ring: APIKeyRing(defaults: values, secrets: InMemoryKeyRingSecretStore()), defaults: values).save("secret")
        #expect(values.string(forKey: VoiceDefaultsKey.selectedVoice) == narrator)
    }
}

@MainActor @Suite struct GeminiVoiceFallbackTests {
    private let gemini = ScriptedLine(), openAI = ScriptedLine(), fish = ScriptedLine(), system = ScriptedLine()
    private let memory = GeminiVoiceFallback()

    private func router(log: @escaping (String) -> Void = { _ in }) -> RoutingLineSynthesizer {
        RoutingLineSynthesizer(
            routes: [
                .init(synthesizer: gemini, usable: { true }, owns: { HostedVoices.provider(of: $0) == .gemini }, defaultVoice: HostedVoices.defaultGemini, hosted: .gemini),
                .init(synthesizer: openAI, usable: { true }, owns: { HostedVoices.provider(of: $0) == .openAI }, defaultVoice: HostedVoices.defaultOpenAI, hosted: .openAI),
                .init(synthesizer: fish, usable: { true }, owns: { FishAudioAPI.isFishVoice($0) }, defaultVoice: FishAudioAPI.firstVoice),
            ],
            system: system, geminiFallback: memory, log: log)
    }

    private func say(_ router: RoutingLineSynthesizer, _ voice: String) {
        router.synthesize(LineSynthesisRequest(text: "Hi", voiceIdentifier: voice)) { _ in }
    }

    @Test func theStandInKeepsTheVoicesGender() {
        #expect(HostedVoices.openAISubstitute(for: "gemini:Kore") == "marin")
        #expect(HostedVoices.openAISubstitute(for: "gemini:Puck") == "cedar")
        #expect(HostedVoices.openAISubstitute(for: "gemini:Vindemiatrix") == "marin")
        #expect(HostedVoices.femaleGeminiNames.count == 14)
    }

    @Test func aLineThatFailsBeforeSoundGoesToMatchingOpenAIAndTheNextTenMinutesStartThere() {
        var lines: [String] = []
        let route = router { lines.append($0) }
        gemini.script = [.failed("Gemini returned an error (500)")]
        say(route, "gemini:Kore")
        #expect(openAI.requests.map(\.voiceIdentifier) == ["marin"])
        #expect(memory.isActive())
        #expect(lines == ["Gemini line failed (Gemini returned an error (500)) — the OpenAI voice takes over from the next session"])
        // The next line starts on OpenAI without trying Gemini.
        gemini.requests = []
        say(route, "gemini:Fenrir")
        #expect(gemini.requests.isEmpty)
        #expect(openAI.requests.last?.voiceIdentifier == "cedar")
        #expect(lines.last == "Gemini voice failed recently — the OpenAI voice is used this session")
    }

    @Test func aLineCutOffAfterSoundSetsNothing() {
        gemini.script = [.audio(Data([1])), .failed("dropped")]
        say(router(), "gemini:Kore")
        #expect(openAI.requests.isEmpty)
        #expect(!memory.isActive())
    }

    @Test func theTenMinutesRunOut() {
        let now = Date(timeIntervalSince1970: 0)
        memory.noteLineFailedBeforeSound(now: now)
        #expect(memory.isActive(now: now.addingTimeInterval(599)))
        #expect(!memory.isActive(now: now.addingTimeInterval(600)))
    }
}

