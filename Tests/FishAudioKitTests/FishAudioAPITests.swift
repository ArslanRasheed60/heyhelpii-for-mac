import Foundation
import Testing
@testable import FishAudioKit

@Suite struct FishAudioAPITests {
    private let libraryID = "0123456789abcdef0123456789abcdef"

    @Test func aRequestAsksForTheFreeModelAndPlayableAudio() throws {
        let request = try FishAudioAPI.speakRequest(text: "Hello", voice: "fish-\(libraryID)", key: "secret")
        #expect(request.url?.absoluteString == "https://api.fish.audio/v1/tts")
        #expect(request.httpMethod == "POST")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer secret")
        #expect(request.value(forHTTPHeaderField: "model") == "s2.1-pro-free")
        let data = try #require(request.httpBody)
        let body = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(body["text"] as? String == "Hello")
        #expect(body["reference_id"] as? String == libraryID)
        #expect(body["format"] as? String == "pcm")
        #expect(body["sample_rate"] as? Int == 24_000)
        #expect(body["latency"] as? String == "balanced")
        #expect(String(decoding: data, as: UTF8.self).contains("secret") == false)
    }

    /// Fish does not say which voice speaks a request that names none, so none is ever built.
    @Test func aRequestIsNeverBuiltWithoutAVoice() {
        let notVoices: [String?] = [nil, FishAudioAPI.firstVoice, "fish-other", "aura-2-thalia-en", libraryID]
        for voice in notVoices {
            #expect(throws: FishAudioError.noVoice) { _ = try FishAudioAPI.speakRequest(text: "Hi", voice: voice, key: "k") }
        }
        #expect(FishAudioError.noVoice.errorDescription == "No Fish Audio voice to speak with.")
    }

    /// The voices the app does not offer are never spoken with, whatever asks for one.
    @Test func aRequestIsNeverBuiltForAVoiceTheAppDoesNotOffer() {
        for blocked in ["933563129e564b19a115bedd57b7406a", "ca3007f96ae7499ab87d27ea3599956a"] {
            for voice in ["fish-\(blocked)", "fish-\(blocked.uppercased())"] {
                #expect(throws: FishAudioError.noVoice) { _ = try FishAudioAPI.speakRequest(text: "Hi", voice: voice, key: "k") }
            }
        }
        #expect(throws: Never.self) { _ = try FishAudioAPI.speakRequest(text: "Hi", voice: "fish-\(libraryID)", key: "k") }
    }

    @Test func theFirstVoiceMarkerIsAFishVoiceThatNamesNoLibraryVoice() {
        #expect(FishAudioAPI.isFishVoice(FishAudioAPI.firstVoice))
        #expect(FishAudioAPI.libraryID(FishAudioAPI.firstVoice) == nil)
        #expect(FishAudioAPI.referenceID(voice: FishAudioAPI.firstVoice) == nil)
        #expect(FishAudioAPI.isFishVoice("fish-other"))
        #expect(!FishAudioAPI.isFishVoice("aura-2-thalia-en"))
        #expect(!FishAudioAPI.isFishVoice(nil))
    }
}
