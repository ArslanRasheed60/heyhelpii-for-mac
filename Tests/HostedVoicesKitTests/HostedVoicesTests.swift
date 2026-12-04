import Foundation
import Testing
@testable import HostedVoicesKit

@Suite struct HostedVoicesTests {
    @Test func theListsAreComplete() {
        #expect(HostedVoices.gemini.count == 30)
        #expect(HostedVoices.openAI.count == 10)
        #expect(HostedVoices.gemini.first?.id == "gemini:Puck")
        #expect(HostedVoices.openAI.first?.id == "cedar")
        #expect(Set(HostedVoices.gemini.map(\.id)).count == 30)
        #expect(HostedVoices.provider(of: "gemini:Kore") == .gemini)
        #expect(HostedVoices.provider(of: "marin") == .openAI)
        #expect(HostedVoices.provider(of: "fish-x") == nil)
    }

    @Test func geminiAsksForAudioInTheChosenVoiceWithTheKeyInAHeader() throws {
        let request = try HostedSpeech.geminiRequest(text: "hi", voice: "gemini:Kore", model: "m", key: "secret")
        #expect(request.url?.absoluteString.contains("secret") == false)
        #expect(request.value(forHTTPHeaderField: "x-goog-api-key") == "secret")
        let data = try #require(request.httpBody)
        let body = String(decoding: data, as: UTF8.self)
        #expect(body.contains("\"voiceName\":\"Kore\""))
        #expect(body.contains("AUDIO"))
    }

    @Test func geminiAudioIsReadFromAnEvent() {
        let pcm = Data([1, 2, 3, 4])
        let event = #"{"candidates":[{"content":{"parts":[{"inlineData":{"mimeType":"audio/L16;rate=24000","data":"\#(pcm.base64EncodedString())"}}]}}]}"#
        #expect(HostedSpeech.geminiAudio(inEvent: event) == [pcm])
        #expect(HostedSpeech.geminiAudio(inEvent: "{}").isEmpty)
    }

    @Test func openAIAsksForRawPCM() throws {
        let request = try HostedSpeech.openAIRequest(text: "hi", voice: "cedar", key: "secret", speed: 9)
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer secret")
        let data = try #require(request.httpBody)
        let body = String(decoding: data, as: UTF8.self)
        #expect(body.contains("\"response_format\":\"pcm\""))
        #expect(body.contains("\"voice\":\"cedar\""))
        #expect(body.contains("\"speed\":4"))
    }

    @Test func theLineIsSpokenInItsOwnPickedLanguage() throws {
        #expect(HostedSpeech.lineLanguageCode(text: "hi", languages: []) == nil)
        #expect(HostedSpeech.lineLanguageCode(text: "hi", languages: ["fr"]) == "fr-FR")
        #expect(HostedSpeech.lineLanguageCode(text: "x", languages: ["fr", "de"], detect: { _, _ in "de" }) == "de-DE")
        #expect(HostedSpeech.lineLanguageCode(text: "x", languages: ["fr", "de"], detect: { _, _ in nil }) == "fr-FR")
        #expect(HostedSpeech.regionalCode("en-GB") == "en-GB")
        #expect(HostedSpeech.regionalCode("ja") == "ja-JP")
        #expect(HostedSpeech.detectLanguage("Bonjour, comment allez-vous aujourd'hui ?", ["en", "fr"]) == "fr")
        let request = try HostedSpeech.geminiRequest(text: "hi", voice: "gemini:Kore", model: "m", key: "k", languageCode: "fr-FR")
        let body = try #require(request.httpBody.flatMap { try JSONSerialization.jsonObject(with: $0) as? [String: Any] })
        let speech = (body["generationConfig"] as? [String: Any])?["speechConfig"] as? [String: Any]
        #expect(speech?["languageCode"] as? String == "fr-FR")
    }
}

@Suite struct HostedVoiceGenderTests {
    @Test func gendersFollowTheCatalog() {
        #expect(HostedVoices.gender(of: "cedar") == "male")
        #expect(HostedVoices.gender(of: "marin") == "female")
        #expect(HostedVoices.gender(of: "alloy") == "neutral")
        #expect(HostedVoices.gender(of: "gemini:Kore") == "female")
        #expect(HostedVoices.gender(of: "gemini:Puck") == "male")
        #expect(HostedVoices.gender(of: "aura-2-thalia-en") == nil)
    }
}
