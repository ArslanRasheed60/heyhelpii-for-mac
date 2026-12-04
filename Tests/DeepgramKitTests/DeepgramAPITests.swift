import Foundation
import Testing
@testable import DeepgramKit

@Suite struct DeepgramAPITests {
    private func items(_ url: URL) -> [String: [String]] {
        let parts = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        return Dictionary(grouping: parts, by: \.name).mapValues { $0.compactMap(\.value) }
    }

    @Test func listenURLAsksForStreamingNova3() {
        let url = DeepgramAPI.listenURL(sampleRate: 24_000, language: "en", keyterms: ["Helpii", "Arslan"])
        #expect(url.absoluteString.hasPrefix("wss://api.deepgram.com/v1/listen?"))
        let query = items(url)
        #expect(query["model"] == ["nova-3"])
        #expect(query["encoding"] == ["linear16"])
        #expect(query["sample_rate"] == ["24000"])
        #expect(query["interim_results"] == ["true"])
        #expect(query["language"] == ["en"])
        #expect(query["keyterm"] == ["Helpii", "Arslan"])
    }

    @Test func noLanguageIsMultilingualAndKeytermsAreCapped() {
        let query = items(DeepgramAPI.listenURL(sampleRate: 16_000, language: nil, keyterms: Array(repeating: "x", count: 80)))
        #expect(query["language"] == ["multi"])
        #expect(query["keyterm"]?.count == DeepgramAPI.keytermLimit)
    }

    @Test func speakURLIsRawPCMAndOnlyTakesDeepgramVoices() {
        let query = items(DeepgramAPI.speakURL(voice: "aura-2-apollo-en"))
        #expect(query["model"] == ["aura-2-apollo-en"])
        #expect(query["encoding"] == ["linear16"])
        #expect(query["sample_rate"] == ["24000"])
        #expect(query["container"] == ["none"])
        #expect(items(DeepgramAPI.speakURL(voice: "com.apple.voice.Melina"))["model"] == [DeepgramAPI.defaultVoice])
    }

    @Test func authorizationIsATokenHeader() {
        #expect(DeepgramAPI.authorization(key: "k") == "Token k")
    }

    @Test func parsesResultsAndIgnoresOtherMessages() throws {
        let json = #"{"type":"Results","is_final":true,"from_finalize":true,"channel":{"alternatives":[{"transcript":"hello there"}]}}"#
        #expect(DeepgramResult.parse(Data(json.utf8)) == DeepgramResult(transcript: "hello there", isFinal: true, fromFinalize: true))
        #expect(DeepgramResult.parse(Data(#"{"type":"Metadata"}"#.utf8)) == nil)
        #expect(DeepgramResult.parse(Data("nonsense".utf8)) == nil)
    }

    @Test func transcriptKeepsFinalsAndReplacesInterim() {
        var transcript = DeepgramTranscript()
        transcript.apply(DeepgramResult(transcript: "hel", isFinal: false))
        transcript.apply(DeepgramResult(transcript: "hello", isFinal: false))
        #expect(transcript.text == "hello")
        transcript.apply(DeepgramResult(transcript: "hello there.", isFinal: true))
        transcript.apply(DeepgramResult(transcript: "how", isFinal: false))
        #expect(transcript.text == "hello there. how")
        transcript.apply(DeepgramResult(transcript: "", isFinal: true))
        #expect(transcript.text == "hello there.")
    }
}

@Suite struct DeepgramVoiceListTests {
    private let json = """
    {"tts":[
      {"name":"agathe","canonical_name":"aura-2-agathe-fr","architecture":"aura-2","languages":["fr","fr-FR"],"metadata":{"accent":"French","color":"#24a3e3","display_name":"Agathe","sample":"https://example.com/a.wav","tags":["feminine","charismatic"]}},
      {"name":"apollo","canonical_name":"aura-2-apollo-en","architecture":"aura-2","languages":["en","en-US"],"metadata":{"accent":"American","display_name":"Apollo","tags":["masculine","confident"]}},
      {"name":"asteria","canonical_name":"aura-asteria-en","architecture":"aura","languages":["en"],"metadata":{}}
    ]}
    """

    @Test func keepsOnlyAura2WithItsDetails() throws {
        let voices = DeepgramVoice.parseModels(Data(json.utf8))
        #expect(voices.map(\.id) == ["aura-2-agathe-fr", "aura-2-apollo-en"])
        let first = try #require(voices.first)
        #expect(first.language == "fr" && first.isFemale && first.subtitle == "French · Charismatic")
        #expect(first.sampleURL?.absoluteString == "https://example.com/a.wav")
        #expect(voices[1].isFemale == false)
    }

    @Test func englishComesFirst() {
        #expect(DeepgramVoice.sorted(DeepgramVoice.parseModels(Data(json.utf8))).first?.language == "en")
    }

    @Test func badDataIsEmptyAndTheOfflineListHasTheDefault() {
        #expect(DeepgramVoice.parseModels(Data("nope".utf8)).isEmpty)
        #expect(DeepgramVoice.offlineList.contains { $0.id == DeepgramAPI.defaultVoice })
    }
}
