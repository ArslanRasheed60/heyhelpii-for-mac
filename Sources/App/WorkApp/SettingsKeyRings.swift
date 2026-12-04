import HelpiiModel
import Foundation
import AppCore
import SettingsKit

/// The provider picked here is the one every lane talks to (`APIKeyProviding.currentKey()`), and its model list comes
/// from the shell's discovery path. Secrets go straight to the ring; none is kept or logged here.
@MainActor
final class ModelKeyRingServices: KeyRingSettingsServices {
    let ring: APIKeyRing
    let defaults: UserDefaults
    /// The shell's discovery for one key (`ModelAccess`, cached per key). The default asks the provider directly.
    var discoverModels: (APIKey) async throws -> [ModelInfo] = { key in
        try await ModelClient(transport: URLSessionModelTransport()).discoverModels(key: key)
    }
    /// One tiny request with a key and a model: the shell's client. The default asks the provider directly.
    var modelCheck: (APIKey, String) async throws -> ModelCheckReply = { key, model in
        try await ModelClient(transport: URLSessionModelTransport()).checkModel(id: model, key: key)
    }
    /// After any change to the model provider, its keys or its model.
    var changed: () -> Void = {}

    init(ring: APIKeyRing, defaults: UserDefaults) {
        self.ring = ring
        self.defaults = defaults
    }

    var providers: [KeyRingProviderOption] {
        [
            KeyRingProviderOption(id: LLMProvider.anthropic.rawValue, name: LLMProvider.anthropic.displayName, placeholder: "Anthropic API key",
                                  detail: "Chats and agent work go to Anthropic on your account."),
            KeyRingProviderOption(id: LLMProvider.openai.rawValue, name: LLMProvider.openai.displayName, placeholder: "OpenAI API key",
                                  detail: "Chats and agent work go to OpenAI on your account. The same key unlocks OpenAI voices."),
            KeyRingProviderOption(id: LLMProvider.gemini.rawValue, name: LLMProvider.gemini.displayName, placeholder: "Gemini API key",
                                  detail: "Chats and agent work go to Google on your account. The same key unlocks Gemini voices."),
            // Any server that speaks OpenAI's chat format. Local ones need no key.
            KeyRingProviderOption(id: LLMProvider.custom.rawValue, name: LLMProvider.custom.displayName, placeholder: "API key (optional)",
                                  detail: Self.customDetail, endpointPlaceholder: "http://localhost:11434/v1"),
        ]
    }

    static let customDetail = "Any server with OpenAI's chat format, such as Ollama, LM Studio or OpenRouter. "
        + "Everything HeyHelpii sends, screenshots included, goes to that address. "
        + "Agents need a model that calls tools and reads images; web search is off."

    func endpoint(provider: String) -> String? {
        LLMProvider(rawValue: provider) == .custom ? ring.customEndpoint?.absoluteString : nil
    }

    func saveEndpoint(_ text: String, provider: String) throws {
        guard LLMProvider(rawValue: provider) == .custom else { return }
        guard let url = CustomEndpoint.normalized(text) else { throw KeyRingError.emptyKey }
        ring.customEndpoint = url
        changed()
    }

    var selectedProviderID: String { ring.llmProvider.rawValue }

    func selectProvider(_ id: String) {
        guard let provider = LLMProvider(rawValue: id), provider != ring.llmProvider else { return }
        ring.llmProvider = provider
        changed()
    }

    func savedKey(provider: String) -> KeyRingSavedKey? { Self.savedKey(ring: ring, provider: Self.ringProvider(provider)) }

    func saveKey(_ raw: String, provider: String) throws {
        guard let provider = Self.ringProvider(provider) else { return }
        try ring.add(raw, to: provider)
        changed()
    }

    func removeKey(provider: String) throws {
        guard let provider = Self.ringProvider(provider) else { return }
        try ring.removeAll(provider)
        changed()
    }

    var offersModels: Bool { true }

    func loadModels(provider: String) async throws -> [DeveloperModelChoice] {
        guard let llm = LLMProvider(rawValue: provider) else { return [] }
        return try await activeModels(llm).map { DeveloperModelChoice(id: $0.id, label: $0.displayName) }
    }

    /// Reads the provider's key, then asks with it.
    func activeModels(_ provider: LLMProvider) async throws -> [ModelInfo] {
        guard let key = try activeKey(provider) else { return [] }
        return try await discoverModels(key)
    }

    /// The provider's saved key, read from the Keychain; for the custom endpoint its address and optional key. Nil
    /// with nothing to send requests with.
    func activeKey(_ provider: LLMProvider) throws -> APIKey? {
        if provider == .custom {
            guard let endpoint = ring.customEndpoint else { return nil }
            let raw = ring.hasActiveKey(.custom) ? try ring.secret(.custom) : nil
            return APIKey(raw ?? "", provider: .custom, endpoint: endpoint)
        }
        guard let raw = try ring.secret(KeyRingProvider(provider)) else { return nil }
        let key = APIKey(raw, provider: provider)
        return key.isBlank ? nil : key
    }

    /// One tiny request with the saved key and `model`. Its answer is read by `KeyCheckClassifier`; no answer at all
    /// is unreachable. The key is read only here, goes only in the request's auth header, and is never kept.
    var checksModels: Bool { true }

    func checkModel(provider: String, model: String) async -> KeyCheckResult {
        guard let llm = LLMProvider(rawValue: provider) else { return KeyCheckResult(status: .unknown) }
        let key: APIKey
        do {
            guard let found = try activeKey(llm) else { return KeyCheckResult(status: .unknown) }
            key = found
        } catch {
            // A Keychain read that failed, such as a cancelled prompt, says nothing about the key.
            return KeyCheckResult(status: .unknown)
        }
        do {
            let reply = try await modelCheck(key, model)
            return KeyCheckClassifier.result(httpStatus: reply.status, body: reply.body)
        } catch is CancellationError {
            return KeyCheckResult(status: .unknown)
        } catch let error as URLError {
            return KeyCheckResult(status: error.code == .cancelled ? .unknown : .unreachable, detail: KeyCheckClassifier.sanitized(error.localizedDescription))
        } catch ModelError.network(let message, _) {
            return KeyCheckResult(status: .unreachable, detail: KeyCheckClassifier.sanitized(message))
        } catch {
            return KeyCheckResult(status: .unknown)
        }
    }

    func chosenModelID(provider: String) -> String? {
        LLMProvider(rawValue: provider).flatMap { defaults.string(forKey: ModelDefaultsKeys.chosenModel($0)) }
    }

    func chooseModel(_ id: String, provider: String) {
        guard let llm = LLMProvider(rawValue: provider) else { return }
        defaults.set(id, forKey: ModelDefaultsKeys.chosenModel(llm))
        changed()
    }

    /// Whether the chosen provider has its key saved. From labels: no Keychain read.
    var isConnected: Bool { ring.isConfigured(KeyRingProvider(ring.llmProvider)) }

    static func ringProvider(_ id: String) -> KeyRingProvider? { LLMProvider(rawValue: id).map(KeyRingProvider.init) }

    /// The provider's one key, from labels: no Keychain read.
    static func savedKey(ring: APIKeyRing, provider: KeyRingProvider?) -> KeyRingSavedKey? {
        guard let provider, let entry = ring.activeEntry(provider) else { return nil }
        return KeyRingSavedKey(hint: entry.hint, revision: entry.revision ?? entry.id)
    }
}

/// The provider picked here is the one the Voice page lists; each provider speaks with its one key.
@MainActor
final class VoiceKeyRingServices: KeyRingSettingsServices {
    let ring: APIKeyRing
    /// The Companion's store save, so a key saved here moves the speaking voice to it. Set by the shell; without it the
    /// key is only saved. The name is the ring's own label; the card no longer asks for one.
    var save: ((KeyRingProvider, _ raw: String, _ name: String) throws -> Void)?
    /// The Companion's stores: the speaking voice follows the provider picked here.
    var adopt: (KeyRingProvider) -> Void = { _ in }
    var changed: () -> Void = {}
    /// A voice provider's speech models, from the shell (the provider kits are not reachable from here). Empty for
    /// none.
    var speechModelChoices: (KeyRingProvider) -> [DeveloperModelChoice] = { _ in [] }
    var chosenSpeechModel: (KeyRingProvider) -> String? = { _ in nil }
    var pickSpeechModel: (_ id: String, KeyRingProvider) -> Void = { _, _ in }
    /// From the shell's stores: whether the provider refused the key in use (a mark tied to the key's revision, never
    /// the secret), and a wait for the check a save started.
    var keyRefused: (KeyRingProvider) -> Bool = { _ in false }
    var keyChecked: @MainActor (KeyRingProvider) async -> Void = { _ in }

    init(ring: APIKeyRing) { self.ring = ring }

    func keyProblem(provider: String) -> String? {
        guard let voice = Self.voiceProvider(provider), ring.hasActiveKey(voice), keyRefused(voice) else { return nil }
        return KeyRingCopy.keyRefused(providers.first { $0.id == provider }?.name ?? provider)
    }

    func checkSavedKey(provider: String) async {
        guard let voice = Self.voiceProvider(provider) else { return }
        await keyChecked(voice)
    }

    func speechModels(provider: String) -> [DeveloperModelChoice] { Self.voiceProvider(provider).map(speechModelChoices) ?? [] }
    func chosenSpeechModelID(provider: String) -> String? { Self.voiceProvider(provider).flatMap(chosenSpeechModel) }
    func chooseSpeechModel(_ id: String, provider: String) {
        guard let provider = Self.voiceProvider(provider) else { return }
        pickSpeechModel(id, provider)
        changed()
    }

    var providers: [KeyRingProviderOption] {
        KeyRingProvider.voiceProviders.map { provider in
            switch provider {
            case .gemini:
                return KeyRingProviderOption(id: provider.rawValue, name: "Google Gemini", placeholder: "Gemini API key",
                    detail: "A Google AI Studio key unlocks 30 expressive voices. Spoken lines go to Google on your account.")
            case .openai:
                return KeyRingProviderOption(id: provider.rawValue, name: "OpenAI", placeholder: "OpenAI API key",
                    detail: "Unlocks Cedar, Marin and eight more English voices. Spoken lines go to OpenAI on your account.")
            case .fishAudio:
                return KeyRingProviderOption(id: provider.rawValue, name: "Fish Audio", placeholder: "Fish Audio API key",
                    detail: "Its voices appear on the Voice page, where you can search its library. On the free model, Fish may keep your lines to improve its models. A paid model uses your Fish credit.")
            case .elevenLabs:
                return KeyRingProviderOption(id: provider.rawValue, name: "ElevenLabs", placeholder: "ElevenLabs API key",
                    detail: "Your account's voices appear on the Voice page. Spoken lines go to ElevenLabs on your account. Add a public library voice to your account on their site first.")
            case .deepgram, .anthropic, .custom:
                return KeyRingProviderOption(id: provider.rawValue, name: "Deepgram", placeholder: "Deepgram API key",
                    detail: "Your voice and HeyHelpii's spoken lines go to Deepgram on your account. Without a key, your Mac's built-in voices speak.")
            }
        }
    }

    var selectedProviderID: String {
        (ring.voiceProvider ?? KeyRingProvider.voiceProviders.first { ring.hasActiveKey($0) } ?? .gemini).rawValue
    }

    func selectProvider(_ id: String) {
        guard let provider = Self.voiceProvider(id) else { return }
        ring.voiceProvider = provider
        adopt(provider)
        changed()
    }

    func savedKey(provider: String) -> KeyRingSavedKey? { ModelKeyRingServices.savedKey(ring: ring, provider: Self.voiceProvider(provider)) }

    func saveKey(_ raw: String, provider: String) throws {
        guard let provider = Self.voiceProvider(provider) else { return }
        if let save { try save(provider, raw, APIKeyRing.defaultName) } else { try ring.add(raw, to: provider) }
        ring.voiceProvider = provider
        changed()
    }

    /// The store notices its key going and moves the voice back.
    func removeKey(provider: String) throws {
        guard let provider = Self.voiceProvider(provider) else { return }
        try ring.removeAll(provider)
        changed()
    }

    static func voiceProvider(_ id: String) -> KeyRingProvider? {
        KeyRingProvider(rawValue: id).flatMap { KeyRingProvider.voiceProviders.contains($0) ? $0 : nil }
    }
}

/// Choices go to the engine's own defaults keys.
@MainActor
final class ModelsPageServices: ModelsSettingsServices {
    let keys: ModelKeyRingServices
    var openKeys: () -> Void = {}

    init(keys: ModelKeyRingServices) { self.keys = keys }

    private var ring: APIKeyRing { keys.ring }
    private var defaults: UserDefaults { keys.defaults }
    private var provider: LLMProvider { ring.llmProvider }

    var source: (provider: String, revision: String)? {
        if provider == .custom {
            // Address and optional key together: either changing loads the models again.
            return ring.customEndpoint.map { (provider: provider.displayName, revision: $0.absoluteString + "/" + (ring.activeEntry(.custom)?.revision ?? "no-key")) }
        }
        return ring.activeEntry(KeyRingProvider(provider)).map { (provider: provider.displayName, revision: $0.revision ?? $0.id) }
    }

    var effortScale: [String] { Effort.allCases.map(\.rawValue) }

    var groups: [ModelsPageGroup] {
        LaneGroup.allCases.map { ModelsPageGroup(id: $0.rawValue, title: $0.title, recommendedEffort: $0.recommendedEffort.rawValue) }
    }

    func loadModels() async throws -> [ModelsPageChoice] {
        let provider = provider
        return try await keys.activeModels(provider).map {
            ModelsPageChoice(id: $0.id, label: $0.displayName, effortLevels: $0.effortLevels(provider: provider).map(\.rawValue))
        }
    }

    var defaultModelID: String? { defaults.string(forKey: ModelDefaultsKeys.chosenModel(provider)) }

    func groupModelID(_ group: String) -> String? {
        LaneGroup(rawValue: group).flatMap { defaults.string(forKey: ModelDefaultsKeys.groupModel(provider, $0)) }.flatMap { $0.isEmpty ? nil : $0 }
    }

    func setGroupModel(_ id: String?, group: String) {
        guard let group = LaneGroup(rawValue: group) else { return }
        let key = ModelDefaultsKeys.groupModel(provider, group)
        if let id, !id.isEmpty { defaults.set(id, forKey: key) } else { defaults.removeObject(forKey: key) }
    }

    func groupEffort(_ group: String) -> String? {
        LaneGroup(rawValue: group).flatMap { defaults.string(forKey: ModelDefaultsKeys.groupEffort($0)) }
    }

    /// Lanes built without an environment read the overrides, so they load again here.
    func setGroupEffort(_ effort: String?, group: String) {
        guard let group = LaneGroup(rawValue: group) else { return }
        let key = ModelDefaultsKeys.groupEffort(group)
        if let effort, Effort(rawValue: effort) != nil { defaults.set(effort, forKey: key) } else { defaults.removeObject(forKey: key) }
        LaneEffortOverrides.load(from: defaults)
    }

    func openAPIKeys() { openKeys() }
}
