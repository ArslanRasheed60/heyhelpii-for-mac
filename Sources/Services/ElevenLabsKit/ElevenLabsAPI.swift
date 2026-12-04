import Foundation

/// The person's own ElevenLabs key for spoken lines. The key only ever goes in the `xi-api-key` header.
public enum ElevenLabsAPI {
    public static let host = URL(string: "https://api.elevenlabs.io")!
    public static let sampleRate = 24_000
    /// Raw PCM at the playback path's own rate. The ElevenLabs API reference names the rate only; 16-bit little-endian mono is what the service
    /// sends for `pcm_*` and should be confirmed on a live run.
    public static let outputFormat = "pcm_24000"
    public static let voicePrefix = "eleven-"
    /// "The first voice on the account": what a key just saved speaks with before a voice is picked.
    public static let firstVoice = voicePrefix

    public static func isElevenLabsVoice(_ id: String?) -> Bool { id?.hasPrefix(voicePrefix) ?? false }

    /// The service's own voice id inside an app voice id; nil for `firstVoice` or anything that is not one.
    public static func serviceID(voice: String?) -> String? {
        guard let voice, isElevenLabsVoice(voice) else { return nil }
        let id = String(voice.dropFirst(voicePrefix.count))
        return isServiceID(id) ? id : nil
    }

    /// ElevenLabs voice ids are short runs of letters and digits; anything else is never put in a request path.
    public static func isServiceID(_ text: String) -> Bool {
        (8...64).contains(text.count) && text.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) }
    }

    // MARK: Models

    public static let modelDefaultsKey = "heyhelpii.elevenLabs.model"
    /// The fast, low-cost model the ElevenLabs docs recommend for real-time speech; available on every plan.
    public static let defaultModel = "eleven_flash_v2_5"

    /// The speech models offered, fastest first, with the short descriptions from the ElevenLabs docs.
    public static let modelChoices: [(id: String, label: String)] = [
        (defaultModel, "Flash v2.5, fastest"),
        ("eleven_v4_turbo", "v4 Turbo, expressive and real-time"),
        ("eleven_v3_conversational", "v3 Conversational, expressive"),
        ("eleven_multilingual_v2", "Multilingual v2, lifelike"),
        ("eleven_v4", "v4, most expressive"),
        ("eleven_v3", "v3, human-like"),
    ]

    public static func chosenModel(defaults: UserDefaults) -> String {
        let stored = defaults.string(forKey: modelDefaultsKey)
        return modelChoices.first { $0.id == stored }?.id ?? defaultModel
    }

    // MARK: Requests

    public static func speakRequest(text: String, serviceVoiceID: String, key: String, model: String = defaultModel) throws -> URLRequest {
        guard isServiceID(serviceVoiceID) else { throw ElevenLabsError.noVoice }
        var parts = URLComponents(url: host.appendingPathComponent("v1/text-to-speech/\(serviceVoiceID)/stream"), resolvingAgainstBaseURL: false)!
        parts.queryItems = [URLQueryItem(name: "output_format", value: outputFormat)]
        var request = URLRequest(url: parts.url!)
        request.httpMethod = "POST"
        request.setValue(key, forHTTPHeaderField: "xi-api-key")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: ["text": text, "model_id": model])
        return request
    }

    /// The account's voices, or those matching the words; `voiceIDs` asks for exact voices (a pasted id).
    public static func voicesRequest(key: String, search: String? = nil, voiceIDs: [String] = [], pageSize: Int = 100) -> URLRequest {
        var parts = URLComponents(url: host.appendingPathComponent("v2/voices"), resolvingAgainstBaseURL: false)!
        var items = [URLQueryItem(name: "page_size", value: String(pageSize)), URLQueryItem(name: "include_total_count", value: "false")]
        if let search, !search.isEmpty { items.append(URLQueryItem(name: "search", value: search)) }
        for id in voiceIDs where isServiceID(id) { items.append(URLQueryItem(name: "voice_ids", value: id)) }
        parts.queryItems = items
        var request = URLRequest(url: parts.url!)
        request.setValue(key, forHTTPHeaderField: "xi-api-key")
        request.timeoutInterval = 20
        return request
    }

    /// The voices in a `GET /v2/voices` answer.
    public static func parseVoices(_ data: Data) -> [ElevenLabsVoice] {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let items = json["voices"] as? [[String: Any]] else { return [] }
        return items.compactMap { item in
            guard let id = item["voice_id"] as? String, isServiceID(id), let name = (item["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty
            else { return nil }
            let labels = item["labels"] as? [String: String] ?? [:]
            let traits = ["accent", "gender", "description", "use_case"].compactMap { labels[$0]?.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
            let subtitle = traits.prefix(2).map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " · ")
            let category = item["category"] as? String ?? ""
            let preview = (item["preview_url"] as? String).flatMap(URL.init(string:)).flatMap { $0.scheme == "https" ? $0 : nil }
            return ElevenLabsVoice(
                id: voicePrefix + id, name: name, subtitle: subtitle.isEmpty ? (category.isEmpty ? "ElevenLabs voice" : category.capitalized) : subtitle,
                isFemale: labels["gender"]?.lowercased() == "female", previewURL: preview)
        }
    }
}

public struct ElevenLabsVoice: Identifiable, Equatable, Sendable, Codable {
    public var id: String
    public var name: String
    public var subtitle: String
    public var isFemale: Bool
    /// ElevenLabs' own recording of the voice: a preview that spends nothing.
    public var previewURL: URL?

    public init(id: String, name: String, subtitle: String, isFemale: Bool = false, previewURL: URL? = nil) {
        self.id = id
        self.name = name
        self.subtitle = subtitle
        self.isFemale = isFemale
        self.previewURL = previewURL
    }
}

public enum ElevenLabsError: LocalizedError, Equatable {
    case rejected(status: Int)
    case noAudio
    case noVoice

    public var errorDescription: String? {
        switch self {
        case .rejected(let status): return "ElevenLabs refused the request (\(status))."
        case .noAudio: return "ElevenLabs sent no audio."
        case .noVoice: return "No ElevenLabs voice to speak with."
        }
    }
}

public enum ElevenLabsSpeak {
    static let chunkBytes = 4_800

    public static func stream(
        text: String, serviceVoiceID: String, key: String, model: String = ElevenLabsAPI.defaultModel, session: URLSession = .shared, chunk: (Data) async -> Void
    ) async throws {
        let (bytes, response) = try await session.bytes(for: try ElevenLabsAPI.speakRequest(text: text, serviceVoiceID: serviceVoiceID, key: key, model: model))
        if let status = (response as? HTTPURLResponse)?.statusCode, status != 200 { throw ElevenLabsError.rejected(status: status) }
        var pending = Data()
        var sent = false
        for try await byte in bytes {
            pending.append(byte)
            if pending.count >= chunkBytes {
                await chunk(pending)
                sent = true
                pending = Data()
            }
        }
        // PCM16: never a half sample.
        if pending.count % 2 == 1 { pending.removeLast() }
        if !pending.isEmpty {
            await chunk(pending)
            sent = true
        }
        if !sent { throw ElevenLabsError.noAudio }
    }
}

/// The voices on the person's ElevenLabs account, as last downloaded, plus any they found by search and kept. Kept in a
/// cache file (names and ids, no secret). Refreshed once per launch when the Voice page opens with a key.
@MainActor
public final class ElevenLabsVoiceCatalog {
    public static let shared = ElevenLabsVoiceCatalog()

    private struct Saved: Codable {
        var account: [ElevenLabsVoice]
        var kept: [ElevenLabsVoice]
    }

    public private(set) var account: [ElevenLabsVoice] = []
    public private(set) var kept: [ElevenLabsVoice] = []
    private var cacheFile: URL?
    private var hasRefreshed = false

    public init() {}

    /// The account's voices, then kept ones that are not among them.
    public var voices: [ElevenLabsVoice] { account + kept.filter { voice in !account.contains { $0.id == voice.id } } }

    public func voice(id: String?) -> ElevenLabsVoice? { voices.first { $0.id == id } }

    public func configure(cacheFile: URL) {
        self.cacheFile = cacheFile
        guard let data = try? Data(contentsOf: cacheFile), let saved = try? JSONDecoder().decode(Saved.self, from: data) else { return }
        account = saved.account
        kept = saved.kept
    }

    /// A failed download keeps the current list and tries again next time. `force` asks again within a launch (a key just saved).
    @discardableResult
    public func refresh(key: String, force: Bool = false, session: URLSession = .shared) async -> Bool {
        guard force || !hasRefreshed else { return true }
        guard let (data, response) = try? await session.data(for: ElevenLabsAPI.voicesRequest(key: key)), (response as? HTTPURLResponse)?.statusCode == 200 else { return false }
        hasRefreshed = true
        account = ElevenLabsAPI.parseVoices(data)
        save()
        return true
    }

    public func keep(_ voice: ElevenLabsVoice) {
        guard ElevenLabsAPI.serviceID(voice: voice.id) != nil, !voices.contains(where: { $0.id == voice.id }) else { return }
        kept.insert(voice, at: 0)
        save()
    }

    public func remove(id: String) {
        kept.removeAll { $0.id == id }
        save()
    }

    /// The key went: the lists are another account's from now on.
    public func clear() {
        account = []
        kept = []
        hasRefreshed = false
        save()
    }

    private func save() {
        guard let cacheFile, let encoded = try? JSONEncoder().encode(Saved(account: account, kept: kept)) else { return }
        try? FileManager.default.createDirectory(at: cacheFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? encoded.write(to: cacheFile, options: .atomic)
    }
}

public enum ElevenLabsLibrary {
    /// Words search the account's voices; a pasted voice id finds that one voice.
    public static func find(_ text: String, key: String, session: URLSession = .shared) async throws -> [ElevenLabsVoice] {
        let query = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return [] }
        let pasted = query.hasPrefix(ElevenLabsAPI.voicePrefix) ? String(query.dropFirst(ElevenLabsAPI.voicePrefix.count)) : query
        let isID = !pasted.contains(" ") && ElevenLabsAPI.isServiceID(pasted) && pasted.count >= 20
        let request = isID ? ElevenLabsAPI.voicesRequest(key: key, voiceIDs: [pasted]) : ElevenLabsAPI.voicesRequest(key: key, search: query, pageSize: 30)
        let (data, response) = try await session.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw ElevenLabsError.rejected(status: (response as? HTTPURLResponse)?.statusCode ?? 0) }
        return ElevenLabsAPI.parseVoices(data)
    }
}
