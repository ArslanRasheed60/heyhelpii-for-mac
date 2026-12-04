import AppCore
import DeepgramKit
import ElevenLabsKit
import FishAudioKit
import Foundation
import HostedVoicesKit
import Testing
import VoiceKit
@testable import CompanionApp

/// A key a voice provider refuses: checked when a Fish Audio key is saved, marked when a line or a sample comes back
/// 401 or 403, kept with the key's revision so a new key clears it, and told to the person once per launch. Every
/// answer comes from `CannedFishAudio`; no request leaves the process.
@MainActor @Suite struct VoiceKeyRefusalTests {
    private let key = "refusal-key-\(UUID().uuidString)"
    private let session = CannedFishAudio.session()
    private let audio = Data([1, 2, 3, 4, 5, 6])
    private let voice = "fish-" + String(format: "%032x", 7)

    static let macVoiceNotice = "Fish Audio didn't accept your key, so I'm using your Mac's voice. Paste a working key in Settings > API Keys."
    static let otherVoiceNotice = "Fish Audio didn't accept your key, so another voice is speaking. Paste a working key in Settings > API Keys."

    @MainActor private final class Notes {
        var lines: [String] = []
    }

    private final class Speaker: LineSynthesizer {
        var requests: [LineSynthesisRequest] = []
        func synthesize(_ request: LineSynthesisRequest, events: @escaping @MainActor (LineSynthesisEvent) -> Void) {
            requests.append(request)
            events(.finished)
        }
        func stop() {}
    }

    private func store(_ defaults: UserDefaults, checks: Bool = true) -> (CompanionFishAudioKeyStore, APIKeyRing) {
        let ring = APIKeyRing(defaults: defaults, secrets: InMemoryKeyRingSecretStore())
        return (CompanionFishAudioKeyStore(ring: ring, defaults: defaults, catalog: FishAudioVoiceCatalog(), checkSession: checks ? session : nil, log: { _ in }), ring)
    }

    private func mark(_ defaults: UserDefaults) -> String? { defaults.string(forKey: VoiceKeyRingLink.refusalKey(.fishAudio)) }

    private func speak(_ synthesizer: any LineSynthesizer) async -> [LineSynthesisEvent] {
        await withCheckedContinuation { continuation in
            var events: [LineSynthesisEvent] = []
            synthesizer.synthesize(LineSynthesisRequest(text: "Hi", voiceIdentifier: voice)) { event in
                events.append(event)
                switch event {
                case .finished, .failed: continuation.resume(returning: events)
                default: break
                }
            }
        }
    }

    private func line(_ keys: CompanionFishAudioKeyStore) -> FishAudioLineSynthesizer {
        FishAudioLineSynthesizer(key: { [key] in key }, catalog: FishAudioVoiceCatalog(), language: { "en" }, session: session, rejected: { keys.markRejected() })
    }

    private var spoken: Int { CannedFishAudio.asked(key: key).filter { $0.path == "/v1/tts" }.count }

    // MARK: Saving

    @Test func aSavedKeyIsAskedAboutWithTheCreditCallAndAcceptedOn200() async throws {
        defer { CannedFishAudio.forget(key: key) }
        let suite = TestSuites.take()
        defer { TestSuites.giveBack(suite) }
        let defaults = try #require(UserDefaults(suiteName: suite))
        CannedFishAudio.serve(key: key) { _ in (200, Data("{\"credit\":\"1.00\"}".utf8)) }
        let (keys, _) = store(defaults)
        try keys.save(key)
        await keys.keyChecked()
        #expect(CannedFishAudio.asked(key: key).map(\.path) == ["/wallet/self/api-credit"])
        #expect(keys.hasKey && !keys.isRejected && keys.isUsable && mark(defaults) == nil)
    }

    @Test func a401Or403OnSaveMarksTheKeyButKeepsItSaved() async throws {
        for status in [401, 403] {
            let key = "\(key)-\(status)"
            defer { CannedFishAudio.forget(key: key) }
            let suite = TestSuites.take()
            defer { TestSuites.giveBack(suite) }
            let defaults = try #require(UserDefaults(suiteName: suite))
            CannedFishAudio.serve(key: key) { _ in (status, Data()) }
            let (keys, ring) = store(defaults)
            try keys.save(key)
            await keys.keyChecked()
            #expect(keys.hasKey && keys.isRejected && !keys.isUsable)
            // The mark is the key's revision label, never the secret.
            let revision = try #require(ring.activeEntry(.fishAudio)?.revision)
            #expect(mark(defaults) == revision && mark(defaults)?.contains(key) == false)
        }
    }

    @Test func noAnswerOrAServerErrorOnSaveSaysNothing() async throws {
        for answer in [nil, 500, 503, 429] as [Int?] {
            let key = "\(key)-\(answer ?? 0)"
            defer { CannedFishAudio.forget(key: key) }
            let suite = TestSuites.take()
            defer { TestSuites.giveBack(suite) }
            let defaults = try #require(UserDefaults(suiteName: suite))
            CannedFishAudio.serve(key: key) { _ in answer.map { (status: $0, body: Data()) } }
            let (keys, _) = store(defaults)
            try keys.save(key)
            await keys.keyChecked()
            #expect(CannedFishAudio.asked(key: key).count == 1)
            #expect(keys.hasKey && !keys.isRejected && keys.isUsable && mark(defaults) == nil)
        }
    }

    @Test func theMarkFollowsTheKeysRevisionAndANewKeyClearsIt() async throws {
        let other = "\(key)-new"
        defer {
            CannedFishAudio.forget(key: key)
            CannedFishAudio.forget(key: other)
        }
        let suite = TestSuites.take()
        defer { TestSuites.giveBack(suite) }
        let defaults = try #require(UserDefaults(suiteName: suite))
        CannedFishAudio.serve(key: key) { _ in (401, Data()) }
        CannedFishAudio.serve(key: other) { _ in nil }
        let (keys, ring) = store(defaults)
        try keys.save(key)
        await keys.keyChecked()
        #expect(keys.isRejected)
        // Kept in the settings: a store made later on the same ring still sees it.
        let again = CompanionFishAudioKeyStore(ring: ring, defaults: defaults, catalog: FishAudioVoiceCatalog())
        #expect(again.isRejected && !again.isUsable)

        // A new key has a new revision, so the mark no longer applies and is dropped at once, before its own check.
        try keys.save(other)
        #expect(!keys.isRejected && keys.isUsable && !again.isRejected && mark(defaults) == nil)
        await keys.keyChecked()
        #expect(!keys.isRejected)

        // Marked again from speaking, then the key removed: the mark goes with it.
        keys.markRejected()
        #expect(mark(defaults) == ring.activeEntry(.fishAudio)?.revision && keys.isRejected)
        try keys.remove()
        #expect(!keys.isRejected && mark(defaults) == nil)
    }

    // MARK: Speaking and samples

    @Test func a401FromALineMarksTheKeyAndAServerErrorDoesNot() async throws {
        defer { CannedFishAudio.forget(key: key) }
        let suite = TestSuites.take()
        defer { TestSuites.giveBack(suite) }
        let defaults = try #require(UserDefaults(suiteName: suite))
        let (keys, _) = store(defaults, checks: false)
        try keys.save(key)

        CannedFishAudio.serve(key: key) { _ in (500, Data()) }
        #expect(await speak(line(keys)) == [.failed("Fish Audio refused the request (500).")])
        #expect(!keys.isRejected && keys.isUsable)

        CannedFishAudio.serve(key: key) { _ in (401, Data()) }
        #expect(await speak(line(keys)) == [.failed("Fish Audio refused the request (401).")])
        #expect(keys.isRejected && !keys.isUsable && keys.hasKey)
    }

    @Test func a401FromASampleMarksTheKey() async throws {
        defer { CannedFishAudio.forget(key: key) }
        let suite = TestSuites.take()
        defer { TestSuites.giveBack(suite) }
        let defaults = try #require(UserDefaults(suiteName: suite))
        let (keys, _) = store(defaults, checks: false)
        try keys.save(key)
        let notes = Notes()
        let renderer = RoutingVoicePreviewRenderer(
            fishKey: { [key] in key }, deepgramKey: { nil }, system: FakePreviewRenderer(), fishSession: session,
            keyRejected: { provider in
                notes.lines.append(provider.rawValue)
                if provider == .fishAudio { keys.markRejected() }
            })

        CannedFishAudio.serve(key: key) { _ in (502, Data()) }
        await #expect(throws: FishAudioError.rejected(status: 502)) { _ = try await renderer.renderPreview(text: "Hello", voiceID: voice) }
        #expect(!keys.isRejected && notes.lines.isEmpty)

        CannedFishAudio.serve(key: key) { _ in (403, Data()) }
        await #expect(throws: FishAudioError.rejected(status: 403)) { _ = try await renderer.renderPreview(text: "Hello", voiceID: voice) }
        #expect(keys.isRejected && notes.lines == [KeyRingProvider.fishAudio.rawValue])
    }

    @Test func onlyA401Or403FromAnyVoiceProviderCountsAsARefusedKey() {
        for status in [401, 403] {
            #expect(VoiceKeyRefusal.isRefusal(FishAudioError.rejected(status: status)))
            #expect(VoiceKeyRefusal.isRefusal(ElevenLabsError.rejected(status: status)))
            #expect(VoiceKeyRefusal.isRefusal(DeepgramError.rejected(status: status)))
        }
        for status in [400, 429, 500] {
            #expect(!VoiceKeyRefusal.isRefusal(FishAudioError.rejected(status: status)))
            #expect(!VoiceKeyRefusal.isRefusal(ElevenLabsError.rejected(status: status)))
            #expect(!VoiceKeyRefusal.isRefusal(DeepgramError.rejected(status: status)))
        }
        #expect(!VoiceKeyRefusal.isRefusal(FishAudioError.noVoice))
        #expect(!VoiceKeyRefusal.isRefusal(URLError(.notConnectedToInternet)))
    }

    /// The same mark on the other voice keys of the speaking routes.
    @Test func elevenLabsAndDeepgramKeysAreMarkedTheSameWay() throws {
        let suite = TestSuites.take()
        defer { TestSuites.giveBack(suite) }
        let defaults = try #require(UserDefaults(suiteName: suite))
        let ring = APIKeyRing(defaults: defaults, secrets: InMemoryKeyRingSecretStore())
        let eleven = CompanionElevenLabsKeyStore(ring: ring, defaults: defaults, catalog: ElevenLabsVoiceCatalog())
        let deepgram = CompanionDeepgramKeyStore(ring: ring, defaults: defaults)
        try eleven.save("eleven-key-one")
        try deepgram.save("deepgram-key-one")
        #expect(eleven.isUsable && deepgram.speaksUsable)
        eleven.markRejected()
        deepgram.markRejected()
        #expect(!eleven.isUsable && !deepgram.speaksUsable && deepgram.hasKey)
        try eleven.save("eleven-key-two")
        try deepgram.save("deepgram-key-two")
        #expect(eleven.isUsable && deepgram.speaksUsable)
    }

    // MARK: Telling the person

    @Test func theFirstLineThatFallsBackSaysSoOncePerLaunchAndLaterLinesSkipFish() async throws {
        defer { CannedFishAudio.forget(key: key) }
        let suite = TestSuites.take()
        defer { TestSuites.giveBack(suite) }
        let defaults = try #require(UserDefaults(suiteName: suite))
        let (keys, _) = store(defaults, checks: false)
        try keys.save(key)
        CannedFishAudio.serve(key: key) { _ in (401, Data()) }
        let notes = Notes(), mac = Speaker()
        let router = RoutingLineSynthesizer(
            routes: [
                .init(synthesizer: line(keys), usable: { keys.isUsable }, owns: { FishAudioAPI.isFishVoice($0) }, defaultVoice: FishAudioAPI.firstVoice,
                      name: "Fish Audio", rejected: { keys.isRejected }),
            ],
            system: mac, geminiFallback: GeminiVoiceFallback(), log: { _ in }, notice: { notes.lines.append($0) })

        // The first line meets the refusal, marks the key and is spoken by the Mac's voice, with the notice.
        #expect(await speak(router) == [.finished])
        #expect(keys.isRejected && spoken == 1 && mac.requests.count == 1)
        #expect(notes.lines == [Self.macVoiceNotice])

        // Later lines go straight on, with no request to Fish and no second notice.
        #expect(await speak(router) == [.finished])
        #expect(await speak(router) == [.finished])
        #expect(spoken == 1 && mac.requests.count == 3)
        #expect(notes.lines == [Self.macVoiceNotice])

        // The next launch, with another voice able to speak: told once again, naming no voice it cannot be sure of.
        let other = Speaker(), laterNotes = Notes()
        let next = RoutingLineSynthesizer(
            routes: [
                .init(synthesizer: line(keys), usable: { keys.isUsable }, owns: { FishAudioAPI.isFishVoice($0) }, defaultVoice: FishAudioAPI.firstVoice,
                      name: "Fish Audio", rejected: { keys.isRejected }),
                .init(synthesizer: other, usable: { true }, owns: { DeepgramAPI.isDeepgramVoice($0) }, defaultVoice: DeepgramAPI.defaultVoice, name: "Deepgram"),
            ],
            system: Speaker(), geminiFallback: GeminiVoiceFallback(), log: { _ in }, notice: { laterNotes.lines.append($0) })
        #expect(await speak(next) == [.finished])
        #expect(await speak(next) == [.finished])
        #expect(laterNotes.lines == [Self.otherVoiceNotice])
        #expect(other.requests.map(\.voiceIdentifier) == [DeepgramAPI.defaultVoice, DeepgramAPI.defaultVoice] && spoken == 1)
    }

    @Test func aLineThatFailsForAnotherReasonTellsNothing() async throws {
        defer { CannedFishAudio.forget(key: key) }
        let suite = TestSuites.take()
        defer { TestSuites.giveBack(suite) }
        let defaults = try #require(UserDefaults(suiteName: suite))
        let (keys, _) = store(defaults, checks: false)
        try keys.save(key)
        CannedFishAudio.serve(key: key) { _ in (500, Data()) }
        let notes = Notes()
        let router = RoutingLineSynthesizer(
            routes: [
                .init(synthesizer: line(keys), usable: { keys.isUsable }, owns: { FishAudioAPI.isFishVoice($0) }, defaultVoice: FishAudioAPI.firstVoice,
                      name: "Fish Audio", rejected: { keys.isRejected }),
            ],
            system: Speaker(), geminiFallback: GeminiVoiceFallback(), log: { _ in }, notice: { notes.lines.append($0) })
        #expect(await speak(router) == [.finished])
        #expect(notes.lines.isEmpty && !keys.isRejected)
    }
}
