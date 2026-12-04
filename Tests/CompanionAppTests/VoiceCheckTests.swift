import AppCore
import DeepgramKit
import ElevenLabsKit
import FishAudioKit
import Foundation
import HostedVoicesKit
import SettingsKit
import Testing
@testable import CompanionApp

/// Stands in for every speech provider during a voice check. Each test registers its own secret and is answered by
/// it, wherever the provider puts its key, so tests run side by side. A request whose answer never finishes stays open
/// until it is stopped, which is recorded. No request leaves the process.
final class CannedVoiceCheck: URLProtocol, @unchecked Sendable {
    struct Asked {
        var url: URL
        var headers: [String: String]
        var body: Data
    }

    struct Answer {
        var status: Int
        var chunks: [Data]
        /// False keeps the response open, as a long line would.
        var finishes = true
    }

    typealias Script = @Sendable (Asked) -> Answer?

    private static let lock = NSLock()
    nonisolated(unsafe) private static var scripts: [String: Script] = [:]
    nonisolated(unsafe) private static var seen: [String: [Asked]] = [:]
    nonisolated(unsafe) private static var stopped: [String: Int] = [:]

    static func session() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [CannedVoiceCheck.self]
        return URLSession(configuration: configuration)
    }

    static func serve(secret: String, _ script: @escaping Script) { lock.withLock { scripts[secret] = script } }
    static func asked(secret: String) -> [Asked] { lock.withLock { seen[secret] ?? [] } }
    static func stops(secret: String) -> Int { lock.withLock { stopped[secret] ?? 0 } }
    static func forget(secret: String) {
        lock.withLock {
            scripts[secret] = nil
            seen[secret] = nil
            stopped[secret] = nil
        }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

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

    /// The registered secret this request carries in any header.
    private var owner: String? {
        let values = (request.allHTTPHeaderFields ?? [:]).values
        return Self.lock.withLock { Self.scripts.keys.first { secret in values.contains { $0.contains(secret) } } }
    }

    override func startLoading() {
        guard let url = request.url, let owner else {
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
            return
        }
        let asked = Asked(url: url, headers: request.allHTTPHeaderFields ?? [:], body: Self.body(of: request))
        let script = Self.lock.withLock { () -> Script? in
            Self.seen[owner, default: []].append(asked)
            return Self.scripts[owner]
        }
        // A content type, as every provider sends: without one the session waits for more bytes to guess it.
        guard let answer = script?(asked),
              let response = HTTPURLResponse(
                url: url, statusCode: answer.status, httpVersion: "HTTP/1.1",
                headerFields: ["Content-Type": answer.status == 200 ? "application/octet-stream" : "application/json"])
        else {
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        for chunk in answer.chunks { client?.urlProtocol(self, didLoad: chunk) }
        if answer.finishes { client?.urlProtocolDidFinishLoading(self) }
    }

    override func stopLoading() {
        let values = (request.allHTTPHeaderFields ?? [:]).values
        Self.lock.withLock {
            if let secret = Self.scripts.keys.first(where: { secret in values.contains { $0.contains(secret) } }) { Self.stopped[secret, default: 0] += 1 }
        }
    }
}

/// A status the canned provider answers with, changed between runs.
final class StatusBox: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 401
    var status: Int {
        get { lock.withLock { value } }
        set { lock.withLock { value = newValue } }
    }
}

/// The voice check: "Hi" through the chosen voice's provider, stopped at its first audio, read for what it says about
/// the key, and a refusal marked on the key that was checked.
@MainActor @Suite struct VoiceCheckTests {
    private let secret = "voice-check-secret-\(UUID().uuidString)"
    private let session = CannedVoiceCheck.session()
    private let fishVoice = "fish-" + String(format: "%032x", 11)
    private let elevenVoice = "eleven-AbCdEf123456"
    private let audio = Data(repeating: 7, count: 64)

    private struct Rig {
        let ring: APIKeyRing
        let defaults: UserDefaults
        let fish: CompanionFishAudioKeyStore
        let eleven: CompanionElevenLabsKeyStore
        let deepgram: CompanionDeepgramKeyStore
        let gemini: CompanionHostedVoiceKeyStore
        let openAI: CompanionHostedVoiceKeyStore

        @MainActor func checks(_ session: URLSession) -> VoiceChecks {
            VoiceChecks(keys: { VoiceCheckKeys.of($0, fish: fish, eleven: eleven, deepgram: deepgram, gemini: gemini, openAI: openAI) }, session: session)
        }
    }

    private func rig(_ defaults: UserDefaults, keys: [KeyRingProvider]) throws -> Rig {
        let ring = APIKeyRing(defaults: defaults, secrets: InMemoryKeyRingSecretStore())
        for provider in keys { try ring.add(secret, to: provider) }
        return Rig(
            ring: ring, defaults: defaults,
            fish: CompanionFishAudioKeyStore(ring: ring, defaults: defaults, catalog: FishAudioVoiceCatalog(), checkSession: nil, log: { _ in }),
            eleven: CompanionElevenLabsKeyStore(ring: ring, defaults: defaults, catalog: ElevenLabsVoiceCatalog()),
            deepgram: CompanionDeepgramKeyStore(ring: ring, defaults: defaults),
            gemini: CompanionHostedVoiceKeyStore(provider: .gemini, ring: ring, defaults: defaults),
            openAI: CompanionHostedVoiceKeyStore(provider: .openAI, ring: ring, defaults: defaults))
    }

    private func json(_ data: Data) -> [String: Any] { (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:] }

    /// The secret is in `header` and in no other header, nor in the address or the body.
    private func keyOnlyIn(_ header: String, _ asked: CannedVoiceCheck.Asked) -> Bool {
        let inHeader = asked.headers.first { $0.key.lowercased() == header.lowercased() }?.value.contains(secret) ?? false
        let elsewhere = asked.headers.filter { $0.key.lowercased() != header.lowercased() }.values.contains { $0.contains(secret) }
        return inHeader && !elsewhere && !asked.url.absoluteString.contains(secret) && !String(decoding: asked.body, as: UTF8.self).contains(secret)
    }

    private func withRig(_ keys: [KeyRingProvider], _ body: (Rig) async throws -> Void) async throws {
        let suite = TestSuites.take()
        defer { TestSuites.giveBack(suite) }
        defer { CannedVoiceCheck.forget(secret: secret) }
        let defaults = try #require(UserDefaults(suiteName: suite))
        try await body(try rig(defaults, keys: keys))
    }

    // MARK: Requests

    @Test func fishSpeaksHiWithTheChosenVoiceAndSpeechModel() async throws {
        try await withRig([.fishAudio]) { rig in
            let audio = audio
            CannedVoiceCheck.serve(secret: secret) { _ in .init(status: 200, chunks: [audio]) }
            let job = try #require(rig.checks(session).job(voiceID: fishVoice))
            #expect(job.provider == "fishAudio" && job.providerName == "Fish Audio")
            #expect(await job.run() == KeyCheckResult(status: .working))
            let asked = try #require(CannedVoiceCheck.asked(secret: secret).first)
            #expect(asked.url.absoluteString == "https://api.fish.audio/v1/tts")
            #expect(asked.headers["model"] == rig.fish.model)
            let body = json(asked.body)
            #expect(body["text"] as? String == "Hi" && body["reference_id"] as? String == FishAudioAPI.referenceID(voice: fishVoice))
            #expect(keyOnlyIn("Authorization", asked))
        }
    }

    @Test func elevenLabsDeepgramOpenAIAndGeminiEachSpeakHiWithTheirKeyInTheirHeader() async throws {
        try await withRig([.elevenLabs, .deepgram, .openai, .gemini]) { rig in
            let audio = audio
            let event = "data: {\"candidates\":[{\"content\":{\"parts\":[{\"inlineData\":{\"data\":\"\(audio.base64EncodedString())\"}}]}}]}\n\n"
            CannedVoiceCheck.serve(secret: secret) { asked in
                .init(status: 200, chunks: [asked.url.host == "generativelanguage.googleapis.com" ? Data(event.utf8) : audio])
            }
            let checks = rig.checks(session)
            for voice in [elevenVoice, DeepgramAPI.defaultVoice, "cedar", HostedVoices.defaultGemini] {
                let job = try #require(checks.job(voiceID: voice), "\(voice)")
                #expect(await job.run() == KeyCheckResult(status: .working), "\(voice)")
            }
            let asked = CannedVoiceCheck.asked(secret: secret)
            #expect(asked.count == 4)
            let eleven = asked[0], deepgram = asked[1], openAI = asked[2], gemini = asked[3]
            #expect(eleven.url.path == "/v1/text-to-speech/AbCdEf123456/stream")
            #expect(json(eleven.body)["text"] as? String == "Hi" && json(eleven.body)["model_id"] as? String == rig.eleven.model)
            #expect(keyOnlyIn("xi-api-key", eleven))
            #expect(deepgram.url.host == "api.deepgram.com" && deepgram.url.query?.contains("model=\(DeepgramAPI.defaultVoice)") == true)
            #expect(json(deepgram.body)["text"] as? String == "Hi")
            #expect(deepgram.headers["Authorization"] == "Token \(secret)" && keyOnlyIn("Authorization", deepgram))
            #expect(openAI.url.absoluteString == "https://api.openai.com/v1/audio/speech")
            #expect(json(openAI.body)["input"] as? String == "Hi" && json(openAI.body)["voice"] as? String == "cedar")
            #expect(keyOnlyIn("Authorization", openAI))
            #expect(gemini.url.path.contains(HostedSpeech.geminiModels[0]))
            #expect(keyOnlyIn("x-goog-api-key", gemini))
        }
    }

    @Test func theMacsOwnVoiceAndAProviderWithoutAKeyAreNotChecked() async throws {
        try await withRig([]) { rig in
            let checks = rig.checks(session)
            #expect(checks.job(voiceID: "com.apple.voice.premium.en-US.Zoe") == nil)
            #expect(checks.job(voiceID: fishVoice) == nil)
            #expect(checks.job(voiceID: HostedVoices.defaultGemini) == nil)
        }
    }

    /// The check's id names the key's revision and the speech model, so a new key or another model is checked again.
    @Test func theJobIdFollowsTheKeyAndTheSpeechModel() async throws {
        try await withRig([.fishAudio]) { rig in
            let checks = rig.checks(session)
            let first = try #require(checks.job(voiceID: fishVoice)).id
            rig.defaults.set(FishAudioAPI.modelChoices.last?.id, forKey: FishAudioAPI.modelDefaultsKey)
            let otherModel = try #require(checks.job(voiceID: fishVoice)).id
            try rig.ring.add("another-\(secret)", to: .fishAudio)
            let otherKey = try #require(checks.job(voiceID: fishVoice)).id
            #expect(FishAudioAPI.modelChoices.count < 2 || first != otherModel)
            #expect(otherKey != otherModel && !otherKey.contains(secret) && !first.contains(secret))
        }
    }

    // MARK: Stopping at the first audio

    @Test func theCheckStopsAsSoonAsTheFirstAudioArrives() async throws {
        try await withRig([.fishAudio]) { rig in
            let audio = audio
            // The answer never finishes: only stopping it ends the request.
            CannedVoiceCheck.serve(secret: secret) { _ in .init(status: 200, chunks: [audio], finishes: false) }
            let job = try #require(rig.checks(session).job(voiceID: fishVoice))
            #expect(await job.run() == KeyCheckResult(status: .working))
            for _ in 0..<200 where CannedVoiceCheck.stops(secret: secret) == 0 { try await Task.sleep(nanoseconds: 10_000_000) }
            #expect(CannedVoiceCheck.stops(secret: secret) >= 1)
            #expect(CannedVoiceCheck.asked(secret: secret).count == 1)
        }
    }

    // MARK: Answers

    @Test func aRefusedKeyIsMarkedAndAWorkingOneClearsTheMark() async throws {
        try await withRig([.fishAudio, .elevenLabs, .deepgram]) { rig in
            let answer = StatusBox()
            let audio = audio
            CannedVoiceCheck.serve(secret: secret) { _ in
                let status = answer.status
                return status == 200 ? .init(status: 200, chunks: [audio]) : .init(status: status, chunks: [Data(#"{"error":{"message":"Invalid API key"}}"#.utf8)])
            }
            let checks = rig.checks(session)
            let voices: [(String, () -> Bool)] = [(fishVoice, { rig.fish.isRejected }), (elevenVoice, { rig.eleven.isRejected }), (DeepgramAPI.defaultVoice, { rig.deepgram.isRejected })]
            for (voice, rejected) in voices {
                answer.status = 401
                let job = try #require(checks.job(voiceID: voice))
                let refused = await job.run()
                #expect(refused.status == .keyRefused && refused.detail == "Invalid API key", "\(voice)")
                #expect(rejected(), "\(voice)")
                answer.status = 200
                let again = try #require(checks.job(voiceID: voice))
                #expect(await again.run().status == .working)
                #expect(!rejected(), "\(voice)")
            }
        }
    }

    @Test func aRefusalMarksOnlyTheKeyThatWasChecked() async throws {
        try await withRig([.fishAudio]) { rig in
            CannedVoiceCheck.serve(secret: secret) { _ in .init(status: 403, chunks: [Data("{}".utf8)]) }
            let job = try #require(rig.checks(session).job(voiceID: fishVoice))
            // A new key is saved before the answer comes: the refusal is marked on the key that was checked, so the
            // new one is not shown as refused.
            try rig.ring.add("\(secret)-newer", to: .fishAudio)
            #expect(await job.run().status == .keyRefused)
            #expect(!rig.fish.isRejected)
        }
    }

    @Test func statusesAndBodiesAreReadAsForAModel() async throws {
        let rows: [(Int, String, KeyCheckStatus)] = [
            (402, #"{"message":"Insufficient balance"}"#, .noCredit),
            (429, #"{"detail":{"status":"too_many_concurrent_requests"}}"#, .rateLimited),
            (404, #"{"detail":{"status":"voice_not_found","message":"Voice not found"}}"#, .modelUnavailable),
            (500, "", .unreachable),
        ]
        for (code, body, expected) in rows {
            try await withRig([.elevenLabs]) { rig in
                CannedVoiceCheck.serve(secret: secret) { _ in .init(status: code, chunks: [Data(body.utf8)]) }
                let job = try #require(rig.checks(session).job(voiceID: elevenVoice))
                let result = await job.run()
                #expect(result.status == expected, "\(code)")
                #expect(result.detail?.contains(secret) != true)
                // The key was recognised, so it is not marked.
                #expect(!rig.eleven.isRejected)
            }
        }
    }

    @Test func noConnectionIsUnreachable() async throws {
        try await withRig([.deepgram]) { rig in
            CannedVoiceCheck.serve(secret: secret) { _ in nil }
            let job = try #require(rig.checks(session).job(voiceID: DeepgramAPI.defaultVoice))
            let result = await job.run()
            #expect(result.status == .unreachable)
            #expect(!rig.deepgram.isRejected)
        }
    }

    /// Gemini's speech models are tried in turn, as a line tries them; a key Gemini calls invalid stops at once and is
    /// not marked, since it is shared with the model card.
    @Test func geminiMovesToTheNextSpeechModelButStopsOnAnInvalidKey() async throws {
        try await withRig([.gemini]) { rig in
            let audio = audio
            let event = "data: {\"candidates\":[{\"content\":{\"parts\":[{\"inlineData\":{\"data\":\"\(audio.base64EncodedString())\"}}]}}]}\n\n"
            CannedVoiceCheck.serve(secret: secret) { asked in
                asked.url.path.contains(HostedSpeech.geminiModels[0]) ? .init(status: 404, chunks: [Data("{}".utf8)]) : .init(status: 200, chunks: [Data(event.utf8)])
            }
            let checks = rig.checks(session)
            let job = try #require(checks.job(voiceID: HostedVoices.defaultGemini))
            #expect(await job.run().status == .working)
            #expect(CannedVoiceCheck.asked(secret: secret).count == 2)

            CannedVoiceCheck.forget(secret: secret)
            CannedVoiceCheck.serve(secret: secret) { _ in
                .init(status: 400, chunks: [Data(#"[{"error":{"code":400,"message":"API key not valid. Please pass a valid API key.","status":"INVALID_ARGUMENT"}}]"#.utf8)])
            }
            let refused = await job.run()
            #expect(refused.status == .keyRefused && refused.detail == "API key not valid. Please pass a valid API key.")
            #expect(CannedVoiceCheck.asked(secret: secret).count == 1)
            #expect(rig.defaults.string(forKey: VoiceKeyRingLink.refusalKey(.gemini)) == nil)
        }
    }
}
