import Foundation

/// The key only ever goes in the Authorization header.
public enum FishAudioAPI {
    /// A missing or unrecognized `model` header falls back to paid `s2.1-pro`, so this is always sent.
    public static let model = "s2.1-pro-free"
    public static let speakURL = URL(string: "https://api.fish.audio/v1/tts")!
    public static let sampleRate = 24_000
    public static let voicePrefix = "fish-"
    /// "The first voice on the loaded list": what a key just saved speaks with before a voice is picked.
    public static let firstVoice = voicePrefix

    public static func isFishVoice(_ id: String?) -> Bool { id?.hasPrefix(voicePrefix) ?? false }

    /// Any voice in Fish's library can speak, so a well-formed voice id gives its library id (a loaded voice, or one
    /// the person searched for or pasted). Nil for `firstVoice`, for a voice the app does not offer (`isBlocked`) and
    /// for anything else that is not a library voice id, so no request is ever built for one of those.
    public static func referenceID(voice: String?) -> String? {
        guard let voice, isFishVoice(voice), let id = libraryID(voice), !blockedLibraryIDs.contains(id) else { return nil }
        return id
    }

    /// Voices in Fish's library that this app does not offer. They are left out of every list it loads, every search
    /// and every lookup by id; they are never kept on the person's list, and no line is ever spoken with one.
    public static let blockedLibraryIDs: Set<String> = [
        "933563129e564b19a115bedd57b7406a",  // "Sarah"
        "ca3007f96ae7499ab87d27ea3599956a",  // "E-girl"
    ]

    /// Whether a voice id, a library id or a `fish.audio/m/<id>` link names a voice the app does not offer.
    public static func isBlocked(_ text: String?) -> Bool {
        guard let text, let id = libraryID(text) else { return false }
        return blockedLibraryIDs.contains(id)
    }

    /// The library id inside a voice id, pasted text or a `fish.audio/m/<id>` link: 32 hex characters. Nil for anything else.
    public static func libraryID(_ text: String) -> String? {
        var candidate = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let url = URL(string: candidate), url.host?.hasSuffix("fish.audio") == true, let last = url.pathComponents.last(where: { $0 != "/" }) { candidate = last }
        if candidate.hasPrefix(voicePrefix) { candidate.removeFirst(voicePrefix.count) }
        candidate = candidate.lowercased()
        return candidate.count == 32 && candidate.allSatisfy(\.isHexDigit) ? candidate : nil
    }

    // MARK: Models

    public static let modelDefaultsKey = "heyhelpii.fishAudio.model"

    /// The speech models offered, free first. `s1` is retiring and `s3-pro` is undocumented, so neither is listed.
    public static let modelChoices: [(id: String, label: String)] = [
        (model, "S2.1 Pro, free tier"),
        ("s2.1-pro", "S2.1 Pro, paid"),
        ("s2-pro", "S2 Pro, paid"),
        ("drama-3", "Drama 3, paid"),
    ]

    /// The model in use: the free one unless the person picked a paid one. An unknown stored value is the free one.
    public static func chosenModel(defaults: UserDefaults) -> String {
        let stored = defaults.string(forKey: modelDefaultsKey)
        return modelChoices.first { $0.id == stored }?.id ?? model
    }

    public static func isPaidModel(_ id: String) -> Bool { id != model }

    /// Fish does not say which voice speaks a request that names none, so a request is never built without one.
    public static func speakRequest(text: String, voice: String?, key: String, model: String = FishAudioAPI.model) throws -> URLRequest {
        guard let reference = referenceID(voice: voice) else { throw FishAudioError.noVoice }
        var request = URLRequest(url: speakURL)
        request.httpMethod = "POST"
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        request.setValue(model, forHTTPHeaderField: "model")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        // Raw PCM16 mono at 24 kHz, the format the voice's playback path takes.
        let body: [String: Any] = ["text": text, "reference_id": reference, "format": "pcm", "sample_rate": sampleRate, "latency": "balanced"]
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return request
    }
}

// MARK: Key check

extension FishAudioAPI {
    /// The account's credit. It answers 401 without a working key, so it tells whether Fish accepts one; the voice list
    /// needs no key at all, so a list that loads says nothing about it.
    public static let creditURL = URL(string: "https://api.fish.audio/wallet/self/api-credit")!
    public static let keyCheckTimeout: TimeInterval = 10

    /// The key only ever goes in the Authorization header.
    public static func keyCheckRequest(key: String) -> URLRequest {
        var request = URLRequest(url: creditURL, timeoutInterval: keyCheckTimeout)
        request.httpMethod = "GET"
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        return request
    }
}

/// What Fish said about a key. Only a refusal is told to the person; a check that could not be made says nothing.
public enum FishAudioKeyCheck: Equatable, Sendable {
    case accepted
    case rejected
    /// Offline, a timeout or a server error: nothing is known about the key.
    case unknown

    /// The statuses that mean the key itself was refused.
    public static let refusalStatuses: Set<Int> = [401, 403]

    /// Nil for a request that got no answer.
    public init(status: Int?) {
        switch status {
        case 200: self = .accepted
        case let status? where Self.refusalStatuses.contains(status): self = .rejected
        default: self = .unknown
        }
    }
}

/// A voice's gender, as its library entry tags it. Fish's list can be asked for one of them.
public enum FishAudioGender: String, Codable, Sendable, CaseIterable {
    case female, male

    /// The word a subtitle shows.
    public var label: String {
        switch self {
        case .female: return "Female"
        case .male: return "Male"
        }
    }
}

public struct FishAudioVoice: Identifiable, Equatable, Sendable, Codable {
    public var id: String
    public var name: String
    public var subtitle: String
    /// Fish's own recording of the voice, when its library entry has one: a preview that spends nothing.
    public var sampleURL: URL?
    /// Nil when the entry is not tagged with one, and for a voice saved before genders were read.
    public var gender: FishAudioGender?

    public init(id: String, name: String, subtitle: String, sampleURL: URL? = nil, gender: FishAudioGender? = nil) {
        self.id = id
        self.name = name
        self.subtitle = subtitle
        self.sampleURL = sampleURL
        self.gender = gender
    }
}

public enum FishAudioError: LocalizedError, Equatable {
    case rejected(status: Int)
    case noAudio
    case noVoice

    public var errorDescription: String? {
        switch self {
        case .rejected(let status): return "Fish Audio refused the request (\(status))."
        case .noAudio: return "Fish Audio sent no audio."
        case .noVoice: return "No Fish Audio voice to speak with."
        }
    }
}

public enum FishAudioSpeak {
    static let chunkBytes = 4_800

    public static func stream(text: String, voice: String?, key: String, model: String = FishAudioAPI.model, session: URLSession = .shared, chunk: (Data) async -> Void) async throws {
        let (bytes, response) = try await session.bytes(for: try FishAudioAPI.speakRequest(text: text, voice: voice, key: key, model: model))
        if let status = (response as? HTTPURLResponse)?.statusCode, status != 200 { throw FishAudioError.rejected(status: status) }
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
        // PCM16: never a half sample.
        if pending.count % 2 == 1 { pending.removeLast() }
        if !pending.isEmpty {
            await chunk(pending)
            sent = true
        }
        if !sent { throw FishAudioError.noAudio }
    }
}
