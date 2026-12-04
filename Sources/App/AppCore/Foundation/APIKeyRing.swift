import HelpiiModel
import Foundation
import Security

/// A service the person brings their own keys for. OpenAI and Gemini keys serve both the model and the voices: one ring each.
public enum KeyRingProvider: String, CaseIterable, Codable, Sendable {
    case anthropic, openai, gemini, fishAudio, deepgram
    /// The custom endpoint's optional key.
    case custom
    /// The person's ElevenLabs key, for its voices.
    case elevenLabs

    /// The voices card's providers, in the Voice page's section order.
    public static let voiceProviders: [KeyRingProvider] = [.gemini, .openai, .fishAudio, .deepgram, .elevenLabs]

    public init(_ provider: LLMProvider) {
        switch provider {
        case .anthropic: self = .anthropic
        case .openai: self = .openai
        case .gemini: self = .gemini
        case .custom: self = .custom
        }
    }

    public var llmProvider: LLMProvider? {
        switch self {
        case .anthropic: return .anthropic
        case .openai: return .openai
        case .gemini: return .gemini
        case .custom: return .custom
        case .fishAudio, .deepgram, .elevenLabs: return nil
        }
    }

    public var displayName: String {
        switch self {
        case .anthropic: return "Anthropic"
        case .openai: return "OpenAI"
        case .gemini: return "Google Gemini"
        case .fishAudio: return "Fish Audio"
        case .deepgram: return "Deepgram"
        case .custom: return "Custom endpoint"
        case .elevenLabs: return "ElevenLabs"
        }
    }

    /// The Keychain service this provider's key is kept under. The saved key is an account in it.
    public var keychainService: String {
        switch self {
        case .anthropic: return "com.heyhelpii.anthropic"
        case .openai: return "com.heyhelpii.openaivoice"
        case .gemini: return "com.heyhelpii.geminivoice"
        case .fishAudio: return "com.heyhelpii.fishaudio"
        case .deepgram: return "com.heyhelpii.deepgram"
        case .custom: return "com.heyhelpii.customllm"
        case .elevenLabs: return "com.heyhelpii.elevenlabs"
        }
    }
}

/// One saved key's label. Holds no part of the secret beyond `hint`.
public struct KeyRingEntry: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public var name: String
    /// The key's last four characters, so Settings can say which key is saved without a Keychain read. Nil for a short key.
    public var hint: String?
    /// New with every save, so a model list loads again after Replace.
    public var revision: String?

    public init(id: String, name: String, hint: String? = nil, revision: String? = nil) {
        self.id = id
        self.name = name
        self.hint = hint
        self.revision = revision
    }
}

/// Where each key's secret lives. Separate so tests never reach the Keychain.
public protocol KeyRingSecretStore: Sendable {
    func read(service: String, account: String) throws -> String?
    func write(_ value: String, service: String, account: String) throws
    func remove(service: String, account: String) throws
}

/// One key per provider. Its label and the active id live in defaults; the secret is a Keychain item under the provider's service,
/// read once when something is about to use it. Saving replaces the key. Nothing here logs a key.
public final class APIKeyRing: @unchecked Sendable {
    /// Posted after any change, with the provider's raw value under `provider`. Posted on the thread that made the change.
    public static let didChange = Notification.Name("heyhelpii.keyRing.didChange")
    /// The Keychain account every provider's one key is saved under.
    public static let account = "api-key"
    public static let defaultName = "Key 1"

    public enum DefaultsKey {
        public static let llmProvider = "heyhelpii.llm.provider"
        public static let voiceProvider = "heyhelpii.voice.provider"
        /// The custom endpoint's API root. An address is not a secret, so it is kept here, not in the Keychain.
        public static let customEndpoint = "heyhelpii.llm.custom.endpoint"
        public static func entries(_ provider: KeyRingProvider) -> String { "heyhelpii.keys.\(provider.rawValue).entries" }
        public static func active(_ provider: KeyRingProvider) -> String { "heyhelpii.keys.\(provider.rawValue).active" }
    }

    private let defaults: UserDefaults
    private let secrets: any KeyRingSecretStore
    private let lock = NSRecursiveLock()
    /// Per item: read once, kept until it changes. A nil value means the read found nothing.
    private var cache: [String: String?] = [:]

    public init(defaults: UserDefaults, secrets: any KeyRingSecretStore) {
        self.defaults = defaults
        self.secrets = secrets
    }

    /// The real Keychain and the app's defaults. Constructing this reads no secret.
    public static func live(defaults: UserDefaults = .standard) -> APIKeyRing {
        APIKeyRing(defaults: defaults, secrets: KeychainKeyRingSecretStore())
    }

    // MARK: Providers in use

    public var llmProvider: LLMProvider {
        get { defaults.string(forKey: DefaultsKey.llmProvider).flatMap(LLMProvider.init(rawValue:)) ?? .anthropic }
        set {
            guard newValue != llmProvider else { return }
            defaults.set(newValue.rawValue, forKey: DefaultsKey.llmProvider)
            changed(KeyRingProvider(newValue))
        }
    }

    /// The custom endpoint's API root, normalized on the way in. Nil clears it.
    public var customEndpoint: URL? {
        get { defaults.string(forKey: DefaultsKey.customEndpoint).flatMap(URL.init(string:)) }
        set {
            guard newValue != customEndpoint else { return }
            if let newValue { defaults.set(newValue.absoluteString, forKey: DefaultsKey.customEndpoint) } else { defaults.removeObject(forKey: DefaultsKey.customEndpoint) }
            changed(.custom)
        }
    }

    /// Whether the provider can be used: a saved key, or for the custom endpoint a saved address (its key is optional). No Keychain read.
    public func isConfigured(_ provider: KeyRingProvider) -> Bool {
        provider == .custom ? customEndpoint != nil : hasActiveKey(provider)
    }

    /// Nil until the person picks one on the voices card.
    public var voiceProvider: KeyRingProvider? {
        get { defaults.string(forKey: DefaultsKey.voiceProvider).flatMap(KeyRingProvider.init(rawValue:)).flatMap { Self.voiceProviders.contains($0) ? $0 : nil } }
        set {
            guard newValue != voiceProvider else { return }
            if let newValue, Self.voiceProviders.contains(newValue) {
                defaults.set(newValue.rawValue, forKey: DefaultsKey.voiceProvider)
            } else {
                defaults.removeObject(forKey: DefaultsKey.voiceProvider)
            }
            changed(newValue ?? .gemini)
        }
    }

    private static var voiceProviders: [KeyRingProvider] { KeyRingProvider.voiceProviders }

    // MARK: Entries

    public func entries(_ provider: KeyRingProvider) -> [KeyRingEntry] {
        lock.withLock {
            guard let data = defaults.data(forKey: DefaultsKey.entries(provider)) else { return [] }
            return (try? JSONDecoder().decode([KeyRingEntry].self, from: data)) ?? []
        }
    }

    /// The active key's id. Falls back to the first saved key, so a ring with keys always has one in use.
    public func activeID(_ provider: KeyRingProvider) -> String? {
        lock.withLock {
            let all = entries(provider)
            if let id = defaults.string(forKey: DefaultsKey.active(provider)), all.contains(where: { $0.id == id }) { return id }
            return all.first?.id
        }
    }

    public func activeEntry(_ provider: KeyRingProvider) -> KeyRingEntry? {
        lock.withLock {
            guard let id = activeID(provider) else { return nil }
            return entries(provider).first { $0.id == id }
        }
    }

    /// From labels only: no Keychain read.
    public func hasActiveKey(_ provider: KeyRingProvider) -> Bool { activeID(provider) != nil }

    /// Saves the provider's one key, replacing any key it had.
    @discardableResult
    public func add(_ raw: String, name: String? = nil, to provider: KeyRingProvider) throws -> KeyRingEntry {
        let secret = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !secret.isEmpty else { throw KeyRingError.emptyKey }
        let entry: KeyRingEntry = try lock.withLock {
            let id = Self.account
            let label = name?.trimmingCharacters(in: .whitespacesAndNewlines)
            let entry = KeyRingEntry(id: id, name: (label?.isEmpty == false ? label : nil) ?? Self.defaultName, hint: Self.hint(secret),
                                     revision: UUID().uuidString)
            try secrets.write(secret, service: provider.keychainService, account: id)
            cache[Self.cacheKey(provider, id)] = .some(secret)
            store([entry], provider)
            defaults.set(id, forKey: DefaultsKey.active(provider))
            return entry
        }
        changed(provider)
        return entry
    }

    /// Removes the provider's key: its Keychain item first, so a failed delete keeps it listed.
    public func remove(id: String, provider: KeyRingProvider) throws {
        try lock.withLock {
            var all = entries(provider)
            guard let index = all.firstIndex(where: { $0.id == id }) else { return }
            try secrets.remove(service: provider.keychainService, account: id)
            cache[Self.cacheKey(provider, id)] = nil
            let wasActive = activeID(provider) == id
            all.remove(at: index)
            store(all, provider)
            if wasActive, let next = all.first {
                defaults.set(next.id, forKey: DefaultsKey.active(provider))
            } else if all.isEmpty {
                defaults.removeObject(forKey: DefaultsKey.active(provider))
            }
        }
        changed(provider)
    }

    public func removeAll(_ provider: KeyRingProvider) throws {
        for entry in entries(provider) { try remove(id: entry.id, provider: provider) }
    }

    // MARK: Secrets

    /// The active key's secret. Reads its Keychain item at most once until it changes; a failed read is not kept.
    public func secret(_ provider: KeyRingProvider) throws -> String? {
        try lock.withLock {
            guard let id = activeID(provider) else { return nil }
            let key = Self.cacheKey(provider, id)
            if let known = cache[key] { return known }
            let value = try secrets.read(service: provider.keychainService, account: id)
            cache[key] = .some(value)
            return value
        }
    }

    /// The model key in use, with its provider. Nil when the chosen provider has none.
    public func currentLLMKey() throws -> APIKey? {
        let provider = llmProvider
        if provider == .custom {
            // The key is optional and is read only when one was saved, so a local server never touches the Keychain.
            guard let endpoint = customEndpoint else { return nil }
            let raw = hasActiveKey(.custom) ? try secret(.custom) : nil
            return APIKey(raw ?? "", provider: .custom, endpoint: endpoint)
        }
        guard let raw = try secret(KeyRingProvider(provider)) else { return nil }
        let key = APIKey(raw, provider: provider)
        return key.isBlank ? nil : key
    }

    // MARK: Helpers

    /// The last four characters of a key of 12 or more; nil for a shorter one, where four would give away too much.
    public static func hint(_ secret: String) -> String? {
        let trimmed = secret.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.count >= 12 ? String(trimmed.suffix(4)) : nil
    }

    /// `Key N`, the smallest number no saved key is called.
    public static func nextName(after entries: [KeyRingEntry]) -> String {
        let names = Set(entries.map(\.name))
        var number = entries.count + 1
        for candidate in 1...(entries.count + 1) where !names.contains("Key \(candidate)") {
            number = candidate
            break
        }
        return "Key \(number)"
    }

    private func store(_ entries: [KeyRingEntry], _ provider: KeyRingProvider) {
        if entries.isEmpty {
            defaults.removeObject(forKey: DefaultsKey.entries(provider))
        } else if let data = try? JSONEncoder().encode(entries) {
            defaults.set(data, forKey: DefaultsKey.entries(provider))
        }
    }

    private static func cacheKey(_ provider: KeyRingProvider, _ id: String) -> String { provider.rawValue + "/" + id }

    private func changed(_ provider: KeyRingProvider) {
        NotificationCenter.default.post(name: Self.didChange, object: self, userInfo: ["provider": provider.rawValue])
    }
}

public enum KeyRingError: Error, Equatable {
    case emptyKey
}

/// Each key is a generic password: the provider's service, the key's id as the account.
public struct KeychainKeyRingSecretStore: KeyRingSecretStore {
    public init() {}

    private func query(_ service: String, _ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account]
    }

    public func read(service: String, account: String) throws -> String? {
        var request = query(service, account)
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else { throw KeychainStatusError(status: status) }
        return String(data: data, encoding: .utf8)
    }

    public func write(_ value: String, service: String, account: String) throws {
        let data = Data(value.utf8)
        let status = SecItemUpdate(query(service, account) as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            var item = query(service, account)
            item[kSecValueData as String] = data
            item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            let added = SecItemAdd(item as CFDictionary, nil)
            guard added == errSecSuccess else { throw KeychainStatusError(status: added) }
        } else if status != errSecSuccess {
            throw KeychainStatusError(status: status)
        }
    }

    public func remove(service: String, account: String) throws {
        let status = SecItemDelete(query(service, account) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw KeychainStatusError(status: status) }
    }
}

/// Secrets in memory only: tests and previews.
public final class InMemoryKeyRingSecretStore: KeyRingSecretStore, @unchecked Sendable {
    private let lock = NSLock()
    private var items: [String: String] = [:]
    public private(set) var reads = 0

    public init() {}

    public func read(service: String, account: String) throws -> String? {
        lock.withLock {
            reads += 1
            return items[service + "/" + account]
        }
    }

    public func write(_ value: String, service: String, account: String) throws { lock.withLock { items[service + "/" + account] = value } }
    public func remove(service: String, account: String) throws { _ = lock.withLock { items.removeValue(forKey: service + "/" + account) } }
    public var count: Int { lock.withLock { items.count } }
}
