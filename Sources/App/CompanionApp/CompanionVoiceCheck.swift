import AppCore
import DeepgramKit
import ElevenLabsKit
import FishAudioKit
import Foundation
import HostedVoicesKit
import SettingsKit

/// A voice check: "Hi" spoken through the chosen voice's provider with its key, voice and speech model, through the
/// same speak requests lines use. It stops as soon as the first audio arrives and plays nothing. The key goes only in
/// the request's auth header and is never logged or kept.
enum VoiceCheck {
    /// The two characters a check speaks.
    static let line = "Hi"
    static let timeout: TimeInterval = 15
    /// How much of a refusal's body is kept to read its reason.
    static let bodyLimit = 4_096

    /// One check: its requests and how its audio starts.
    struct Plan {
        var provider: KeyRingProvider
        /// Gemini's speech models are tried in turn, as a line tries them; every other provider has one request.
        var requests: [URLRequest]
        /// Gemini answers in server-sent events; the others send raw audio.
        var events: Bool
        var key: String
    }

    /// The provider that speaks a voice. Nil for the Mac's own voices, which need no check.
    static func provider(ofVoice id: String) -> KeyRingProvider? {
        if let hosted = HostedVoices.voice(id: id) { return hosted.provider == .gemini ? .gemini : .openai }
        if FishAudioAPI.isFishVoice(id) { return .fishAudio }
        if ElevenLabsAPI.isElevenLabsVoice(id) { return .elevenLabs }
        if DeepgramAPI.isDeepgramVoice(id) { return .deepgram }
        return nil
    }

    /// The requests for `voiceID`, built by the voice kits' own speak requests. Nil when the voice can't be named in a
    /// request (a Fish voice with no library id, say).
    static func plan(voiceID: String, key: String, speechModel: String?) -> Plan? {
        guard let provider = provider(ofVoice: voiceID) else { return nil }
        var requests: [URLRequest]
        switch provider {
        case .fishAudio:
            guard let request = try? FishAudioAPI.speakRequest(text: line, voice: voiceID, key: key, model: speechModel ?? FishAudioAPI.model) else { return nil }
            requests = [request]
        case .elevenLabs:
            guard let service = ElevenLabsAPI.serviceID(voice: voiceID),
                  let request = try? ElevenLabsAPI.speakRequest(text: line, serviceVoiceID: service, key: key, model: speechModel ?? ElevenLabsAPI.defaultModel)
            else { return nil }
            requests = [request]
        case .deepgram:
            guard let request = try? DeepgramSpeak.request(text: line, voice: voiceID, key: key) else { return nil }
            requests = [request]
        case .openai:
            guard let request = try? HostedSpeech.openAIRequest(text: line, voice: voiceID, key: key) else { return nil }
            requests = [request]
        case .gemini:
            requests = HostedSpeech.geminiModels.compactMap { try? HostedSpeech.geminiRequest(text: line, voice: voiceID, model: $0, key: key) }
        case .anthropic, .custom:
            return nil
        }
        guard !requests.isEmpty else { return nil }
        for index in requests.indices { requests[index].timeoutInterval = timeout }
        return Plan(provider: provider, requests: requests, events: provider == .gemini, key: key)
    }

    /// What one request came back with.
    enum Answer: Equatable {
        /// 200, and audio started (or the stream ended without any: the key and voice were accepted).
        case audio
        case refused(status: Int, body: String)
    }

    /// Sends the plan's requests until one answers. A Gemini model the key can't use moves on to the next, as a line
    /// does, unless the answer blames the key itself.
    static func run(_ plan: Plan, session: URLSession) async -> KeyCheckResult {
        var last = KeyCheckResult(status: .unknown)
        for (index, request) in plan.requests.enumerated() {
            let answer: Answer
            do {
                answer = try await ask(request, events: plan.events, session: session)
            } catch is CancellationError {
                return KeyCheckResult(status: .unknown)
            } catch let error as URLError {
                guard error.code != .cancelled else { return KeyCheckResult(status: .unknown) }
                return KeyCheckResult(status: .unreachable, detail: KeyCheckClassifier.sanitized(error.localizedDescription, secret: plan.key))
            } catch {
                return KeyCheckResult(status: .unreachable)
            }
            switch answer {
            case .audio:
                return KeyCheckResult(status: .working)
            case .refused(let status, let body):
                let result = KeyCheckClassifier.result(httpStatus: status, body: body, secret: plan.key)
                let another = index + 1 < plan.requests.count
                if another, [400, 403, 404].contains(status), !KeyCheckClassifier.blamesKey(body), result.status != .noCredit {
                    last = result
                    continue
                }
                return result
            }
        }
        return last
    }

    /// One request. A refusal's body is read up to `bodyLimit`; a 200 is read only until its first audio, then the
    /// download stops.
    static func ask(_ request: URLRequest, events: Bool, session: URLSession) async throws -> Answer {
        let (bytes, response) = try await session.bytes(for: request)
        defer { bytes.task.cancel() }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else {
            var body = Data()
            for try await byte in bytes {
                body.append(byte)
                if body.count >= bodyLimit { break }
            }
            return .refused(status: status, body: String(decoding: body, as: UTF8.self))
        }
        if events {
            for try await line in bytes.lines where line.hasPrefix("data:") {
                let event = String(line.dropFirst(5)).trimmingCharacters(in: .whitespaces)
                if !HostedSpeech.geminiAudio(inEvent: event).isEmpty { return .audio }
            }
            return .audio
        }
        for try await _ in bytes { return .audio }
        return .audio
    }
}

/// What a voice check needs from one provider's key store. Nothing here reads the Keychain until `secret` is called,
/// when the request is about to go.
@MainActor
struct VoiceCheckKeys {
    var name: String
    var revision: () -> String?
    var secret: () -> String?
    var speechModel: () -> String?
    /// Marks the key refused, or clears that mark, after an answer. Nil for a key shared with the model card.
    var record: ((_ refused: Bool, _ revision: String) -> Void)?
}

/// Builds the check of a voice for the Voice row's status line.
@MainActor
public final class VoiceChecks {
    private let keys: (KeyRingProvider) -> VoiceCheckKeys?
    private let session: URLSession

    init(keys: @escaping (KeyRingProvider) -> VoiceCheckKeys?, session: URLSession = .shared) {
        self.keys = keys
        self.session = session
    }

    /// The check of `voiceID`: nil for the Mac's own voice, or a provider with no key saved. Its id names the provider,
    /// the key's revision, the speech model and the voice, so an answer is kept for that combination alone.
    public func job(voiceID: String) -> KeyCheckJob? {
        guard let provider = VoiceCheck.provider(ofVoice: voiceID), let store = keys(provider), let revision = store.revision() else { return nil }
        let model = store.speechModel()
        let id = [provider.rawValue, revision, model ?? "", voiceID].joined(separator: "|")
        let session = session
        return KeyCheckJob(id: id, provider: provider.rawValue, providerName: store.name) {
            guard let secret = store.secret(), let plan = VoiceCheck.plan(voiceID: voiceID, key: secret, speechModel: model) else {
                return KeyCheckResult(status: .unknown)
            }
            let result = await VoiceCheck.run(plan, session: session)
            switch result.status {
            case .keyRefused: store.record?(true, revision)
            // The provider knew the key, whatever else it said.
            case .working, .rateLimited, .noCredit, .modelUnavailable: store.record?(false, revision)
            case .checking, .unreachable, .unknown: break
            }
            return result
        }
    }
}

extension CompanionFeature {
    /// The voice checks, over this Companion's key stores.
    public func voiceChecks(session: URLSession = .shared) -> VoiceChecks {
        VoiceChecks(keys: { [weak self] provider in
            guard let self else { return nil }
            return VoiceCheckKeys.of(
                provider, fish: self.fishAudioKeys, eleven: self.elevenLabsKeys, deepgram: self.deepgramKeys, gemini: self.geminiVoiceKeys,
                openAI: self.openAIVoiceKeys)
        }, session: session)
    }
}

extension VoiceCheckKeys {
    /// One provider's store, as a voice check reads it. Fish Audio, ElevenLabs and Deepgram keys are marked refused (or
    /// cleared) by the answer; Gemini and OpenAI keys are shared with the model card and never marked.
    static func of(
        _ provider: KeyRingProvider, fish: CompanionFishAudioKeyStore?, eleven: CompanionElevenLabsKeyStore?, deepgram: CompanionDeepgramKeyStore?,
        gemini: CompanionHostedVoiceKeyStore?, openAI: CompanionHostedVoiceKeyStore?
    ) -> VoiceCheckKeys? {
        switch provider {
        case .fishAudio:
            guard let store = fish else { return nil }
            return VoiceCheckKeys(name: "Fish Audio", revision: { store.keyRevision }, secret: { store.key() }, speechModel: { store.model },
                                  record: { store.recordCheck(refused: $0, revision: $1) })
        case .elevenLabs:
            guard let store = eleven else { return nil }
            return VoiceCheckKeys(name: "ElevenLabs", revision: { store.keyRevision }, secret: { store.key() }, speechModel: { store.model },
                                  record: { store.recordCheck(refused: $0, revision: $1) })
        case .deepgram:
            guard let store = deepgram else { return nil }
            return VoiceCheckKeys(name: "Deepgram", revision: { store.keyRevision }, secret: { store.key() }, speechModel: { nil },
                                  record: { store.recordCheck(refused: $0, revision: $1) })
        case .gemini:
            guard let store = gemini else { return nil }
            return VoiceCheckKeys(name: "Google Gemini", revision: { store.keyRevision }, secret: { store.key() }, speechModel: { nil }, record: nil)
        case .openai:
            guard let store = openAI else { return nil }
            return VoiceCheckKeys(name: "OpenAI", revision: { store.keyRevision }, secret: { store.key() }, speechModel: { nil }, record: nil)
        case .anthropic, .custom:
            return nil
        }
    }
}
