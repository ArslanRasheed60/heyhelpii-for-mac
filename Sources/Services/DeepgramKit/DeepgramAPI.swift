import Foundation

/// The key only ever goes in the Authorization header.
public enum DeepgramAPI {
    public static let listenModel = "nova-3"
    public static let defaultVoice = "aura-2-thalia-en"
    public static let voicePrefix = "aura-"
    static let keytermLimit = 50

    public static func isDeepgramVoice(_ id: String?) -> Bool { id?.hasPrefix(voicePrefix) ?? false }

    public static func authorization(key: String) -> String { "Token \(key)" }

    /// Nil, empty or "multi" is Nova-3 multilingual, for someone who may speak any language.
    public static func listenURL(sampleRate: Int, language: String?, keyterms: [String]) -> URL {
        let code = language?.trimmingCharacters(in: .whitespaces) ?? ""
        var items = [
            URLQueryItem(name: "model", value: listenModel),
            URLQueryItem(name: "encoding", value: "linear16"),
            URLQueryItem(name: "sample_rate", value: String(sampleRate)),
            URLQueryItem(name: "channels", value: "1"),
            URLQueryItem(name: "interim_results", value: "true"),
            URLQueryItem(name: "punctuate", value: "true"),
            URLQueryItem(name: "smart_format", value: "true"),
            URLQueryItem(name: "language", value: code.isEmpty ? "multi" : code),
        ]
        items += keyterms.prefix(keytermLimit).map { URLQueryItem(name: "keyterm", value: $0) }
        var parts = URLComponents(string: "wss://api.deepgram.com/v1/listen")!
        parts.queryItems = items
        return parts.url!
    }

    /// Raw PCM16 at 24 kHz, the format the voice's playback path takes.
    public static func speakURL(voice: String?) -> URL {
        var parts = URLComponents(string: "https://api.deepgram.com/v1/speak")!
        parts.queryItems = [
            URLQueryItem(name: "model", value: isDeepgramVoice(voice) ? voice : defaultVoice),
            URLQueryItem(name: "encoding", value: "linear16"),
            URLQueryItem(name: "sample_rate", value: "24000"),
            URLQueryItem(name: "container", value: "none"),
        ]
        return parts.url!
    }
}

/// One `Results` message.
public struct DeepgramResult: Equatable, Sendable {
    public var transcript: String
    public var isFinal: Bool
    public var fromFinalize: Bool

    public init(transcript: String, isFinal: Bool, fromFinalize: Bool = false) {
        self.transcript = transcript
        self.isFinal = isFinal
        self.fromFinalize = fromFinalize
    }

    /// Nil for any other message type.
    public static func parse(_ data: Data) -> DeepgramResult? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any], json["type"] as? String == "Results" else { return nil }
        let channel = json["channel"] as? [String: Any]
        let first = (channel?["alternatives"] as? [[String: Any]])?.first
        return DeepgramResult(
            transcript: first?["transcript"] as? String ?? "", isFinal: json["is_final"] as? Bool ?? false,
            fromFinalize: json["from_finalize"] as? Bool ?? false)
    }
}

/// Finished segments plus the one still changing.
public struct DeepgramTranscript: Equatable, Sendable {
    private var finals: [String] = []
    private var interim = ""

    public init() {}

    public var text: String { (finals + [interim]).filter { !$0.isEmpty }.joined(separator: " ") }

    public mutating func apply(_ result: DeepgramResult) {
        if result.isFinal {
            if !result.transcript.isEmpty { finals.append(result.transcript) }
            interim = ""
        } else {
            interim = result.transcript
        }
    }
}
