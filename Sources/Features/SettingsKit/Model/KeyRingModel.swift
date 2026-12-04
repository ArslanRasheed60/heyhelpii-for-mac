import Foundation

/// The secret never reaches Settings; `hint` is its last four characters when known.
public struct KeyRingSavedKey: Equatable, Sendable {
    public var hint: String?
    /// New with every save: models load again after Replace.
    public var revision: String

    public init(hint: String?, revision: String) {
        self.hint = hint
        self.revision = revision
    }
}

/// One entry in a key card's provider menu.
public struct KeyRingProviderOption: Identifiable, Equatable, Sendable {
    public var id: String
    public var name: String
    public var placeholder: String
    /// Where requests go once a key is saved. Empty for none.
    public var detail: String
    /// Non-nil for a provider reached at an address the person types (the custom endpoint). The card then shows an
    /// address field, the key becomes optional, and a model's name can be typed.
    public var endpointPlaceholder: String?

    public init(id: String, name: String, placeholder: String, detail: String = "", endpointPlaceholder: String? = nil) {
        self.id = id
        self.name = name
        self.placeholder = placeholder
        self.detail = detail
        self.endpointPlaceholder = endpointPlaceholder
    }
}

public enum KeyRingModelsState: Equatable, Sendable {
    /// No models on this card, or no key to ask with.
    case hidden
    case loading
    case loaded
    case failed
}

public enum KeyRingCopy {
    public static let llmTitle = "Model"
    public static let llmDetail = "Requests go to the provider you pick, on your account. Keys stay in your Mac's Keychain."
    public static let voiceTitle = "Voices"
    public static let voiceDetail = "Who speaks HeyHelpii's lines. Its voices appear on the Voice page. Keys stay in your Mac's Keychain."
    public static let providerLabel = "Provider"
    public static let keyLabel = "API key"
    public static let modelLabel = "Model"
    public static let chooseModel = "Choose a model"
    public static let needsKey = "Add a key to choose a model"
    public static let save = "Save"
    public static let replace = "Replace"
    public static let remove = "Remove"
    public static let cancel = "Cancel"
    public static let loadingModels = "Loading models…"
    public static let modelsFailed = "Couldn't load models. Check the key and connection."
    public static let noModels = "This key reaches no chat models."
    public static let saveFailed = "That key couldn't be saved. Check it and try again."
    public static let removeFailed = "That key couldn't be removed. Try again."
    public static let removeMessage = "Its secret is deleted from your Mac's Keychain."
    public static let speechModelLabel = "Speech model"
    public static let endpointLabel = "Address"
    public static let endpointFailed = "Not a web address. Try http://localhost:11434/v1."
    public static let change = "Change"
    public static let needsEndpoint = "Add the address to choose a model"
    public static let endpointModelsFailed = "Couldn't list models. Type the model's name below."
    public static let endpointNoModels = "No models listed. Type the model's name below."
    public static let typedModelPlaceholder = "Model name"
    public static let useModel = "Use"
    public static func usingModel(_ id: String) -> String { "Using \(id)" }
    public static func removeTitle(_ provider: String) -> String { "Remove the \(provider) key?" }
    /// The provider refused the saved key (401 or 403). It stays saved; this line stays until a new key is saved.
    public static func keyRefused(_ provider: String) -> String {
        "\(provider) didn't accept this key. Copy it again from your \(provider) account and paste it here."
    }
    /// "Saved, ending ••••a3f9", or "Saved" when the ending isn't known yet.
    public static func saved(hint: String?) -> String { hint.map { "Saved, ending ••••\($0)" } ?? "Saved" }
}

/// What a key card acts through. Provider ids are the app's own; the card only shows and passes them back.
@MainActor
public protocol KeyRingSettingsServices: AnyObject {
    var providers: [KeyRingProviderOption] { get }
    var selectedProviderID: String { get }
    func selectProvider(_ id: String)
    /// The provider's one key, or nil with none saved. From labels: no Keychain read.
    func savedKey(provider: String) -> KeyRingSavedKey?
    /// Saves the provider's key, replacing the one it had.
    func saveKey(_ raw: String, provider: String) throws
    func removeKey(provider: String) throws
    /// True on the model card: once a key is saved, the provider's models load into the model menu.
    var offersModels: Bool { get }
    func loadModels(provider: String) async throws -> [DeveloperModelChoice]
    func chosenModelID(provider: String) -> String?
    func chooseModel(_ id: String, provider: String)
    /// The speech models a voice provider lets the person pick from (Fish Audio's free and paid ones). Empty for none.
    func speechModels(provider: String) -> [DeveloperModelChoice]
    func chosenSpeechModelID(provider: String) -> String?
    func chooseSpeechModel(_ id: String, provider: String)
    /// The saved address of a provider that has one, as shown. Nil with none saved.
    func endpoint(provider: String) -> String?
    /// Saves the address; throws when the text is no web address.
    func saveEndpoint(_ text: String, provider: String) throws
    /// A line about the saved key when its provider refused it, else nil. From labels: no Keychain read.
    func keyProblem(provider: String) -> String?
    /// Returns once the check of a key just saved is done, for a provider whose keys are checked on save. The card then
    /// asks `keyProblem` again.
    func checkSavedKey(provider: String) async
    /// One tiny request to the provider with its saved key (or address) and `model`, read for what it says about the
    /// pair. Unknown where nothing is checked.
    func checkModel(provider: String, model: String) async -> KeyCheckResult
    /// Whether `checkModel` really asks the provider. Services without a check show no line and hold nothing.
    var checksModels: Bool { get }
}

extension KeyRingSettingsServices {
    public func speechModels(provider: String) -> [DeveloperModelChoice] { [] }
    public func chosenSpeechModelID(provider: String) -> String? { nil }
    public func chooseSpeechModel(_ id: String, provider: String) {}
    public func endpoint(provider: String) -> String? { nil }
    public func saveEndpoint(_ text: String, provider: String) throws {}
    public func keyProblem(provider: String) -> String? { nil }
    public func checkSavedKey(provider: String) async {}
    public var offersModels: Bool { false }
    public func loadModels(provider: String) async throws -> [DeveloperModelChoice] { [] }
    public func chosenModelID(provider: String) -> String? { nil }
    public func chooseModel(_ id: String, provider: String) {}
    public func checkModel(provider: String, model: String) async -> KeyCheckResult { KeyCheckResult(status: .unknown) }
    public var checksModels: Bool { false }
}

@MainActor
public final class KeyRingCardModel: ObservableObject {
    public let title: String
    public let detail: String
    public let services: KeyRingSettingsServices

    @Published public private(set) var providerID: String
    @Published public private(set) var saved: KeyRingSavedKey?
    /// The selected provider's saved address, when it is reached at one.
    @Published public private(set) var endpoint: String?
    /// A voice provider's speech models and the one in use.
    @Published public private(set) var speechModels: [DeveloperModelChoice] = []
    @Published public private(set) var chosenSpeechModelID: String?
    @Published public private(set) var models: [DeveloperModelChoice] = []
    @Published public private(set) var modelsState: KeyRingModelsState = .hidden
    @Published public private(set) var chosenModelID: String?
    @Published public var failure: String?
    /// The provider refused the saved key: from the save's check, or from a line or sample spoken with it.
    @Published public private(set) var keyProblem: String?
    /// The tiny test request under the Model row, on a card that offers models: run once a key (or address) is saved
    /// and a model chosen, and again whenever either changes.
    public let modelCheck: KeyCheckModel?
    /// The speaking voice's check, shown on the voices card. The app sets it to the Voice page's own.
    public var voiceCheck: KeyCheckModel?

    private var loadTask: Task<Void, Never>?
    private var checkTask: Task<Void, Never>?
    /// The provider and key save the shown models came from.
    private var modelsFor: String?

    public init(title: String, detail: String, services: KeyRingSettingsServices) {
        self.title = title
        self.detail = detail
        self.services = services
        providerID = services.selectedProviderID
        saved = services.savedKey(provider: services.selectedProviderID)
        endpoint = services.endpoint(provider: services.selectedProviderID)
        speechModels = services.speechModels(provider: services.selectedProviderID)
        chosenSpeechModelID = services.chosenSpeechModelID(provider: services.selectedProviderID)
        keyProblem = services.keyProblem(provider: services.selectedProviderID)
        modelCheck = services.offersModels ? KeyCheckModel(kind: .model) : nil
        // Continue on the model page reads the check through this card.
        modelCheck?.willChange = { [weak self] in self?.objectWillChange.send() }
    }

    /// The card's one failure line: what just went wrong here, else a key the provider refused.
    public var failureLine: String? { failure ?? keyProblem }

    /// Picks the provider's speech model. Unknown ids are ignored.
    public func chooseSpeechModel(_ id: String) {
        guard speechModels.contains(where: { $0.id == id }) else { return }
        services.chooseSpeechModel(id, provider: providerID)
        chosenSpeechModelID = id
    }

    public var providers: [KeyRingProviderOption] { services.providers }
    public var selectedProvider: KeyRingProviderOption? { providers.first { $0.id == providerID } }
    /// The selected provider is reached at a typed address, with an optional key.
    public var usesEndpoint: Bool { selectedProvider?.endpointPlaceholder != nil }
    /// Ready to list models: a saved key, or for an address provider a saved address.
    public var isConnected: Bool { usesEndpoint ? endpoint != nil : saved != nil }

    /// The key from the services; models load again only when the provider, its key or its address changed.
    public func refresh() {
        providerID = services.selectedProviderID
        saved = services.savedKey(provider: providerID)
        endpoint = services.endpoint(provider: providerID)
        speechModels = services.speechModels(provider: providerID)
        chosenSpeechModelID = services.chosenSpeechModelID(provider: providerID)
        keyProblem = services.keyProblem(provider: providerID)
        guard services.offersModels else { return }
        guard isConnected else {
            loadTask?.cancel()
            modelsFor = nil
            models = []
            chosenModelID = nil
            modelsState = .hidden
            syncModelCheck()
            return
        }
        let source = providerID + "/" + (saved?.revision ?? "no-key") + (usesEndpoint ? "/" + (endpoint ?? "") : "")
        if source != modelsFor { loadModels(source: source) }
        syncModelCheck()
    }

    /// What the model check asks about now: the provider, its key's revision, its address and the chosen model. Nil
    /// until a key (or address) is saved and a model chosen.
    func modelCheckJob() -> KeyCheckJob? {
        guard services.checksModels, isConnected, modelsState != .loading, let model = chosenModelID, !model.isEmpty else { return nil }
        let provider = providerID
        let services = services
        let id = [provider, saved?.revision ?? "no-key", endpoint ?? "", model].joined(separator: "|")
        // A server at an address is named by its host: "Couldn't reach localhost".
        let name = usesEndpoint ? (endpoint.flatMap { URL(string: $0)?.host } ?? selectedProvider?.name ?? provider) : (selectedProvider?.name ?? provider)
        return KeyCheckJob(id: id, provider: provider, providerName: name) { await services.checkModel(provider: provider, model: model) }
    }

    private func syncModelCheck() { modelCheck?.update(modelCheckJob()) }

    /// Saves the typed address. False, with a line shown, when it is no web address.
    @discardableResult
    public func saveEndpoint(_ text: String) -> Bool {
        do {
            try services.saveEndpoint(text, provider: providerID)
            failure = nil
        } catch {
            failure = KeyRingCopy.endpointFailed
            return false
        }
        refresh()
        return true
    }

    /// A model's name typed by hand, for a server that lists none or lists it under another name.
    @discardableResult
    public func chooseTypedModel(_ text: String) -> Bool {
        let id = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard usesEndpoint, isConnected, !id.isEmpty else { return false }
        services.chooseModel(id, provider: providerID)
        chosenModelID = id
        syncModelCheck()
        return true
    }

    public func selectProvider(_ id: String) {
        guard id != providerID else { return }
        failure = nil
        services.selectProvider(id)
        refresh()
    }

    /// Trimmed, then saved over the provider's key. The text is never kept.
    @discardableResult
    public func saveKey(_ raw: String) -> Bool {
        let key = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else {
            failure = KeyRingCopy.saveFailed
            return false
        }
        do {
            try services.saveKey(key, provider: providerID)
            failure = nil
        } catch {
            failure = KeyRingCopy.saveFailed
            return false
        }
        refresh()
        checkSavedKey()
        return true
    }

    /// The check's answer arrives after the save; a refusal then shows on the failure line. No answer shows nothing.
    private func checkSavedKey() {
        checkTask?.cancel()
        let provider = providerID
        let services = services
        checkTask = Task { @MainActor [weak self] in
            await services.checkSavedKey(provider: provider)
            guard let self, !Task.isCancelled, self.providerID == provider else { return }
            self.keyProblem = services.keyProblem(provider: provider)
        }
    }

    /// For tests: the check of a key just saved, if one is under way.
    public func keyChecked() async { await checkTask?.value }

    public func removeKey() {
        do {
            try services.removeKey(provider: providerID)
            failure = nil
        } catch {
            failure = KeyRingCopy.removeFailed
        }
        refresh()
    }

    public func chooseModel(_ id: String) {
        guard models.contains(where: { $0.id == id }) else { return }
        services.chooseModel(id, provider: providerID)
        chosenModelID = id
        syncModelCheck()
    }

    /// Asks again for the same key, after a failure.
    public func retryModels() {
        modelsFor = nil
        refresh()
    }

    /// For tests: the load in flight, if any.
    public func modelsLoaded() async { await loadTask?.value }

    private func loadModels(source: String) {
        loadTask?.cancel()
        modelsFor = source
        models = []
        chosenModelID = nil
        modelsState = .loading
        let provider = providerID
        let services = services
        loadTask = Task { @MainActor [weak self] in
            let result: Result<[DeveloperModelChoice], Error>
            do { result = .success(try await services.loadModels(provider: provider)) } catch { result = .failure(error) }
            guard let self, !Task.isCancelled, self.modelsFor == source else { return }
            switch result {
            case .success(let found):
                self.models = found
                let chosen = services.chosenModelID(provider: provider)
                // A typed model of an address provider stays chosen though the server did not list it.
                self.chosenModelID = found.contains { $0.id == chosen } || (self.usesEndpoint && chosen?.isEmpty == false) ? chosen : nil
                self.modelsState = .loaded
            case .failure:
                if self.usesEndpoint { self.chosenModelID = services.chosenModelID(provider: provider).flatMap { $0.isEmpty ? nil : $0 } }
                self.modelsState = .failed
            }
            self.syncModelCheck()
        }
    }
}
