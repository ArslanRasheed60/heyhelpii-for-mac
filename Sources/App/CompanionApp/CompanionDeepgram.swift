import DeepgramKit
import DictationKit
import ElevenLabsKit
import FishAudioKit
import HostedVoicesKit
import Foundation
import AppCore
import VoiceKit

/// The secret stays in the Keychain, read once at first use. The presence mark lets Settings and the voice list check
/// for it without a Keychain prompt. Nothing here logs the key.
@MainActor public final class CompanionDeepgramKeyStore {
    public static let presenceKey = "heyhelpii.deepgramKey.saved"

    private let defaults: UserDefaults
    private let link: VoiceKeyRingLink

    /// Its active key is the one heard and listened with.
    public init(ring: APIKeyRing, defaults: UserDefaults) {
        self.defaults = defaults
        link = VoiceKeyRingLink(ring: ring, provider: .deepgram, presenceKey: Self.presenceKey, defaults: defaults)
        link.lostLastKey = { [weak self] in self?.lastKeyRemoved() }
    }

    public var hasKey: Bool { link.hasKey }

    /// The speaking voice follows the provider, so Settings shows the voice that is really heard.
    public func save(_ raw: String, name: String? = nil) throws {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return try remove() }
        try link.add(trimmed, name: name)
        adoptAsSpeakingProvider()
    }

    /// Picked on the voices card: a voice from another provider gives way to Deepgram's default.
    public func adoptAsSpeakingProvider() {
        guard hasKey else { return }
        let voice = defaults.string(forKey: VoiceDefaultsKey.selectedVoice)
        if !DeepgramAPI.isDeepgramVoice(voice), !FishAudioAPI.isFishVoice(voice), HostedVoices.provider(of: voice) == nil {
            defaults.set(DeepgramAPI.defaultVoice, forKey: VoiceDefaultsKey.selectedVoice)
        }
    }

    /// Removes the Deepgram key.
    public func remove() throws { try link.removeActive() }

    private func lastKeyRemoved() {
        if DeepgramAPI.isDeepgramVoice(defaults.string(forKey: VoiceDefaultsKey.selectedVoice)) {
            defaults.removeObject(forKey: VoiceDefaultsKey.selectedVoice)
        }
    }

    /// Nil without a key, so callers stay on Apple's speech.
    public func key() -> String? { link.key() }

    /// True while Deepgram refuses the key in use (a spoken line or a sample came back 401 or 403). Saving a new key
    /// clears it. Only speaking steps aside; listening keeps its own fallback.
    public var isRejected: Bool { link.isRefused }
    public func markRejected() { link.markRefused() }

    /// The revision label of the key in use, for a mark tied to that key. From labels: no Keychain read.
    public var keyRevision: String? { link.revision }

    /// What a check of the key with `revision` found: a refusal marks that key, any answer from the provider clears an
    /// older mark. A mark made for another key is left alone.
    public func recordCheck(refused: Bool, revision: String) {
        if refused { link.markRefused(revision: revision) } else { link.clearRefused(revision: revision) }
    }

    /// Speaks with a key Deepgram has not refused.
    public var speaksUsable: Bool { hasKey && !isRejected }
}

/// One press's ears on Deepgram. A failure reaches the press as a failed result, and the press's existing fallback re-recognizes the audio with Apple's.
@MainActor
final class DeepgramEars: SpeechEars {
    static let finalLimitSeconds = 2.8

    var onPartial: ((String) -> Void)?
    private let session: DeepgramListenSession
    private var result: EarsResult?
    private var waiter: CheckedContinuation<EarsResult, Never>?

    init(key: String, request: EarsRequest) {
        session = DeepgramListenSession(key: key, sampleRate: Int(VoiceAudioMath.sampleRate), language: request.language, keyterms: request.keyterms)
    }

    func start() throws {
        session.onText = { [weak self] in self?.onPartial?($0) }
        session.onEnded = { [weak self] ended in
            switch ended {
            case .success(let text): self?.complete(EarsResult(transcript: text))
            case .failure(let error):
                let detail = self?.session.failureDetail.flatMap { $0.isEmpty ? nil : $0 }
                self?.complete(EarsResult(transcript: "", failed: true, message: [error.localizedDescription, detail].compactMap { $0 }.joined(separator: " ")))
            }
        }
        session.start()
    }

    func append(pcm16 data: Data) { session.append(data) }

    func finish() async -> EarsResult {
        session.finish(limitSeconds: Self.finalLimitSeconds)
        if let result { return result }
        return await withCheckedContinuation { waiter = $0 }
    }

    func cancel() {
        session.cancel()
        complete(EarsResult(transcript: ""))
    }

    private func complete(_ value: EarsResult) {
        guard result == nil else { return }
        result = value
        waiter?.resume(returning: value)
        waiter = nil
    }
}

/// A line through `/v1/speak`. A failure goes to the mouth's existing `speak` fallback, Apple's voice.
@MainActor
final class DeepgramLineSynthesizer: LineSynthesizer {
    private let key: () -> String?
    /// Deepgram refused the key (401 or 403). Called before the line fails.
    private let rejected: () -> Void
    private var task: Task<Void, Never>?

    init(key: @escaping () -> String?, rejected: @escaping () -> Void = {}) {
        self.key = key
        self.rejected = rejected
    }

    func synthesize(_ request: LineSynthesisRequest, events: @escaping @MainActor (LineSynthesisEvent) -> Void) {
        task?.cancel()
        guard let key = key() else { return events(.failed("no Deepgram key")) }
        task = Task { @MainActor [rejected] in
            do {
                try await DeepgramSpeak.stream(text: request.text, voice: request.voiceIdentifier, key: key) { data in
                    guard !Task.isCancelled else { return }
                    await MainActor.run { events(.audio(data)) }
                }
                if !Task.isCancelled { events(.finished) }
            } catch {
                guard !Task.isCancelled else { return }
                if VoiceKeyRefusal.isRefusal(error) { rejected() }
                events(.failed(error.localizedDescription))
            }
        }
    }

    func stop() {
        task?.cancel()
        task = nil
    }
}

/// The selected voice picks the provider, checked per line, so choosing a voice or saving a key takes effect at once. A voice whose provider has no
/// usable key, or a line that fails before any audio, moves down the order Gemini, OpenAI, Fish, Deepgram, each on its own default voice. The Mac's
/// voice is only the last resort when no speech key works; it is no longer offered in Settings. The listener hears nothing of a line that moved
/// down; the local log says which provider failed and why.
@MainActor
final class RoutingLineSynthesizer: LineSynthesizer {
    struct Route {
        var synthesizer: any LineSynthesizer
        var usable: () -> Bool
        var owns: (String?) -> Bool
        var defaultVoice: String
        /// Nil for Fish and Deepgram.
        var hosted: HostedVoice.Provider? = nil
        /// The provider's name in the local log and in the notice about a refused key.
        var name = "Speech provider"
        /// True while the provider refuses the saved key. Such a route is not usable, and a line in its voice falls
        /// back with a notice (once per launch).
        var rejected: () -> Bool = { false }
    }

    /// The notice for a line in the chosen voice that fell back because its provider refused the key.
    static func keyRejectedNotice(provider: String, toMacVoice: Bool) -> String {
        "\(provider) didn't accept your key, so " + (toMacVoice ? "I'm using your Mac's voice" : "another voice is speaking")
            + ". Paste a working key in Settings > API Keys."
    }

    /// The log line for a line that failed before any sound. The reason is the provider's status or the connection's
    /// error; it never carries the key or the spoken text.
    static func lineFailedLine(provider: String, reason: String) -> String {
        "\(provider) line failed before any sound (\(reason)); the next voice in line speaks it"
    }

    private let routes: [Route]
    private let system: any LineSynthesizer
    private let geminiFallback: GeminiVoiceFallback
    private let log: (String) -> Void
    /// Shows a notice to the person (the app's notice path).
    private let notice: @MainActor (String) -> Void
    /// Providers whose refused key was already told this launch.
    private var toldRejected: Set<String> = []
    private var running: [any LineSynthesizer] = []

    init(
        routes: [Route], system: any LineSynthesizer, geminiFallback: GeminiVoiceFallback = .shared, log: @escaping (String) -> Void = { LocalNoTelemetry.voice.log($0) },
        notice: @escaping @MainActor (String) -> Void = { _ in }
    ) {
        self.routes = routes
        self.system = system
        self.geminiFallback = geminiFallback
        self.log = log
        self.notice = notice
    }

    func synthesize(_ request: LineSynthesisRequest, events: @escaping @MainActor (LineSynthesisEvent) -> Void) {
        let usable = routes.filter { $0.usable() }
        var request = request
        // The chosen voice's provider refused its key earlier: the line goes straight on, and the person is told.
        if let chosen = routes.first(where: { $0.owns(request.voiceIdentifier) }), chosen.rejected() {
            tellRejected(chosen, toMacVoice: usable.isEmpty)
        }
        var first = usable.firstIndex { $0.owns(request.voiceIdentifier) }
        // Within 10 minutes of a Gemini failure, a Gemini voice speaks with its OpenAI stand-in.
        if HostedVoices.provider(of: request.voiceIdentifier) == .gemini, geminiFallback.isActive(),
           let openAI = usable.firstIndex(where: { $0.hosted == .openAI }) {
            log(GeminiVoiceFallback.unavailableLog)
            request.voiceIdentifier = HostedVoices.openAISubstitute(for: request.voiceIdentifier)
            first = openAI
        }
        var order = usable.enumerated().filter { $0.offset != first }.map(\.element)
        if let first { order.insert(usable[first], at: 0) }
        attempt(order[...], request: request, isChosenVoice: first != nil, events: events)
    }

    private func attempt(_ order: ArraySlice<Route>, request: LineSynthesisRequest, isChosenVoice: Bool, events: @escaping @MainActor (LineSynthesisEvent) -> Void) {
        guard let route = order.first else {
            running = [system]
            return system.synthesize(request, events: events)
        }
        var line = request
        if !isChosenVoice {
            // A Gemini voice handed to OpenAI keeps its gender; any other stand-in speaks its default voice.
            let geminiChosen = HostedVoices.provider(of: request.voiceIdentifier) == .gemini
            line.voiceIdentifier = route.hosted == .openAI && geminiChosen ? HostedVoices.openAISubstitute(for: request.voiceIdentifier) : route.defaultVoice
        }
        running = [route.synthesizer]
        var heard = false
        route.synthesizer.synthesize(line) { [weak self] event in
            guard let self else { return }
            switch event {
            case .failed(let reason) where !heard:
                // A Gemini line that fails before any sound sends the next 10 minutes to OpenAI. Any other provider's
                // is only written down, so a line spoken by a stand-in leaves a trace of who refused it.
                if route.hosted == .gemini {
                    self.log(GeminiVoiceFallback.lineFailedLine(reason))
                    self.geminiFallback.noteLineFailedBeforeSound()
                } else {
                    self.log(Self.lineFailedLine(provider: route.name, reason: reason))
                }
                if isChosenVoice, route.rejected() { self.tellRejected(route, toMacVoice: order.count == 1) }
                self.attempt(order.dropFirst(), request: request, isChosenVoice: false, events: events)
            case .audio:
                heard = true
                events(event)
            default:
                events(event)
            }
        }
    }

    /// Once per provider per launch.
    private func tellRejected(_ route: Route, toMacVoice: Bool) {
        guard toldRejected.insert(route.name).inserted else { return }
        notice(Self.keyRejectedNotice(provider: route.name, toMacVoice: toMacVoice))
    }

    func stop() {
        for route in routes { route.synthesizer.stop() }
        system.stop()
        running = []
    }
}

/// Previews for the Deepgram rows, rendered only when one is asked for. System rows keep the system renderer.
@MainActor
final class RoutingVoicePreviewRenderer: VoicePreviewRendering {
    private let fishKey: () -> String?
    private let deepgramKey: () -> String?
    private let geminiKey: () -> String?
    private let openAIKey: () -> String?
    private let system: any VoicePreviewRendering
    /// Fish's speech model in use, and a library voice's own published sample (a preview that spends nothing).
    private let fishModel: () -> String
    private let fishSample: (String) -> URL?
    /// ElevenLabs' key and model, for a voice with no published sample.
    private let elevenKey: () -> String?
    private let elevenModel: () -> String
    /// Where a Fish voice's sample is fetched and, without one, spoken.
    private let fishSession: URLSession
    /// A sample spoken through a Fish Audio, ElevenLabs or Deepgram key came back 401 or 403.
    private let keyRejected: (KeyRingProvider) -> Void

    init(fishKey: @escaping () -> String?, deepgramKey: @escaping () -> String?, geminiKey: @escaping () -> String? = { nil }, openAIKey: @escaping () -> String? = { nil },
         system: any VoicePreviewRendering, fishModel: @escaping () -> String = { FishAudioAPI.model }, fishSample: @escaping (String) -> URL? = { _ in nil },
         elevenKey: @escaping () -> String? = { nil }, elevenModel: @escaping () -> String = { ElevenLabsAPI.defaultModel }, fishSession: URLSession = .shared,
         keyRejected: @escaping (KeyRingProvider) -> Void = { _ in }) {
        self.keyRejected = keyRejected
        self.elevenKey = elevenKey
        self.elevenModel = elevenModel
        self.fishSession = fishSession
        self.fishModel = fishModel
        self.fishSample = fishSample
        self.fishKey = fishKey
        self.deepgramKey = deepgramKey
        self.geminiKey = geminiKey
        self.openAIKey = openAIKey
        self.system = system
    }

    func renderPreview(text: String, voiceID: String) async throws -> Data {
        if let hosted = HostedVoices.voice(id: voiceID) {
            var pcm = Data()
            switch hosted.provider {
            case .gemini:
                guard let key = geminiKey() else { throw VoicePreviewError.notMade }
                try await HostedSpeech.streamGemini(text: hosted.sampleLine, voice: voiceID, key: key) { pcm.append($0) }
            case .openAI:
                guard let key = openAIKey() else { throw VoicePreviewError.notMade }
                try await HostedSpeech.streamOpenAI(text: hosted.sampleLine, voice: voiceID, key: key) { pcm.append($0) }
            }
            return VoiceWAV.file(pcm16: pcm)
        }
        if FishAudioAPI.isFishVoice(voiceID) {
            // A library voice's own sample is free; only a voice without one spends the key.
            if let sample = fishSample(voiceID), let (data, response) = try? await fishSession.data(from: sample),
               (response as? HTTPURLResponse)?.statusCode == 200, let wav = VoiceSampleWAV.wav(from: data) {
                return wav
            }
            let model = fishModel()
            guard let key = fishKey() else { throw VoicePreviewError.notMade }
            var pcm = Data()
            try await marking(.fishAudio) {
                try await FishAudioSpeak.stream(text: text, voice: voiceID, key: key, model: model, session: fishSession) { pcm.append($0) }
            }
            return VoiceWAV.file(pcm16: pcm)
        }
        if ElevenLabsAPI.isElevenLabsVoice(voiceID) {
            // ElevenLabs' own recording of the voice is free; only a voice without one spends the key.
            if let sample = ElevenLabsVoiceCatalog.shared.voice(id: voiceID)?.previewURL, let (data, response) = try? await URLSession.shared.data(from: sample),
               (response as? HTTPURLResponse)?.statusCode == 200, let wav = VoiceSampleWAV.wav(from: data) {
                return wav
            }
            guard let key = elevenKey(), let voice = ElevenLabsAPI.serviceID(voice: voiceID) else { throw VoicePreviewError.notMade }
            var pcm = Data()
            let model = elevenModel()
            try await marking(.elevenLabs) {
                try await ElevenLabsSpeak.stream(text: text, serviceVoiceID: voice, key: key, model: model) { pcm.append($0) }
            }
            return VoiceWAV.file(pcm16: pcm)
        }
        guard DeepgramAPI.isDeepgramVoice(voiceID) else { return try await system.renderPreview(text: text, voiceID: voiceID) }
        // Deepgram's own published sample is free. Only a voice without one spends the key.
        if let sample = DeepgramVoiceCatalog.shared.voice(id: voiceID)?.sampleURL {
            return try await URLSession.shared.data(from: sample).0
        }
        guard let key = deepgramKey() else { throw VoicePreviewError.notMade }
        var pcm = Data()
        try await marking(.deepgram) {
            try await DeepgramSpeak.stream(text: text, voice: voiceID, key: key) { pcm.append($0) }
        }
        return VoiceWAV.file(pcm16: pcm)
    }

    /// A refusal of the key marks it before the failure goes on to the Voice page.
    private func marking(_ provider: KeyRingProvider, _ speak: () async throws -> Void) async throws {
        do { try await speak() } catch {
            if VoiceKeyRefusal.isRefusal(error) { keyRejected(provider) }
            throw error
        }
    }
}

/// Dictation on Deepgram. An error goes to the controller's existing batch recovery, Apple's recognizer.
@MainActor
final class DeepgramDictationTranscriber: DictationStreamingTranscriber {
    let providerName = "deepgram"
    private let session: DeepgramListenSession
    private var events: DictationTranscriberEvents?
    private var audioBytes = 0

    init(key: String, languageCode: String, knownTerms: [String]) {
        let language = languageCode == DictationLanguageCatalog.autoCode ? nil : languageCode
        session = DeepgramListenSession(key: key, sampleRate: DictationAudioFrame.sampleRate, language: language, keyterms: knownTerms)
    }

    var partialTranscript: String { session.text }

    func start(events: DictationTranscriberEvents) {
        self.events = events
        session.onEnded = { [weak self] ended in
            guard let self else { return }
            switch ended {
            case .success(let text):
                let seconds = Double(self.audioBytes) / 2 / Double(DictationAudioFrame.sampleRate)
                self.events?.onResult(DictationStreamedTranscript(transcript: text, audioSeconds: seconds, usedWarmConnection: false))
            case .failure(let error):
                self.events?.onError(error)
            }
        }
        session.start()
    }

    /// No warm connection: an idle socket would run on the person's bill.
    func attach(events: DictationTranscriberEvents) -> Bool { false }
    func prewarm() {}

    func append(_ frame: DictationAudioFrame) {
        audioBytes += frame.pcm16.count
        session.append(frame.pcm16)
    }

    func finish() { session.finish(limitSeconds: DeepgramEars.finalLimitSeconds) }
    func shutdown() { session.cancel() }
}

@MainActor
final class RoutingDictationTranscriberFactory: DictationTranscriberFactory {
    private let key: () -> String?
    private let system: any DictationTranscriberFactory

    init(key: @escaping () -> String?, system: any DictationTranscriberFactory) {
        self.key = key
        self.system = system
    }

    func makeTranscriber(languageCode: String, knownTerms: [String]) -> any DictationStreamingTranscriber {
        guard let key = key() else { return system.makeTranscriber(languageCode: languageCode, knownTerms: knownTerms) }
        return DeepgramDictationTranscriber(key: key, languageCode: languageCode, knownTerms: knownTerms)
    }
}
