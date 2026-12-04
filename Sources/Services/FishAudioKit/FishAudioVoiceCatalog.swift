import Foundation

/// Which voices the app loads by itself once a key is saved, so there is something to pick without a search. Fish has
/// no free and paid voices: what a line costs depends on the speech model alone, so every voice here speaks on the
/// free model unless the person picked a paid one.
///
/// Fish's own ranking puts mostly men's voices at the top, so women's and men's voices are asked for apart and the
/// list takes from each in turn: half women, half men, when Fish has enough of both.
public enum FishAudioVoiceLoading {
    /// The most voices offered.
    public static let limit = 24
    /// With fewer voices of one gender than this, the next, wider list of that gender is asked for as well: half the list.
    public static let enough = limit / 2

    /// One list to ask Fish for.
    public struct Ask: Hashable, Sendable {
        /// Only the voices Fish has secured the rights to from their owners.
        public var licensed: Bool
        /// Only voices in this language; nil for any language.
        public var language: String?
        /// Only voices tagged with this gender; nil for either.
        public var gender: FishAudioGender?

        public init(licensed: Bool, language: String?, gender: FishAudioGender? = nil) {
            self.licensed = licensed
            self.language = language
            self.gender = gender
        }

        /// Whether the ask narrows Fish's list in a way it may refuse: by licence, language or gender. Only a list
        /// with none of the three is plain. A gender's list Fish refuses is an empty one, so the other gender can
        /// still fill the list.
        public var isNarrowed: Bool { licensed || language != nil || gender != nil }
    }

    /// The lists of one gender in the order they are asked for: the voices Fish has licensed, in the person's language
    /// and then in any language; then Fish's public voices the same way. Without a language, only the two any-language
    /// lists.
    public static func asks(language: String?, gender: FishAudioGender? = nil) -> [Ask] {
        let languages: [String?] = language.flatMap { $0.isEmpty ? nil : [$0, nil] } ?? [nil]
        return [true, false].flatMap { licensed in languages.map { Ask(licensed: licensed, language: $0, gender: gender) } }
    }

    /// The answers so far for one gender as one list: in the order they were asked for and, within an answer, in the
    /// order Fish gave; no voice twice; no voice the app does not offer; never more than `limit`.
    public static func merged(_ answers: [[FishAudioVoice]]) -> [FishAudioVoice] {
        var seen = Set<String>()
        return Array(answers.joined().filter { !FishAudioAPI.isBlocked($0.id) && seen.insert($0.id).inserted }.prefix(limit))
    }

    /// The lists taken from in turn, the first list first: a woman's voice, a man's, a woman's... When one list runs
    /// out, the others fill the places left. No voice twice; never more than `limit`.
    public static func interleaved(_ lists: [[FishAudioVoice]]) -> [FishAudioVoice] {
        var seen = Set<String>()
        var next = Array(repeating: 0, count: lists.count)
        var result: [FishAudioVoice] = []
        var taking = true
        while taking, result.count < limit {
            taking = false
            for index in lists.indices where result.count < limit {
                // A turn passes over voices already taken, so a voice on two lists costs neither list its place.
                while next[index] < lists[index].count {
                    let voice = lists[index][next[index]]
                    next[index] += 1
                    if !FishAudioAPI.isBlocked(voice.id), seen.insert(voice.id).inserted {
                        result.append(voice)
                        taking = true
                        break
                    }
                }
            }
        }
        return result
    }

    /// What one answer brings; nil for a failed ask. Fish does not say how it answers a language it does not know, a
    /// tag it does not know, or a key that may not ask for licensed voices only. So a narrowed list it refuses (400 or
    /// 422) counts as an empty one and the wider lists, and the other gender's, are still asked for. Any other
    /// refusal, and any refusal of a plain list, fails. When every list comes back empty there is still no list: the
    /// catalog keeps the one it has.
    public static func voices(answering ask: Ask, status: Int, data: Data) -> [FishAudioVoice]? {
        if status == 200 { return FishAudioLibrary.parseList(data) }
        return ask.isNarrowed && [400, 422].contains(status) ? [] : nil
    }

    /// Women's voices first, then men's: for each, list after list until that gender has `enough` voices, so one load
    /// is never more than eight requests (four with no language). Then the two lists taken from in turn, so the first
    /// voice, the one that speaks until the person picks one, is a woman's whenever Fish has one. Nil when an ask
    /// fails: a list that is only partly known is not offered.
    public static func load(language: String?, fetch: @Sendable (Ask) async -> [FishAudioVoice]?) async -> [FishAudioVoice]? {
        var lists: [[FishAudioVoice]] = []
        for gender in FishAudioGender.allCases {
            var answers: [[FishAudioVoice]] = []
            for ask in asks(language: language, gender: gender) {
                guard let answer = await fetch(ask) else { return nil }
                answers.append(answer)
                if merged(answers).count >= enough { break }
            }
            lists.append(merged(answers))
        }
        return interleaved(lists)
    }

    /// The person's language as a two-letter code: the first of their preferred languages that has one ("en" from
    /// "en-US"). A language with only a longer code is passed over for the next one. Nil when none has one.
    public static func languageCode(preferred: [String]) -> String? {
        preferred.lazy
            .compactMap { $0.split(whereSeparator: { $0 == "-" || $0 == "_" }).first?.lowercased() }
            .first { $0.count == 2 && $0.allSatisfy(\.isLetter) }
    }
}

/// The voices loaded from Fish Audio, as last downloaded. Kept in a cache file (names, ids, subtitles and sample
/// addresses; no secret), so the list is there before the next download. Refreshed once per launch: when the Voice
/// page opens with a key, when a line needs a voice and none is loaded, or when a line speaks with a voice that is
/// neither loaded nor kept.
@MainActor
public final class FishAudioVoiceCatalog {
    public static let shared = FishAudioVoiceCatalog()

    private struct Saved: Codable {
        var voices: [FishAudioVoice]
    }

    public private(set) var voices: [FishAudioVoice] = []
    /// Called after a refresh replaced the list, with the list as it was before, so the voice already chosen can be
    /// settled against the new one.
    public var listReplaced: (([FishAudioVoice]) -> Void)?
    private var cacheFile: URL?
    private var hasRefreshed = false
    private var download: Task<Bool, Never>?
    /// Counts the times the list was cleared, so a download that was under way then is not kept.
    private var clears = 0

    public init() {}

    public func voice(id: String?) -> FishAudioVoice? { voices.first { $0.id == id } }

    /// A cache file written before voices had a gender still reads, its subtitles in today's shape; a voice the app
    /// does not offer is left out of it.
    public func configure(cacheFile: URL) {
        self.cacheFile = cacheFile
        guard let data = try? Data(contentsOf: cacheFile), let saved = try? JSONDecoder().decode(Saved.self, from: data) else { return }
        voices = saved.voices.filter { !FishAudioAPI.isBlocked($0.id) }.map(FishAudioLibrary.reshaped)
    }

    /// A failed download keeps the current list and tries again next time. `force` asks again within a launch (a key
    /// just saved). `language` is the person's two-letter language code. A caller that arrives while a download is
    /// under way waits for that one, so Fish is never asked twice at once.
    @discardableResult
    public func refresh(key: String, force: Bool = false, language: String? = nil, session: URLSession = .shared) async -> Bool {
        if let download { return await download.value }
        guard force || !hasRefreshed else { return true }
        let task = Task { @MainActor [weak self] () -> Bool in
            guard let self else { return false }
            defer { self.download = nil }
            return await self.load(key: key, language: language, session: session)
        }
        download = task
        return await task.value
    }

    private func load(key: String, language: String?, session: URLSession) async -> Bool {
        let clearsAtStart = clears
        let loaded = await FishAudioVoiceLoading.load(language: language) { ask in
            let request = FishAudioLibrary.listRequest(key: key, licensed: ask.licensed, language: ask.language, tag: ask.gender?.rawValue)
            guard let (data, response) = try? await session.data(for: request), let status = (response as? HTTPURLResponse)?.statusCode else { return nil }
            return FishAudioVoiceLoading.voices(answering: ask, status: status, data: data)
        }
        // An answer without a usable voice is not a list, and neither is one that arrives after the key went.
        guard let loaded, !loaded.isEmpty, clears == clearsAtStart else { return false }
        let previous = voices
        voices = loaded
        hasRefreshed = true
        save()
        listReplaced?(previous)
        return true
    }

    /// The key went: nothing is offered until another key loads the list again.
    public func clear() {
        clears += 1
        voices = []
        hasRefreshed = false
        save()
    }

    private func save() {
        guard let cacheFile, let encoded = try? JSONEncoder().encode(Saved(voices: voices)) else { return }
        try? FileManager.default.createDirectory(at: cacheFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? encoded.write(to: cacheFile, options: .atomic)
    }
}
