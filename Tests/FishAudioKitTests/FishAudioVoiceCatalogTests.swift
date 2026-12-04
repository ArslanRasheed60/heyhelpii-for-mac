import Foundation
import Testing
@testable import FishAudioKit

/// Invented voices: number `n` has the library id that ends in `n`.
private func voice(_ number: Int) -> FishAudioVoice {
    FishAudioVoice(id: "fish-" + String(format: "%032x", number), name: "Voice \(number)", subtitle: "Fish Audio voice")
}

private func voices(_ numbers: [Int]) -> [FishAudioVoice] { numbers.map(voice) }

/// The two voices the app does not offer, as Fish lists them.
private let blockedIDs = ["933563129e564b19a115bedd57b7406a", "ca3007f96ae7499ab87d27ea3599956a"]
private let blockedVoices = blockedIDs.map { FishAudioVoice(id: "fish-" + $0, name: "Blocked", subtitle: "") }

/// A `GET /model` answer listing the numbered voices, each with a sample, tagged with `gender` when one is given.
private func listJSON(_ numbers: [Int], gender: String? = nil, extraIDs: [String] = []) -> Data {
    let ids = numbers.map { String(format: "%032x", $0) } + extraIDs
    let items = ids.map { id in
        var item: [String: Any] = ["_id": id, "type": "tts", "state": "trained", "title": "Voice \(id)", "samples": [["audio": "https://cdn.example/\(id).mp3"]]]
        if let gender { item["tags"] = [gender, "middle-aged", "narration"] }
        return item
    }
    return (try? JSONSerialization.data(withJSONObject: ["total": items.count, "items": items])) ?? Data()
}

/// What a test was asked for, in order.
private final class AskLog: @unchecked Sendable {
    private let lock = NSLock()
    private var asks: [FishAudioVoiceLoading.Ask] = []
    func note(_ ask: FishAudioVoiceLoading.Ask) { lock.withLock { asks.append(ask) } }
    var all: [FishAudioVoiceLoading.Ask] { lock.withLock { asks } }
}

/// Which voices the app loads by itself: women's and men's voices apart, each licensed ones in the person's language
/// first, then wider lists only while that gender has too few; then the two taken from in turn.
@Suite struct FishAudioVoiceLoadingTests {
    private typealias Ask = FishAudioVoiceLoading.Ask

    private func female(_ licensed: Bool, _ language: String?) -> Ask { Ask(licensed: licensed, language: language, gender: .female) }
    private func male(_ licensed: Bool, _ language: String?) -> Ask { Ask(licensed: licensed, language: language, gender: .male) }

    /// Loads with canned answers; an ask with no answer fails.
    private func load(language: String? = "en", _ answers: [Ask: [Int]]) async -> (voices: [FishAudioVoice]?, asked: [Ask]) {
        let log = AskLog()
        let loaded = await FishAudioVoiceLoading.load(language: language) { ask in
            log.note(ask)
            return answers[ask].map(voices)
        }
        return (loaded, log.all)
    }

    /// Every list of both genders answered with nothing, except the ones given.
    private func emptyBut(language: String? = "en", _ answers: [Ask: [Int]]) -> [Ask: [Int]] {
        let all = FishAudioGender.allCases.flatMap { FishAudioVoiceLoading.asks(language: language, gender: $0) }
        return Dictionary(uniqueKeysWithValues: all.map { ($0, [Int]()) }).merging(answers) { $1 }
    }

    @Test func eachGendersListsAreAskedForLicensedFirstAndInThePersonsLanguageFirst() {
        #expect(FishAudioVoiceLoading.asks(language: "de", gender: .female) == [female(true, "de"), female(true, nil), female(false, "de"), female(false, nil)])
        #expect(FishAudioVoiceLoading.asks(language: nil, gender: .male) == [male(true, nil), male(false, nil)])
        #expect(FishAudioVoiceLoading.asks(language: "", gender: .male) == FishAudioVoiceLoading.asks(language: nil, gender: .male))
        #expect(FishAudioVoiceLoading.asks(language: "de").allSatisfy { $0.gender == nil })
        #expect(FishAudioVoiceLoading.enough == 12 && FishAudioVoiceLoading.limit == 24)
        #expect(FishAudioGender.allCases == [.female, .male])
    }

    @Test func plentyOfBothMakesAListOfHalfWomenHalfMenThatStartsWithAWoman() async {
        let result = await load([female(true, "en"): Array(1...20), male(true, "en"): Array(101...130)])
        // Twelve of each is enough: one list per gender.
        #expect(result.asked == [female(true, "en"), male(true, "en")])
        let expected = (0..<12).flatMap { [1 + $0, 101 + $0] }
        #expect(result.voices == voices(expected))
        #expect(result.voices?.count == 24)
    }

    @Test func aGenderWithTooFewIsWidenedAndTheOtherFillsThePlacesLeft() async {
        // Women's voices are few everywhere: every list of theirs is asked for, and brings five in all.
        let answers = [
            female(true, "en"): [1, 2], female(true, nil): [2, 3], female(false, "en"): [4], female(false, nil): [5, 1],
            male(true, "en"): Array(101...124),
        ]
        let result = await load(answers)
        #expect(result.asked == [female(true, "en"), female(true, nil), female(false, "en"), female(false, nil), male(true, "en")])
        // Five women's voices in turn with men's, then men's to the end of the list.
        #expect(result.voices == voices([1, 101, 2, 102, 3, 103, 4, 104, 5, 105] + Array(106...119)))
        #expect(result.voices?.count == 24)
        #expect(result.voices?.first == voice(1))
    }

    @Test func aGenderWithNoVoiceAtAllLeavesTheOtherAlone() async {
        let result = await load(emptyBut([male(true, "en"): Array(101...110), male(true, nil): [110, 111, 112, 113, 114, 115]]))
        // The men's list stops widening at twelve; the women's lists were all asked for.
        #expect(result.asked == FishAudioVoiceLoading.asks(language: "en", gender: .female) + [male(true, "en"), male(true, nil)])
        #expect(result.voices == voices(Array(101...115)))

        let noMen = await load(emptyBut([female(true, "en"): Array(1...7)]))
        #expect(noMen.voices == voices(Array(1...7)) && noMen.asked.count == 8)
    }

    @Test func theFirstVoiceIsAWomansWheneverThereIsOne() async {
        // A single woman's voice, from the last and widest list, still leads.
        let result = await load(emptyBut([female(false, nil): [7], male(true, "en"): Array(101...124)]))
        #expect(result.voices?.first == voice(7))
        #expect(result.voices?.dropFirst().first == voice(101))
        let withoutLanguage = await load(language: nil, emptyBut(language: nil, [female(true, nil): [3], male(true, nil): Array(101...112)]))
        #expect(withoutLanguage.voices?.first == voice(3))
    }

    @Test func noVoiceIsListedTwiceAndTheListStopsAtTheLimit() async {
        // A voice Fish gives twice, within a gender or under both, is listed once, in its first place.
        let result = await load([female(true, "en"): [1, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12], male(true, "en"): [2, 1, 101, 102, 103, 104, 105, 106, 107, 108, 109, 110]])
        #expect(result.voices == voices([1, 2, 3, 101, 4, 102, 5, 103, 6, 104, 7, 105, 8, 106, 9, 107, 10, 108, 11, 109, 12, 110]))
        #expect(Set(result.voices?.map(\.id) ?? []).count == result.voices?.count)
        #expect(FishAudioVoiceLoading.merged([voices([5, 6]), voices([6, 5, 7])]) == voices([5, 6, 7]))
        #expect(FishAudioVoiceLoading.merged([voices(Array(1...30))]).count == 24)
        #expect(FishAudioVoiceLoading.interleaved([voices([1, 1, 2]), voices([2, 1, 3])]) == voices([1, 2, 3]))
        #expect(FishAudioVoiceLoading.interleaved([voices(Array(1...30)), voices(Array(101...130))]).count == 24)
        #expect(FishAudioVoiceLoading.interleaved([voices([1, 2]), []]) == voices([1, 2]))
        #expect(FishAudioVoiceLoading.interleaved([[], voices([101, 102])]) == voices([101, 102]))
        #expect(FishAudioVoiceLoading.interleaved([]) == [])

        let many = await load([female(true, "en"): Array(1...60), male(true, "en"): Array(101...160)])
        #expect(many.voices == voices((0..<12).flatMap { [1 + $0, 101 + $0] }))
    }

    @Test func oneLoadIsNeverMoreThanEightRequests() async {
        // One voice in every list is never enough: every list of both genders is asked for, and no more.
        let everyList = FishAudioGender.allCases.flatMap { FishAudioVoiceLoading.asks(language: "en", gender: $0) }
        let result = await load(Dictionary(uniqueKeysWithValues: everyList.enumerated().map { ($1, [$0 + 1]) }))
        #expect(result.asked == everyList && result.asked.count == 8)
        #expect(result.voices == voices([1, 5, 2, 6, 3, 7, 4, 8]))  // Women's in the order asked, in turn with men's.
        // Without a language, four.
        let anyLanguage = FishAudioGender.allCases.flatMap { FishAudioVoiceLoading.asks(language: nil, gender: $0) }
        let plain = await load(language: nil, Dictionary(uniqueKeysWithValues: anyLanguage.map { ($0, [Int]()) }))
        #expect(plain.asked == anyLanguage && plain.asked.count == 4)
    }

    @Test func aFailedAskFailsTheWholeLoad() async {
        var result = await load([:])
        #expect(result.voices == nil && result.asked.count == 1)
        result = await load([female(true, "en"): [1, 2, 3]])  // The second women's list cannot be had.
        #expect(result.voices == nil && result.asked.count == 2)
        result = await load([female(true, "en"): Array(1...12)])  // Enough women; the men's list cannot be had.
        #expect(result.voices == nil && result.asked == [female(true, "en"), male(true, "en")])
    }

    @Test func voicesTheAppDoesNotOfferAreNeverOnTheLoadedList() async {
        let log = AskLog()
        let loaded = await FishAudioVoiceLoading.load(language: "en") { ask in
            log.note(ask)
            return ask.gender == .female ? blockedVoices + voices(Array(1...12)) : voices(Array(101...112)) + blockedVoices
        }
        #expect(loaded == voices((0..<12).flatMap { [1 + $0, 101 + $0] }))
        // Left out before counting: twelve women's voices are still enough with them gone.
        #expect(log.all.count == 2)
        #expect(FishAudioVoiceLoading.merged([blockedVoices]).isEmpty && FishAudioVoiceLoading.interleaved([blockedVoices, voices([1])]) == voices([1]))
    }

    @Test func thePersonsLanguageIsTheFirstPreferredOneWithATwoLetterCode() {
        #expect(FishAudioVoiceLoading.languageCode(preferred: ["en-US", "de-DE"]) == "en")
        #expect(FishAudioVoiceLoading.languageCode(preferred: ["zh-Hans-CN"]) == "zh")
        #expect(FishAudioVoiceLoading.languageCode(preferred: ["PT_br"]) == "pt")
        #expect(FishAudioVoiceLoading.languageCode(preferred: ["ja"]) == "ja")
        // A language with only a longer code is passed over for the person's next language.
        #expect(FishAudioVoiceLoading.languageCode(preferred: ["yue-Hant-HK", "en-HK"]) == "en")
        #expect(FishAudioVoiceLoading.languageCode(preferred: ["fil-PH", "", "x1", "es-PH", "en-PH"]) == "es")
        #expect(FishAudioVoiceLoading.languageCode(preferred: ["yue-Hant-HK"]) == nil)  // No two-letter code: any language.
        #expect(FishAudioVoiceLoading.languageCode(preferred: []) == nil)
    }

    @Test func aNarrowedListFishRefusesCountsAsEmptyAndAnyOtherRefusalFails() {
        let list = listJSON([1, 2])
        for gender in [nil, FishAudioGender.female, .male] {
            var narrowed = [Ask(licensed: true, language: "xx", gender: gender), Ask(licensed: true, language: nil, gender: gender), Ask(licensed: false, language: "xx", gender: gender)]
            // A gender narrows the list too: only a list with no licence, language or gender is plain.
            if gender != nil { narrowed.append(Ask(licensed: false, language: nil, gender: gender)) }
            let plain = Ask(licensed: false, language: nil, gender: nil)
            #expect(narrowed.allSatisfy(\.isNarrowed) && !plain.isNarrowed)
            for ask in narrowed + [plain] {
                #expect(FishAudioVoiceLoading.voices(answering: ask, status: 200, data: list)?.map(\.id) == voices([1, 2]).map(\.id))
                // A wrong key, a spent balance, too many asks and a broken service are failures whatever was asked.
                for status in [401, 402, 403, 404, 429, 500, 503] { #expect(FishAudioVoiceLoading.voices(answering: ask, status: status, data: list) == nil) }
            }
            for status in [400, 422] {
                for ask in narrowed { #expect(FishAudioVoiceLoading.voices(answering: ask, status: status, data: list) == []) }
                #expect(FishAudioVoiceLoading.voices(answering: plain, status: status, data: list) == nil)
            }
        }
    }

    @Test func refusedNarrowedListsLeaveTheWiderOnesToFillTheList() async {
        // Fish knows neither the language nor the licensed filter: each gender's plain list is its whole list.
        var result = await load(language: "xx", emptyBut(language: "xx", [female(false, nil): Array(1...9), male(false, nil): Array(101...103)]))
        #expect(result.voices == voices([1, 101, 2, 102, 3, 103, 4, 5, 6, 7, 8, 9]) && result.asked.count == 8)
        // Nothing anywhere is an empty list, which the catalog does not take for one.
        result = await load(language: nil, emptyBut(language: nil, [:]))
        #expect(result.voices == [] && result.asked.count == 4)
    }
}

/// Serves canned answers to the catalog's requests; no request leaves the process. Each test uses a key of its own
/// and its answers are looked up by that key, so tests can run side by side.
final class CannedFishLists: URLProtocol, @unchecked Sendable {
    typealias Answer = @Sendable (URLRequest) -> (status: Int, body: Data)?

    private static let lock = NSLock()
    nonisolated(unsafe) private static var answers: [String: Answer] = [:]
    nonisolated(unsafe) private static var seen: [String: [URLRequest]] = [:]

    static func session() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [CannedFishLists.self]
        return URLSession(configuration: configuration)
    }

    /// Answers every request made with `key`. A nil answer is a connection that fails.
    static func serve(key: String, _ answer: @escaping Answer) { lock.withLock { answers["Bearer \(key)"] = answer } }
    static func requests(key: String) -> [URLRequest] { lock.withLock { seen["Bearer \(key)"] ?? [] } }
    static func forget(key: String) {
        lock.withLock {
            answers["Bearer \(key)"] = nil
            seen["Bearer \(key)"] = nil
        }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let authorization = request.value(forHTTPHeaderField: "Authorization") ?? ""
        let answer = Self.lock.withLock { () -> Answer? in
            Self.seen[authorization, default: []].append(request)
            return Self.answers[authorization]
        }
        guard let url = request.url, let (status, body) = answer?(request), let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil) else {
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

/// The query of a list request, by name.
private func query(_ request: URLRequest) -> [String: String] {
    let items = request.url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) }?.queryItems ?? []
    return Dictionary(items.map { ($0.name, $0.value ?? "") }) { first, _ in first }
}

/// The loaded list: downloaded with the key, kept in a cache file, refreshed once per launch.
@MainActor @Suite struct FishAudioVoiceCatalogTests {
    private let key = "test-key-\(UUID().uuidString)"
    private let session = CannedFishLists.session()

    private func cacheFile() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("fish-catalog-\(UUID().uuidString)", isDirectory: true).appendingPathComponent("FishAudioVoices.json")
    }

    /// Answers every list with these voices, whichever gender is asked for. Twelve or more are enough for a gender, so
    /// a load is then two requests.
    private func serve(_ numbers: [Int]) {
        CannedFishLists.serve(key: key) { _ in (200, listJSON(numbers)) }
    }

    /// Answers women's lists with `women` and men's with `men`, each tagged as Fish tags them.
    private func serve(women: [Int], men: [Int], blocked: [String] = []) {
        CannedFishLists.serve(key: key) { request in
            query(request)["tag"] == "female" ? (200, listJSON(women, gender: "female", extraIDs: blocked)) : (200, listJSON(men, gender: "male", extraIDs: blocked))
        }
    }

    @Test func theListIsLoadedWithTheKeyInItsHeaderAndComesBackFromTheCacheFile() async throws {
        defer { CannedFishLists.forget(key: key) }
        let file = cacheFile()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        serve(women: Array(1...12), men: Array(101...112))
        let catalog = FishAudioVoiceCatalog()
        catalog.configure(cacheFile: file)
        #expect(catalog.voices.isEmpty)
        #expect(await catalog.refresh(key: key, language: "en", session: session))
        let expected = voices((0..<12).flatMap { [1 + $0, 101 + $0] })
        #expect(catalog.voices.map(\.id) == expected.map(\.id))
        #expect(catalog.voices.map(\.gender) == (0..<12).flatMap { _ in [FishAudioGender.female, .male] })
        #expect(catalog.voices.first?.subtitle == "Female")
        #expect(catalog.voice(id: voice(4).id)?.name == "Voice \(String(format: "%032x", 4))")
        #expect(catalog.voice(id: "fish-other") == nil && catalog.voice(id: nil) == nil)

        // One request per gender was enough, with the gender as a tag and the key only in the header.
        let asked = CannedFishLists.requests(key: key)
        #expect(asked.count == 2)
        #expect(asked.allSatisfy { $0.url?.path == "/model" && $0.url?.host == "api.fish.audio" })
        #expect(query(asked[0]) == ["page_size": "24", "page_number": "1", "sort_by": "score", "licensed": "true", "language": "en", "tag": "female"])
        #expect(query(asked[1]) == ["page_size": "24", "page_number": "1", "sort_by": "score", "licensed": "true", "language": "en", "tag": "male"])
        #expect(asked.allSatisfy { $0.url?.absoluteString.contains(key) == false })

        // The cache file holds names, ids, subtitles, genders and sample addresses, and nothing of the key.
        let written = try Data(contentsOf: file)
        #expect(!String(decoding: written, as: UTF8.self).contains(key))
        let saved = try #require(JSONSerialization.jsonObject(with: written) as? [String: Any])
        let entries = try #require(saved["voices"] as? [[String: Any]])
        #expect(saved.keys.sorted() == ["voices"] && entries.count == 24)
        #expect(entries.allSatisfy { Set($0.keys) == ["id", "name", "subtitle", "sampleURL", "gender"] })

        let reopened = FishAudioVoiceCatalog()
        reopened.configure(cacheFile: file)
        #expect(reopened.voices == catalog.voices)
        #expect(reopened.voice(id: voice(9).id)?.sampleURL?.absoluteString == "https://cdn.example/\(String(format: "%032x", 9)).mp3")
    }

    /// A cache file written before voices had a gender still reads, and a voice the app no longer offers is left out.
    @Test func anOlderCacheFileStillReadsWithoutTheVoicesTheAppDoesNotOffer() throws {
        let file = cacheFile()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let old: [[String: Any]] = [
            ["id": voice(1).id, "name": "Voice 1", "subtitle": "by mira · EN", "sampleURL": "https://cdn.example/1.mp3"],
            ["id": "fish-" + blockedIDs[0], "name": "Sarah", "subtitle": "by someone · EN"],
            ["id": voice(2).id, "name": "Voice 2", "subtitle": "EN"],
            ["id": "fish-" + blockedIDs[1].uppercased(), "name": "E-girl", "subtitle": "EN"],
        ]
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONSerialization.data(withJSONObject: ["voices": old]).write(to: file)
        let catalog = FishAudioVoiceCatalog()
        catalog.configure(cacheFile: file)
        #expect(catalog.voices.map(\.id) == [voice(1).id, voice(2).id])
        #expect(catalog.voices.allSatisfy { $0.gender == nil })
        // An older subtitle is read in today's shape: languages, then the author.
        #expect(catalog.voices[0].subtitle == "EN · by mira" && catalog.voices[0].sampleURL?.absoluteString == "https://cdn.example/1.mp3")
        #expect(catalog.voices[1].subtitle == "EN")
        #expect(catalog.voice(id: "fish-" + blockedIDs[0]) == nil)
    }

    @Test func voicesTheAppDoesNotOfferAreLeftOutOfTheDownloadedList() async {
        defer { CannedFishLists.forget(key: key) }
        serve(women: Array(1...12), men: Array(101...112), blocked: blockedIDs)
        let catalog = FishAudioVoiceCatalog()
        #expect(await catalog.refresh(key: key, language: "en", session: session))
        #expect(catalog.voices.count == 24)
        #expect(!catalog.voices.contains { FishAudioAPI.isBlocked($0.id) })
        #expect(catalog.voice(id: "fish-" + blockedIDs[0]) == nil && catalog.voice(id: "fish-" + blockedIDs[1]) == nil)
    }

    @Test func tooFewVoicesOfAGenderAskForItsWiderListsButNeverMoreThanEightInAll() async {
        defer { CannedFishLists.forget(key: key) }
        CannedFishLists.serve(key: key) { request in
            let asked = query(request)
            let women = asked["tag"] == "female"
            switch (asked["licensed"] == "true", asked["language"]) {
            case (true, "fr"?): return (200, listJSON(women ? [1, 2] : [101]))
            case (true, nil): return (200, listJSON(women ? [2, 3] : [102]))
            case (false, "fr"?): return (200, listJSON(women ? [4] : [103]))
            default: return (200, listJSON(women ? [1, 5, 6] : [104, 101]))
            }
        }
        let catalog = FishAudioVoiceCatalog()
        #expect(await catalog.refresh(key: key, language: "fr", session: session))
        #expect(catalog.voices.map(\.id) == voices([1, 101, 2, 102, 3, 103, 4, 104, 5, 6]).map(\.id))
        let asked = CannedFishLists.requests(key: key).map(query)
        #expect(asked.map { $0["tag"] } == ["female", "female", "female", "female", "male", "male", "male", "male"])
        #expect(asked.map { $0["licensed"] } == ["true", "true", nil, nil, "true", "true", nil, nil])
        #expect(asked.map { $0["language"] } == ["fr", nil, "fr", nil, "fr", nil, "fr", nil])
    }

    @Test func aFailedDownloadKeepsTheListAndIsTriedAgainNextTime() async {
        defer { CannedFishLists.forget(key: key) }
        let catalog = FishAudioVoiceCatalog()
        // No connection, then a refusal: nothing is loaded, and each next ask tries again.
        CannedFishLists.serve(key: key) { _ in nil }
        #expect(await catalog.refresh(key: key, language: "en", session: session) == false)
        CannedFishLists.serve(key: key) { _ in (401, Data()) }
        #expect(await catalog.refresh(key: key, language: "en", session: session) == false)
        #expect(catalog.voices.isEmpty && CannedFishLists.requests(key: key).count == 2)

        serve(Array(1...8))
        #expect(await catalog.refresh(key: key, language: "en", session: session))
        #expect(catalog.voices.count == 8)

        // With a list in hand, a failed download, or an answer with no usable voice, leaves it as it is.
        CannedFishLists.serve(key: key) { _ in (500, Data()) }
        #expect(await catalog.refresh(key: key, force: true, language: "en", session: session) == false)
        CannedFishLists.serve(key: key) { _ in (200, listJSON([])) }
        #expect(await catalog.refresh(key: key, force: true, language: "en", session: session) == false)
        CannedFishLists.serve(key: key) { _ in (200, Data("not a list".utf8)) }
        #expect(await catalog.refresh(key: key, force: true, language: "en", session: session) == false)
        // Women's voices arrive and the men's list fails: a list only partly known is not offered.
        CannedFishLists.serve(key: key) { request in query(request)["tag"] == "female" ? (200, listJSON(Array(1...12), gender: "female")) : (503, Data()) }
        #expect(await catalog.refresh(key: key, force: true, language: "en", session: session) == false)
        #expect(catalog.voices.map(\.id) == voices(Array(1...8)).map(\.id))
    }

    @Test func aLanguageFishDoesNotKnowStillLoadsTheVoicesInAnyLanguage() async {
        defer { CannedFishLists.forget(key: key) }
        // The lists in the language are refused; the any-language ones answer.
        CannedFishLists.serve(key: key) { request in
            let asked = query(request)
            if asked["language"] != nil { return (422, Data("{\"message\":\"unknown language\"}".utf8)) }
            return asked["licensed"] == "true" ? (200, listJSON([1, 2, 3])) : (200, listJSON([3, 4, 5, 6, 7, 8, 9]))
        }
        let catalog = FishAudioVoiceCatalog()
        #expect(await catalog.refresh(key: key, language: "xx", session: session))
        #expect(catalog.voices.map(\.id) == voices(Array(1...9)).map(\.id))
        let asked = CannedFishLists.requests(key: key).map(query)
        #expect(asked.map { $0["language"] } == ["xx", nil, "xx", nil, "xx", nil, "xx", nil])  // Never more than eight requests.
        #expect(asked.map { $0["licensed"] } == ["true", "true", nil, nil, "true", "true", nil, nil])
    }

    @Test func aRefusedLicensedFilterStillLoadsThePublicVoices() async {
        defer { CannedFishLists.forget(key: key) }
        CannedFishLists.serve(key: key) { request in
            query(request)["licensed"] == "true" ? (400, Data()) : (200, listJSON(Array(1...12)))
        }
        let catalog = FishAudioVoiceCatalog()
        #expect(await catalog.refresh(key: key, language: "en", session: session))
        #expect(catalog.voices.count == 12)
        #expect(CannedFishLists.requests(key: key).count == 6)  // For each gender, two refused, then the public voices in the language.
    }

    @Test func aGenderFishRefusesLeavesTheOtherToFillTheList() async {
        defer { CannedFishLists.forget(key: key) }
        // Every women's list is refused, the widest too: the men's voices are still the list.
        CannedFishLists.serve(key: key) { request in
            query(request)["tag"] == "female" ? (400, Data()) : (200, listJSON(Array(101...130), gender: "male"))
        }
        let catalog = FishAudioVoiceCatalog()
        #expect(await catalog.refresh(key: key, language: "en", session: session))
        #expect(catalog.voices.map(\.id) == voices(Array(101...124)).map(\.id))
        #expect(catalog.voices.allSatisfy { $0.gender == .male })
        // The women's four asks, then one men's list with enough.
        #expect(CannedFishLists.requests(key: key).map { query($0)["tag"] } == ["female", "female", "female", "female", "male"])
    }

    @Test func aWrongKeyOrARefusedPlainListStillFailsTheLoad() async {
        defer { CannedFishLists.forget(key: key) }
        let catalog = FishAudioVoiceCatalog()
        // A wrong key fails at the first ask: nothing wider is asked for.
        CannedFishLists.serve(key: key) { _ in (401, Data()) }
        #expect(await catalog.refresh(key: key, language: "en", session: session) == false)
        #expect(CannedFishLists.requests(key: key).count == 1)
        // Every list refused: each counts as empty, so all eight are asked for, and an empty list is no list.
        CannedFishLists.serve(key: key) { _ in (400, Data()) }
        #expect(await catalog.refresh(key: key, language: "en", session: session) == false)
        #expect(CannedFishLists.requests(key: key).count == 9)
        #expect(catalog.voices.isEmpty)
        // It is asked for again the next time.
        serve(Array(1...8))
        #expect(await catalog.refresh(key: key, language: "en", session: session))
        #expect(catalog.voices.count == 8)
    }

    @Test func theListIsLoadedOncePerLaunchUnlessForced() async {
        defer { CannedFishLists.forget(key: key) }
        serve(Array(1...12))
        let catalog = FishAudioVoiceCatalog()
        var replaced: [[FishAudioVoice]] = []
        catalog.listReplaced = { replaced.append($0) }
        #expect(await catalog.refresh(key: key, language: "en", session: session))
        #expect(await catalog.refresh(key: key, language: "en", session: session))
        #expect(CannedFishLists.requests(key: key).count == 2)

        serve(Array(5...16))
        #expect(await catalog.refresh(key: key, force: true, language: "en", session: session))
        #expect(CannedFishLists.requests(key: key).count == 4)
        #expect(catalog.voices.map(\.id) == voices(Array(5...16)).map(\.id))
        // Each replacement is told with the list as it was before.
        #expect(replaced.map { $0.map(\.id) } == [[], voices(Array(1...12)).map(\.id)])
    }

    @Test func callersThatArriveDuringADownloadShareIt() async {
        defer { CannedFishLists.forget(key: key) }
        serve(Array(1...12))
        let catalog = FishAudioVoiceCatalog()
        // Both callers are waiting before the first answer can arrive; the second would ask again if it were alone.
        let first = Task { @MainActor [key, session] in await catalog.refresh(key: key, language: "en", session: session) }
        let second = Task { @MainActor [key, session] in await catalog.refresh(key: key, force: true, language: "en", session: session) }
        let results = [await first.value, await second.value]
        #expect(results == [true, true])
        #expect(CannedFishLists.requests(key: key).count == 2)
        #expect(catalog.voices.count == 12)
    }

    @Test func aListThatArrivesAfterTheKeyWentIsNotKept() async {
        defer { CannedFishLists.forget(key: key) }
        // Each answer is held back until it is let through; the first is let through only once the list was cleared.
        let held = DispatchSemaphore(value: 0)
        CannedFishLists.serve(key: key) { _ in
            held.wait()
            return (200, listJSON(Array(1...12)))
        }
        let catalog = FishAudioVoiceCatalog()
        let download = Task { @MainActor [key, session] in await catalog.refresh(key: key, language: "en", session: session) }
        for _ in 0..<1_000 where CannedFishLists.requests(key: key).isEmpty { try? await Task.sleep(nanoseconds: 5_000_000) }
        catalog.clear()
        // The women's list, then the men's.
        held.signal()
        held.signal()
        #expect(await download.value == false)
        #expect(catalog.voices.isEmpty)
        // The next ask loads the list as if nothing had been asked.
        held.signal()
        held.signal()
        #expect(await catalog.refresh(key: key, language: "en", session: session))
        #expect(catalog.voices.count == 12)
    }

    @Test func clearingForgetsTheListAndItsCacheAndTheNextAskLoadsAgain() async {
        defer { CannedFishLists.forget(key: key) }
        let file = cacheFile()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        serve(Array(1...12))
        let catalog = FishAudioVoiceCatalog()
        catalog.configure(cacheFile: file)
        #expect(await catalog.refresh(key: key, language: "en", session: session))
        catalog.clear()
        #expect(catalog.voices.isEmpty)
        let reopened = FishAudioVoiceCatalog()
        reopened.configure(cacheFile: file)
        #expect(reopened.voices.isEmpty)
        #expect(await catalog.refresh(key: key, language: "en", session: session))
        #expect(catalog.voices.count == 12 && CannedFishLists.requests(key: key).count == 4)
    }
}
