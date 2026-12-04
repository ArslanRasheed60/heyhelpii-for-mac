import Foundation

/// Persistence the configuration needs. `UserDefaults` adopts it; tests use `InMemoryHotkeyStore`.
public protocol HotkeyStore: AnyObject {
    func data(forKey key: String) -> Data?
    func setData(_ data: Data, forKey key: String)
}

extension UserDefaults: HotkeyStore {
    public func setData(_ data: Data, forKey key: String) { set(data, forKey: key) }
}

public final class InMemoryHotkeyStore: HotkeyStore {
    public private(set) var dataValues: [String: Data]
    /// Every key written with `setData`, in order.
    public private(set) var writes: [String] = []

    public init(dataValues: [String: Data] = [:]) {
        self.dataValues = dataValues
    }

    public func data(forKey key: String) -> Data? { dataValues[key] }
    public func setData(_ data: Data, forKey key: String) {
        dataValues[key] = data
        writes.append(key)
    }
}

/// JSON read and write for one slot. Undecodable data reads as absent.
public enum HotkeyPersistence {
    public static func read(_ slot: HelpiiShortcutSlot, from store: HotkeyStore) -> VoiceHoldShortcut? {
        guard let data = store.data(forKey: slot.defaultsKey) else { return nil }
        return try? JSONDecoder().decode(VoiceHoldShortcut.self, from: data)
    }

    public static func write(_ shortcut: VoiceHoldShortcut, slot: HelpiiShortcutSlot, to store: HotkeyStore) {
        guard let data = try? JSONEncoder().encode(shortcut) else { return }
        store.setData(data, forKey: slot.defaultsKey)
    }

    public static func readAll(from store: HotkeyStore) -> [HelpiiShortcutSlot: VoiceHoldShortcut] {
        var stored: [HelpiiShortcutSlot: VoiceHoldShortcut] = [:]
        for slot in HelpiiShortcutSlot.allCases {
            stored[slot] = read(slot, from: store)
        }
        return stored
    }
}
