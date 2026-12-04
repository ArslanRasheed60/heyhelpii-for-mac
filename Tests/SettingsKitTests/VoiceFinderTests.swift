import Foundation
import SwiftUI
import Testing
@testable import SettingsKit

@MainActor
private final class FakeFinder: VoiceFinderServices {
    struct Down: Error {}
    var library: [VoiceTileOption] = []
    var kept: [VoiceTileOption] = []
    var fails = false
    var asked: [String] = []

    func findVoices(provider: String, query: String) async throws -> [VoiceTileOption] {
        asked.append("\(provider):\(query)")
        if fails { throw Down() }
        return library.filter { $0.displayName.localizedCaseInsensitiveContains(query) }
    }
    func keepVoice(_ voice: VoiceTileOption, provider: String) { kept.append(voice) }
    func removeVoice(id: String, provider: String) { kept.removeAll { $0.id == id } }
}

private func tile(_ id: String, _ name: String, removable: Bool = true) -> VoiceTileOption {
    VoiceTileOption(id: id, displayName: name, subtitle: "by someone", iconSystemName: "waveform", iconRed: 1, iconGreen: 0.6, iconBlue: 0.7, isRemovable: removable)
}

/// A provider's library can be searched from the Voice page; a found voice joins the person's list and starts speaking.
@MainActor
@Suite struct VoiceFinderTests {
    private let info = VoiceFinderInfo(providerID: "fishAudio", placeholder: "Search", notice: "Be careful.")

    private func make(_ finder: FakeFinder, store: InMemorySettingsStore = InMemorySettingsStore()) -> VoiceSettingsModel {
        let model = VoiceSettingsModel(store: store, services: FakeVoice(), languages: sampleLanguages, sections: [])
        model.finder = finder
        model.currentSections = { [weak finder] in
            [VoiceTileSection(title: "FISH AUDIO VOICES", voices: [tile("fish-loaded", "Bright Guide", removable: false)] + (finder?.kept ?? []), finder: VoiceFinderInfo(providerID: "fishAudio", placeholder: "Search"))]
        }
        model.pageAppeared()
        return model
    }

    @Test func aSearchListsWhatWasFoundAndAKeptVoiceStartsSpeaking() async {
        let finder = FakeFinder()
        finder.library = [tile("fish-1", "Calm Narrator"), tile("fish-2", "Calm Teacher"), tile("fish-loaded", "Calm Guide")]
        let store = InMemorySettingsStore()
        let model = make(finder, store: store)
        model.finderQueries["fishAudio"] = "  calm "
        model.findVoices(provider: "fishAudio")
        #expect(model.finderBusy == ["fishAudio"])
        await model.finderFinished(provider: "fishAudio")
        #expect(finder.asked == ["fishAudio:calm"])
        // A voice already on the list is not offered again.
        #expect(model.finderResults["fishAudio"]?.map(\.id) == ["fish-1", "fish-2"])
        #expect(model.finderBusy.isEmpty && model.finderMessages["fishAudio"] == nil)

        model.keepVoice(model.finderResults["fishAudio"]![0], provider: "fishAudio")
        #expect(finder.kept.map(\.id) == ["fish-1"])
        #expect(model.sections[0].voices.map(\.id) == ["fish-loaded", "fish-1"])
        #expect(model.selectedVoiceID == "fish-1" && store.string(forKey: SettingsKey.voiceID) == "fish-1")
        #expect(model.finderResults["fishAudio"]?.map(\.id) == ["fish-2"])
    }

    @Test func nothingFoundAndAFailedSearchEachSaySo() async {
        let finder = FakeFinder()
        let model = make(finder)
        model.finderQueries["fishAudio"] = "zzz"
        model.findVoices(provider: "fishAudio")
        await model.finderFinished(provider: "fishAudio")
        #expect(model.finderMessages["fishAudio"] == VoiceFinderCopy.nothingFound)
        finder.fails = true
        model.findVoices(provider: "fishAudio")
        await model.finderFinished(provider: "fishAudio")
        #expect(model.finderMessages["fishAudio"] == VoiceFinderCopy.failed)
        // An empty box asks nothing.
        model.finderQueries["fishAudio"] = "   "
        model.findVoices(provider: "fishAudio")
        #expect(finder.asked.count == 2)
    }

    /// A search that finds only voices already on the list says so, rather than showing nothing at all.
    @Test func aSearchThatFindsOnlyListedVoicesSaysSo() async {
        let finder = FakeFinder()
        finder.library = [tile("fish-loaded", "Bright Guide"), tile("fish-1", "Calm Narrator")]
        let model = make(finder)
        model.finderQueries["fishAudio"] = "bright"
        model.findVoices(provider: "fishAudio")
        await model.finderFinished(provider: "fishAudio")
        #expect(model.finderResults["fishAudio"] == [])
        #expect(model.finderMessages["fishAudio"] == VoiceFinderCopy.alreadyListed)
        // A search with something new clears the line.
        model.finderQueries["fishAudio"] = "calm"
        model.findVoices(provider: "fishAudio")
        await model.finderFinished(provider: "fishAudio")
        #expect(model.finderResults["fishAudio"]?.map(\.id) == ["fish-1"] && model.finderMessages["fishAudio"] == nil)
    }

    /// Clearing a provider's search forgets what was typed and found, and a search still under way, and leaves the
    /// other providers' searches as they are.
    @Test func clearingASearchForgetsItAndOnlyIt() async {
        let finder = FakeFinder()
        finder.library = [tile("fish-1", "Calm Narrator"), tile("fish-2", "Calm Teacher")]
        let model = make(finder)
        model.finderQueries["fishAudio"] = "calm"
        model.findVoices(provider: "fishAudio")
        await model.finderFinished(provider: "fishAudio")
        model.finderQueries["elevenLabs"] = "rachel"
        #expect(model.finderResults["fishAudio"]?.count == 2)

        model.clearFinder(provider: "fishAudio")
        #expect(model.finderQueries["fishAudio"] == nil && model.finderResults["fishAudio"] == nil && model.finderMessages["fishAudio"] == nil)
        #expect(model.finderQueries["elevenLabs"] == "rachel")

        // A search under way is dropped: what it finds does not come back.
        model.finderQueries["fishAudio"] = "zzz"
        model.findVoices(provider: "fishAudio")
        #expect(model.finderBusy == ["fishAudio"])
        model.clearFinder(provider: "fishAudio")
        #expect(model.finderBusy.isEmpty)
        await model.finderFinished(provider: "fishAudio")
        try? await Task.sleep(nanoseconds: 20_000_000)
        #expect(model.finderResults["fishAudio"] == nil && model.finderMessages["fishAudio"] == nil)
    }

    @Test func removingAnAddedVoiceMovesSpeechToTheFirstLeftAndALoadedOneStays() async {
        let finder = FakeFinder()
        finder.kept = [tile("fish-1", "Calm Narrator")]
        let store = InMemorySettingsStore()
        let model = make(finder, store: store)
        model.selectVoice("fish-1")
        model.removeVoice(model.sections[0].voices[0], provider: "fishAudio")  // Loaded by the app: not removable.
        #expect(model.sections[0].voices.count == 2)
        model.removeVoice(model.sections[0].voices[1], provider: "fishAudio")
        #expect(model.sections[0].voices.map(\.id) == ["fish-loaded"])
        #expect(model.selectedVoiceID == "fish-loaded" && store.string(forKey: SettingsKey.voiceID) == "fish-loaded")
    }

    @Test func withoutAFinderThePageIsAsBeforeAndTheBoxLaysOut() {
        let plain = VoiceSettingsModel(store: InMemorySettingsStore(), services: FakeVoice(), languages: sampleLanguages, sections: sampleVoiceSections)
        plain.finderQueries["fishAudio"] = "calm"
        plain.findVoices(provider: "fishAudio")
        #expect(plain.finderBusy.isEmpty && plain.finderResults.isEmpty)
        #expect(sampleVoiceSections[0].finder == nil && !sampleVoiceSections[0].voices[0].isRemovable)
        let model = make(FakeFinder())
        #expect(fittingSize(VoiceFinderBox(model: model, info: info)).height > 20)
    }

    /// A section whose voices arrive over the network says why it is empty, and only while it is.
    @Test func anEmptySectionShowsItsNoteOnlyWhileItHasNoVoice() {
        var section = VoiceTileSection(title: "FISH AUDIO VOICES", voices: [], emptyNote: "No voices loaded yet.", finder: info)
        #expect(section.shownEmptyNote == "No voices loaded yet.")
        section.voices = [tile("fish-loaded", "Bright Guide", removable: false)]
        #expect(section.shownEmptyNote == nil && section.emptyNote == "No voices loaded yet.")
        // A section without a note shows none, with or without voices.
        #expect(VoiceTileSection(title: "VOICES", voices: []).shownEmptyNote == nil)
        #expect(sampleVoiceSections.allSatisfy { $0.shownEmptyNote == nil })
    }
}

/// A voice provider's speech model on the voices card.
@MainActor
@Suite struct KeyRingSpeechModelTests {
    @Test func theCardShowsAndPicksTheProvidersSpeechModel() {
        let services = FakeKeyRing()
        services.offersModels = false
        services.speech = ["anthropic": [DeveloperModelChoice(id: "free", label: "Free"), DeveloperModelChoice(id: "paid", label: "Paid")]]
        let card = KeyRingCardModel(title: KeyRingCopy.voiceTitle, detail: KeyRingCopy.voiceDetail, services: services)
        #expect(card.speechModels.map(\.id) == ["free", "paid"] && card.chosenSpeechModelID == nil)
        card.chooseSpeechModel("nonsense")
        #expect(services.chosenSpeech.isEmpty)
        card.chooseSpeechModel("paid")
        #expect(services.chosenSpeech["anthropic"] == "paid" && card.chosenSpeechModelID == "paid")
        // A provider with no speech models shows none.
        card.selectProvider("openai")
        #expect(card.speechModels.isEmpty)
    }
}
