import ElevenLabsKit
import Foundation
import AppCore
import VoiceKit

/// The person's ElevenLabs key, in the same shape as the Fish Audio store: the secret stays in the Keychain, read once
/// at first use, and the presence mark lets Settings check for it without a Keychain prompt. Nothing here logs the key.
@MainActor public final class CompanionElevenLabsKeyStore {
    public static let presenceKey = "heyhelpii.elevenLabsKey.saved"

    private let defaults: UserDefaults
    private let link: VoiceKeyRingLink
    private let catalog: ElevenLabsVoiceCatalog

    public init(ring: APIKeyRing, defaults: UserDefaults, catalog: ElevenLabsVoiceCatalog = .shared) {
        self.defaults = defaults
        self.catalog = catalog
        link = VoiceKeyRingLink(ring: ring, provider: .elevenLabs, presenceKey: Self.presenceKey, defaults: defaults)
        link.lostLastKey = { [weak self] in self?.lastKeyRemoved() }
    }

    public var hasKey: Bool { link.hasKey }

    /// Saving a key starts on an ElevenLabs voice, the reason to save one.
    public func save(_ raw: String, name: String? = nil) throws {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return try remove() }
        try link.add(trimmed, name: name)
        adoptAsSpeakingProvider()
    }

    /// Picked on the voices card, or a key saved: a voice from another provider gives way to the account's first voice.
    public func adoptAsSpeakingProvider() {
        guard hasKey, !ElevenLabsAPI.isElevenLabsVoice(defaults.string(forKey: VoiceDefaultsKey.selectedVoice)) else { return }
        defaults.set(catalog.voices.first?.id ?? ElevenLabsAPI.firstVoice, forKey: VoiceDefaultsKey.selectedVoice)
    }

    public func remove() throws { try link.removeActive() }

    /// Its voice was chosen: the choice goes back to whatever speaking provider is left, and the lists belong to no account now.
    private func lastKeyRemoved() {
        catalog.clear()
        if ElevenLabsAPI.isElevenLabsVoice(defaults.string(forKey: VoiceDefaultsKey.selectedVoice)) {
            defaults.removeObject(forKey: VoiceDefaultsKey.selectedVoice)
        }
    }

    /// Nil without a key.
    public func key() -> String? { link.key() }

    /// True while ElevenLabs refuses the key in use (a line or a sample came back 401 or 403). Saving a new key clears it.
    public var isRejected: Bool { link.isRefused }
    public func markRejected() { link.markRefused() }

    /// The revision label of the key in use, for a mark tied to that key. From labels: no Keychain read.
    public var keyRevision: String? { link.revision }

    /// What a check of the key with `revision` found: a refusal marks that key, any answer from the provider clears an
    /// older mark. A mark made for another key is left alone.
    public func recordCheck(refused: Bool, revision: String) {
        if refused { link.markRefused(revision: revision) } else { link.clearRefused(revision: revision) }
    }

    /// With a key ElevenLabs has not refused.
    public var isUsable: Bool { hasKey && !isRejected }

    /// The speech model in use.
    public var model: String { ElevenLabsAPI.chosenModel(defaults: defaults) }
}

/// A line through ElevenLabs' streaming speech. A failure goes to `RoutingLineSynthesizer`.
@MainActor
final class ElevenLabsLineSynthesizer: LineSynthesizer {
    private let key: () -> String?
    private let model: () -> String
    private let catalog: ElevenLabsVoiceCatalog
    /// ElevenLabs refused the key (401 or 403). Called before the line fails.
    private let rejected: () -> Void
    private var task: Task<Void, Never>?

    init(
        key: @escaping () -> String?, model: @escaping () -> String = { ElevenLabsAPI.defaultModel }, catalog: ElevenLabsVoiceCatalog = .shared,
        rejected: @escaping () -> Void = {}
    ) {
        self.key = key
        self.model = model
        self.catalog = catalog
        self.rejected = rejected
    }

    func synthesize(_ request: LineSynthesisRequest, events: @escaping @MainActor (LineSynthesisEvent) -> Void) {
        task?.cancel()
        guard let key = key() else { return events(.failed("no ElevenLabs key")) }
        let model = model()
        task = Task { @MainActor [catalog, rejected] in
            do {
                // "The first voice on the account" is looked up once, when no voice was picked yet.
                var voice = ElevenLabsAPI.serviceID(voice: request.voiceIdentifier)
                if voice == nil {
                    if catalog.voices.isEmpty { await catalog.refresh(key: key, force: true) }
                    voice = ElevenLabsAPI.serviceID(voice: catalog.voices.first?.id)
                }
                guard let voice else { throw ElevenLabsError.noVoice }
                try await ElevenLabsSpeak.stream(text: request.text, serviceVoiceID: voice, key: key, model: model) { data in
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
