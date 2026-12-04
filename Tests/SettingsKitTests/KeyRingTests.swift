import AppKit
import Foundation
import SwiftUI
import Testing
@testable import SettingsKit

@MainActor
final class FakeKeyRing: KeyRingSettingsServices {
    struct Refused: Error {}
    var providers = [
        KeyRingProviderOption(id: "anthropic", name: "Anthropic", placeholder: "Anthropic API key"),
        KeyRingProviderOption(id: "openai", name: "OpenAI", placeholder: "OpenAI API key", detail: "Requests go to OpenAI."),
    ]
    var selectedProviderID = "anthropic"
    /// One key per provider.
    var keys: [String: KeyRingSavedKey] = [:]
    var secrets: [String] = []
    var offersModels = true
    var catalog: [String: [DeveloperModelChoice]] = ["anthropic": [DeveloperModelChoice(id: "claude-a", label: "A")], "openai": [DeveloperModelChoice(id: "gpt-x", label: "X")]]
    var loads: [String] = []
    var failsLoading = false
    var refusesRemoval = false
    var chosen: [String: String] = [:]

    func selectProvider(_ id: String) { selectedProviderID = id }
    func savedKey(provider: String) -> KeyRingSavedKey? { keys[provider] }
    func saveKey(_ raw: String, provider: String) throws {
        secrets.append(raw)
        keys[provider] = KeyRingSavedKey(hint: raw.count >= 12 ? String(raw.suffix(4)) : nil, revision: "r\(secrets.count)")
    }
    func removeKey(provider: String) throws {
        if refusesRemoval { throw Refused() }
        keys[provider] = nil
    }
    func loadModels(provider: String) async throws -> [DeveloperModelChoice] {
        loads.append(provider)
        if failsLoading { throw Refused() }
        return catalog[provider] ?? []
    }
    func chosenModelID(provider: String) -> String? { chosen[provider] }
    func chooseModel(_ id: String, provider: String) { chosen[provider] = id }
    /// A voice provider's speech models.
    var speech: [String: [DeveloperModelChoice]] = [:]
    var chosenSpeech: [String: String] = [:]
    func speechModels(provider: String) -> [DeveloperModelChoice] { speech[provider] ?? [] }
    func chosenSpeechModelID(provider: String) -> String? { chosenSpeech[provider] }
    func chooseSpeechModel(_ id: String, provider: String) { chosenSpeech[provider] = id }
    /// Addresses, for a provider reached at one.
    var endpoints: [String: String] = [:]
    func endpoint(provider: String) -> String? { endpoints[provider] }
    func saveEndpoint(_ text: String, provider: String) throws {
        guard text.contains("localhost") || text.contains("://") else { throw Refused() }
        endpoints[provider] = text
    }
}

/// The custom endpoint on the model card: an address in place of a required key, and a model that can be typed.
@MainActor
@Suite struct KeyRingEndpointCardTests {
    private func make() -> (KeyRingCardModel, FakeKeyRing) {
        let services = FakeKeyRing()
        services.providers.append(KeyRingProviderOption(id: "custom", name: "Custom endpoint", placeholder: "API key (optional)", endpointPlaceholder: "http://localhost:11434/v1"))
        services.catalog["custom"] = [DeveloperModelChoice(id: "llama4", label: "llama4")]
        services.selectedProviderID = "custom"
        return (KeyRingCardModel(title: KeyRingCopy.llmTitle, detail: KeyRingCopy.llmDetail, services: services), services)
    }

    @Test func theAddressAloneConnectsAndListsModels() async {
        let (card, services) = make()
        card.refresh()
        #expect(card.usesEndpoint && !card.isConnected && card.modelsState == .hidden)
        #expect(!card.saveEndpoint("nonsense"))
        #expect(card.failure == KeyRingCopy.endpointFailed && card.endpoint == nil)
        #expect(card.saveEndpoint("http://localhost:11434/v1"))
        #expect(card.failure == nil && card.isConnected && card.saved == nil)
        await card.modelsLoaded()
        #expect(card.modelsState == .loaded && card.models.map(\.id) == ["llama4"])
        #expect(services.loads == ["custom"])
        // Adding the optional key, or changing the address, lists again.
        #expect(card.saveKey("or-key-1234567890"))
        await card.modelsLoaded()
        #expect(card.saveEndpoint("http://localhost:1234/v1"))
        await card.modelsLoaded()
        #expect(services.loads == ["custom", "custom", "custom"])
    }

    @Test func aModelNameCanBeTypedAndStaysChosenWhenTheServerListsNothing() async {
        let (card, services) = make()
        services.failsLoading = true
        #expect(card.saveEndpoint("http://localhost:11434/v1"))
        await card.modelsLoaded()
        #expect(card.modelsState == .failed)
        #expect(!card.chooseTypedModel("   "))
        #expect(card.chooseTypedModel(" my-model "))
        #expect(services.chosen["custom"] == "my-model" && card.chosenModelID == "my-model")
        card.retryModels()
        await card.modelsLoaded()
        #expect(card.chosenModelID == "my-model")
        // A named provider takes no typed model.
        card.selectProvider("anthropic")
        #expect(!card.usesEndpoint && !card.chooseTypedModel("x"))
    }
}

@MainActor
@Suite struct KeyRingCardTests {
    private func make(_ services: FakeKeyRing? = nil) -> KeyRingCardModel {
        KeyRingCardModel(title: KeyRingCopy.llmTitle, detail: KeyRingCopy.llmDetail, services: services ?? FakeKeyRing())
    }

    /// One key per provider. Saving again replaces it; the card shows only its ending.
    @Test func savingTrimsAndReplacesTheProvidersOneKey() {
        let services = FakeKeyRing()
        let model = make(services)
        #expect(!model.saveKey("   "))
        #expect(model.failure == KeyRingCopy.saveFailed)
        #expect(model.saveKey("  sk-ant-0000-first\n"))
        #expect(services.secrets == ["sk-ant-0000-first"])
        #expect(model.saved?.hint == "irst")
        #expect(model.saveKey("sk-ant-0000-second"))
        #expect(model.saved == KeyRingSavedKey(hint: "cond", revision: "r2"))
        #expect(model.failure == nil)
        #expect(KeyRingCopy.saved(hint: model.saved?.hint) == "Saved, ending ••••cond")
        #expect(KeyRingCopy.saved(hint: nil) == "Saved")
    }

    @Test func removingClearsTheKeyAndAFailureSaysSo() {
        let services = FakeKeyRing()
        let model = make(services)
        model.saveKey("a")
        services.refusesRemoval = true
        model.removeKey()
        #expect(model.failure == KeyRingCopy.removeFailed)
        #expect(model.saved != nil)
        services.refusesRemoval = false
        model.removeKey()
        #expect(model.failure == nil)
        #expect(model.saved == nil)
        #expect(model.modelsState == .hidden)
    }

    @Test func modelsLoadForTheKeyAndAgainOnlyWhenItIsReplaced() async {
        let services = FakeKeyRing()
        let model = make(services)
        model.refresh()
        #expect(model.modelsState == .hidden)
        #expect(services.loads.isEmpty)
        model.saveKey("a")
        #expect(model.modelsState == .loading)
        await model.modelsLoaded()
        #expect(model.modelsState == .loaded)
        #expect(model.models.map(\.id) == ["claude-a"])
        #expect(model.chosenModelID == nil)
        model.refresh()
        await model.modelsLoaded()
        #expect(services.loads == ["anthropic"])
        model.chooseModel("claude-a")
        #expect(services.chosen["anthropic"] == "claude-a")
        model.chooseModel("not-listed")
        #expect(model.chosenModelID == "claude-a")
        model.saveKey("b")  // Replace: the new key may reach other models.
        await model.modelsLoaded()
        #expect(services.loads == ["anthropic", "anthropic"])
        #expect(model.chosenModelID == "claude-a")
    }

    @Test func switchingProviderShowsItsKeyAndModels() async {
        let services = FakeKeyRing()
        services.chosen["openai"] = "gpt-x"
        let model = make(services)
        model.saveKey("a")
        await model.modelsLoaded()
        model.selectProvider("openai")
        #expect(model.saved == nil)
        #expect(model.modelsState == .hidden)
        #expect(model.models.isEmpty)
        model.saveKey("o")
        await model.modelsLoaded()
        #expect(model.models.map(\.id) == ["gpt-x"])
        #expect(model.chosenModelID == "gpt-x")
        #expect(model.selectedProvider?.detail == "Requests go to OpenAI.")
        model.selectProvider("anthropic")
        #expect(model.saved?.revision == "r1")
    }

    @Test func aFailedLoadSaysSoAndCanRetry() async {
        let services = FakeKeyRing()
        services.failsLoading = true
        let model = make(services)
        model.saveKey("a")
        await model.modelsLoaded()
        #expect(model.modelsState == .failed)
        services.failsLoading = false
        model.retryModels()
        await model.modelsLoaded()
        #expect(model.modelsState == .loaded)
        #expect(services.loads.count == 2)
    }

    @Test func voiceCardsLoadNoModels() async {
        let services = FakeKeyRing()
        services.offersModels = false
        let model = KeyRingCardModel(title: KeyRingCopy.voiceTitle, detail: KeyRingCopy.voiceDetail, services: services)
        model.saveKey("a")
        await model.modelsLoaded()
        #expect(model.modelsState == .hidden)
        #expect(services.loads.isEmpty)
    }

    /// With no key the card shows the key field and the model menu's "Add a key" line; with a key, the saved row and the model menu.
    @Test func cardsBuildWithAndWithoutAKey() async {
        let services = FakeKeyRing()
        let model = make(services)
        let empty = fittingSize(KeyRingCard(model: make()))
        model.saveKey("sk-ant-0000-first")
        await model.modelsLoaded()
        let filled = fittingSize(KeyRingCard(model: model))
        #expect(empty.height > 0)
        #expect(filled.height > 0)
        let page = APIKeysSettingsContent(content: AnyView(VStack { KeyRingCard(model: model) }))
        #expect(fittingSize(page, width: 676).height > filled.height)
    }
}
