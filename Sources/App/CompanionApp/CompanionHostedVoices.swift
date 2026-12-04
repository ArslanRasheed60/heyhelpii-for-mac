import Foundation
import HostedVoicesKit
import AppCore
import VoiceKit

/// Same shape as the Fish and Deepgram stores: the secret stays in the Keychain, read once at first use, and a presence
/// mark lets Settings check without a Keychain prompt. Nothing here logs a key.
@MainActor public final class CompanionHostedVoiceKeyStore {
    public static let geminiPresenceKey = "heyhelpii.geminiVoiceKey.saved"
    public static let openAIPresenceKey = "heyhelpii.openAIVoiceKey.saved"

    public let provider: HostedVoice.Provider
    private let defaults: UserDefaults
    private let link: VoiceKeyRingLink

    public init(provider: HostedVoice.Provider, ring: APIKeyRing, defaults: UserDefaults) {
        self.provider = provider
        self.defaults = defaults
        link = VoiceKeyRingLink(ring: ring, provider: Self.ringProvider(provider), presenceKey: Self.presenceKey(provider), defaults: defaults)
        link.lostLastKey = { [weak self] in self?.lastKeyRemoved() }
    }

    public static func presenceKey(_ provider: HostedVoice.Provider) -> String {
        provider == .gemini ? geminiPresenceKey : openAIPresenceKey
    }

    public static func ringProvider(_ provider: HostedVoice.Provider) -> KeyRingProvider {
        provider == .gemini ? .gemini : .openai
    }

    private var defaultVoice: String { provider == .gemini ? HostedVoices.defaultGemini : HostedVoices.defaultOpenAI }

    public var hasKey: Bool { link.hasKey }

    /// Saving a key starts on its default voice, the reason to save one.
    public func save(_ raw: String, name: String? = nil) throws {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return try remove() }
        try link.add(trimmed, name: name)
        adoptAsSpeakingProvider()
    }

    /// Picked on the voices card, or a key saved there: a voice from another provider gives way to this one's default.
    public func adoptAsSpeakingProvider() {
        guard hasKey, HostedVoices.provider(of: defaults.string(forKey: VoiceDefaultsKey.selectedVoice)) != provider else { return }
        defaults.set(defaultVoice, forKey: VoiceDefaultsKey.selectedVoice)
    }

    /// Removes the provider's one key.
    public func remove() throws { try link.removeActive() }

    /// Its voice was chosen: the choice goes back to whatever speaking provider is left.
    private func lastKeyRemoved() {
        if HostedVoices.provider(of: defaults.string(forKey: VoiceDefaultsKey.selectedVoice)) == provider {
            defaults.removeObject(forKey: VoiceDefaultsKey.selectedVoice)
        }
    }

    public func key() -> String? { link.key() }

    /// The revision label of the key in use. From labels: no Keychain read. This key is shared with the model card,
    /// so a check never marks it refused.
    public var keyRevision: String? { link.revision }
}

/// A line through Gemini or OpenAI speech. A failure goes to `RoutingLineSynthesizer`.
@MainActor
final class HostedVoiceLineSynthesizer: LineSynthesizer {
    private let provider: HostedVoice.Provider
    private let key: () -> String?
    private var task: Task<Void, Never>?

    init(provider: HostedVoice.Provider, key: @escaping () -> String?) {
        self.provider = provider
        self.key = key
    }

    func synthesize(_ request: LineSynthesisRequest, events: @escaping @MainActor (LineSynthesisEvent) -> Void) {
        task?.cancel()
        guard let key = key() else { return events(.failed("no \(provider.rawValue) key")) }
        let provider = provider
        let voice = request.voiceIdentifier ?? (provider == .gemini ? HostedVoices.defaultGemini : HostedVoices.defaultOpenAI)
        task = Task { @MainActor in
            do {
                let send: (Data) async -> Void = { data in
                    guard !Task.isCancelled else { return }
                    await MainActor.run { events(.audio(data)) }
                }
                switch provider {
                case .gemini:
                    // The line's language from the picked ones; a code Gemini refuses is dropped and the line tried
                    // again.
                    let code = HostedSpeech.lineLanguageCode(text: request.text, languages: request.languages)
                    do {
                        try await HostedSpeech.streamGemini(text: request.text, voice: voice, key: key, languageCode: code, chunk: send)
                    } catch HostedVoiceError.rejected(_, let status) where code != nil && status == 400 {
                        try await HostedSpeech.streamGemini(text: request.text, voice: voice, key: key, chunk: send)
                    }
                case .openAI: try await HostedSpeech.streamOpenAI(text: request.text, voice: voice, key: key, speed: request.serviceSpeed, chunk: send)
                }
                if !Task.isCancelled { events(.finished) }
            } catch {
                if !Task.isCancelled { events(.failed(error.localizedDescription)) }
            }
        }
    }

    func stop() {
        task?.cancel()
        task = nil
    }
}
