import DeepgramKit
import FishAudioKit
import Foundation
import AppCore
import VoiceKit

/// Nothing here logs the key.
@MainActor public final class CompanionFishAudioKeyStore {
    public static let presenceKey = "heyhelpii.fishAudioKey.saved"

    private let defaults: UserDefaults
    private let link: VoiceKeyRingLink
    private let catalog: FishAudioVoiceCatalog
    /// Where a saved key is checked. Nil checks nothing: the app passes the real one, and a test its stand-in.
    private let checkSession: URLSession?
    private let log: (String) -> Void
    private var check: Task<Void, Never>?

    /// The active key speaks. The chosen voice is settled here each time the loaded list is replaced. Without a
    /// catalog of its own, the store works on the app's shared one.
    public init(
        ring: APIKeyRing, defaults: UserDefaults, catalog: FishAudioVoiceCatalog? = nil, checkSession: URLSession? = nil,
        log: @escaping (String) -> Void = { LocalNoTelemetry.voice.log($0) }
    ) {
        let catalog = catalog ?? .shared
        self.defaults = defaults
        self.catalog = catalog
        self.checkSession = checkSession
        self.log = log
        link = VoiceKeyRingLink(ring: ring, provider: .fishAudio, presenceKey: Self.presenceKey, defaults: defaults)
        link.lostLastKey = { [weak self] in self?.lastKeyRemoved() }
        catalog.listReplaced = { [weak self] previous in self?.settleChosenVoice(previous: previous) }
    }

    public var hasKey: Bool { link.hasKey }

    /// Saving a key starts on a Fish voice, the reason to save one. Choosing a Deepgram voice in Settings switches back.
    public func save(_ raw: String, name: String? = nil) throws {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return try remove() }
        try link.add(trimmed, name: name)
        checkSavedKey(trimmed)
        adoptAsSpeakingProvider()
    }

    /// Asks Fish whether it accepts the key just saved. A refusal marks the key; no answer says nothing, and the key
    /// stays saved either way.
    private func checkSavedKey(_ key: String) {
        check?.cancel()
        guard let session = checkSession, let revision = link.revision else { return }
        check = Task { @MainActor [link, log] in
            let status = try? await (session.data(for: FishAudioAPI.keyCheckRequest(key: key)).1 as? HTTPURLResponse)?.statusCode
            guard !Task.isCancelled else { return }
            switch FishAudioKeyCheck(status: status) {
            case .rejected:
                link.markRefused(revision: revision)
                log("Fish Audio refused the saved key (\(status ?? 0)); its voices stay off until a working key is saved")
            case .accepted: link.clearRefused(revision: revision)
            case .unknown: break
            }
        }
    }

    /// Waits for the check a save started, if one is under way.
    public func keyChecked() async { await check?.value }

    /// True while Fish refuses the key in use: the save's check or a line or sample that came back 401 or 403. Saving
    /// a new key clears it.
    public var isRejected: Bool { link.isRefused }

    /// A line or a sample came back 401 or 403.
    public func markRejected() { link.markRefused() }

    /// The revision label of the key in use, for a mark tied to that key. From labels: no Keychain read.
    public var keyRevision: String? { link.revision }

    /// What a check of the key with `revision` found: a refusal marks that key, any answer from the provider clears an
    /// older mark. A mark made for another key is left alone.
    public func recordCheck(refused: Bool, revision: String) {
        if refused { link.markRefused(revision: revision) } else { link.clearRefused(revision: revision) }
    }

    /// Picked on the voices card, or a key saved: a voice from another provider gives way to the first loaded voice,
    /// or the first one the person kept, or "the first voice on the loaded list" while nothing is loaded yet.
    public func adoptAsSpeakingProvider() {
        guard hasKey, !FishAudioAPI.isFishVoice(defaults.string(forKey: VoiceDefaultsKey.selectedVoice)) else { return }
        defaults.set(catalog.voices.first?.id ?? savedVoices.voices.first?.id ?? FishAudioAPI.firstVoice, forKey: VoiceDefaultsKey.selectedVoice)
    }

    /// The loaded list was replaced; `previous` is the list as it was. A chosen voice that dropped off the list is
    /// kept among the person's own, so it keeps speaking and stays listed. A chosen voice that is on neither list
    /// (nothing was loaded when it was chosen, or it is no longer offered) gives way to the first loaded voice. A voice
    /// the app does not offer at all (`FishAudioAPI.isBlocked`) is never on either list, so it always gives way.
    func settleChosenVoice(previous: [FishAudioVoice]) {
        guard let chosen = defaults.string(forKey: VoiceDefaultsKey.selectedVoice), FishAudioAPI.isFishVoice(chosen) else { return }
        let loaded = catalog.voices
        guard !loaded.contains(where: { $0.id == chosen }) else { return }
        if let dropped = previous.first(where: { $0.id == chosen }) { savedVoices.add(dropped) }
        if savedVoices.voice(id: chosen) == nil, let first = loaded.first { defaults.set(first.id, forKey: VoiceDefaultsKey.selectedVoice) }
    }

    /// Removes the Fish Audio key.
    public func remove() throws { try link.removeActive() }

    /// The loaded list goes with the key. A Fish voice that was chosen gives way to whatever speaking provider is left.
    private func lastKeyRemoved() {
        catalog.clear()
        guard FishAudioAPI.isFishVoice(defaults.string(forKey: VoiceDefaultsKey.selectedVoice)) else { return }
        if defaults.bool(forKey: CompanionDeepgramKeyStore.presenceKey) {
            defaults.set(DeepgramAPI.defaultVoice, forKey: VoiceDefaultsKey.selectedVoice)
        } else {
            defaults.removeObject(forKey: VoiceDefaultsKey.selectedVoice)
        }
    }

    /// Nil without a key.
    public func key() -> String? { link.key() }

    /// With a key Fish has not refused. The free model has no end date; a line Fish refuses goes to the next provider,
    /// and the local log names the refusal (`RoutingLineSynthesizer`).
    public var isUsable: Bool { hasKey && !isRejected }

    /// The speech model in use; the free one unless a paid one was picked on the voices card.
    public var model: String { FishAudioAPI.chosenModel(defaults: defaults) }

    /// The voices the person added from Fish's library.
    public private(set) lazy var savedVoices = FishAudioSavedVoices(defaults: defaults)

    /// Fish's own recording of a loaded or kept voice, when it has one: a sample that spends nothing.
    public func sampleURL(voice id: String) -> URL? {
        catalog.voice(id: id)?.sampleURL ?? savedVoices.voice(id: id)?.sampleURL
    }
}

/// A line through `/v1/tts`. A failure goes to `RoutingLineSynthesizer`.
@MainActor
final class FishAudioLineSynthesizer: LineSynthesizer {
    private let key: () -> String?
    private let model: () -> String
    private let catalog: FishAudioVoiceCatalog
    private let kept: () -> [FishAudioVoice]
    private let language: () -> String?
    private let session: URLSession
    /// Fish refused the key (401 or 403). Called before the line fails, so the router sees the key marked.
    private let rejected: () -> Void
    private var task: Task<Void, Never>?
    /// The list asked for while a line spoke. Set once, so the list is asked for this way at most once per launch.
    private(set) var listLoad: Task<Void, Never>?

    /// `kept` is the person's own voices, `language` their two-letter language code for a list loaded here. Without a
    /// catalog of its own, the synthesizer reads the app's shared one.
    init(
        key: @escaping () -> String?, model: @escaping () -> String = { FishAudioAPI.model }, catalog: FishAudioVoiceCatalog? = nil,
        kept: @escaping () -> [FishAudioVoice] = { [] }, language: @escaping () -> String? = { FishAudioVoiceLoading.languageCode(preferred: Locale.preferredLanguages) },
        session: URLSession = .shared, rejected: @escaping () -> Void = {}
    ) {
        self.key = key
        self.model = model
        self.catalog = catalog ?? .shared
        self.kept = kept
        self.language = language
        self.session = session
        self.rejected = rejected
    }

    func synthesize(_ request: LineSynthesisRequest, events: @escaping @MainActor (LineSynthesisEvent) -> Void) {
        task?.cancel()
        guard let key = key() else { return events(.failed("no Fish Audio key")) }
        let model = model()
        loadListForUnlistedVoice(request.voiceIdentifier, key: key)
        task = Task { @MainActor [catalog, kept, language, session, rejected] in
            do {
                // A library voice speaks as it is. Anything else, a voice the app does not offer included, means the
                // first loaded voice; with none loaded the list is asked for once, and a voice the person kept speaks
                // if that brings nothing.
                var voice = request.voiceIdentifier
                if FishAudioAPI.referenceID(voice: voice) == nil {
                    if catalog.voices.isEmpty { await catalog.refresh(key: key, force: true, language: language(), session: session) }
                    voice = catalog.voices.first?.id ?? kept().first?.id
                }
                // Without a voice the line fails here, so the next provider speaks it.
                guard FishAudioAPI.referenceID(voice: voice) != nil else { throw FishAudioError.noVoice }
                try await FishAudioSpeak.stream(text: request.text, voice: voice, key: key, model: model, session: session) { data in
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

    /// A library voice that is neither loaded nor kept is one the app no longer offers, or one chosen before any list
    /// had loaded. The line still speaks with it, unless the app does not offer it at all: then the first loaded voice
    /// speaks the line. The list is asked for meanwhile, without waiting for it, so the key store settles the chosen
    /// voice against it and the next line speaks with a voice that is listed. The key is the one already in hand for
    /// the line.
    private func loadListForUnlistedVoice(_ voice: String?, key: String) {
        guard listLoad == nil, let voice, FishAudioAPI.isFishVoice(voice), FishAudioAPI.libraryID(voice) != nil, catalog.voice(id: voice) == nil,
              !kept().contains(where: { $0.id == voice })
        else { return }
        listLoad = Task { @MainActor [catalog, language, session] in
            _ = await catalog.refresh(key: key, language: language(), session: session)
        }
    }

    func stop() {
        task?.cancel()
        task = nil
    }
}
