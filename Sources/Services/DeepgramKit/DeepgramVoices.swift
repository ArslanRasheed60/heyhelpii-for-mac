import Foundation

/// One voice from Deepgram's public list, `GET /v1/models` (no key needed).
public struct DeepgramVoice: Codable, Equatable, Sendable {
    public var id: String
    public var name: String
    public var language: String
    public var accent: String
    public var trait: String
    public var isFemale: Bool
    public var colorHex: String
    public var sampleURL: URL?

    public init(id: String, name: String, language: String, accent: String = "", trait: String = "", isFemale: Bool = true, colorHex: String = "", sampleURL: URL? = nil) {
        self.id = id
        self.name = name
        self.language = language
        self.accent = accent
        self.trait = trait
        self.isFemale = isFemale
        self.colorHex = colorHex
        self.sampleURL = sampleURL
    }

    public var subtitle: String { [accent, trait].filter { !$0.isEmpty }.joined(separator: " · ") }

    /// Only `aura-2` voices: the older generation is not offered.
    public static func parseModels(_ data: Data) -> [DeepgramVoice] {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let models = json["tts"] as? [[String: Any]] else { return [] }
        return models.compactMap { model -> DeepgramVoice? in
            guard model["architecture"] as? String == "aura-2", let id = model["canonical_name"] as? String else { return nil }
            let metadata = model["metadata"] as? [String: Any] ?? [:]
            let languages = model["languages"] as? [String] ?? []
            let tags = (metadata["tags"] as? [String] ?? []).map { $0.lowercased() }
            let trait = tags.first { $0 != "feminine" && $0 != "masculine" }?.capitalized ?? ""
            return DeepgramVoice(
                id: id, name: metadata["display_name"] as? String ?? (model["name"] as? String ?? id).capitalized,
                language: languages.first?.split(separator: "-").first.map(String.init) ?? "en", accent: metadata["accent"] as? String ?? "", trait: trait,
                isFemale: !tags.contains("masculine"), colorHex: metadata["color"] as? String ?? "",
                sampleURL: (metadata["sample"] as? String).flatMap(URL.init(string:)))
        }
    }

    /// English first, then by language, then by name.
    public static func sorted(_ voices: [DeepgramVoice]) -> [DeepgramVoice] {
        voices.sorted { ($0.language == "en" ? 0 : 1, $0.language, $0.name) < ($1.language == "en" ? 0 : 1, $1.language, $1.name) }
    }

    /// Before the first download: Deepgram's English names from its model docs, with no samples.
    public static let offlineList: [DeepgramVoice] = [
        "amalthea", "andromeda", "apollo", "arcas", "aries", "asteria", "athena", "atlas", "aurora", "callista", "cora", "cordelia", "delia", "draco", "electra",
        "harmonia", "helena", "hera", "hermes", "hyperion", "iris", "janus", "juno", "jupiter", "luna", "mars", "minerva", "neptune", "odysseus", "ophelia", "orion",
        "orpheus", "pandora", "phoebe", "pluto", "saturn", "selene", "thalia", "theia", "vesta", "zeus",
    ].map { DeepgramVoice(id: "aura-2-\($0)-en", name: $0.capitalized, language: "en", accent: "English") }
}

/// The voices Deepgram offers today: the last download, else the offline list. Refreshed once per launch when the voice page opens.
@MainActor
public final class DeepgramVoiceCatalog {
    public static let shared = DeepgramVoiceCatalog()
    static let modelsURL = URL(string: "https://api.deepgram.com/v1/models")!

    public private(set) var voices = DeepgramVoice.offlineList
    private var cacheFile: URL?
    private var hasRefreshed = false

    public init() {}

    public func configure(cacheFile: URL) {
        self.cacheFile = cacheFile
        guard let data = try? Data(contentsOf: cacheFile), let saved = try? JSONDecoder().decode([DeepgramVoice].self, from: data), !saved.isEmpty else { return }
        voices = DeepgramVoice.sorted(saved)
    }

    public func voice(id: String) -> DeepgramVoice? { voices.first { $0.id == id } }

    /// A failed download keeps the current list and tries again next time.
    public func refresh(session: URLSession = .shared) async {
        guard !hasRefreshed, let (data, _) = try? await session.data(from: Self.modelsURL) else { return }
        let parsed = DeepgramVoice.parseModels(data)
        guard !parsed.isEmpty else { return }
        hasRefreshed = true
        voices = DeepgramVoice.sorted(parsed)
        if let cacheFile, let encoded = try? JSONEncoder().encode(voices) {
            try? FileManager.default.createDirectory(at: cacheFile.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? encoded.write(to: cacheFile, options: .atomic)
        }
    }
}
