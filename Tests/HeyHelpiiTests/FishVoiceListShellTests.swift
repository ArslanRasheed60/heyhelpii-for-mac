import AppCore
import CompanionApp
import FishAudioKit
import Foundation
import SettingsKit
import Testing
import VoiceKit

@testable import HeyHelpii

private func voiceID(_ number: Int) -> String { "fish-" + String(format: "%032x", number) }

/// A `GET /model` answer listing the numbered voices.
private func listJSON(_ numbers: [Int]) -> Data {
    let items = numbers.map { ["_id": String(format: "%032x", $0), "type": "tts", "state": "trained", "title": "Voice \($0)"] }
    return (try? JSONSerialization.data(withJSONObject: ["total": items.count, "items": items])) ?? Data()
}

/// Stands in for Fish Audio's list: canned answers and a count of the asks. No request leaves the process. Each test
/// uses a key of its own and is answered by that key, so tests can run side by side.
final class CannedFishVoiceList: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var lists: [String: [Int]] = [:]
    nonisolated(unsafe) private static var seen: [String: [URL]] = [:]

    static func session() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [CannedFishVoiceList.self]
        return URLSession(configuration: configuration)
    }

    static func serve(key: String, _ numbers: [Int]) { lock.withLock { lists["Bearer \(key)"] = numbers } }
    /// From now on the connection fails for requests made with `key`.
    static func fail(key: String) { lock.withLock { lists["Bearer \(key)"] = nil } }
    static func asked(key: String) -> [URL] { lock.withLock { seen["Bearer \(key)"] ?? [] } }
    static func forget(key: String) {
        lock.withLock {
            lists["Bearer \(key)"] = nil
            seen["Bearer \(key)"] = nil
        }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let authorization = request.value(forHTTPHeaderField: "Authorization") ?? ""
        let numbers = Self.lock.withLock { () -> [Int]? in
            if let url = request.url { Self.seen[authorization, default: []].append(url) }
            return Self.lists[authorization]
        }
        guard let url = request.url, let numbers, let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: nil) else {
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: listJSON(numbers))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

private final class SilentVoicePlayer: VoiceSettingsServices {
    func previewVoice(id: String, speed: Double) {}
    func setPreviewRate(_ rate: Double) {}
    func stopPreview() {}
    func prefetchPreviews(for voiceIDs: [String]) {}
}

/// The page's search box over throwaway defaults: removing a voice goes through the shell's own rule.
@MainActor private final class ShellFishFinder: VoiceFinderServices {
    let values: UserDefaults
    let loaded: () -> [FishAudioVoice]
    init(values: UserDefaults, loaded: @escaping () -> [FishAudioVoice]) {
        self.values = values
        self.loaded = loaded
    }

    func findVoices(provider: String, query: String) async throws -> [VoiceTileOption] { [] }
    func keepVoice(_ voice: VoiceTileOption, provider: String) {}
    func removeVoice(id: String, provider: String) { ShellSettingsCatalogs.removeFishVoice(id: id, defaults: values, loaded: loaded()) }
}

/// What the shell hands the Voice page's refresh: the key, how often it was read, and the label of the key in use.
@MainActor private final class FishKeyBox {
    var key: String
    var revision: String? = "first"
    var reads = 0
    init(key: String) { self.key = key }
}

/// The Voice page and the first-run voice page load Fish Audio's voices by themselves once its key is saved.
@MainActor @Suite struct FishVoiceListShellTests {
    private let key = "test-key-\(UUID().uuidString)"
    private let session = CannedFishVoiceList.session()

    private func catalogs(_ box: FishKeyBox) -> ShellSettingsCatalogs {
        let catalogs = ShellSettingsCatalogs()
        catalogs.fishKey = {
            box.reads += 1
            return box.key
        }
        catalogs.fishKeyRevision = { box.revision }
        return catalogs
    }

    @Test func theListLoadsOnlyWithASavedKeyOncePerLaunchAndAgainForAKeyJustSaved() async throws {
        defer { CannedFishVoiceList.forget(key: key) }
        let suite = TestSuites.take()
        defer { TestSuites.giveBack(suite) }
        let values = try #require(UserDefaults(suiteName: suite))
        let box = FishKeyBox(key: key)
        let shell = catalogs(box)
        let catalog = FishAudioVoiceCatalog()
        // Twelve voices are enough for each gender: a load is one request for women's voices and one for men's.
        CannedFishVoiceList.serve(key: key, Array(1...12))
        func refresh() async { await shell.refreshFishVoices(defaults: values, catalog: catalog, session: session, preferredLanguages: ["de-DE", "en-US"]) }

        // No Fish Audio key saved: the key is not read and Fish is not asked.
        await refresh()
        #expect(box.reads == 0 && CannedFishVoiceList.asked(key: key).isEmpty && catalog.voices.isEmpty)

        // With a key the list loads by itself, in the person's language first, women's voices first, and only once.
        values.set(true, forKey: CompanionFishAudioKeyStore.presenceKey)
        await refresh()
        #expect(catalog.voices.map(\.id) == (1...12).map(voiceID))
        let asked = CannedFishVoiceList.asked(key: key)
        let queries = asked.map { URLComponents(url: $0, resolvingAgainstBaseURL: false)?.queryItems ?? [] }
        #expect(queries.map { $0.first { $0.name == "language" }?.value } == ["de", "de"])
        #expect(queries.map { $0.first { $0.name == "licensed" }?.value } == ["true", "true"])
        #expect(queries.map { $0.first { $0.name == "tag" }?.value } == ["female", "male"])
        #expect(asked.allSatisfy { $0.absoluteString.contains(key) == false })
        await refresh()
        #expect(CannedFishVoiceList.asked(key: key).count == 2)

        // A key that was just saved asks again at once; after that it is once per launch again.
        CannedFishVoiceList.serve(key: key, Array(11...22))
        box.revision = "second"
        await refresh()
        #expect(CannedFishVoiceList.asked(key: key).count == 4)
        #expect(catalog.voices.map(\.id) == (11...22).map(voiceID))
        await refresh()
        #expect(CannedFishVoiceList.asked(key: key).count == 4)

        // A list that could not be loaded for a new key keeps the old one and is asked for again the next time.
        CannedFishVoiceList.fail(key: key)
        box.revision = "third"
        await refresh()
        #expect(CannedFishVoiceList.asked(key: key).count == 5)
        #expect(catalog.voices.map(\.id) == (11...22).map(voiceID))
        CannedFishVoiceList.serve(key: key, Array(21...32))
        await refresh()
        #expect(CannedFishVoiceList.asked(key: key).count == 7)
        #expect(catalog.voices.map(\.id) == (21...32).map(voiceID))
    }

    /// A voice the app does not offer, kept by an earlier version, is not on the Voice page.
    @Test func aKeptVoiceTheAppDoesNotOfferIsNotListed() throws {
        let suite = TestSuites.take()
        defer { TestSuites.giveBack(suite) }
        let values = try #require(UserDefaults(suiteName: suite))
        values.set(true, forKey: CompanionFishAudioKeyStore.presenceKey)
        let kept = [
            FishAudioVoice(id: voiceID(50), name: "Calm Narrator", subtitle: "by mira"),
            FishAudioVoice(id: "fish-933563129e564b19a115bedd57b7406a", name: "Sarah", subtitle: "by someone"),
            FishAudioVoice(id: "fish-ca3007f96ae7499ab87d27ea3599956a", name: "E-girl", subtitle: "by someone"),
        ]
        values.set(try JSONEncoder().encode(kept), forKey: FishAudioSavedVoices.defaultsKey)
        let section = ShellSettingsCatalogs.voiceSections(defaults: values, active: .fishAudio, deepgramVoices: [])[0]
        #expect(section.voices.map(\.displayName) == ["Calm Narrator"])
    }

    /// A Fish tile is coloured by the voice's gender, as ElevenLabs and Deepgram tiles are: pink for a woman's voice,
    /// blue for a man's and for one whose gender is not known.
    @Test func aFishTileIsColouredByTheVoicesGender() {
        func color(_ gender: FishAudioGender?) -> [Double] {
            let tile = ShellSettingsCatalogs.fishTile(FishAudioVoice(id: voiceID(1), name: "Voice", subtitle: "", gender: gender), isRemovable: false)
            return [tile.iconRed, tile.iconGreen, tile.iconBlue]
        }
        #expect(color(.female) == [0.96, 0.62, 0.7])
        #expect(color(.male) == [0.36, 0.62, 0.96])
        #expect(color(nil) == color(.male))
        let section = ShellSettingsCatalogs.fishAudioSection(loaded: [
            FishAudioVoice(id: voiceID(1), name: "A", subtitle: "Female", gender: .female), FishAudioVoice(id: voiceID(2), name: "B", subtitle: "Male", gender: .male),
        ])
        #expect(section.voices.map(\.iconBlue) == [0.7, 0.96])
    }

    /// The first-run voice page and Settings > Voice both reload their list through the Voice model when the key is
    /// saved. That path ends with Fish's voices listed and the first one chosen.
    @Test func aPageReloadedAfterTheKeyIsSavedEndsWithTheVoicesListedAndTheFirstChosen() async throws {
        defer { CannedFishVoiceList.forget(key: key) }
        let suite = TestSuites.take()
        defer { TestSuites.giveBack(suite) }
        let values = try #require(UserDefaults(suiteName: suite))
        let ring = APIKeyRing(defaults: values, secrets: InMemoryKeyRingSecretStore())
        let catalog = FishAudioVoiceCatalog()
        let keys = CompanionFishAudioKeyStore(ring: ring, defaults: values, catalog: catalog)
        let shell = ShellSettingsCatalogs()
        shell.fishKey = { keys.key() }
        shell.fishKeyRevision = { ring.activeEntry(.fishAudio)?.revision }
        CannedFishVoiceList.serve(key: key, Array(1...8))

        let page = VoiceSettingsModel(store: UserDefaultsSettingsStore(defaults: values), services: SilentVoicePlayer(), languages: [], sections: [])
        page.currentSections = { ShellSettingsCatalogs.voiceSections(defaults: values, active: .fishAudio, deepgramVoices: [], fishVoices: catalog.voices) }
        page.refreshSections = { [session] in await shell.refreshFishVoices(defaults: values, catalog: catalog, session: session, preferredLanguages: ["en-US"]) }

        // The key is saved while another provider's voice is chosen; the page reloads, as it does when its key card changes.
        values.set("gemini:Kore", forKey: VoiceDefaultsKey.selectedVoice)
        try keys.save(key)
        #expect(values.string(forKey: VoiceDefaultsKey.selectedVoice) == FishAudioAPI.firstVoice)
        page.pageAppeared()
        #expect(page.sections.map(\.title) == ["FISH AUDIO VOICES"] && page.sections[0].voices.isEmpty)  // The page shows its loading line.

        for _ in 0..<500 where page.sections.first?.voices.isEmpty != false { try await Task.sleep(nanoseconds: 10_000_000) }
        #expect(page.sections[0].voices.map(\.id) == (1...8).map(voiceID))
        #expect(page.sections[0].voices.allSatisfy { !$0.isRemovable })
        #expect(page.selectedVoiceID == voiceID(1) && page.effectiveVoiceID == voiceID(1))
        #expect(values.string(forKey: VoiceDefaultsKey.selectedVoice) == voiceID(1))
    }

    /// With no list loaded, the person's only kept voice can be the speaking one. Taking it off the list must not
    /// leave it speaking: the choice becomes "the first voice on the loaded list".
    @Test func removingTheOnlyVoiceLeftWhileItSpeaksDoesNotLeaveItChosen() throws {
        let suite = TestSuites.take()
        defer { TestSuites.giveBack(suite) }
        let values = try #require(UserDefaults(suiteName: suite))
        values.set(true, forKey: CompanionFishAudioKeyStore.presenceKey)
        let kept = FishAudioSavedVoices(defaults: values)
        func chosen() -> String? { values.string(forKey: VoiceDefaultsKey.selectedVoice) }
        func keep(_ number: Int) { kept.add(FishAudioVoice(id: voiceID(number), name: "Voice \(number)", subtitle: "")) }

        // Through the page, as the person does it: nothing loaded, one kept voice, and it is the speaking one.
        keep(50)
        values.set(voiceID(50), forKey: VoiceDefaultsKey.selectedVoice)
        var loaded: [FishAudioVoice] = []
        let page = VoiceSettingsModel(store: UserDefaultsSettingsStore(defaults: values), services: SilentVoicePlayer(), languages: [], sections: [])
        let finder = ShellFishFinder(values: values) { loaded }
        page.finder = finder
        page.currentSections = { ShellSettingsCatalogs.voiceSections(defaults: values, active: .fishAudio, deepgramVoices: [], fishVoices: loaded) }
        page.pageAppeared()
        #expect(page.sections[0].voices.map(\.id) == [voiceID(50)] && page.selectedVoiceID == voiceID(50))
        page.removeVoice(page.sections[0].voices[0], provider: KeyRingProvider.fishAudio.rawValue)
        #expect(kept.voices.isEmpty && page.sections[0].voices.isEmpty)
        #expect(chosen() == FishAudioAPI.firstVoice && page.selectedVoiceID == FishAudioAPI.firstVoice)
        #expect(page.effectiveVoiceID == nil && page.sections[0].shownEmptyNote != nil)

        // Another kept voice is left: the choice is the page's to move, to the first voice left.
        keep(50)
        keep(51)
        values.set(voiceID(50), forKey: VoiceDefaultsKey.selectedVoice)
        page.pageAppeared()
        page.removeVoice(try #require(page.sections[0].voices.first { $0.id == voiceID(50) }), provider: KeyRingProvider.fishAudio.rawValue)
        #expect(chosen() == voiceID(51) && kept.voices.map(\.id) == [voiceID(51)])

        // A loaded list is left: the first loaded voice speaks.
        loaded = [FishAudioVoice(id: voiceID(1), name: "Voice 1", subtitle: ""), FishAudioVoice(id: voiceID(2), name: "Voice 2", subtitle: "")]
        page.pageAppeared()
        #expect(page.selectedVoiceID == voiceID(51))
        page.removeVoice(try #require(page.sections[0].voices.first { $0.id == voiceID(51) }), provider: KeyRingProvider.fishAudio.rawValue)
        #expect(chosen() == voiceID(1) && kept.voices.isEmpty)

        // The rule by itself: a removed voice that was not the speaking one changes nothing, with or without a list.
        keep(60)
        values.set("aura-2-thalia-en", forKey: VoiceDefaultsKey.selectedVoice)
        ShellSettingsCatalogs.removeFishVoice(id: voiceID(60), defaults: values, loaded: [])
        #expect(chosen() == "aura-2-thalia-en" && kept.voices.isEmpty)
        keep(60)
        values.set(voiceID(60), forKey: VoiceDefaultsKey.selectedVoice)
        ShellSettingsCatalogs.removeFishVoice(id: voiceID(60), defaults: values, loaded: loaded)
        #expect(chosen() == voiceID(60))  // Voices are loaded, so the page moves the choice, not this rule.
        withExtendedLifetime(finder) {}
    }
}
