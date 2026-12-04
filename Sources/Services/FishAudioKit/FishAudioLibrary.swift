import Foundation

/// Fish Audio's voice library: the list the app loads by itself, and the search that finds any other voice. The key
/// only ever goes in the Authorization header.
public enum FishAudioLibrary {
    public static let listURL = URL(string: "https://api.fish.audio/model")!
    public static let pageSize = 20

    /// One page of Fish's own ranking, for the list the app loads by itself. `licensed` asks only for the voices Fish
    /// has secured the rights to from their owners; `language` asks only for voices in that language; `tag` asks only
    /// for voices with that tag, such as "female".
    public static func listRequest(
        key: String, licensed: Bool = false, language: String? = nil, tag: String? = nil, pageSize: Int = FishAudioVoiceLoading.limit
    ) -> URLRequest {
        var parts = URLComponents(url: listURL, resolvingAgainstBaseURL: false)!
        var items = [
            URLQueryItem(name: "page_size", value: String(min(100, max(1, pageSize)))), URLQueryItem(name: "page_number", value: "1"),
            URLQueryItem(name: "sort_by", value: "score"),
        ]
        if licensed { items.append(URLQueryItem(name: "licensed", value: "true")) }
        if let language, !language.isEmpty { items.append(URLQueryItem(name: "language", value: language)) }
        if let tag, !tag.isEmpty { items.append(URLQueryItem(name: "tag", value: tag)) }
        parts.queryItems = items
        return authorized(parts.url!, key: key)
    }

    /// Voices matching the words, most used first.
    public static func searchRequest(query: String, key: String, pageSize: Int = FishAudioLibrary.pageSize) -> URLRequest {
        var parts = URLComponents(url: listURL, resolvingAgainstBaseURL: false)!
        parts.queryItems = [
            URLQueryItem(name: "page_size", value: String(pageSize)), URLQueryItem(name: "page_number", value: "1"),
            URLQueryItem(name: "title", value: query), URLQueryItem(name: "sort_by", value: "task_count"),
        ]
        return authorized(parts.url!, key: key)
    }

    public static func voiceRequest(libraryID: String, key: String) -> URLRequest {
        authorized(listURL.appendingPathComponent(libraryID), key: key)
    }

    private static func authorized(_ url: URL, key: String) -> URLRequest {
        var request = URLRequest(url: url)
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        request.timeoutInterval = 20
        return request
    }

    /// The usable voices in a `GET /model` answer: trained text-to-speech models that were not taken down and that the
    /// app offers.
    public static func parseList(_ data: Data) -> [FishAudioVoice] {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let items = json["items"] as? [[String: Any]] else { return [] }
        return items.compactMap(voice)
    }

    /// The voice in a `GET /model/{id}` answer, or nil when it cannot speak or the app does not offer it.
    public static func parseVoice(_ data: Data) -> FishAudioVoice? {
        (try? JSONSerialization.jsonObject(with: data) as? [String: Any]).flatMap(voice)
    }

    static func voice(_ item: [String: Any]) -> FishAudioVoice? {
        guard let id = item["_id"] as? String, FishAudioAPI.libraryID(id) != nil, !FishAudioAPI.isBlocked(id),
              let title = (item["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty,
              (item["type"] as? String ?? "tts") == "tts", (item["state"] as? String ?? "trained") == "trained", item["dmca_taken_down"] as? Bool != true
        else { return nil }
        let author = ((item["author"] as? [String: Any])?["nickname"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let languages = (item["languages"] as? [String] ?? []).prefix(2).map { $0.uppercased() }
        let gender = gender(tags: item["tags"] as? [String] ?? [])
        let sample = ((item["samples"] as? [[String: Any]])?.first?["audio"] as? String).flatMap(URL.init(string:)).flatMap { $0.scheme?.hasPrefix("http") == true ? $0 : nil }
        return FishAudioVoice(
            id: FishAudioAPI.voicePrefix + id.lowercased(), name: title, subtitle: subtitle(gender: gender, languages: languages, author: author), sampleURL: sample,
            gender: gender)
    }

    /// A voice's gender is one of its tags. Nil when it has neither tag, or both.
    static func gender(tags: [String]) -> FishAudioGender? {
        let genders = Set(tags.compactMap { FishAudioGender(rawValue: $0.trimmingCharacters(in: .whitespaces).lowercased()) })
        return genders.count == 1 ? genders.first : nil
    }

    /// "Female · EN · by mira": what is known of the three, in that order. The same for loaded, found and kept voices.
    static func subtitle(gender: FishAudioGender?, languages: [String], author: String) -> String {
        let parts = [gender?.label, languages.isEmpty ? nil : languages.joined(separator: ", "), author.isEmpty ? nil : "by \(author)"]
        let subtitle = parts.compactMap { $0 }.joined(separator: " · ")
        return subtitle.isEmpty ? "Fish Audio voice" : subtitle
    }

    /// A voice saved with the older subtitle, author first ("by mira · EN"), with it in today's shape ("EN · by mira").
    /// Any other subtitle is left as it is.
    static func reshaped(_ voice: FishAudioVoice) -> FishAudioVoice {
        guard voice.subtitle.hasPrefix("by "), let last = voice.subtitle.range(of: " · ", options: .backwards) else { return voice }
        var reshaped = voice
        reshaped.subtitle = voice.subtitle[last.upperBound...] + " · " + voice.subtitle[..<last.lowerBound]
        return reshaped
    }

    /// Words find voices by title; a voice id or a `fish.audio/m/…` link finds that one voice.
    public static func find(_ text: String, key: String, session: URLSession = .shared) async throws -> [FishAudioVoice] {
        let query = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // A voice the app does not offer is not even asked for.
        guard !query.isEmpty, !FishAudioAPI.isBlocked(query) else { return [] }
        let request = FishAudioAPI.libraryID(query).map { voiceRequest(libraryID: $0, key: key) } ?? searchRequest(query: query, key: key)
        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 200
        if FishAudioAPI.libraryID(query) != nil {
            // An id that is unknown, private or taken down is simply not found.
            if [400, 403, 404].contains(status) { return [] }
            guard status == 200 else { throw FishAudioError.rejected(status: status) }
            return parseVoice(data).map { [$0] } ?? []
        }
        guard status == 200 else { throw FishAudioError.rejected(status: status) }
        return parseList(data)
    }
}

/// The voices the person added from Fish's library, kept as labels in defaults (ids and names are not secrets). The
/// voices the app loads by itself are not stored here; `FishAudioVoiceCatalog` holds those.
public final class FishAudioSavedVoices: @unchecked Sendable {
    public static let defaultsKey = "heyhelpii.fishAudio.savedVoices"
    public static let limit = 60

    private let defaults: UserDefaults
    public init(defaults: UserDefaults) { self.defaults = defaults }

    /// A voice the app does not offer is never returned, though an older list may still hold it. A voice kept before
    /// subtitles put the languages first comes back with its subtitle in today's shape.
    public var voices: [FishAudioVoice] {
        guard let data = defaults.data(forKey: Self.defaultsKey) else { return [] }
        return ((try? JSONDecoder().decode([FishAudioVoice].self, from: data)) ?? []).filter { !FishAudioAPI.isBlocked($0.id) }.map(FishAudioLibrary.reshaped)
    }

    /// The person's own voices, newest first.
    public var all: [FishAudioVoice] { voices }

    public func voice(id: String?) -> FishAudioVoice? { all.first { $0.id == id } }

    /// Adds a voice at the front; an already saved one is left as it is, and one the app does not offer is not added.
    public func add(_ voice: FishAudioVoice) {
        guard FishAudioAPI.referenceID(voice: voice.id) != nil, !all.contains(where: { $0.id == voice.id }) else { return }
        store(Array(([voice] + voices).prefix(Self.limit)))
    }

    public func remove(id: String) { store(voices.filter { $0.id != id }) }

    private func store(_ list: [FishAudioVoice]) {
        if list.isEmpty { defaults.removeObject(forKey: Self.defaultsKey) } else { defaults.set(try? JSONEncoder().encode(list), forKey: Self.defaultsKey) }
    }
}
