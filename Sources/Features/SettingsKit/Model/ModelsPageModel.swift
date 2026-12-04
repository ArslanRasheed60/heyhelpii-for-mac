import Foundation

/// Empty when it has no effort setting).
public struct ModelsPageChoice: Identifiable, Equatable, Sendable {
    public var id: String
    public var label: String
    public var effortLevels: [String]

    public init(id: String, label: String, effortLevels: [String] = []) {
        self.id = id
        self.label = label
        self.effortLevels = effortLevels
    }
}

/// One part of the app with its own model and effort. Ids are the app's: `voice`, `agents`, `background`.
public struct ModelsPageGroup: Identifiable, Equatable, Sendable {
    public var id: String
    public var title: String
    public var recommendedEffort: String

    public init(id: String, title: String, recommendedEffort: String) {
        self.id = id
        self.title = title
        self.recommendedEffort = recommendedEffort
    }
}

public enum ModelsCopy {
    public static let noKey = "No model key yet"
    public static let openKeys = "Open API Keys"
    public static let model = "Model"
    public static let effort = "Effort"
    public static let loading = "Loading models…"
    public static let failed = "Couldn't load models. Check the key and connection."
    public static let noModels = "This key reaches no chat models."
    public static let retry = "Try again"
    public static let slower = "Higher effort is slower and costs more."
    public static let slowerVoice = "Voice replies feel slow at this effort."
    public static let fasterAgents = "Faster, but may miss steps on long jobs."
    public static func sameAsDefault(_ name: String?) -> String { name.map { "Same as default (\($0))" } ?? "Same as default" }
    public static func using(provider: String) -> String { "Models from \(provider)" }
    public static func effortName(_ raw: String) -> String {
        switch raw {
        case "xhigh": return "Extra high"
        case "max": return "Max"
        default: return raw.prefix(1).uppercased() + raw.dropFirst()
        }
    }
}

/// What the Models page reads and writes. Nil model or effort means the default.
@MainActor
public protocol ModelsSettingsServices: AnyObject {
    /// The model provider's name and its key's save (models load again after Replace), or nil with no key saved.
    var source: (provider: String, revision: String)? { get }
    /// Every effort, lowest first: the scale the recommended mark and warnings compare on.
    var effortScale: [String] { get }
    var groups: [ModelsPageGroup] { get }
    func loadModels() async throws -> [ModelsPageChoice]
    /// The API Keys page's model for this provider.
    var defaultModelID: String? { get }
    func groupModelID(_ group: String) -> String?
    func setGroupModel(_ id: String?, group: String)
    func groupEffort(_ group: String) -> String?
    func setGroupEffort(_ effort: String?, group: String)
    func openAPIKeys()
}

/// One row as drawn: its model menu, and the effort menu when the effective model takes one.
public struct ModelsRowState: Identifiable, Equatable, Sendable {
    public var group: ModelsPageGroup
    /// The first item: empty id, "Same as default (…)".
    public var defaultLabel: String
    public var modelOptions: [ModelsPageChoice]
    /// Empty for the default.
    public var selectedModelID: String
    /// Empty when the effective model has no effort setting.
    public var effortOptions: [(id: String, label: String)]
    public var selectedEffort: String?
    public var recommendedEffort: String?
    public var warning: String?

    public var id: String { group.id }

    public static func == (lhs: ModelsRowState, rhs: ModelsRowState) -> Bool {
        lhs.group == rhs.group && lhs.defaultLabel == rhs.defaultLabel && lhs.modelOptions == rhs.modelOptions && lhs.selectedModelID == rhs.selectedModelID
            && lhs.effortOptions.map(\.id) == rhs.effortOptions.map(\.id) && lhs.effortOptions.map(\.label) == rhs.effortOptions.map(\.label)
            && lhs.selectedEffort == rhs.selectedEffort && lhs.recommendedEffort == rhs.recommendedEffort && lhs.warning == rhs.warning
    }
}

@MainActor
public final class ModelsSettingsModel: ObservableObject {
    public let services: ModelsSettingsServices
    @Published public private(set) var models: [ModelsPageChoice] = []
    @Published public private(set) var state: KeyRingModelsState = .hidden
    @Published public private(set) var rows: [ModelsRowState] = []

    private var loadTask: Task<Void, Never>?
    private var loadedFor: String?

    public init(services: ModelsSettingsServices) {
        self.services = services
    }

    public var source: (provider: String, revision: String)? { services.source }

    /// Loads again only when the provider or its key changed.
    public func refresh() {
        guard let source = services.source else {
            loadTask?.cancel()
            loadedFor = nil
            models = []
            rows = []
            state = .hidden
            return
        }
        let id = source.provider + "/" + source.revision
        if id != loadedFor { load(id) } else { rebuild() }
    }

    public func retry() {
        loadedFor = nil
        refresh()
    }

    public func modelsLoaded() async { await loadTask?.value }

    public func setModel(_ id: String, group: String) {
        services.setGroupModel(id.isEmpty ? nil : id, group: group)
        rebuild()
    }

    /// The recommended one is stored as the default.
    public func setEffort(_ effort: String, group: String) {
        let recommended = rows.first { $0.group.id == group }?.recommendedEffort
        services.setGroupEffort(effort == recommended ? nil : effort, group: group)
        rebuild()
    }

    private func load(_ id: String) {
        loadTask?.cancel()
        loadedFor = id
        models = []
        rows = []
        state = .loading
        let services = services
        loadTask = Task { @MainActor [weak self] in
            let result: Result<[ModelsPageChoice], Error>
            do { result = .success(try await services.loadModels()) } catch { result = .failure(error) }
            guard let self, !Task.isCancelled, self.loadedFor == id else { return }
            switch result {
            case .success(let found):
                self.models = found
                self.state = .loaded
                self.rebuild()
            case .failure:
                self.state = .failed
            }
        }
    }

    private func rebuild() {
        guard state == .loaded else { return }
        rows = services.groups.map {
            Self.row(group: $0, models: models, defaultModelID: services.defaultModelID, chosenModelID: services.groupModelID($0.id),
                     chosenEffort: services.groupEffort($0.id), scale: services.effortScale)
        }
    }

    // MARK: Page logic

    /// The model a row runs on: its own if listed, else the API Keys page's, else the first listed.
    public static func effectiveModel(models: [ModelsPageChoice], defaultModelID: String?, chosenModelID: String?) -> ModelsPageChoice? {
        models.first { $0.id == chosenModelID } ?? models.first { $0.id == defaultModelID } ?? models.first
    }

    /// The group's own effort if the model takes it, else the nearest it takes; ties go to the lower one.
    public static func nearest(_ effort: String, in levels: [String], scale: [String]) -> String? {
        guard !levels.isEmpty else { return nil }
        if levels.contains(effort) { return effort }
        guard let target = scale.firstIndex(of: effort) else { return levels.first }
        return levels.min { lhs, rhs in
            let l = abs((scale.firstIndex(of: lhs) ?? 0) - target)
            let r = abs((scale.firstIndex(of: rhs) ?? 0) - target)
            return l == r ? (scale.firstIndex(of: lhs) ?? 0) < (scale.firstIndex(of: rhs) ?? 0) : l < r
        }
    }

    /// Above the recommended one: slower (stronger for Voice). Below it on Agents: may miss steps.
    public static func warning(group: String, effort: String, recommended: String, scale: [String]) -> String? {
        guard let chosen = scale.firstIndex(of: effort), let mark = scale.firstIndex(of: recommended) else { return nil }
        if chosen > mark { return group == "voice" ? ModelsCopy.slowerVoice : ModelsCopy.slower }
        if chosen < mark, group == "agents" { return ModelsCopy.fasterAgents }
        return nil
    }

    public static func row(group: ModelsPageGroup, models: [ModelsPageChoice], defaultModelID: String?, chosenModelID: String?, chosenEffort: String?, scale: [String]) -> ModelsRowState {
        let defaultModel = models.first { $0.id == defaultModelID } ?? models.first
        let selected = models.contains { $0.id == chosenModelID } ? chosenModelID ?? "" : ""
        let effective = effectiveModel(models: models, defaultModelID: defaultModelID, chosenModelID: selected.isEmpty ? nil : selected)
        let levels = effective?.effortLevels ?? []
        let recommended = nearest(group.recommendedEffort, in: levels, scale: scale)
        let effort = chosenEffort.flatMap { levels.contains($0) ? $0 : nil } ?? recommended
        let options = levels.map { (id: $0, label: ModelsCopy.effortName($0) + ($0 == recommended ? " (recommended)" : "")) }
        let warning = effort.flatMap { effort in recommended.flatMap { warning(group: group.id, effort: effort, recommended: $0, scale: scale) } }
        return ModelsRowState(
            group: group, defaultLabel: ModelsCopy.sameAsDefault(defaultModel?.label), modelOptions: models, selectedModelID: selected,
            effortOptions: options, selectedEffort: effort, recommendedEffort: recommended, warning: warning)
    }
}
