import Foundation

/// The small part of `UserDefaults` this package needs, so tests run against memory.
public protocol ProactiveKeyValueStore: AnyObject {
    func object(forKey key: String) -> Any?
    func set(_ value: Any?, forKey key: String)
    func removeObject(forKey key: String)
}

extension UserDefaults: ProactiveKeyValueStore {}

public final class InMemoryProactiveStore: ProactiveKeyValueStore {
    private var values: [String: Any] = [:]

    public init(_ values: [String: Any] = [:]) {
        self.values = values
    }

    public func object(forKey key: String) -> Any? { values[key] }

    public func set(_ value: Any?, forKey key: String) {
        if let value { values[key] = value } else { values.removeValue(forKey: key) }
    }

    public func removeObject(forKey key: String) { values.removeValue(forKey: key) }

    public var keys: Set<String> { Set(values.keys) }
}

extension ProactiveKeyValueStore {
    public func flag(_ key: String) -> Bool {
        switch object(forKey: key) {
        case let value as Bool: return value
        case let value as NSNumber: return value.boolValue
        default: return false
        }
    }

    public func text(_ key: String) -> String? { object(forKey: key) as? String }

    public func date(_ key: String) -> Date? { object(forKey: key) as? Date }

    public func number(_ key: String) -> Double {
        switch object(forKey: key) {
        case let value as Double: return value
        case let value as NSNumber: return value.doubleValue
        default: return 0
        }
    }

    public func strings(_ key: String) -> [String] { object(forKey: key) as? [String] ?? [] }

    public func numbers(_ key: String) -> [Double] {
        if let values = object(forKey: key) as? [Double] { return values }
        if let values = object(forKey: key) as? [NSNumber] { return values.map(\.doubleValue) }
        return []
    }

    public func numberMap(_ key: String) -> [String: Double] {
        if let values = object(forKey: key) as? [String: Double] { return values }
        if let values = object(forKey: key) as? [String: NSNumber] { return values.mapValues(\.doubleValue) }
        return [:]
    }

    public func decoded<Value: Decodable>(_ type: Value.Type, forKey key: String) -> Value? {
        guard let data = object(forKey: key) as? Data else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    public func store<Value: Encodable>(_ value: Value, forKey key: String) {
        guard let data = try? JSONEncoder().encode(value) else { return }
        set(data, forKey: key)
    }
}
