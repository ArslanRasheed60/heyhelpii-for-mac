import HelpiiModel
import CompanionApp
import ElevenLabsKit
import FishAudioKit
import Foundation
import AppCore
import SettingsKit
import Testing

@testable import WorkApp
@testable import HeyHelpii

/// Voice lists and the Models page over throwaway defaults and in-memory secrets. No Keychain, no network.
@MainActor @Suite struct KeyRingShellTests {
    private func defaults() -> UserDefaults {
        let name = "key-ring-shell-\(UUID().uuidString)"
        let store = UserDefaults(suiteName: name)!
        store.removePersistentDomain(forName: name)
        return store
    }

    private func titles(_ values: UserDefaults, _ active: KeyRingProvider?) -> [String] {
        ShellSettingsCatalogs.voiceSections(defaults: values, active: active, deepgramVoices: []).map(\.title)
    }

    @Test func voiceListsFollowThePickedProviderWhenItHasAKey() {
        let values = defaults()
        values.set(true, forKey: CompanionHostedVoiceKeyStore.geminiPresenceKey)
        values.set(true, forKey: CompanionFishAudioKeyStore.presenceKey)
        #expect(titles(values, nil) == ["VOICES", "FISH AUDIO VOICES"])
        #expect(titles(values, .fishAudio) == ["FISH AUDIO VOICES"])
        #expect(titles(values, .gemini) == ["VOICES"])
        #expect(titles(values, .openai) == ["VOICES", "FISH AUDIO VOICES"])  // No OpenAI key: every keyed list.
        #expect(titles(defaults(), .gemini).isEmpty)
    }

    /// Fish Audio lists the voices it loaded by itself, then the ones the person added that are not among them, with
    /// a search box; a paid model changes the caption.
    @Test func fishAudioListsLoadedVoicesThenKeptOnesWithoutRepeats() {
        let values = defaults()
        values.set(true, forKey: CompanionFishAudioKeyStore.presenceKey)
        let loaded = [
            FishAudioVoice(id: "fish-00000000000000000000000000000001", name: "Bright Guide", subtitle: "EN"),
            FishAudioVoice(id: "fish-00000000000000000000000000000002", name: "Warm Teacher", subtitle: "EN"),
        ]
        // Before the list arrives the section is there with its search box and no voice, and says why it is empty.
        var section = ShellSettingsCatalogs.voiceSections(defaults: values, active: .fishAudio, deepgramVoices: [])[0]
        #expect(section.voices.isEmpty)
        #expect(section.shownEmptyNote == "No voices yet. Check the key, or search below.")
        #expect(section.finder?.providerID == "fishAudio" && section.finder?.notice?.contains("imitate real people") == true)
        #expect(section.caption == "Free model")

        section = ShellSettingsCatalogs.voiceSections(defaults: values, active: .fishAudio, deepgramVoices: [], fishVoices: loaded)[0]
        #expect(section.voices.map(\.displayName) == ["Bright Guide", "Warm Teacher"])
        #expect(section.voices.allSatisfy { !$0.isRemovable })
        #expect(section.shownEmptyNote == nil)  // The note goes once there is a voice to show.

        let kept = FishAudioSavedVoices(defaults: values)
        kept.add(FishAudioVoice(id: "fish-0123456789abcdef0123456789abcdef", name: "Calm Narrator", subtitle: "by mira"))
        // A kept voice alone is a voice to show too.
        #expect(ShellSettingsCatalogs.voiceSections(defaults: values, active: .fishAudio, deepgramVoices: [])[0].shownEmptyNote == nil)
        kept.add(loaded[1])  // Kept and loaded: listed once, with the loaded voices.
        values.set("s2.1-pro", forKey: FishAudioAPI.modelDefaultsKey)
        section = ShellSettingsCatalogs.voiceSections(defaults: values, active: .fishAudio, deepgramVoices: [], fishVoices: loaded)[0]
        #expect(section.voices.map(\.displayName) == ["Bright Guide", "Warm Teacher", "Calm Narrator"])
        #expect(section.voices.map(\.isRemovable) == [false, false, true])
        #expect(section.caption == "Paid model")
        #expect(ShellSettingsCatalogs.provider(ofVoice: "fish-0123456789abcdef0123456789abcdef") == .fishAudio)
        #expect(ShellSettingsCatalogs.provider(ofVoice: FishAudioAPI.firstVoice) == .fishAudio)
    }

    /// The Fish Audio note on the voice keys card: lines go to the free model, which has no end date, and a paid
    /// model is there to pick. It names no date and no month.
    @Test func theFishAudioNoteNamesNoEndDate() throws {
        let card = VoiceKeyRingServices(ring: APIKeyRing(defaults: defaults(), secrets: InMemoryKeyRingSecretStore()))
        let note = try #require(card.providers.first { $0.id == KeyRingProvider.fishAudio.rawValue }).detail
        let months = ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"]
        #expect(note.contains("free model") && note.contains("paid model"))
        #expect(note.rangeOfCharacter(from: .decimalDigits) == nil)
        #expect(!months.contains { note.contains($0) })
        #expect(!note.localizedCaseInsensitiveContains("end date"))
        // The caption over the voices on the Voice page names none either, on the free model or on a paid one.
        for paid in [false, true] {
            let caption = try #require(ShellSettingsCatalogs.fishAudioSection(isPaidModel: paid).caption)
            #expect(caption.rangeOfCharacter(from: .decimalDigits) == nil)
            #expect(!months.contains { caption.contains($0) })
        }
    }

    /// ElevenLabs lists the account's voices, then kept ones, with a search box, and only once its key is saved.
    @Test func elevenLabsListsTheAccountsVoicesOnlyWithItsKey() {
        let rachel = ElevenLabsVoice(id: "eleven-21m00Tcm4TlvDq8ikWAM", name: "Rachel", subtitle: "American · Female", isFemale: true)
        let found = ElevenLabsVoice(id: "eleven-AbCdEfGh12345678", name: "Found", subtitle: "Cloned")
        let values = defaults()
        values.set(true, forKey: CompanionFishAudioKeyStore.presenceKey)
        let without = ShellSettingsCatalogs.voiceSections(defaults: values, active: nil, deepgramVoices: [], elevenLabsVoices: ([rachel], [found]))
        #expect(without.map(\.title) == ["FISH AUDIO VOICES"])
        values.set(true, forKey: CompanionElevenLabsKeyStore.presenceKey)
        let with = ShellSettingsCatalogs.voiceSections(defaults: values, active: nil, deepgramVoices: [], elevenLabsVoices: ([rachel], [found, rachel]))
        #expect(with.map(\.title) == ["FISH AUDIO VOICES", "ELEVENLABS VOICES"])
        #expect(with[1].voices.map(\.displayName) == ["Rachel", "Found"] && with[1].voices.map(\.isRemovable) == [false, true])
        #expect(with[1].finder?.providerID == "elevenLabs")
        #expect(ShellSettingsCatalogs.provider(ofVoice: rachel.id) == .elevenLabs)
        #expect(titles(values, .elevenLabs) == ["ELEVENLABS VOICES"])
    }

    private func services(_ values: UserDefaults) -> (ModelKeyRingServices, ModelsPageServices) {
        let keys = ModelKeyRingServices(ring: APIKeyRing(defaults: values, secrets: InMemoryKeyRingSecretStore()), defaults: values)
        keys.discoverModels = { key in
            key.provider == .openai ? [ModelInfo(id: "gpt-5"), ModelInfo(id: "gpt-4o")] : [ModelInfo(id: "claude-x")]
        }
        return (keys, ModelsPageServices(keys: keys))
    }

    @Test func theModelsPageListsTheActiveKeysModelsWithTheirEfforts() async throws {
        let values = defaults()
        let (keys, page) = services(values)
        #expect(page.source == nil)
        try keys.saveKey("sk-proj-0000-abcd", provider: "openai")
        keys.selectProvider("openai")
        #expect(page.source?.provider == "OpenAI")
        #expect(keys.savedKey(provider: "openai")?.hint == "abcd")
        let firstSave = try #require(page.source?.revision)
        try keys.saveKey("sk-proj-0000-efgh", provider: "openai")
        #expect(page.source?.revision != firstSave)  // Replace loads the models again.
        let found = try await page.loadModels()
        #expect(found.map(\.id) == ["gpt-5", "gpt-4o"])
        #expect(found[0].effortLevels == ["low", "medium", "high"])
        #expect(found[1].effortLevels.isEmpty)
        keys.chooseModel("gpt-4o", provider: "openai")
        #expect(page.defaultModelID == "gpt-4o")
        #expect(values.string(forKey: ModelDefaultsKeys.chosenModel(.openai)) == "gpt-4o")
        #expect(page.groups.map(\.title) == ["Voice", "Agents", "Background tasks"])
    }

    /// Each card holds one key per provider; Remove leaves none.
    @Test func theCardsHoldOneKeyPerProvider() throws {
        let values = defaults()
        let (keys, _) = services(values)
        try keys.saveKey("sk-ant-0000-1111", provider: "anthropic")
        try keys.saveKey("sk-ant-0000-2222", provider: "anthropic")
        #expect(keys.ring.entries(.anthropic).count == 1)
        #expect(keys.savedKey(provider: "anthropic")?.hint == "2222")
        let voices = VoiceKeyRingServices(ring: keys.ring)
        try voices.saveKey("dg-0000-0000-3333", provider: "deepgram")
        try voices.saveKey("dg-0000-0000-4444", provider: "deepgram")
        #expect(keys.ring.entries(.deepgram).count == 1)
        try voices.removeKey(provider: "deepgram")
        #expect(voices.savedKey(provider: "deepgram") == nil)
        try keys.removeKey(provider: "anthropic")
        #expect(!keys.isConnected)
    }

    @Test func groupChoicesGoToTheEngineKeys() {
        let values = defaults()
        let (_, page) = services(values)
        page.setGroupModel("claude-x", group: "agents")
        #expect(values.string(forKey: ModelDefaultsKeys.groupModel(.anthropic, .agents)) == "claude-x")
        page.setGroupModel(nil, group: "agents")
        #expect(values.object(forKey: ModelDefaultsKeys.groupModel(.anthropic, .agents)) == nil)
        page.setGroupEffort("max", group: "voice")
        #expect(values.string(forKey: ModelDefaultsKeys.groupEffort(.voice)) == "max")
        #expect(LaneEffortOverrides.current[.voice] == .max)
        page.setGroupEffort(nil, group: "voice")
        #expect(values.object(forKey: ModelDefaultsKeys.groupEffort(.voice)) == nil)
        #expect(LaneEffortOverrides.current[.voice] == nil)
    }

    /// The voices card starts on the provider of the voice already speaking, not the first keyed one.
    @Test func aVoiceIdNamesItsProvider() {
        #expect(ShellSettingsCatalogs.provider(ofVoice: "fish-0123456789abcdef0123456789abcdef") == .fishAudio)
        #expect(ShellSettingsCatalogs.provider(ofVoice: "gemini:Puck") == .gemini)
        #expect(ShellSettingsCatalogs.provider(ofVoice: "cedar") == .openai)
        #expect(ShellSettingsCatalogs.provider(ofVoice: "something-else") == nil)
    }
}
