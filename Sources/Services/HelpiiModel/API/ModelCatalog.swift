import Foundation

/// The capability tree from `GET /v1/models`. Leaves carry `supported`. A path the tree does not mention reads as nil,
/// which means "unknown, try it and fall back", never "no".
public struct ModelCapabilities: Sendable, Equatable, Codable {
    public var tree: JSONValue

    public init(tree: JSONValue) {
        self.tree = tree
    }

    public init(from decoder: Decoder) throws {
        tree = try JSONValue(from: decoder)
    }

    public func encode(to encoder: Encoder) throws {
        try tree.encode(to: encoder)
    }

    public func supported(_ path: String...) -> Bool? {
        var node: JSONValue? = tree
        for key in path { node = node?[key] }
        if let value = node?.boolValue { return value }
        return node?["supported"]?.boolValue
    }

    public var imageInput: Bool? { supported("image_input") }
    public var structuredOutputs: Bool? { supported("structured_outputs") }
    public var effort: Bool? { supported("effort") }
    public func effort(_ level: Effort) -> Bool? { supported("effort", level.rawValue) }
    public func thinking(_ type: String) -> Bool? { supported("thinking", "types", type) }

    /// Web tool versions are checked at several plausible places. The live tree is not documented for them, so the
    /// request layer also learns from a 400 (`ModelQuirks`).
    public func serverTool(named name: String, type: String) -> Bool? {
        if let exact = supported("server_tools", name, type) ?? supported(type) { return exact }
        return supported("server_tools", name) ?? supported(name)
    }
}

public struct ModelInfo: Identifiable, Sendable, Equatable, Codable {
    public var id: String
    public var displayName: String
    public var createdAt: String?
    /// The context window.
    public var maxInputTokens: Int?
    /// The output cap.
    public var maxOutputTokens: Int?
    public var capabilities: ModelCapabilities?

    public init(
        id: String, displayName: String? = nil, createdAt: String? = nil, maxInputTokens: Int? = nil, maxOutputTokens: Int? = nil,
        capabilities: ModelCapabilities? = nil
    ) {
        self.id = id
        self.displayName = displayName ?? id
        self.createdAt = createdAt
        self.maxInputTokens = maxInputTokens
        self.maxOutputTokens = maxOutputTokens
        self.capabilities = capabilities
    }

    enum CodingKeys: String, CodingKey {
        case id
        case displayName = "display_name"
        case createdAt = "created_at"
        case maxInputTokens = "max_input_tokens"
        case maxOutputTokens = "max_tokens"
        case capabilities
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        displayName = try container.decodeIfPresent(String.self, forKey: .displayName) ?? id
        createdAt = try container.decodeIfPresent(String.self, forKey: .createdAt)
        maxInputTokens = try container.decodeIfPresent(Int.self, forKey: .maxInputTokens)
        maxOutputTokens = try container.decodeIfPresent(Int.self, forKey: .maxOutputTokens)
        capabilities = try container.decodeIfPresent(ModelCapabilities.self, forKey: .capabilities)
    }
}

extension ModelInfo {
    /// The effort levels this model takes, for the Models page. Empty when it has no effort setting.
    /// Claude reads its capability tree; OpenAI reasoning models take low to high; Gemini 3 and later take a thinking level.
    public func effortLevels(provider: LLMProvider) -> [Effort] {
        let id = id.lowercased()
        switch provider {
        case .anthropic:
            guard let capabilities else { return id.hasPrefix("claude-") ? Effort.allCases : [] }
            guard capabilities.effort != false else { return [] }
            return Effort.allCases.filter { capabilities.effort($0) != false }
        case .openai:
            let reasoning = ["o1", "o3", "o4", "o5"].contains(where: id.hasPrefix) || id.hasPrefix("gpt-5") || id.hasPrefix("gpt-6")
            return reasoning ? [.low, .medium, .high] : []
        case .gemini:
            let parts = id.split(separator: "-")
            guard parts.count > 1, let version = Double(parts[1]), version >= 3 else { return [] }
            return [.low, .high]
        case .custom:
            // Unknown models: no effort is sent, since a server may reject the field.
            return []
        }
    }
}

/// Which model serves each lane. The user's chosen model is the default everywhere, a per-lane override wins, and no
/// model is assumed to exist.
public struct ModelRoster: Sendable, Equatable {
    public var discovered: [ModelInfo]
    public var defaultModelID: String?
    public var laneOverrides: [Lane: String]

    public init(discovered: [ModelInfo] = [], defaultModelID: String? = nil, laneOverrides: [Lane: String] = [:]) {
        self.discovered = discovered
        self.defaultModelID = defaultModelID
        self.laneOverrides = laneOverrides
    }

    public static let preferredDefaultModelID = "claude-sonnet-5-5"

    /// Nothing chosen in Developer settings: Sonnet 5.5 when the key reaches it, else the newest it does. Without this every turn ends in `missingModel`.
    public mutating func applyDefaultWhenNothingChosen() {
        guard defaultModelID?.isEmpty ?? true else { return }
        defaultModelID = discovered.first { $0.id == Self.preferredDefaultModelID }?.id ?? discovered.first?.id
    }

    public func model(for lane: Lane, preference: ModelPreference = .userChoice) throws -> ModelInfo {
        if let override = laneOverrides[lane], !override.isEmpty { return info(for: override) }
        if case .cheapestDiscovered(let family) = preference, let cheap = cheapest(family: family) { return cheap }
        guard let chosen = defaultModelID, !chosen.isEmpty else { throw ModelError.missingModel }
        return info(for: chosen)
    }

    private func info(for id: String) -> ModelInfo {
        discovered.first { $0.id == id } ?? ModelInfo(id: id)
    }

    /// Claude's small family, else the other providers' small models, cheapest kind first.
    private func cheapest(family: String) -> ModelInfo? {
        for name in [family, "flash-lite", "mini", "flash"] {
            if let found = newest(inFamily: name, excluding: name == "mini" ? ["realtime", "audio"] : []) { return found }
        }
        return nil
    }

    private func newest(inFamily family: String, excluding: [String] = []) -> ModelInfo? {
        let matching = discovered.filter { model in
            let id = model.id.lowercased()
            return id.contains(family) && !excluding.contains { id.contains($0) }
        }
        // Gemini lists no dates; its list is already best first.
        guard matching.contains(where: { $0.createdAt != nil }) else { return matching.first }
        return matching.max { ($0.createdAt ?? "") < ($1.createdAt ?? "") }
    }
}

public enum ModelPreference: Sendable, Equatable {
    case userChoice
    /// A small call that does not need the user's main model. Only a model discovery actually returned is used.
    case cheapestDiscovered(family: String)
}

struct ModelsPage: Decodable {
    var data: [ModelInfo]
    var hasMore: Bool?
    var lastID: String?

    enum CodingKeys: String, CodingKey {
        case data
        case hasMore = "has_more"
        case lastID = "last_id"
    }
}
