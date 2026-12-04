import Foundation
import Testing
@testable import ElevenLabsKit

/// ElevenLabs speech through the person's own key.
@Suite struct ElevenLabsAPITests {
    private let voice = "21m00Tcm4TlvDq8ikWAM"

    private func defaults() -> UserDefaults {
        let name = "eleven-\(UUID().uuidString)"
        let store = UserDefaults(suiteName: name)!
        store.removePersistentDomain(forName: name)
        return store
    }

    @Test func aRequestStreamsRawAudioWithTheKeyOnlyInItsHeader() throws {
        let request = try ElevenLabsAPI.speakRequest(text: "Hello there", serviceVoiceID: voice, key: "secret-key")
        #expect(request.url?.absoluteString == "https://api.elevenlabs.io/v1/text-to-speech/\(voice)/stream?output_format=pcm_24000")
        #expect(request.httpMethod == "POST")
        #expect(request.value(forHTTPHeaderField: "xi-api-key") == "secret-key")
        #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
        let sent = try #require(request.httpBody)
        let body = try JSONSerialization.jsonObject(with: sent) as? [String: String]
        #expect(body == ["text": "Hello there", "model_id": "eleven_flash_v2_5"])
        #expect(!String(decoding: sent, as: UTF8.self).contains("secret-key"))
        #expect(request.url?.absoluteString.contains("secret-key") == false)
        let other = try ElevenLabsAPI.speakRequest(text: "Hi", serviceVoiceID: voice, key: "k", model: "eleven_v4_turbo")
        let otherBody = try JSONSerialization.jsonObject(with: try #require(other.httpBody)) as? [String: String]
        #expect(otherBody?["model_id"] == "eleven_v4_turbo")
    }

    @Test func onlyAWellFormedVoiceIdReachesARequestPath() {
        #expect(ElevenLabsAPI.serviceID(voice: "eleven-\(voice)") == voice)
        #expect(ElevenLabsAPI.serviceID(voice: ElevenLabsAPI.firstVoice) == nil)
        #expect(ElevenLabsAPI.serviceID(voice: "eleven-../../v1/user") == nil)
        #expect(ElevenLabsAPI.serviceID(voice: "fish-0123456789abcdef0123456789abcdef") == nil)
        #expect(ElevenLabsAPI.serviceID(voice: nil) == nil)
        #expect(ElevenLabsAPI.isElevenLabsVoice("eleven-\(voice)") && !ElevenLabsAPI.isElevenLabsVoice("aura-2-thalia-en"))
        #expect(throws: ElevenLabsError.noVoice) { _ = try ElevenLabsAPI.speakRequest(text: "x", serviceVoiceID: "a/b", key: "k") }
    }

    @Test func theFastModelIsTheDefaultAndAnotherIsAChoice() {
        let store = defaults()
        #expect(ElevenLabsAPI.chosenModel(defaults: store) == "eleven_flash_v2_5")
        store.set("eleven_multilingual_v2", forKey: ElevenLabsAPI.modelDefaultsKey)
        #expect(ElevenLabsAPI.chosenModel(defaults: store) == "eleven_multilingual_v2")
        store.set("eleven_turbo_v2", forKey: ElevenLabsAPI.modelDefaultsKey)  // Deprecated, not offered.
        #expect(ElevenLabsAPI.chosenModel(defaults: store) == "eleven_flash_v2_5")
        #expect(ElevenLabsAPI.modelChoices.first?.id == ElevenLabsAPI.defaultModel)
    }

    @Test func theAccountsVoicesAreListedSearchedAndLookedUp() {
        let list = ElevenLabsAPI.voicesRequest(key: "secret")
        #expect(list.url?.path == "/v2/voices" && list.value(forHTTPHeaderField: "xi-api-key") == "secret")
        let items = { (request: URLRequest) in URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems ?? [] }
        #expect(items(list).first { $0.name == "page_size" }?.value == "100")
        #expect(items(ElevenLabsAPI.voicesRequest(key: "k", search: "warm narrator")).first { $0.name == "search" }?.value == "warm narrator")
        #expect(items(ElevenLabsAPI.voicesRequest(key: "k", voiceIDs: [voice, "bad/id"])).filter { $0.name == "voice_ids" }.map(\.value) == [voice])
    }

    @Test func voicesAreParsedWithTheirTraitsAndPreview() {
        let json = """
        {"voices":[
          {"voice_id":"\(voice)","name":" Rachel ","category":"premade","labels":{"accent":"american","gender":"female","use_case":"narration"},
           "preview_url":"https://storage.example/rachel.mp3"},
          {"voice_id":"AbCdEfGh12345678","name":"My Clone","category":"cloned","labels":{}},
          {"voice_id":"bad id","name":"Broken"},
          {"voice_id":"ZZZZZZZZ12345678","name":"  "}
        ],"has_more":false,"total_count":2}
        """
        let voices = ElevenLabsAPI.parseVoices(Data(json.utf8))
        #expect(voices.map(\.id) == ["eleven-\(voice)", "eleven-AbCdEfGh12345678"])
        #expect(voices[0].name == "Rachel" && voices[0].subtitle == "American · Female" && voices[0].isFemale)
        #expect(voices[0].previewURL?.absoluteString == "https://storage.example/rachel.mp3")
        #expect(voices[1].subtitle == "Cloned" && !voices[1].isFemale && voices[1].previewURL == nil)
        #expect(ElevenLabsAPI.parseVoices(Data("nope".utf8)).isEmpty)
    }

    @MainActor @Test func theCatalogKeepsFoundVoicesAfterTheAccountsAndForgetsThemWithTheKey() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("eleven-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("voices.json")
        let catalog = ElevenLabsVoiceCatalog()
        catalog.configure(cacheFile: file)
        #expect(catalog.voices.isEmpty)
        let found = ElevenLabsVoice(id: "eleven-AbCdEfGh12345678", name: "Found", subtitle: "Cloned")
        catalog.keep(found)
        catalog.keep(found)  // Once only.
        catalog.keep(ElevenLabsVoice(id: "eleven-", name: "No id", subtitle: ""))
        #expect(catalog.voices == [found])
        let reopened = ElevenLabsVoiceCatalog()
        reopened.configure(cacheFile: file)
        #expect(reopened.kept == [found] && reopened.voice(id: found.id)?.name == "Found")
        reopened.remove(id: found.id)
        #expect(reopened.voices.isEmpty)
        catalog.clear()
        #expect(catalog.voices.isEmpty)
    }
}
