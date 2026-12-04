import Foundation
import NaturalLanguage

/// PCM16 mono at 24 kHz from both providers, the format the voice's playback path takes. Keys only ever go in a header.
public enum HostedSpeech {
    public static let sampleRate = 24_000
    static let chunkBytes = 4_800

    // MARK: Gemini (Google AI Studio key)

    /// A personal key may not reach that model, so a rejected model moves on to the next public TTS model.
    public static let geminiModels = ["gemini-3.8-flash-lite-tts", "gemini-3.1-flash-tts-preview", "gemini-2.5-flash-preview-tts"]

    public static func geminiRequest(text: String, voice: String, model: String, key: String, languageCode: String? = nil) throws -> URLRequest {
        var request = URLRequest(url: URL(string: "https://generativelanguage.googleapis.com/v1beta/models/\(model):streamGenerateContent?alt=sse")!)
        request.httpMethod = "POST"
        request.setValue(key, forHTTPHeaderField: "x-goog-api-key")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        var speech: [String: Any] = ["voiceConfig": ["prebuiltVoiceConfig": ["voiceName": geminiVoiceName(voice)]]]
        if let languageCode { speech["languageCode"] = languageCode }
        let body: [String: Any] = [
            "contents": [["role": "user", "parts": [["text": text]]]],
            "generationConfig": ["responseModalities": ["AUDIO"], "speechConfig": speech],
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return request
    }

    /// The language a line is spoken in, from the person's picked languages. As a full `lang-REGION` code.
    public static func lineLanguageCode(text: String, languages: [String], detect: (String, [String]) -> String? = detectLanguage) -> String? {
        guard let first = languages.first else { return nil }
        let chosen = languages.count == 1 ? first : (detect(text, languages) ?? first)
        return regionalCode(chosen)
    }

    /// `fr` → `fr-FR`, `zh-Hans` → `zh-CN`, `en-GB` stays.
    public static func regionalCode(_ code: String) -> String {
        let language = Locale.Language(identifier: code)
        guard let base = language.languageCode?.identifier else { return code }
        let region = language.region?.identifier ?? language.maximalIdentifier.split(separator: "-").last.map(String.init)
        guard let region, region.count == 2 || region.allSatisfy(\.isNumber) else { return base }
        return "\(base)-\(region)"
    }

    public static let detectLanguage: (String, [String]) -> String? = { text, languages in
        let recognizer = NLLanguageRecognizer()
        let bases = Dictionary(languages.map { (Locale.Language(identifier: $0).languageCode?.identifier ?? $0, $0) }, uniquingKeysWith: { first, _ in first })
        recognizer.languageConstraints = bases.keys.map { NLLanguage(rawValue: $0) }
        recognizer.processString(text)
        return recognizer.dominantLanguage.flatMap { bases[$0.rawValue] }
    }

    /// `gemini:Puck` → `Puck`.
    public static func geminiVoiceName(_ id: String) -> String {
        id.hasPrefix("gemini:") ? String(id.dropFirst("gemini:".count)) : id
    }

    /// Base64 audio parts of one SSE event.
    public static func geminiAudio(inEvent json: String) -> [Data] {
        guard let data = json.data(using: .utf8), let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let candidates = object["candidates"] as? [[String: Any]] else { return [] }
        return candidates.flatMap { candidate -> [Data] in
            let parts = (candidate["content"] as? [String: Any])?["parts"] as? [[String: Any]] ?? []
            return parts.compactMap { part in
                ((part["inlineData"] ?? part["inline_data"]) as? [String: Any])?["data"] as? String
            }.compactMap { Data(base64Encoded: $0) }
        }
    }

    /// Streams a line; on a model the key can't use (400, 403, 404) tries the next model before any audio.
    public static func streamGemini(text: String, voice: String, key: String, languageCode: String? = nil, session: URLSession = .shared, chunk: (Data) async -> Void) async throws {
        var lastError: Error = HostedVoiceError.noAudio(provider: "Gemini")
        for model in geminiModels {
            let (bytes, response) = try await session.bytes(for: try geminiRequest(text: text, voice: voice, model: model, key: key, languageCode: languageCode))
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            if [400, 403, 404].contains(status) {
                lastError = HostedVoiceError.rejected(provider: "Gemini", status: status)
                continue
            }
            if status != 200 { throw HostedVoiceError.rejected(provider: "Gemini", status: status) }
            var sent = false
            var carry = Data()
            for try await line in bytes.lines where line.hasPrefix("data:") {
                for audio in geminiAudio(inEvent: String(line.dropFirst(5)).trimmingCharacters(in: .whitespaces)) {
                    carry.append(audio)
                    let even = carry.count - carry.count % 2
                    guard even > 0 else { continue }
                    await chunk(carry.prefix(even))
                    carry = carry.count > even ? carry.suffix(from: carry.startIndex + even) : Data()
                    sent = true
                }
            }
            if !sent { throw HostedVoiceError.noAudio(provider: "Gemini") }
            return
        }
        throw lastError
    }

    // MARK: OpenAI

    public static let openAIModel = "gpt-4o-mini-tts"

    public static func openAIRequest(text: String, voice: String, key: String, speed: Double = 1) throws -> URLRequest {
        var request = URLRequest(url: URL(string: "https://api.openai.com/v1/audio/speech")!)
        request.httpMethod = "POST"
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let body: [String: Any] = ["model": openAIModel, "voice": voice, "input": text, "response_format": "pcm", "speed": max(0.25, min(4, speed))]
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return request
    }

    public static func streamOpenAI(text: String, voice: String, key: String, speed: Double = 1, session: URLSession = .shared, chunk: (Data) async -> Void) async throws {
        let (bytes, response) = try await session.bytes(for: try openAIRequest(text: text, voice: voice, key: key, speed: speed))
        if let status = (response as? HTTPURLResponse)?.statusCode, status != 200 { throw HostedVoiceError.rejected(provider: "OpenAI", status: status) }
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
        if pending.count % 2 == 1 { pending.removeLast() }
        if !pending.isEmpty {
            await chunk(pending)
            sent = true
        }
        if !sent { throw HostedVoiceError.noAudio(provider: "OpenAI") }
    }
}
