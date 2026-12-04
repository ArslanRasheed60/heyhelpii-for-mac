import HelpiiModel
import Foundation
import Security

/// The model key in use, read only when something is about to use it. Nothing reads the Keychain at launch or in tests.
/// `APIKey` redacts itself; never log the raw text. The keys themselves live on `ring`, one per provider.
public protocol APIKeyProviding: AnyObject, Sendable {
    /// The active key of the chosen model provider, with that provider. Reads its item at most once until it changes. Nil when none is saved.
    func currentKey() throws -> APIKey?
    /// Adds a key for the chosen model provider and makes it the one in use.
    func save(_ raw: String) throws
    /// Removes the model provider's key.
    func delete() throws
    var ring: APIKeyRing { get }
}

/// One raw secret item, for a store that keeps a single key of its own. Separate so tests never reach the Keychain.
public protocol APIKeySecretStorage: Sendable {
    func read() throws -> String?
    func write(_ value: String) throws
    func remove() throws
}

public final class CachedAPIKeyProvider: APIKeyProviding, @unchecked Sendable {
    public let ring: APIKeyRing

    public init(ring: APIKeyRing) {
        self.ring = ring
    }

    /// The real Keychain items. Constructing this reads nothing.
    public static func live() -> CachedAPIKeyProvider {
        CachedAPIKeyProvider(ring: .live())
    }

    public func currentKey() throws -> APIKey? {
        try ring.currentLLMKey()
    }

    public func save(_ raw: String) throws {
        try ring.add(raw, to: KeyRingProvider(ring.llmProvider))
    }

    public func delete() throws {
        let provider = KeyRingProvider(ring.llmProvider)
        guard let id = ring.activeID(provider) else { return }
        try ring.remove(id: id, provider: provider)
    }
}

public struct KeychainStatusError: LocalizedError, Equatable {
    public var status: OSStatus

    public init(status: OSStatus) {
        self.status = status
    }

    public var errorDescription: String? { "Keychain error \(status)." }
}
