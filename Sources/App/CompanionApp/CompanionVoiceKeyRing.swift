import DeepgramKit
import ElevenLabsKit
import FishAudioKit
import Foundation
import AppCore

/// What the voice key stores share: one provider's ring, its presence mark kept in step (Voice settings and the routes read it
/// without a Keychain prompt), and a call when the provider's last key goes, from whichever card removed it. Nothing here logs a key.
@MainActor final class VoiceKeyRingLink {
    let ring: APIKeyRing
    let provider: KeyRingProvider
    private let presenceKey: String
    private let defaults: UserDefaults
    private var hadKey: Bool
    nonisolated(unsafe) private var observer: NSObjectProtocol?
    var lostLastKey: () -> Void = {}

    init(ring: APIKeyRing, provider: KeyRingProvider, presenceKey: String, defaults: UserDefaults) {
        self.ring = ring
        self.provider = provider
        self.presenceKey = presenceKey
        self.defaults = defaults
        hadKey = ring.hasActiveKey(provider)
        mirror()
        let name = provider.rawValue
        observer = NotificationCenter.default.addObserver(forName: APIKeyRing.didChange, object: ring, queue: nil) { [weak self] note in
            guard note.userInfo?["provider"] as? String == name else { return }
            if Thread.isMainThread {
                MainActor.assumeIsolated { self?.ringChanged() }
            } else {
                DispatchQueue.main.async { MainActor.assumeIsolated { self?.ringChanged() } }
            }
        }
    }

    deinit {
        if let observer { NotificationCenter.default.removeObserver(observer) }
    }

    var hasKey: Bool { ring.hasActiveKey(provider) }

    /// The active key's secret, read once at first use.
    func key() -> String? {
        guard hasKey else { return nil }
        return (try? ring.secret(provider)) ?? nil
    }

    func add(_ raw: String, name: String? = nil) throws {
        try ring.add(raw, name: name, to: provider)
    }

    /// The key in use, as the single-key `remove()` did.
    func removeActive() throws {
        guard let id = ring.activeID(provider) else { return }
        try ring.remove(id: id, provider: provider)
    }

    // MARK: A key the provider refused

    /// Where the refusal mark is kept: the refused key's revision label, never the secret.
    static func refusalKey(_ provider: KeyRingProvider) -> String { "heyhelpii.voiceKeyRefused." + provider.rawValue }

    /// The active key's revision label. A new key has a new one, so a mark made for the old key no longer applies.
    var revision: String? { ring.activeEntry(provider).map { $0.revision ?? $0.id } }

    /// True while the provider has refused (401 or 403) the key in use.
    var isRefused: Bool {
        guard let revision else { return false }
        return defaults.string(forKey: Self.refusalKey(provider)) == revision
    }

    /// Marks the key with `revision`, the active one by default, as refused.
    func markRefused(revision: String? = nil) {
        guard let revision = revision ?? self.revision else { return }
        defaults.set(revision, forKey: Self.refusalKey(provider))
    }

    /// The provider accepted the key with `revision` after all.
    func clearRefused(revision: String) {
        if defaults.string(forKey: Self.refusalKey(provider)) == revision { defaults.removeObject(forKey: Self.refusalKey(provider)) }
    }

    private func ringChanged() {
        mirror()
        let has = hasKey
        if hadKey, !has { lostLastKey() }
        hadKey = has
    }

    /// Also drops a refusal mark left by a key that is no longer the one in use.
    private func mirror() {
        if hasKey { defaults.set(true, forKey: presenceKey) } else { defaults.removeObject(forKey: presenceKey) }
        let refusal = Self.refusalKey(provider)
        if let marked = defaults.string(forKey: refusal), marked != revision { defaults.removeObject(forKey: refusal) }
    }
}

/// A speech request the provider refused because of the key itself (401 or 403), as each voice kit reports it. Any other
/// failure (offline, a server error, no voice) says nothing about the key.
enum VoiceKeyRefusal {
    static func status(of error: Error) -> Int? {
        if case .rejected(let status)? = error as? FishAudioError { return status }
        if case .rejected(let status)? = error as? ElevenLabsError { return status }
        if case .rejected(let status)? = error as? DeepgramError { return status }
        return nil
    }

    static func isRefusal(_ error: Error) -> Bool { status(of: error).map(FishAudioKeyCheck.refusalStatuses.contains) ?? false }
}
