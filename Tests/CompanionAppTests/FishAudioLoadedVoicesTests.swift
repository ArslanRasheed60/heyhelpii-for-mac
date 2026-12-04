import AppCore
import DeepgramKit
import FishAudioKit
import Foundation
import HostedVoicesKit
import Testing
import VoiceKit
@testable import CompanionApp

/// Invented voices: number `n` has the library id that ends in `n`.
private func libraryID(_ number: Int) -> String { String(format: "%032x", number) }
private func voiceID(_ number: Int) -> String { "fish-" + libraryID(number) }

/// A `GET /model` answer listing the numbered voices, each with a sample, tagged with `gender` when one is given.
private func listJSON(_ numbers: [Int], gender: String? = nil) -> Data {
    let items = numbers.map { number in
        var item: [String: Any] = ["_id": libraryID(number), "type": "tts", "state": "trained", "title": "Voice \(number)", "samples": [["audio": "https://cdn.example/\(number).mp3"]]]
        if let gender { item["tags"] = [gender] }
        return item
    }
    return (try? JSONSerialization.data(withJSONObject: ["total": items.count, "items": items])) ?? Data()
}

/// The two voices the app does not offer, as voice ids.
private let blockedVoiceIDs = ["fish-933563129e564b19a115bedd57b7406a", "fish-ca3007f96ae7499ab87d27ea3599956a"]

/// Stands in for Fish Audio: canned answers for the list and for speech, and a record of what was asked. No request
/// leaves the process. Each test uses a key of its own and is answered by that key, so tests can run side by side. A
/// request that carries no key, such as a voice's published sample, is answered by its own address.
final class CannedFishAudio: URLProtocol, @unchecked Sendable {
    /// One request as Fish would see it: where it went, and the voice and the speech model a speech request named.
    struct Asked: Equatable {
        var path: String
        var query: [String: String] = [:]
        var reference: String?
        var model: String?
    }

    typealias Answer = @Sendable (Asked) -> (status: Int, body: Data)?

    private static let lock = NSLock()
    nonisolated(unsafe) private static var answers: [String: Answer] = [:]
    nonisolated(unsafe) private static var seen: [String: [Asked]] = [:]

    static func session() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [CannedFishAudio.self]
        return URLSession(configuration: configuration)
    }

    /// Answers every request made with `key`. A nil answer is a connection that fails.
    static func serve(key: String, _ answer: @escaping Answer) { lock.withLock { answers["Bearer \(key)"] = answer } }
    static func asked(key: String) -> [Asked] { lock.withLock { seen["Bearer \(key)"] ?? [] } }
    static func forget(key: String) {
        lock.withLock {
            answers["Bearer \(key)"] = nil
            seen["Bearer \(key)"] = nil
        }
    }

    /// The same three for a request without a key, by its address.
    static func serve(url: URL, _ answer: @escaping Answer) { lock.withLock { answers[url.absoluteString] = answer } }
    static func asked(url: URL) -> [Asked] { lock.withLock { seen[url.absoluteString] ?? [] } }
    static func forget(url: URL) {
        lock.withLock {
            answers[url.absoluteString] = nil
            seen[url.absoluteString] = nil
        }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    /// A request's body arrives here as a stream.
    private static func body(of request: URLRequest) -> Data {
        if let body = request.httpBody { return body }
        guard let stream = request.httpBodyStream else { return Data() }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4_096)
        while stream.hasBytesAvailable {
            let count = stream.read(&buffer, maxLength: buffer.count)
            guard count > 0 else { break }
            data.append(buffer, count: count)
        }
        return data
    }

    override func startLoading() {
        let owner = request.value(forHTTPHeaderField: "Authorization") ?? request.url?.absoluteString ?? ""
        let items = request.url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) }?.queryItems ?? []
        let sent = (try? JSONSerialization.jsonObject(with: Self.body(of: request))) as? [String: Any]
        let asked = Asked(
            path: request.url?.path ?? "", query: Dictionary(items.map { ($0.name, $0.value ?? "") }) { first, _ in first }, reference: sent?["reference_id"] as? String,
            model: request.value(forHTTPHeaderField: "model"))
        let answer = Self.lock.withLock { () -> Answer? in
            Self.seen[owner, default: []].append(asked)
            return Self.answers[owner]
        }
        guard let url = request.url, let (status, body) = answer?(asked), let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil) else {
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

@MainActor private final class ScriptedSpeaker: LineSynthesizer {
    var requests: [LineSynthesisRequest] = []
    func synthesize(_ request: LineSynthesisRequest, events: @escaping @MainActor (LineSynthesisEvent) -> Void) {
        requests.append(request)
        events(.finished)
    }
    func stop() {}
}

/// Fish Audio's voices load by themselves: the first loaded one speaks until the person picks another, and a voice
/// already chosen is not lost when the list changes.
@MainActor @Suite struct FishAudioLoadedVoicesTests {
    private let key = "test-key-\(UUID().uuidString)"
    private let session = CannedFishAudio.session()
    private let audio = Data([1, 2, 3, 4, 5, 6])

    /// Lists answer with these voices, whichever gender is asked for, and speech answers with a little audio. Twelve
    /// voices are enough for a gender, so a load is then two requests: one per gender.
    private func serve(list numbers: [Int]?) {
        let audio = audio
        CannedFishAudio.serve(key: key) { asked in
            if asked.path == "/model" { return numbers.map { (200, listJSON($0)) } }
            return (200, audio)
        }
    }

    /// Women's lists answer with `women` and men's with `men`, tagged as Fish tags them.
    private func serve(women: [Int], men: [Int]) {
        let audio = audio
        CannedFishAudio.serve(key: key) { asked in
            guard asked.path == "/model" else { return (200, audio) }
            return asked.query["tag"] == "female" ? (200, listJSON(women, gender: "female")) : (200, listJSON(men, gender: "male"))
        }
    }

    /// The speech requests so far, by the voice each named and by the speech model each named, and how often the
    /// list was asked for.
    private var spokenWith: [String?] { CannedFishAudio.asked(key: key).filter { $0.path == "/v1/tts" }.map(\.reference) }
    private var spokenOn: [String?] { CannedFishAudio.asked(key: key).filter { $0.path == "/v1/tts" }.map(\.model) }
    private var listAsks: Int { CannedFishAudio.asked(key: key).filter { $0.path == "/model" }.count }

    private func store(_ defaults: UserDefaults, _ catalog: FishAudioVoiceCatalog) -> CompanionFishAudioKeyStore {
        CompanionFishAudioKeyStore(ring: APIKeyRing(defaults: defaults, secrets: InMemoryKeyRingSecretStore()), defaults: defaults, catalog: catalog)
    }

    private func chosen(_ defaults: UserDefaults) -> String? { defaults.string(forKey: VoiceDefaultsKey.selectedVoice) }

    private func speak(_ synthesizer: any LineSynthesizer, voice: String?) async -> [LineSynthesisEvent] {
        await withCheckedContinuation { continuation in
            var events: [LineSynthesisEvent] = []
            synthesizer.synthesize(LineSynthesisRequest(text: "Hi", voiceIdentifier: voice)) { event in
                events.append(event)
                switch event {
                case .finished, .failed: continuation.resume(returning: events)
                default: break
                }
            }
        }
    }

    private func synthesizer(
        _ catalog: FishAudioVoiceCatalog, kept: [FishAudioVoice] = [], hasKey: Bool = true, model: String = FishAudioAPI.model
    ) -> FishAudioLineSynthesizer {
        FishAudioLineSynthesizer(key: { [key] in hasKey ? key : nil }, model: { model }, catalog: catalog, kept: { kept }, language: { "en" }, session: session)
    }

    // MARK: The key store

    @Test func aSavedKeyStartsOnTheFirstLoadedVoiceThenAKeptOneThenTheFirstVoiceMarker() async throws {
        defer { CannedFishAudio.forget(key: key) }
        let suite = TestSuites.take()
        defer { TestSuites.giveBack(suite) }
        let defaults = try #require(UserDefaults(suiteName: suite))
        let catalog = FishAudioVoiceCatalog()
        let keys = store(defaults, catalog)

        // Nothing loaded, nothing kept: "the first voice on the loaded list", to be looked up when a line is spoken.
        defaults.set("aura-2-thalia-en", forKey: VoiceDefaultsKey.selectedVoice)
        try keys.save("fish-key-0000")
        #expect(chosen(defaults) == FishAudioAPI.firstVoice)

        // Nothing loaded, but the person kept a voice.
        defaults.set("aura-2-thalia-en", forKey: VoiceDefaultsKey.selectedVoice)
        keys.savedVoices.add(FishAudioVoice(id: voiceID(50), name: "Calm Narrator", subtitle: "by mira"))
        keys.adoptAsSpeakingProvider()
        #expect(chosen(defaults) == voiceID(50))

        // A loaded list comes before the kept voices.
        defaults.set("aura-2-thalia-en", forKey: VoiceDefaultsKey.selectedVoice)
        serve(list: Array(1...8))
        #expect(await catalog.refresh(key: key, session: session))
        #expect(chosen(defaults) == "aura-2-thalia-en")  // Another provider's voice is not touched by a list arriving.
        keys.adoptAsSpeakingProvider()
        #expect(chosen(defaults) == voiceID(1))

        // A Fish voice that is already chosen stays.
        defaults.set(voiceID(3), forKey: VoiceDefaultsKey.selectedVoice)
        keys.adoptAsSpeakingProvider()
        #expect(chosen(defaults) == voiceID(3))
    }

    @Test func aChosenVoiceThatDropsOffTheListIsKeptAndKeepsSpeaking() async throws {
        defer { CannedFishAudio.forget(key: key) }
        let suite = TestSuites.take()
        defer { TestSuites.giveBack(suite) }
        let defaults = try #require(UserDefaults(suiteName: suite))
        let catalog = FishAudioVoiceCatalog()
        let keys = store(defaults, catalog)
        serve(list: Array(1...8))
        #expect(await catalog.refresh(key: key, session: session))
        defaults.set(voiceID(3), forKey: VoiceDefaultsKey.selectedVoice)

        // The same list again: the chosen voice is still offered, so nothing is kept.
        #expect(await catalog.refresh(key: key, force: true, session: session))
        #expect(keys.savedVoices.voices.isEmpty && chosen(defaults) == voiceID(3))

        // Fish's list changed and voice 3 is no longer on it: it moves to the person's own voices, sample and all.
        serve(list: Array(10...17))
        #expect(await catalog.refresh(key: key, force: true, session: session))
        #expect(chosen(defaults) == voiceID(3))
        #expect(keys.savedVoices.voices.map(\.id) == [voiceID(3)])  // Only the chosen voice, not the others that dropped.
        #expect(keys.savedVoices.voice(id: voiceID(3))?.name == "Voice 3")
        #expect(keys.sampleURL(voice: voiceID(3))?.absoluteString == "https://cdn.example/3.mp3")
        #expect(catalog.voice(id: voiceID(3)) == nil)
    }

    @Test func aChosenVoiceOnNeitherListGivesWayToTheFirstLoadedVoice() async throws {
        defer { CannedFishAudio.forget(key: key) }
        let suite = TestSuites.take()
        defer { TestSuites.giveBack(suite) }
        let defaults = try #require(UserDefaults(suiteName: suite))
        let catalog = FishAudioVoiceCatalog()
        let keys = store(defaults, catalog)
        let noLongerOffered = "fish-" + String(repeating: "f", count: 32)

        // No list has loaded yet: the voice stays as it is.
        defaults.set(noLongerOffered, forKey: VoiceDefaultsKey.selectedVoice)
        serve(list: nil)
        #expect(await catalog.refresh(key: key, session: session) == false)
        keys.settleChosenVoice(previous: [])
        #expect(chosen(defaults) == noLongerOffered)

        // The list loads: a voice that was never loaded and never kept gives way to the first loaded one.
        serve(list: Array(1...8))
        #expect(await catalog.refresh(key: key, session: session))
        #expect(chosen(defaults) == voiceID(1))
        #expect(keys.savedVoices.voices.isEmpty)

        // So does "the first voice on the loaded list", which now names a voice.
        defaults.set(FishAudioAPI.firstVoice, forKey: VoiceDefaultsKey.selectedVoice)
        #expect(await catalog.refresh(key: key, force: true, session: session))
        #expect(chosen(defaults) == voiceID(1))

        // A voice the person kept is theirs: it stays chosen though the list does not have it.
        keys.savedVoices.add(FishAudioVoice(id: noLongerOffered, name: "My Find", subtitle: ""))
        defaults.set(noLongerOffered, forKey: VoiceDefaultsKey.selectedVoice)
        #expect(await catalog.refresh(key: key, force: true, session: session))
        #expect(chosen(defaults) == noLongerOffered)

        // No voice chosen: left alone.
        defaults.removeObject(forKey: VoiceDefaultsKey.selectedVoice)
        #expect(await catalog.refresh(key: key, force: true, session: session))
        #expect(chosen(defaults) == nil)
        withExtendedLifetime(keys) {}
    }

    @Test func removingTheKeyClearsTheLoadedListAndKeepsThePersonsOwnVoices() async throws {
        defer { CannedFishAudio.forget(key: key) }
        let suite = TestSuites.take()
        defer { TestSuites.giveBack(suite) }
        let defaults = try #require(UserDefaults(suiteName: suite))
        let catalog = FishAudioVoiceCatalog()
        let keys = store(defaults, catalog)
        try keys.save("fish-key-0000")
        serve(list: Array(1...8))
        #expect(await catalog.refresh(key: key, session: session))
        #expect(chosen(defaults) == voiceID(1))  // The marker a saved key starts on became the first loaded voice.
        keys.savedVoices.add(FishAudioVoice(id: voiceID(50), name: "Calm Narrator", subtitle: "by mira", sampleURL: URL(string: "https://cdn.example/kept.mp3")))
        #expect(keys.sampleURL(voice: voiceID(2))?.absoluteString == "https://cdn.example/2.mp3")
        #expect(keys.sampleURL(voice: voiceID(50))?.absoluteString == "https://cdn.example/kept.mp3")
        #expect(keys.sampleURL(voice: voiceID(99)) == nil)

        try keys.remove()
        #expect(catalog.voices.isEmpty)
        #expect(chosen(defaults) == nil)
        #expect(keys.savedVoices.voices.map(\.id) == [voiceID(50)])
        #expect(keys.sampleURL(voice: voiceID(2)) == nil)
    }

    // MARK: The line synthesizer

    @Test func aLoadedOrKeptVoiceSpeaksAsItIsWithoutAskingForTheList() async {
        defer { CannedFishAudio.forget(key: key) }
        serve(list: Array(1...12))
        let catalog = FishAudioVoiceCatalog()
        #expect(await catalog.refresh(key: key, session: session))
        let line = synthesizer(catalog, kept: [FishAudioVoice(id: voiceID(50), name: "Calm Narrator", subtitle: "")])
        #expect(await speak(line, voice: voiceID(7)) == [.audio(audio), .finished])
        #expect(await speak(line, voice: voiceID(50)) == [.audio(audio), .finished])
        #expect(spokenWith == [libraryID(7), libraryID(50)])
        #expect(spokenOn == ["s2.1-pro-free", "s2.1-pro-free"])
        #expect(line.listLoad == nil && listAsks == 2)  // Only the load above.

        // A kept voice with nothing loaded is the person's own: it speaks, and no list is asked for on its account.
        let alone = synthesizer(FishAudioVoiceCatalog(), kept: [FishAudioVoice(id: voiceID(50), name: "Calm Narrator", subtitle: "")])
        #expect(await speak(alone, voice: voiceID(50)) == [.audio(audio), .finished])
        #expect(alone.listLoad == nil && listAsks == 2)
    }

    /// Fish speaks a request that names no model, or one it does not know, on its paid model. So every line the app
    /// sends names one: the free model, or the paid one the person picked, and never another.
    @Test func everyLineNamesTheSpeechModelInUse() async {
        defer { CannedFishAudio.forget(key: key) }
        serve(list: Array(1...8))
        let catalog = FishAudioVoiceCatalog()
        #expect(await catalog.refresh(key: key, session: session))
        #expect(await speak(synthesizer(catalog), voice: voiceID(7)) == [.audio(audio), .finished])
        #expect(await speak(synthesizer(catalog, model: "s2.1-pro"), voice: voiceID(7)) == [.audio(audio), .finished])
        // "The first voice on the loaded list" is looked up first; the line it then speaks names the model too.
        #expect(await speak(synthesizer(catalog), voice: FishAudioAPI.firstVoice) == [.audio(audio), .finished])
        #expect(spokenOn == ["s2.1-pro-free", "s2.1-pro", "s2.1-pro-free"])
        #expect(spokenWith == [libraryID(7), libraryID(7), libraryID(1)])
    }

    /// A voice that was chosen before the app loaded any list, and that the app no longer offers, must not go on
    /// speaking until the Voice page happens to be opened.
    @Test func aVoiceOnNeitherListSpeaksTheLineAndGivesWayOnceTheListItAsksForArrives() async throws {
        defer { CannedFishAudio.forget(key: key) }
        let suite = TestSuites.take()
        defer { TestSuites.giveBack(suite) }
        let defaults = try #require(UserDefaults(suiteName: suite))
        let catalog = FishAudioVoiceCatalog()
        let keys = store(defaults, catalog)
        let noLongerOffered = "fish-" + String(repeating: "e", count: 32)
        defaults.set(noLongerOffered, forKey: VoiceDefaultsKey.selectedVoice)
        serve(list: Array(1...12))
        let line = FishAudioLineSynthesizer(key: { [key] in key }, catalog: catalog, kept: { keys.savedVoices.voices }, language: { "en" }, session: session)

        // The line is not held back: it speaks with the voice it was given.
        #expect(await speak(line, voice: noLongerOffered) == [.audio(audio), .finished])
        #expect(spokenWith == [String(repeating: "e", count: 32)])

        // Meanwhile the list was asked for, and the chosen voice gave way to the first loaded one.
        await line.listLoad?.value
        #expect(line.listLoad != nil && listAsks == 2)
        #expect(catalog.voices.map(\.id) == (1...12).map(voiceID))
        #expect(chosen(defaults) == voiceID(1))
        #expect(keys.savedVoices.voices.isEmpty)
        let asked = CannedFishAudio.asked(key: key).filter { $0.path == "/model" }
        #expect(asked.map { $0.query["licensed"] } == ["true", "true"] && asked.map { $0.query["language"] } == ["en", "en"])
        #expect(asked.map { $0.query["tag"] } == ["female", "male"])

        // The next line comes with the voice now chosen; nothing more is asked for.
        #expect(await speak(line, voice: chosen(defaults)) == [.audio(audio), .finished])
        #expect(spokenWith.last == libraryID(1) && listAsks == 2)
    }

    @Test func theListIsAskedForThisWayOnlyOncePerLaunchAndAKeptVoiceStaysChosen() async throws {
        defer { CannedFishAudio.forget(key: key) }
        let suite = TestSuites.take()
        defer { TestSuites.giveBack(suite) }
        let defaults = try #require(UserDefaults(suiteName: suite))
        let catalog = FishAudioVoiceCatalog()
        let keys = store(defaults, catalog)
        let unlisted = "fish-" + String(repeating: "e", count: 32)
        defaults.set(unlisted, forKey: VoiceDefaultsKey.selectedVoice)
        let line = FishAudioLineSynthesizer(key: { [key] in key }, catalog: catalog, kept: { keys.savedVoices.voices }, language: { "en" }, session: session)

        // The list cannot be had: the voice goes on speaking, and the lines after the first do not ask again.
        serve(list: nil)
        for _ in 0..<3 { #expect(await speak(line, voice: unlisted) == [.audio(audio), .finished]) }
        await line.listLoad?.value
        #expect(listAsks == 1 && catalog.voices.isEmpty)
        #expect(chosen(defaults) == unlisted)
        #expect(spokenWith == Array(repeating: String(repeating: "e", count: 32), count: 3))

        // A voice the person kept is not one to move away from, with or without a list.
        let own = synthesizer(catalog, kept: [FishAudioVoice(id: voiceID(50), name: "Calm Narrator", subtitle: "")])
        keys.savedVoices.add(FishAudioVoice(id: voiceID(50), name: "Calm Narrator", subtitle: ""))
        defaults.set(voiceID(50), forKey: VoiceDefaultsKey.selectedVoice)
        serve(list: Array(1...8))
        #expect(await speak(own, voice: voiceID(50)) == [.audio(audio), .finished])
        #expect(own.listLoad == nil && listAsks == 1)
        #expect(await catalog.refresh(key: key, session: session))
        #expect(chosen(defaults) == voiceID(50))
    }

    @Test func anythingElseSpeaksWithTheFirstLoadedVoice() async {
        defer { CannedFishAudio.forget(key: key) }
        serve(list: Array(4...15))
        let catalog = FishAudioVoiceCatalog()
        #expect(await catalog.refresh(key: key, session: session))
        let line = synthesizer(catalog, kept: [FishAudioVoice(id: voiceID(50), name: "Calm Narrator", subtitle: "")])
        for voice in [FishAudioAPI.firstVoice, nil, "fish-other", "aura-2-thalia-en"] {
            #expect(await speak(line, voice: voice) == [.audio(audio), .finished])
        }
        #expect(spokenWith == Array(repeating: libraryID(4), count: 4))
        #expect(listAsks == 2)  // The list that was already loaded is not asked for again.
    }

    @Test func anEmptyListIsLoadedOnceBeforeTheFirstLine() async {
        defer { CannedFishAudio.forget(key: key) }
        serve(list: Array(4...15))
        let catalog = FishAudioVoiceCatalog()
        let line = synthesizer(catalog)
        #expect(await speak(line, voice: FishAudioAPI.firstVoice) == [.audio(audio), .finished])
        #expect(await speak(line, voice: FishAudioAPI.firstVoice) == [.audio(audio), .finished])
        let asked = CannedFishAudio.asked(key: key)
        #expect(asked.map(\.path) == ["/model", "/model", "/v1/tts", "/v1/tts"])
        #expect(asked[0].query["licensed"] == "true" && asked[0].query["language"] == "en")
        #expect(spokenWith == [libraryID(4), libraryID(4)])
        #expect(catalog.voices.count == 12)
    }

    // MARK: Women's and men's voices

    /// Fish's own ranking is mostly men's voices; the list the app loads takes women's and men's in turn, so the voice
    /// that speaks until the person picks one is a woman's.
    @Test func aSavedKeyStartsOnAWomansVoice() async throws {
        defer { CannedFishAudio.forget(key: key) }
        let suite = TestSuites.take()
        defer { TestSuites.giveBack(suite) }
        let defaults = try #require(UserDefaults(suiteName: suite))
        let catalog = FishAudioVoiceCatalog()
        let keys = store(defaults, catalog)
        serve(women: Array(1...12), men: Array(101...130))
        try keys.save("fish-key-0000")
        #expect(await catalog.refresh(key: key, session: session))
        #expect(catalog.voices.count == 24)
        #expect(catalog.voices.filter { $0.gender == .female }.count == 12 && catalog.voices.filter { $0.gender == .male }.count == 12)
        #expect(catalog.voices.first?.gender == .female && catalog.voices.first?.subtitle == "Female")
        #expect(chosen(defaults) == voiceID(1))
        // A line that names no voice speaks with her too.
        #expect(await speak(synthesizer(catalog), voice: FishAudioAPI.firstVoice) == [.audio(audio), .finished])
        #expect(spokenWith == [libraryID(1)])
    }

    // MARK: Voices the app does not offer

    /// A voice the app no longer offers may still be the chosen one, from before. It gives way to the first loaded
    /// voice as a voice on neither list does, and is never kept on the person's list on the way.
    @Test func aChosenVoiceTheAppDoesNotOfferGivesWayToTheFirstLoadedVoice() async throws {
        defer { CannedFishAudio.forget(key: key) }
        let suite = TestSuites.take()
        defer { TestSuites.giveBack(suite) }
        let defaults = try #require(UserDefaults(suiteName: suite))
        let catalog = FishAudioVoiceCatalog()
        let keys = store(defaults, catalog)
        serve(women: Array(1...12), men: Array(101...112))
        for blocked in blockedVoiceIDs {
            defaults.set(blocked, forKey: VoiceDefaultsKey.selectedVoice)
            #expect(await catalog.refresh(key: key, force: true, session: session))
            #expect(chosen(defaults) == voiceID(1))
            // Even when it was on the list before (an older list), it is not kept: the person's list never holds it.
            defaults.set(blocked, forKey: VoiceDefaultsKey.selectedVoice)
            keys.settleChosenVoice(previous: [FishAudioVoice(id: blocked, name: "Blocked", subtitle: "")])
            #expect(chosen(defaults) == voiceID(1))
            #expect(keys.savedVoices.voices.isEmpty && keys.sampleURL(voice: blocked) == nil)
        }
    }

    /// No line is ever sent to Fish with a voice the app does not offer: the first loaded voice speaks it instead, and
    /// the list is asked for so the chosen voice gives way.
    @Test func aLineWithAVoiceTheAppDoesNotOfferSpeaksWithTheFirstLoadedVoice() async throws {
        defer { CannedFishAudio.forget(key: key) }
        let suite = TestSuites.take()
        defer { TestSuites.giveBack(suite) }
        let defaults = try #require(UserDefaults(suiteName: suite))
        let catalog = FishAudioVoiceCatalog()
        let keys = store(defaults, catalog)
        serve(women: Array(1...12), men: Array(101...112))
        let line = FishAudioLineSynthesizer(key: { [key] in key }, catalog: catalog, kept: { keys.savedVoices.voices }, language: { "en" }, session: session)

        // Nothing loaded yet: the list is loaded first, and the line speaks with its first voice.
        defaults.set(blockedVoiceIDs[0], forKey: VoiceDefaultsKey.selectedVoice)
        #expect(await speak(line, voice: blockedVoiceIDs[0]) == [.audio(audio), .finished])
        await line.listLoad?.value
        #expect(spokenWith == [libraryID(1)])
        #expect(chosen(defaults) == voiceID(1))
        #expect(listAsks == 2)

        // With a list loaded, every line with one of them speaks with the first loaded voice, and asks nothing more.
        for blocked in blockedVoiceIDs + blockedVoiceIDs.map({ $0.uppercased().replacingOccurrences(of: "FISH-", with: "fish-") }) {
            #expect(await speak(line, voice: blocked) == [.audio(audio), .finished])
        }
        #expect(spokenWith == Array(repeating: libraryID(1), count: 5))
        #expect(listAsks == 2)

        // A voice the app does not offer that somehow came through as a kept one is not spoken with either: with no
        // list, no voice is left and the line goes to the next provider.
        serve(list: nil)
        let alone = synthesizer(FishAudioVoiceCatalog(), kept: blockedVoiceIDs.map { FishAudioVoice(id: $0, name: "Blocked", subtitle: "") })
        #expect(await speak(alone, voice: blockedVoiceIDs[1]) == [.failed("No Fish Audio voice to speak with.")])
        #expect(spokenWith.count == 5)
        let blockedLibraryIDs = Set(blockedVoiceIDs.map { String($0.dropFirst(5)) })
        #expect(!CannedFishAudio.asked(key: key).contains { asked in asked.reference.map { blockedLibraryIDs.contains($0) } ?? false })
    }

    @Test func withNoVoiceAtAllTheLineFailsAndFishIsNeverAskedToSpeak() async {
        defer { CannedFishAudio.forget(key: key) }
        serve(list: nil)
        let catalog = FishAudioVoiceCatalog()
        #expect(await speak(synthesizer(catalog), voice: FishAudioAPI.firstVoice) == [.failed("No Fish Audio voice to speak with.")])
        #expect(await speak(synthesizer(catalog), voice: nil) == [.failed("No Fish Audio voice to speak with.")])
        #expect(spokenWith.isEmpty && listAsks == 2)

        // The failure sends the line to the next provider.
        let deepgram = ScriptedSpeaker(), system = ScriptedSpeaker()
        let router = RoutingLineSynthesizer(
            routes: [
                .init(synthesizer: synthesizer(catalog), usable: { true }, owns: { FishAudioAPI.isFishVoice($0) }, defaultVoice: FishAudioAPI.firstVoice),
                .init(synthesizer: deepgram, usable: { true }, owns: { DeepgramAPI.isDeepgramVoice($0) }, defaultVoice: DeepgramAPI.defaultVoice),
            ],
            system: system, geminiFallback: GeminiVoiceFallback())
        #expect(await speak(router, voice: FishAudioAPI.firstVoice) == [.finished])
        #expect(deepgram.requests.map(\.voiceIdentifier) == [DeepgramAPI.defaultVoice] && system.requests.isEmpty)
        #expect(spokenWith.isEmpty)

        // A voice the person kept speaks when no list can be loaded.
        let kept = FishAudioVoice(id: voiceID(50), name: "Calm Narrator", subtitle: "")
        #expect(await speak(synthesizer(catalog, kept: [kept]), voice: FishAudioAPI.firstVoice) == [.audio(audio), .finished])
        #expect(spokenWith == [libraryID(50)])

        // Without a key nothing is asked at all.
        let before = CannedFishAudio.asked(key: key).count
        #expect(await speak(synthesizer(catalog, hasKey: false), voice: voiceID(7)) == [.failed("no Fish Audio key")])
        #expect(CannedFishAudio.asked(key: key).count == before)
    }
}

/// A Fish voice's sample on the Voice page: the voice's own published recording when it has one, which spends nothing;
/// otherwise the sample line is spoken through the key, on the speech model in use.
@MainActor @Suite struct FishAudioPreviewTests {
    private let key = "test-key-\(UUID().uuidString)"
    private let session = CannedFishAudio.session()
    private let audio = Data([1, 2, 3, 4, 5, 6])

    private func renderer(model: String = FishAudioAPI.model, sample: URL? = nil, hasKey: Bool = true) -> RoutingVoicePreviewRenderer {
        RoutingVoicePreviewRenderer(
            fishKey: { [key] in hasKey ? key : nil }, deepgramKey: { nil }, system: FakePreviewRenderer(),
            fishModel: { model }, fishSample: { _ in sample }, fishSession: session)
    }

    private var spoken: [CannedFishAudio.Asked] { CannedFishAudio.asked(key: key).filter { $0.path == "/v1/tts" } }
    private func sampleAddress() -> URL { URL(string: "https://cdn.example/\(UUID().uuidString).wav")! }

    @Test func aVoiceWithoutASampleIsSpokenThroughTheKeyOnTheModelInUse() async throws {
        defer { CannedFishAudio.forget(key: key) }
        let audio = audio
        CannedFishAudio.serve(key: key) { _ in (200, audio) }
        #expect(try await renderer().renderPreview(text: "Hello", voiceID: voiceID(7)) == VoiceWAV.file(pcm16: audio))
        #expect(try await renderer(model: "s2.1-pro").renderPreview(text: "Hello", voiceID: voiceID(7)) == VoiceWAV.file(pcm16: audio))
        #expect(spoken.map(\.model) == ["s2.1-pro-free", "s2.1-pro"])
        #expect(spoken.map(\.reference) == [libraryID(7), libraryID(7)])
    }

    @Test func aPublishedSampleIsReturnedAsItIsAndTheKeyIsNotSpent() async throws {
        let sample = sampleAddress()
        defer {
            CannedFishAudio.forget(key: key)
            CannedFishAudio.forget(url: sample)
        }
        let recording = VoiceWAV.file(pcm16: Data([9, 9, 9, 9]))
        CannedFishAudio.serve(url: sample) { _ in (200, recording) }
        CannedFishAudio.serve(key: key) { [audio] _ in (200, audio) }
        #expect(try await renderer(sample: sample).renderPreview(text: "Hello", voiceID: voiceID(7)) == recording)
        #expect(CannedFishAudio.asked(url: sample).count == 1)
        #expect(CannedFishAudio.asked(key: key).isEmpty)
        // The recording is fetched without the key, so it plays even when the key is gone.
        #expect(try await renderer(sample: sample, hasKey: false).renderPreview(text: "Hello", voiceID: voiceID(7)) == recording)
    }

    @Test func aSampleThatCannotBeFetchedIsSpokenThroughTheKeyInstead() async throws {
        let sample = sampleAddress()
        defer {
            CannedFishAudio.forget(key: key)
            CannedFishAudio.forget(url: sample)
        }
        CannedFishAudio.serve(key: key) { [audio] _ in (200, audio) }
        // Nothing answers at the sample's address, then the address answers with an error.
        #expect(try await renderer(sample: sample).renderPreview(text: "Hello", voiceID: voiceID(7)) == VoiceWAV.file(pcm16: audio))
        CannedFishAudio.serve(url: sample) { _ in (404, Data()) }
        #expect(try await renderer(sample: sample).renderPreview(text: "Hello", voiceID: voiceID(7)) == VoiceWAV.file(pcm16: audio))
        #expect(CannedFishAudio.asked(url: sample).count == 2)
        #expect(spoken.map(\.model) == ["s2.1-pro-free", "s2.1-pro-free"])
    }

    @Test func withoutAKeyOrARefusalNoSampleIsMade() async {
        defer { CannedFishAudio.forget(key: key) }
        await #expect(throws: VoicePreviewError.notMade) {
            try await renderer(hasKey: false).renderPreview(text: "Hello", voiceID: voiceID(7))
        }
        #expect(CannedFishAudio.asked(key: key).isEmpty)

        // Fish refusing the sample line is an error the page shows as a sample that could not be made.
        CannedFishAudio.serve(key: key) { _ in (402, Data()) }
        await #expect(throws: FishAudioError.rejected(status: 402)) {
            try await renderer().renderPreview(text: "Hello", voiceID: voiceID(7))
        }
        #expect(spoken.map(\.model) == ["s2.1-pro-free"])
    }
}
