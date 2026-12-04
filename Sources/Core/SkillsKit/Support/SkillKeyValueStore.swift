import Foundation

/// The key-value store skills persist to. `UserDefaults` in the app; a dictionary in tests.
public protocol SkillKeyValueStore: AnyObject {
    func data(forKey key: String) -> Data?
    func stringArray(forKey key: String) -> [String]?
    func set(_ value: Any?, forKey key: String)
    func removeObject(forKey key: String)
}

extension UserDefaults: SkillKeyValueStore {}

/// A dictionary standing in for `UserDefaults`.
public final class InMemoryKeyValueStore: SkillKeyValueStore, @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String: Any] = [:]

    public init() {}

    public func data(forKey key: String) -> Data? {
        lock.lock()
        defer { lock.unlock() }
        return values[key] as? Data
    }

    public func stringArray(forKey key: String) -> [String]? {
        lock.lock()
        defer { lock.unlock() }
        return values[key] as? [String]
    }

    public func set(_ value: Any?, forKey key: String) {
        lock.lock()
        defer { lock.unlock() }
        values[key] = value
    }

    public func removeObject(forKey key: String) {
        lock.lock()
        defer { lock.unlock() }
        values[key] = nil
    }
}
