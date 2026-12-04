import AppKit
import Foundation
import SettingsKit
import SwiftUI
import Testing
@testable import OnboardingKit

/// A key card's services held in memory: which provider is picked, which have a key, and the models each lists.
@MainActor
private final class FakeSetupKeys: KeyRingSettingsServices {
    struct Refused: Error {}
    var providers: [KeyRingProviderOption]
    var selectedProviderID: String
    var keys: [String: KeyRingSavedKey] = [:]
    /// Every key handed over to be stored, so a test can check it went nowhere else.
    var stored: [String] = []
    var offersModels: Bool
    var catalog: [String: [DeveloperModelChoice]] = [:]
    var chosen: [String: String] = [:]
    var endpoints: [String: String] = [:]
    var speech: [String: [DeveloperModelChoice]] = [:]
    var chosenSpeech: [String: String] = [:]
    /// Providers whose model list cannot be loaded just now, as when the Mac is offline.
    var failing: Set<String> = []
    var loads = 0

    init(providers: [KeyRingProviderOption], offersModels: Bool) {
        self.providers = providers
        self.offersModels = offersModels
        selectedProviderID = providers[0].id
    }

    func selectProvider(_ id: String) { selectedProviderID = id }
    func savedKey(provider: String) -> KeyRingSavedKey? { keys[provider] }
    func saveKey(_ raw: String, provider: String) throws {
        stored.append(raw)
        keys[provider] = KeyRingSavedKey(hint: String(raw.suffix(4)), revision: "r\(stored.count)")
    }
    func removeKey(provider: String) throws { keys[provider] = nil }
    func loadModels(provider: String) async throws -> [DeveloperModelChoice] {
        loads += 1
        if failing.contains(provider) { throw Refused() }
        return catalog[provider] ?? []
    }
    func chosenModelID(provider: String) -> String? { chosen[provider] }
    func chooseModel(_ id: String, provider: String) { chosen[provider] = id }
    func speechModels(provider: String) -> [DeveloperModelChoice] { speech[provider] ?? [] }
    func chosenSpeechModelID(provider: String) -> String? { chosenSpeech[provider] }
    func chooseSpeechModel(_ id: String, provider: String) { chosenSpeech[provider] = id }
    func endpoint(provider: String) -> String? { endpoints[provider] }
    func saveEndpoint(_ text: String, provider: String) throws {
        guard text.contains("://") else { throw Refused() }
        endpoints[provider] = text
    }
}

@MainActor
private final class FakeVoicePlayer: VoiceSettingsServices {
    var played: [String] = []
    var stops = 0
    var prefetches = 0
    func previewVoice(id: String, speed: Double) { played.append(id) }
    func setPreviewRate(_ rate: Double) {}
    func stopPreview() { stops += 1 }
    func prefetchPreviews(for voiceIDs: [String]) { prefetches += 1 }
}

/// What a test types into the setup rows, held outside the view so the test can read it back.
@MainActor
private final class TypedBox {
    var draft = SetupDraft()
}

/// The ids the app's key cards use for their providers. The setup pages' wording is looked up by these.
private let modelProviderIDs = ["anthropic", "openai", "gemini", "custom"]
private let voiceProviderIDs = ["gemini", "openai", "fishAudio", "deepgram", "elevenLabs"]

/// Setup models over in-memory fakes, and an intro view model that uses them and records its events.
@MainActor
private final class SetupRig {
    let modelKeys = FakeSetupKeys(
        providers: [
            KeyRingProviderOption(id: "anthropic", name: "Anthropic", placeholder: "Anthropic API key", detail: "Requests go to Anthropic."),
            KeyRingProviderOption(id: "openai", name: "OpenAI", placeholder: "OpenAI API key", detail: "Requests go to OpenAI."),
            KeyRingProviderOption(id: "gemini", name: "Google Gemini", placeholder: "Gemini API key"),
            KeyRingProviderOption(id: "custom", name: "Custom endpoint", placeholder: "API key (optional)", detail: "Any server.", endpointPlaceholder: "http://localhost:11434/v1"),
        ], offersModels: true)
    let voiceKeys = FakeSetupKeys(
        providers: voiceProviderIDs.map { KeyRingProviderOption(id: $0, name: $0.capitalized, placeholder: "\($0) API key", detail: "Spoken lines go to \($0).") },
        offersModels: false)
    let player = FakeVoicePlayer()
    let store = InMemorySettingsStore()
    let setup: OnboardingSetupModels
    var events: [OnboardingEvent] = []

    init() {
        modelKeys.catalog = [
            "anthropic": [DeveloperModelChoice(id: "claude-a", label: "Claude A"), DeveloperModelChoice(id: "claude-b", label: "Claude B")],
            "custom": [DeveloperModelChoice(id: "llama", label: "llama")],
        ]
        let voices = VoiceSettingsModel(store: store, services: player, languages: [], sections: [])
        setup = OnboardingSetupModels(
            modelKeys: KeyRingCardModel(title: KeyRingCopy.llmTitle, detail: KeyRingCopy.llmDetail, services: modelKeys),
            voiceKeys: KeyRingCardModel(title: KeyRingCopy.voiceTitle, detail: KeyRingCopy.voiceDetail, services: voiceKeys),
            voices: voices)
    }

    /// The voices the voice page lists, as the app would supply them once a key is saved.
    func offerVoices(_ names: [String]) {
        let section = VoiceTileSection(title: "VOICES", voices: names.map {
            VoiceTileOption(id: $0.lowercased(), displayName: $0, subtitle: "", iconSystemName: "waveform", iconRed: 1, iconGreen: 1, iconBlue: 1)
        })
        setup.voices.currentSections = { return [section] }
    }

    func intro(withSetup: Bool = true) -> PreSignInIntroViewModel {
        let model = PreSignInIntroViewModel(clock: TestClock())
        if withSetup { model.setup = setup }
        model.onEvent = { [weak self] in self?.events.append($0) }
        return model
    }

    /// Saves a key on the model page, waits for its models and picks one: everything the page asks for.
    func connectModel(key: String = "sk-test-model-key-0001", model: String = "claude-a") async {
        setup.modelKeys.saveKey(key)
        await setup.modelKeys.modelsLoaded()
        setup.modelKeys.chooseModel(model)
    }
}

@Suite struct SetupReadinessTests {
    @Test func theModelPageIsReadyOnceConnectedWithAModelChosen() {
        let rows: [(connected: Bool, state: KeyRingModelsState, chosen: String?, endpoint: Bool, ready: Bool)] = [
            (false, .hidden, nil, false, false),
            (false, .loaded, "claude-a", false, false),
            (false, .failed, nil, false, false),
            (true, .loading, nil, false, false),
            (true, .loaded, nil, false, false),
            (true, .loaded, "claude-a", false, true),
            // A saved key whose provider could not list its models just now: the person is not held here for that.
            (true, .failed, nil, false, true),
            // A server at an address has no model to fall back on, so its name is still needed.
            (true, .failed, nil, true, false),
            (true, .loading, nil, true, false),
            // A model typed by hand for a server that could not list its own.
            (true, .failed, "my-model", true, true),
            // A card that lists no models asks for the connection alone.
            (true, .hidden, nil, false, true),
        ]
        for row in rows {
            #expect(
                SetupReadiness.model(isConnected: row.connected, modelsState: row.state, chosenModelID: row.chosen, usesEndpoint: row.endpoint) == row.ready,
                "connected \(row.connected), \(row.state), chosen \(row.chosen ?? "none"), endpoint \(row.endpoint)")
        }
    }

    /// Continue is on only once the chosen provider has its key; until then the page offers a skip. The skip promises
    /// the Mac's voice only when that is what the person will hear. With another saved key that can speak, it is a
    /// plain skip and the event does not say `system`.
    @Test func theVoiceSkipSaysWhatWillSpeak() {
        #expect(SetupReadiness.voiceSkip(hasSavedKey: true, anyVoiceKey: true) == nil)
        #expect(SetupReadiness.voiceSkip(hasSavedKey: true, anyVoiceKey: false) == nil)
        #expect(SetupReadiness.voiceSkip(hasSavedKey: false, anyVoiceKey: false) == .macVoice)
        #expect(SetupReadiness.voiceSkip(hasSavedKey: false, anyVoiceKey: true) == .savedVoice)
        #expect(VoiceSetupSkip.macVoice.title == "Use my Mac's voice")
        #expect(VoiceSetupSkip.macVoice.eventProvider == "system")
        #expect(VoiceSetupSkip.macVoice.hint == "Save a key to continue, or use your Mac's voice.")
        #expect(VoiceSetupSkip.savedVoice.title == "Skip for now")
        #expect(VoiceSetupSkip.savedVoice.eventProvider == "saved_key")
        #expect(VoiceSetupSkip.savedVoice.hint == "Save a key to continue, or skip for now.")
    }

    /// What is typed and not saved goes when the provider changes, and the key text goes the moment it is stored.
    @Test func theDraftDropsWhatWasTyped() {
        var draft = SetupDraft(key: "sk-test-typed-key-11aa", replacingKey: true, address: "http://localhost:1/v1", changingAddress: true, typedModel: "my-model")
        draft.providerChanged()
        #expect(draft == SetupDraft())

        draft = SetupDraft(key: "sk-test-typed-key-11aa", replacingKey: true, address: "http://localhost:1/v1", changingAddress: true, typedModel: "my-model")
        draft.keySaved()
        #expect(draft.key.isEmpty && !draft.replacingKey)
        // Saving the key leaves the rest of what is being typed alone.
        #expect(draft.address == "http://localhost:1/v1" && draft.changingAddress && draft.typedModel == "my-model")
        draft.addressSaved()
        #expect(draft.address.isEmpty && !draft.changingAddress && draft.typedModel == "my-model")
    }

    /// VoiceOver hears a menu's name and, as its value, the entry it shows.
    @Test func aMenuSpeaksItsChoice() {
        let options = [OnboardingMenuField.Option(id: "a", label: "Claude A"), OnboardingMenuField.Option(id: "b", label: "Claude B")]
        #expect(OnboardingMenuField(options: options, selectedID: "b", placeholder: "Choose a model", onSelect: { _ in }).shownLabel == "Claude B")
        #expect(OnboardingMenuField(options: options, selectedID: nil, placeholder: "Choose a model", onSelect: { _ in }).shownLabel == "Choose a model")
        #expect(OnboardingMenuField(options: options, selectedID: "gone", placeholder: "Choose a model", onSelect: { _ in }).shownLabel == "Choose a model")
    }

    /// The hint on a Continue that is off names what is missing: a provider reached at an address needs the address.
    @Test func theModelHintNamesWhatIsMissing() {
        #expect(SetupCopy.needsModel(usesEndpoint: false) == "Save a key and choose a model to continue.")
        #expect(SetupCopy.needsModel(usesEndpoint: true) == "Save the address and choose a model to continue.")
    }

    @Test func everyProviderHasAShortLine() {
        func words(_ line: String) -> Int { line.split(separator: " ").filter { $0 != "·" }.count }
        for id in modelProviderIDs {
            #expect(!SetupCopy.modelProviderLine(id: id).isEmpty, "model provider \(id)")
            #expect(words(SetupCopy.modelProviderLine(id: id)) <= SetupCopy.providerLineWordLimit, "model provider \(id)")
        }
        for id in voiceProviderIDs {
            #expect(!SetupCopy.voiceProviderLine(id: id).isEmpty, "voice provider \(id)")
            #expect(words(SetupCopy.voiceProviderLine(id: id)) <= SetupCopy.providerLineWordLimit, "voice provider \(id)")
        }
        #expect(SetupCopy.modelProviderLine(id: "someone-new").isEmpty)
        #expect(SetupCopy.voiceProviderLine(id: "someone-new").isEmpty)
        // The two cards have their own wording for a provider on both.
        #expect(SetupCopy.modelProviderLine(id: "openai") != SetupCopy.voiceProviderLine(id: "openai"))
    }
}

@MainActor
@Suite struct SetupFlowTests {
    @Test func getStartedOpensTheModelPageWhetherOrNotAKeyIsSaved() {
        for connected in [false, true] {
            let model = PreSignInIntroViewModel(isConnected: connected, clock: TestClock())
            var events: [OnboardingEvent] = []
            model.onEvent = { events.append($0) }
            model.continueFromWelcome()
            #expect(model.step == .modelSetup)
            #expect(events == [OnboardingEvent("intro_cta", ["action": "start"])])
            // A second press that lands after the page changed does nothing.
            model.continueFromWelcome()
            #expect(model.step == .modelSetup && events.count == 1)
        }
    }

    /// The setup models are made when the person leaves the welcome page, once, and not before.
    @Test func setupModelsAreAskedForOnLeavingTheWelcomePage() {
        let rig = SetupRig()
        let model = rig.intro(withSetup: false)
        var asks = 0
        model.loadSetup = {
            asks += 1
            return rig.setup
        }
        #expect(asks == 0 && model.setup == nil)
        model.continueFromWelcome()
        #expect(asks == 1)
        #expect(model.setup?.modelKeys === rig.setup.modelKeys)
        model.goBack()
        model.continueFromWelcome()
        #expect(asks == 1)
    }

    @Test func aConnectionIsRecordedWithoutMovingThePage() async {
        let rig = SetupRig()
        let model = rig.intro()
        #expect(!model.isConnected)
        model.connectionChanged(true)
        #expect(model.isConnected && model.step == .whatIsHelpii)
        model.continueFromWelcome()
        model.connectionChanged(false)
        #expect(!model.isConnected && model.step == .modelSetup)
        model.connectionChanged(true)
        #expect(model.isConnected && model.step == .modelSetup)
        await rig.connectModel()
        model.continueFromModel()
        model.connectionChanged(false)
        model.connectionChanged(true)
        #expect(model.step == .voiceSetup)
        #expect(rig.events.map(\.name) == ["intro_cta", "continue_model_setup"])
    }

    @Test func theModelPageHoldsUntilAKeyIsSavedAndAModelChosen() async {
        let rig = SetupRig()
        let model = rig.intro()
        model.continueFromWelcome()
        let card = rig.setup.modelKeys

        // No key yet.
        #expect(!model.isModelSetupReady)
        model.continueFromModel()
        #expect(model.step == .modelSetup)

        // A key, and its models still loading.
        #expect(card.saveKey("sk-test-model-key-0001"))
        #expect(card.modelsState == .loading && !model.isModelSetupReady)
        model.continueFromModel()
        #expect(model.step == .modelSetup)

        // Models listed, none chosen.
        await card.modelsLoaded()
        #expect(card.modelsState == .loaded && card.models.count == 2 && !model.isModelSetupReady)
        model.continueFromModel()
        #expect(model.step == .modelSetup)
        #expect(rig.events.map(\.name) == ["intro_cta"])

        card.chooseModel("claude-b")
        #expect(model.isModelSetupReady)
        model.continueFromModel()
        #expect(model.step == .voiceSetup)
        #expect(rig.events.last == OnboardingEvent("continue_model_setup", ["provider": "anthropic"]))
        #expect(rig.modelKeys.chosen == ["anthropic": "claude-b"])
        // The page was left: pressing again changes nothing.
        model.continueFromModel()
        #expect(model.step == .voiceSetup && rig.events.count == 2)
    }

    /// An address provider needs no key: its address connects it, and a model can be typed.
    @Test func anAddressProviderIsReadyWithItsAddressAndAModel() async {
        let rig = SetupRig()
        let model = rig.intro()
        model.continueFromWelcome()
        let card = rig.setup.modelKeys
        card.selectProvider("custom")
        #expect(card.usesEndpoint && !model.isModelSetupReady)
        #expect(card.saveEndpoint("http://localhost:11434/v1"))
        await card.modelsLoaded()
        #expect(!model.isModelSetupReady)
        #expect(card.chooseTypedModel("my-model"))
        #expect(model.isModelSetupReady)
        model.continueFromModel()
        #expect(model.step == .voiceSetup)
        #expect(rig.events.last == OnboardingEvent("continue_model_setup", ["provider": "custom"]))
        #expect(rig.modelKeys.stored.isEmpty)
    }

    /// Settings can change the key while the intro is open: each setup page shows what is saved when it is reached.
    @Test func eachSetupPageReadsWhatIsSavedWhenItIsReached() async {
        let rig = SetupRig()
        let model = rig.intro()
        rig.modelKeys.selectedProviderID = "openai"
        #expect(rig.setup.modelKeys.providerID == "anthropic")
        model.continueFromWelcome()
        #expect(rig.setup.modelKeys.providerID == "openai")

        rig.modelKeys.selectedProviderID = "anthropic"
        model.stepChanged()
        await rig.connectModel()
        rig.voiceKeys.selectedProviderID = "fishAudio"
        rig.offerVoices(["Mira", "Kore"])
        #expect(rig.player.prefetches == 0)
        model.continueFromModel()
        #expect(model.step == .voiceSetup)
        #expect(rig.setup.voiceKeys.providerID == "fishAudio")
        #expect(rig.setup.voices.sections.flatMap(\.voices).map(\.displayName) == ["Mira", "Kore"])
        #expect(rig.player.prefetches == 1)
    }

    @Test func skippingTheVoiceKeepsTheMacsVoiceAndSaysSo() async {
        let rig = SetupRig()
        let model = rig.intro()
        model.continueFromWelcome()
        await rig.connectModel()
        model.continueFromModel()
        #expect(model.step == .voiceSetup)

        // Continue is not offered without a key, and does nothing if asked.
        model.continueFromVoice(skipped: false)
        #expect(model.step == .voiceSetup && rig.events.count == 2)

        model.continueFromVoice(skipped: true)
        #expect(model.step == .whereHeardAbout)
        #expect(rig.events.last == OnboardingEvent("continue_voice_setup", ["provider": "system"]))
        #expect(rig.voiceKeys.stored.isEmpty)
        // A sample still playing stops with the page.
        #expect(rig.player.stops == 1)
    }

    @Test func continuingWithAVoiceKeyNamesItsProvider() async {
        let rig = SetupRig()
        let model = rig.intro()
        model.continueFromWelcome()
        await rig.connectModel()
        model.continueFromModel()
        let card = rig.setup.voiceKeys
        card.selectProvider("openai")
        #expect(card.saveKey("sk-test-voice-key-0002"))
        rig.offerVoices(["Cedar", "Marin"])
        rig.setup.voices.pageAppeared()
        rig.setup.voices.selectVoice("marin")
        #expect(rig.player.played == ["marin"])
        #expect(rig.store.string(forKey: SettingsKey.voiceID) == "marin")

        model.continueFromVoice(skipped: false)
        #expect(model.step == .whereHeardAbout)
        #expect(rig.events.last == OnboardingEvent("continue_voice_setup", ["provider": "openai"]))
        #expect(rig.player.stops == 1)
        // The voice picked on the page is still the one saved.
        #expect(rig.setup.voices.effectiveVoiceID == "marin")
    }

    @Test func backFromTheVoicePageStopsASample() async {
        let rig = SetupRig()
        let model = rig.intro()
        model.continueFromWelcome()
        await rig.connectModel()
        model.continueFromModel()
        #expect(rig.player.stops == 0)
        model.goBack()
        #expect(model.step == .modelSetup && rig.player.stops == 1)
        // Back from the model page has no sample to stop.
        model.goBack()
        #expect(model.step == .whatIsHelpii && rig.player.stops == 1)
    }

    /// Without setup models (tests, previews) the two pages have nothing to wait for.
    @Test func withoutSetupModelsBothPagesLetThePersonOn() {
        let rig = SetupRig()
        let model = rig.intro(withSetup: false)
        model.continueFromWelcome()
        #expect(model.isModelSetupReady)
        model.continueFromModel()
        #expect(model.step == .voiceSetup)
        #expect(rig.events.last == OnboardingEvent("continue_model_setup"))
        model.continueFromVoice(skipped: false)
        #expect(model.step == .whereHeardAbout)
        #expect(rig.events.last == OnboardingEvent("continue_voice_setup", ["provider": "system"]))
    }

    /// A provider that cannot list its models just now (the Mac offline, an outage) does not hold a saved key on the
    /// model page: Continue works, and the list can still be asked for again.
    @Test func aModelListThatFailsDoesNotHoldASavedKey() async {
        let rig = SetupRig()
        let model = rig.intro()
        model.continueFromWelcome()
        let card = rig.setup.modelKeys
        rig.modelKeys.failing = ["anthropic"]

        #expect(card.saveKey("sk-test-model-key-0001"))
        #expect(card.modelsState == .loading && !model.isModelSetupReady)
        await card.modelsLoaded()
        #expect(card.modelsState == .failed && card.chosenModelID == nil)
        #expect(model.isModelSetupReady)

        // Try again asks once more; while it loads the page waits, and a second failure leaves it ready again.
        let asked = rig.modelKeys.loads
        card.retryModels()
        #expect(card.modelsState == .loading && !model.isModelSetupReady)
        await card.modelsLoaded()
        #expect(rig.modelKeys.loads == asked + 1 && card.modelsState == .failed)

        // The provider answers this time: the list arrives and a model has to be chosen like any other time.
        rig.modelKeys.failing = []
        card.retryModels()
        await card.modelsLoaded()
        #expect(card.modelsState == .loaded && card.models.count == 2 && !model.isModelSetupReady)

        rig.modelKeys.failing = ["anthropic"]
        card.retryModels()
        await card.modelsLoaded()
        model.continueFromModel()
        #expect(model.step == .voiceSetup)
        #expect(rig.events.last == OnboardingEvent("continue_model_setup", ["provider": "anthropic"]))
    }

    /// Someone who already has a key and a model sees the intro again with no network: the saved key lets them on.
    @Test func aSavedKeyGetsPastTheModelPageOffline() async {
        let rig = SetupRig()
        rig.modelKeys.keys["anthropic"] = KeyRingSavedKey(hint: "0001", revision: "saved-before")
        rig.modelKeys.chosen["anthropic"] = "claude-b"
        rig.modelKeys.failing = ["anthropic"]
        let model = rig.intro()
        model.continueFromWelcome()
        await rig.setup.modelKeys.modelsLoaded()
        #expect(rig.setup.modelKeys.modelsState == .failed)
        #expect(model.isModelSetupReady)
        model.continueFromModel()
        #expect(model.step == .voiceSetup)
        // Nothing was typed or stored on the way, and the model chosen before is still the one saved.
        #expect(rig.modelKeys.stored.isEmpty && rig.modelKeys.chosen == ["anthropic": "claude-b"])
    }

    /// A server at an address has no model to fall back on: when its list fails, the page waits for a typed name.
    @Test func anAddressProviderWhoseListFailsStillNeedsAModel() async {
        let rig = SetupRig()
        let model = rig.intro()
        model.continueFromWelcome()
        let card = rig.setup.modelKeys
        rig.modelKeys.failing = ["custom"]
        card.selectProvider("custom")
        #expect(card.saveEndpoint("http://localhost:11434/v1"))
        await card.modelsLoaded()
        #expect(card.modelsState == .failed && !model.isModelSetupReady)
        model.continueFromModel()
        #expect(model.step == .modelSetup)
        #expect(card.chooseTypedModel("my-model"))
        #expect(model.isModelSetupReady)
    }

    /// The page stops being ready when what made it ready goes: the key is removed, or another provider is picked.
    @Test func theModelPageHoldsAgainOnceTheKeyIsGone() async {
        let rig = SetupRig()
        let model = rig.intro()
        model.continueFromWelcome()
        let card = rig.setup.modelKeys
        await rig.connectModel()
        #expect(model.isModelSetupReady)

        card.selectProvider("openai")
        #expect(!model.isModelSetupReady)
        model.continueFromModel()
        #expect(model.step == .modelSetup)

        card.selectProvider("anthropic")
        await card.modelsLoaded()
        #expect(model.isModelSetupReady)
        card.removeKey()
        #expect(card.saved == nil && !model.isModelSetupReady)
        model.continueFromModel()
        #expect(model.step == .modelSetup)
        #expect(rig.events.map(\.name) == ["intro_cta"])
    }

    /// Replace saves a new key, so the list is asked for again with it: the page waits while it loads, and the model
    /// chosen before is kept when the new key reaches it too.
    @Test func replacingTheKeyLoadsTheModelsAgain() async {
        let rig = SetupRig()
        let model = rig.intro()
        model.continueFromWelcome()
        let card = rig.setup.modelKeys
        await rig.connectModel(model: "claude-b")
        let first = card.saved?.revision
        let asked = rig.modelKeys.loads

        #expect(card.saveKey("sk-test-model-key-0002"))
        #expect(card.saved?.revision != first)
        #expect(card.modelsState == .loading && !model.isModelSetupReady)
        await card.modelsLoaded()
        #expect(rig.modelKeys.loads == asked + 1)
        #expect(card.chosenModelID == "claude-b" && model.isModelSetupReady)
        #expect(rig.modelKeys.stored == ["sk-test-model-key-0001", "sk-test-model-key-0002"])
    }

    /// Continue on the voice page stops working when the voice key is removed, as Settings can do beside the intro.
    @Test func theVoicePageHoldsAgainOnceItsKeyIsGone() async {
        let rig = SetupRig()
        let model = rig.intro()
        model.continueFromWelcome()
        await rig.connectModel()
        model.continueFromModel()
        let card = rig.setup.voiceKeys
        #expect(card.saveKey("vk-test-voice-key-0005"))
        #expect(SetupReadiness.voiceSkip(card) == nil)
        card.removeKey()
        #expect(SetupReadiness.voiceSkip(card) == .macVoice)
        model.continueFromVoice(skipped: false)
        #expect(model.step == .voiceSetup)
        #expect(rig.events.map(\.name) == ["intro_cta", "continue_model_setup"])
    }

    /// With a key saved for another voice provider, skipping keeps that provider's voice. The button does not promise
    /// the Mac's voice then, and the event does not report it.
    @Test func skippingWithAnotherVoiceKeySavedDoesNotClaimTheMacsVoice() async {
        let rig = SetupRig()
        let model = rig.intro()
        model.continueFromWelcome()
        await rig.connectModel()
        model.continueFromModel()
        let card = rig.setup.voiceKeys
        card.selectProvider("openai")
        #expect(card.saveKey("vk-test-voice-key-0006"))
        #expect(card.hasAnySavedKey)

        // Another card is picked, one with no key.
        card.selectProvider("fishAudio")
        #expect(card.saved == nil && card.hasAnySavedKey)
        #expect(SetupReadiness.voiceSkip(card) == .savedVoice)
        model.continueFromVoice(skipped: false)
        #expect(model.step == .voiceSetup)
        model.continueFromVoice(skipped: true)
        #expect(model.step == .whereHeardAbout)
        #expect(rig.events.last == OnboardingEvent("continue_voice_setup", ["provider": "saved_key"]))
    }

    /// A skip that arrives once the chosen provider has its key counts as Continue and names that provider.
    @Test func aSkipWithTheKeySavedNamesTheProvider() async {
        let rig = SetupRig()
        let model = rig.intro()
        model.continueFromWelcome()
        await rig.connectModel()
        model.continueFromModel()
        #expect(!rig.setup.voiceKeys.hasAnySavedKey)
        #expect(rig.setup.voiceKeys.saveKey("vk-test-voice-key-0007"))
        model.continueFromVoice(skipped: true)
        #expect(model.step == .whereHeardAbout)
        #expect(rig.events.last == OnboardingEvent("continue_voice_setup", ["provider": "gemini"]))
    }

    /// The key card is the one Settings shows, and Settings can be open beside the intro. When the provider changes
    /// there, a key typed here for the last provider must not stay in the field, where Save would store it under the
    /// new one.
    @Test func aProviderChangedFromOutsideClearsWhatWasTyped() async {
        let rig = SetupRig()
        let card = rig.setup.modelKeys
        let typed = TypedBox()
        let rows = VStack {
            SetupKeyRows(card: card, accent: .blue, line: SetupCopy.modelProviderLine, draft: Binding(get: { typed.draft }, set: { typed.draft = $0 }))
        }
        let host = NSHostingView(rootView: rows.frame(width: 402))
        host.layoutSubtreeIfNeeded()
        typed.draft = SetupDraft(key: "sk-test-typed-key-22bb", replacingKey: true, address: "", changingAddress: false, typedModel: "my-model")

        // Settings picks another provider: the services change, and both cards read them again.
        rig.modelKeys.selectedProviderID = "openai"
        card.refresh()
        #expect(card.providerID == "openai")
        for _ in 0..<400 where typed.draft != SetupDraft() {
            host.layoutSubtreeIfNeeded()
            try? await Task.sleep(nanoseconds: 5_000_000)
        }
        #expect(typed.draft == SetupDraft())
        #expect(rig.modelKeys.stored.isEmpty)
    }

    /// The typed keys go to the key cards' services and nowhere else: no event names or carries them.
    @Test func noEventCarriesATypedKey() async {
        let modelKey = "sk-test-model-key-73c1"
        let voiceKey = "vk-test-voice-key-9a2e"
        let rig = SetupRig()
        let model = rig.intro()
        model.continueFromWelcome()
        await rig.connectModel(key: "  \(modelKey)\n")
        model.continueFromModel()
        #expect(rig.setup.voiceKeys.saveKey(voiceKey))
        model.continueFromVoice(skipped: false)
        model.pick(.other)
        model.flow.setOtherDetail("a friend told me")
        model.submitOther()
        model.pickColor(1)
        await model.waitForHatch()

        #expect(rig.modelKeys.stored == [modelKey])
        #expect(rig.voiceKeys.stored == [voiceKey])
        #expect(rig.events.map(\.name) == ["intro_cta", "continue_model_setup", "continue_voice_setup", "submit_discovery_channel_other", "pick_color"])
        for event in rig.events {
            let text = ([event.name] + event.properties.keys + event.properties.values).joined(separator: " ")
            for secret in [modelKey, voiceKey, String(modelKey.suffix(4)), String(voiceKey.suffix(4))] {
                #expect(!text.contains(secret), "event \(event.name)")
            }
        }
        #expect(rig.events[1].properties == ["provider": "anthropic"])
        #expect(rig.events[2].properties == ["provider": "gemini"])
        // The card shows a saved key by its ending only.
        #expect(rig.setup.modelKeys.saved?.hint == "73c1")
    }
}

/// Offscreen layout only: hosting views are never placed in a window.
@MainActor
@Suite struct SetupLayoutTests {
    private func fit<V: View>(_ view: V) -> CGSize {
        let host = NSHostingView(rootView: view)
        host.layoutSubtreeIfNeeded()
        return host.fittingSize
    }

    private func introView(_ model: PreSignInIntroViewModel) -> some View {
        PreSignInIntroModalView(model: model, colors: [.red, .blue, .green], accent: .blue)
    }

    @Test func theIntroIsSixHundredWideOnTheWelcomeAndSetupPages() async {
        for withSetup in [false, true] {
            let rig = SetupRig()
            let model = rig.intro(withSetup: withSetup)
            #expect(fit(introView(model)).width == 600, "welcome, setup \(withSetup)")
            model.continueFromWelcome()
            #expect(fit(introView(model)).width == 600, "model page, setup \(withSetup)")
            if withSetup {
                await rig.connectModel()
                #expect(fit(introView(model)).width == 600, "model page with a key, setup \(withSetup)")
            }
            model.continueFromModel()
            #expect(model.step == .voiceSetup)
            #expect(fit(introView(model)).width == 600, "voice page, setup \(withSetup)")
            if withSetup {
                rig.setup.voiceKeys.saveKey("vk-test-voice-key-0003")
                rig.offerVoices(["Kore", "Puck"])
                rig.setup.voices.pageAppeared()
                #expect(fit(introView(model)).width == 600, "voice page with a key, setup \(withSetup)")
            }
        }
    }

    /// The rest of the intro keeps the same width, and no page is shorter than the panel it opens in.
    @Test func everyReachedPageIsSixHundredWideAndAtLeastThePanelsHeight() {
        let rig = SetupRig()
        let model = rig.intro(withSetup: false)
        var seen: [PreSignInIntroStep] = []
        func check() {
            seen.append(model.step)
            let size = fit(introView(model))
            #expect(size.width == IntroWindowMetrics.width, "step \(model.step)")
            #expect(size.height >= OnboardingPanelSpec.intro.contentSize.height, "step \(model.step)")
        }
        check()
        model.continueFromWelcome()
        check()
        model.continueFromModel()
        check()
        model.continueFromVoice(skipped: true)
        check()
        _ = model.flow.pick(.other)
        check()
        model.submitOther()
        check()
        model.pickColor(0)
        check()
        #expect(seen == [.whatIsHelpii, .modelSetup, .voiceSetup, .whereHeardAbout, .whereHeardAbout, .openHelpii, .hatched])
    }

    /// A provider with a long note, an address row and every optional row still fits a small screen: past a point the
    /// working area scrolls and the window stops growing.
    @Test func theSetupPagesStayWithinASmallScreen() async {
        let limit: CGFloat = 600
        let longNote = String(repeating: "Everything this app sends goes to that address, screenshots included. ", count: 30)

        let rig = SetupRig()
        rig.modelKeys.providers[3].detail = longNote
        let model = rig.intro()
        model.continueFromWelcome()
        rig.setup.modelKeys.selectProvider("custom")
        #expect(rig.setup.modelKeys.saveEndpoint("http://localhost:11434/v1"))
        await rig.setup.modelKeys.modelsLoaded()
        #expect(rig.setup.modelKeys.chooseTypedModel("my-model"))
        let modelPage = fit(introView(model))
        #expect(modelPage.width == 600 && modelPage.height <= limit, "model page is \(modelPage.height) tall")

        model.continueFromModel()
        rig.voiceKeys.providers[2].detail = longNote
        rig.voiceKeys.speech["fishAudio"] = [DeveloperModelChoice(id: "free", label: "Free"), DeveloperModelChoice(id: "paid", label: "Paid")]
        rig.setup.voiceKeys.selectProvider("fishAudio")
        #expect(rig.setup.voiceKeys.saveKey("vk-test-voice-key-0004"))
        rig.offerVoices(["Mira", "Noor"])
        rig.setup.voices.pageAppeared()
        #expect(rig.setup.voiceKeys.speechModels.count == 2)
        let voicePage = fit(introView(model))
        #expect(voicePage.width == 600 && voicePage.height <= limit, "voice page is \(voicePage.height) tall")
    }

    /// A setup page is one height whatever is picked or saved on it. The rows change with the provider and the key,
    /// and a window that changed height with them would move the cards under the pointer.
    @Test func aSetupPageKeepsItsHeightWhateverIsPickedOrSaved() async {
        let rig = SetupRig()
        rig.modelKeys.providers[3].detail = String(repeating: "Everything this app sends goes to that address, screenshots included. ", count: 4)
        rig.voiceKeys.providers[2].detail = String(repeating: "Spoken lines go to this provider on your account. ", count: 5)
        let model = rig.intro()
        model.continueFromWelcome()
        let card = rig.setup.modelKeys

        var heights = [fit(introView(model)).height]
        await rig.connectModel()
        heights.append(fit(introView(model)).height)
        card.selectProvider("custom")
        heights.append(fit(introView(model)).height)
        #expect(card.saveEndpoint("http://localhost:11434/v1"))
        await card.modelsLoaded()
        #expect(card.chooseTypedModel("my-model"))
        heights.append(fit(introView(model)).height)
        card.selectProvider("openai")
        heights.append(fit(introView(model)).height)
        #expect(Set(heights).count == 1, "the model page was \(heights) high")
        #expect(heights[0] > OnboardingPanelSpec.intro.contentSize.height)

        card.selectProvider("anthropic")
        await card.modelsLoaded()
        model.continueFromModel()
        #expect(model.step == .voiceSetup)
        let voiceCard = rig.setup.voiceKeys
        heights = [fit(introView(model)).height]
        voiceCard.selectProvider("fishAudio")
        heights.append(fit(introView(model)).height)
        rig.voiceKeys.speech["fishAudio"] = [DeveloperModelChoice(id: "free", label: "Free"), DeveloperModelChoice(id: "paid", label: "Paid")]
        #expect(voiceCard.saveKey("vk-test-voice-key-0008"))
        rig.offerVoices(["Mira", "Noor"])
        rig.setup.voices.pageAppeared()
        heights.append(fit(introView(model)).height)
        rig.setup.voices.previewFailedID = rig.setup.voices.effectiveVoiceID
        heights.append(fit(introView(model)).height)
        voiceCard.selectProvider("deepgram")
        heights.append(fit(introView(model)).height)
        #expect(Set(heights).count == 1, "the voice page was \(heights) high")
    }

    @Test func theRailFollowsTheStep() {
        var flow = PreSignInIntroFlow()
        #expect(PreSignInIntroModalView.eyebrow(for: flow) == "Step 1 of 6")
        // The step list names the colour step in one word ("Color").
        #expect(PreSignInIntroModalView.railItems(for: flow).map(\.title) == ["Welcome", "Model", "Voice", "About you", "Color", "Hello"])
        #expect(PreSignInIntroModalView.railItems(for: flow).map(\.progress) == [.current, .upcoming, .upcoming, .upcoming, .upcoming, .upcoming])
        flow.begin()
        flow.continueFromModel()
        #expect(PreSignInIntroModalView.eyebrow(for: flow) == "Step 3 of 6")
        let rows = PreSignInIntroModalView.railItems(for: flow)
        #expect(rows.map(\.progress) == [.done, .done, .current, .upcoming, .upcoming, .upcoming])
        // The rows show progress only; none can be pressed.
        #expect(rows.allSatisfy { !$0.isReachable })

        var withLanguage = PreSignInIntroFlow(languageStepEnabled: true)
        withLanguage.begin()
        #expect(PreSignInIntroModalView.eyebrow(for: withLanguage) == "Step 2 of 7")
        #expect(PreSignInIntroModalView.railItems(for: withLanguage).count == 7)
    }
}

/// A voice library to search, held in memory: what it finds, and the voices kept from it.
@MainActor
private final class FakeVoiceLibrary: VoiceFinderServices {
    var library: [VoiceTileOption] = []
    var kept: [VoiceTileOption] = []
    var asked: [String] = []

    func findVoices(provider: String, query: String) async throws -> [VoiceTileOption] {
        asked.append("\(provider):\(query)")
        return library
    }
    func keepVoice(_ voice: VoiceTileOption, provider: String) { kept.append(voice) }
    func removeVoice(id: String, provider: String) { kept.removeAll { $0.id == id } }
}

private func voiceTile(_ id: String, _ name: String, subtitle: String = "", removable: Bool = false) -> VoiceTileOption {
    VoiceTileOption(id: id, displayName: name, subtitle: subtitle, iconSystemName: "waveform", iconRed: 1, iconGreen: 1, iconBlue: 1, isRemovable: removable)
}

/// The placeholders of the text fields a hosting view draws, read off its views.
@MainActor private func fieldPrompts(in view: NSView) -> [String] {
    var prompts: [String] = []
    if let field = view as? NSTextField, field.isEditable { prompts.append(field.placeholderAttributedString?.string ?? field.placeholderString ?? "") }
    for child in view.subviews { prompts += fieldPrompts(in: child) }
    return prompts
}

/// The search under the voice page's Voice row, for a provider whose voices can be searched. Offscreen only: hosting
/// views are never placed in a window, and nothing is clicked; the page's model is driven directly.
@MainActor
@Suite struct VoiceSetupSearchTests {
    private static let searchable: Set<String> = ["fishAudio", "elevenLabs"]

    /// The voice page with a key saved for `provider`, offering two voices, and a section that can be searched for the
    /// providers whose voices can be (as Settings > Voice gives them).
    private func makeRig(provider: String, library: FakeVoiceLibrary) async -> (SetupRig, PreSignInIntroViewModel) {
        let rig = SetupRig()
        let model = rig.intro()
        model.continueFromWelcome()
        await rig.connectModel()
        model.continueFromModel()
        #expect(model.step == .voiceSetup)
        let voices = rig.setup.voices
        voices.finder = library
        voices.currentSections = { [voiceKeys = rig.voiceKeys] in
            let id = voiceKeys.selectedProviderID
            let finder = Self.searchable.contains(id) ? VoiceFinderInfo(providerID: id, placeholder: "Search \(id) voices", notice: "Use a voice only where you have the right to.") : nil
            return [VoiceTileSection(title: "VOICES", voices: [voiceTile("mira", "Mira"), voiceTile("noor", "Noor")] + library.kept, finder: finder)]
        }
        rig.setup.voiceKeys.selectProvider(provider)
        #expect(rig.setup.voiceKeys.saveKey("vk-test-voice-key-5a5a"))
        voices.pageAppeared()
        return (rig, model)
    }

    private func host<V: View>(_ view: V) -> NSHostingView<V> {
        let host = NSHostingView(rootView: view)
        host.layoutSubtreeIfNeeded()
        return host
    }

    private func introView(_ model: PreSignInIntroViewModel) -> some View {
        PreSignInIntroModalView(model: model, colors: [.red, .blue, .green], accent: .blue)
    }

    /// Fish Audio and ElevenLabs show the search; a provider whose voices cannot be searched does not.
    @Test func theSearchRowShowsOnlyForAProviderWhoseVoicesCanBeSearched() async {
        for provider in voiceProviderIDs {
            let (rig, model) = await makeRig(provider: provider, library: FakeVoiceLibrary())
            let finder = VoiceSetupPage.finder(provider: provider, voices: rig.setup.voices)
            #expect((finder != nil) == Self.searchable.contains(provider), "\(provider)")
            #expect(finder?.providerID == (Self.searchable.contains(provider) ? provider : nil))
            // Drawn: the search field is the page's only field, a key being saved.
            let prompts = fieldPrompts(in: host(introView(model)))
            #expect(prompts == (Self.searchable.contains(provider) ? ["Search \(provider) voices"] : []), "\(provider): \(prompts)")
        }
        // Without a way to search there is no search, whatever the section says.
        let (rig, model) = await makeRig(provider: "fishAudio", library: FakeVoiceLibrary())
        rig.setup.voices.finder = nil
        #expect(VoiceSetupPage.finder(provider: "fishAudio", voices: rig.setup.voices) == nil)
        #expect(fieldPrompts(in: host(introView(model))).isEmpty)
        // Nor before the provider has a key: the key field is the page's only field then.
        rig.setup.voices.finder = FakeVoiceLibrary()
        rig.setup.voiceKeys.selectProvider("elevenLabs")
        rig.setup.voices.pageAppeared()
        #expect(fieldPrompts(in: host(introView(model))) == ["elevenLabs API key"])
    }

    /// A search shows the first six results under the field, and the page stays the height it was: the rows scroll
    /// inside the page's working area.
    @Test func resultsShowUnderTheFieldAndThePageKeepsItsHeight() async throws {
        let library = FakeVoiceLibrary()
        library.library = (1...10).map { voiceTile("found-\($0)", "Found \($0)", subtitle: "Female · EN · by mira", removable: true) }
        let (rig, model) = await makeRig(provider: "fishAudio", library: library)
        let voices = rig.setup.voices
        let before = host(introView(model)).fittingSize

        voices.finderQueries["fishAudio"] = "calm"
        voices.findVoices(provider: "fishAudio")
        await voices.finderFinished(provider: "fishAudio")
        #expect(library.asked == ["fishAudio:calm"])
        #expect(voices.finderResults["fishAudio"]?.count == 10)
        let info = try #require(VoiceSetupPage.finder(provider: "fishAudio", voices: voices))
        let rows = VoiceSearchRows(voices: voices, info: info, accent: .blue)
        #expect(rows.shownResults.map(\.id) == (1...6).map { "found-\($0)" })

        let after = host(introView(model)).fittingSize
        #expect(after == before, "the voice page was \(before.height) high and \(after.height) with results")
        // The rows themselves lay out, results and all, taller than the field alone.
        let withResults = host(VStack(alignment: .leading, spacing: 8) { rows }.frame(width: 402)).fittingSize.height
        voices.clearFinder(provider: "fishAudio")
        #expect(withResults > host(VStack(alignment: .leading, spacing: 8) { rows }.frame(width: 402)).fittingSize.height)
    }

    /// Use keeps the found voice and makes it the speaking one: the Voice menu then lists it chosen, and its sample plays.
    @Test func useMakesTheFoundVoiceTheChosenOne() async throws {
        let library = FakeVoiceLibrary()
        library.library = [voiceTile("found-1", "Calm Narrator", removable: true), voiceTile("found-2", "Warm Teacher", removable: true)]
        let (rig, _) = await makeRig(provider: "fishAudio", library: library)
        let voices = rig.setup.voices
        #expect(voices.effectiveVoiceID == "mira")
        voices.finderQueries["fishAudio"] = "warm"
        voices.findVoices(provider: "fishAudio")
        await voices.finderFinished(provider: "fishAudio")
        let found = try #require(voices.finderResults["fishAudio"]?.last)

        voices.keepVoice(found, provider: "fishAudio")
        #expect(library.kept.map(\.id) == ["found-2"])
        #expect(voices.selectedVoiceID == "found-2" && voices.effectiveVoiceID == "found-2")
        #expect(rig.store.string(forKey: SettingsKey.voiceID) == "found-2")
        #expect(voices.sections.flatMap(\.voices).map(\.id) == ["mira", "noor", "found-2"])
        #expect(rig.player.played.last == "found-2")
        #expect(voices.finderResults["fishAudio"]?.map(\.id) == ["found-1"])
    }

    /// Picking another provider forgets the search made for the last one: what was typed and what was found.
    @Test func anotherProviderClearsTheSearch() async {
        let library = FakeVoiceLibrary()
        library.library = [voiceTile("found-1", "Calm Narrator", removable: true)]
        let (rig, _) = await makeRig(provider: "fishAudio", library: library)
        let voices = rig.setup.voices
        let page = host(VoiceSetupPage(card: rig.setup.voiceKeys, voices: voices, accent: .blue).frame(width: 402))
        voices.finderQueries["fishAudio"] = "calm"
        voices.findVoices(provider: "fishAudio")
        await voices.finderFinished(provider: "fishAudio")
        #expect(voices.finderResults["fishAudio"]?.count == 1)

        rig.setup.voiceKeys.selectProvider("deepgram")
        for _ in 0..<400 where voices.finderQueries["fishAudio"] != nil {
            page.layoutSubtreeIfNeeded()
            try? await Task.sleep(nanoseconds: 5_000_000)
        }
        #expect(voices.finderQueries["fishAudio"] == nil && voices.finderResults["fishAudio"] == nil && voices.finderMessages["fishAudio"] == nil)
        // Back to Fish Audio: the search starts empty.
        rig.setup.voiceKeys.selectProvider("fishAudio")
        page.layoutSubtreeIfNeeded()
        #expect(voices.finderQueries["fishAudio"] == nil && voices.finderResults["fishAudio"] == nil)
    }

    /// The field, the Search button and each Use button are named for VoiceOver.
    @Test func theSearchIsNamedForVoiceOver() {
        #expect(SetupCopy.voiceSearchLabel == "Voice search" && SetupCopy.searchVoices == "Search voices")
        #expect(SetupCopy.useVoice == "Use" && SetupCopy.useVoiceLabel("Calm Narrator") == "Use Calm Narrator")
        #expect(SetupStyle.searchResultLimit == 6)
    }

    /// Fish Audio's card says its voices are women's and men's. Every card's line fits one line, so the cards are all
    /// one height, and the whole of each line shows.
    @Test func everyProviderCardFitsItsLineOnOneLine() {
        #expect(SetupCopy.voiceProviderLine(id: "fishAudio") == "Women and men; searchable")
        func card(_ id: String, _ line: String) -> CGSize {
            host(OnboardingChoiceCard(title: id, detail: line, isSelected: false, accent: .blue) {}.frame(width: 197)).fittingSize
        }
        func lineWidth(_ line: String) -> CGFloat {
            host(Text(line).font(.system(size: 11)).fixedSize()).fittingSize.width
        }
        let oneLine = card("deepgram", "Fast").height
        // The card's room for its line: 197 less 10 of padding each side, the 15-point mark and the 8-point gap.
        let room: CGFloat = 197 - 20 - 15 - 8
        for id in voiceProviderIDs {
            #expect(card(id, SetupCopy.voiceProviderLine(id: id)).height == oneLine, "voice provider \(id)")
            #expect(lineWidth(SetupCopy.voiceProviderLine(id: id)) <= room, "voice provider \(id)")
        }
        for id in modelProviderIDs {
            #expect(card(id, SetupCopy.modelProviderLine(id: id)).height == oneLine, "model provider \(id)")
            #expect(lineWidth(SetupCopy.modelProviderLine(id: id)) <= room, "model provider \(id)")
        }
        // A longer line is cut to one line rather than making its card taller.
        #expect(card("long", String(repeating: "A very long note ", count: 8)).height == oneLine)
    }
}

@MainActor @Suite struct VoiceMenuLabelTests {
    @Test func theMenuSaysAVoicesGenderAfterItsName() {
        #expect(VoiceSetupPage.menuLabel(name: "Sofiah", subtitle: "Female · EN · by mira") == "Sofiah · Female")
        #expect(VoiceSetupPage.menuLabel(name: "Dave", subtitle: "Male · EN") == "Dave · Male")
        #expect(VoiceSetupPage.menuLabel(name: "Kore", subtitle: "Firm") == "Kore")
        #expect(VoiceSetupPage.menuLabel(name: "Narrator", subtitle: "") == "Narrator")
    }
}

