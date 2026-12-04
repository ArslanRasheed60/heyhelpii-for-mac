import Foundation

/// JSON parsers and schedule evaluation for the two Do Not Disturb store files.
public enum FocusStoreParser {
    public static let unknownMode = "unknown-focus-mode"
    public static let scheduleTriggerClass = "DNDModeConfigurationScheduleTrigger"
    public static let enabledSettingValue = 2

    /// `Assertions.json`. First element with a first record wins. Expiry is never checked.
    public static func assertedMode(in root: [String: Any]) -> String? {
        guard let elements = root["data"] as? [[String: Any]] else { return nil }
        for element in elements {
            guard let records = element["storeAssertionRecords"] as? [[String: Any]],
                  let record = records.first else { continue }
            let details = record["assertionDetails"] as? [String: Any]
            return details?["assertionDetailsModeIdentifier"] as? String ?? unknownMode
        }
        return nil
    }

    /// `ModeConfigurations.json`. `weekday` is Calendar's 1...7.
    public static func scheduledMode(in root: [String: Any], hour: Int, minute: Int, weekday: Int) -> String? {
        guard let elements = root["data"] as? [[String: Any]] else { return nil }
        let nowMinutes = hour * 60 + minute
        for element in elements {
            guard let configurations = element["modeConfigurations"] as? [String: Any] else { continue }
            for (modeID, value) in configurations {
                guard let value = value as? [String: Any],
                      let outer = value["triggers"] as? [String: Any],
                      let triggers = outer["triggers"] as? [[String: Any]] else { continue }
                for trigger in triggers {
                    guard trigger["class"] as? String == scheduleTriggerClass,
                          trigger["enabledSetting"] as? Int == enabledSettingValue,
                          let periods = trigger["timePeriods"] as? [[String: Any]] else { continue }
                    if periods.contains(where: { periodMatches($0, nowMinutes: nowMinutes, weekday: weekday) }) {
                        return modeID
                    }
                }
            }
        }
        return nil
    }

    /// `start == end` never matches.
    public static func periodMatches(_ period: [String: Any], nowMinutes: Int, weekday: Int) -> Bool {
        guard let start = minutes(period["startTime"]), let end = minutes(period["endTime"]) else { return false }
        if let weekdays = period["weekdays"] as? [Int], !weekdays.isEmpty {
            var day = weekday
            if end < start && nowMinutes < end {
                day = weekday == 1 ? 7 : weekday - 1 // after-midnight tail belongs to yesterday
            }
            guard weekdays.contains(day) else { return false }
        }
        return start <= end ? (start <= nowMinutes && nowMinutes < end) : (nowMinutes >= start || nowMinutes < end)
    }

    private static func minutes(_ value: Any?) -> Int? {
        guard let time = value as? [String: Any], let hour = time["hour"] as? Int, let minute = time["minute"] as? Int
        else { return nil }
        return hour * 60 + minute
    }
}

public protocol FocusStoreReading: Sendable {
    func readAssertions() -> [String: Any]?
    func readModeConfigurations() -> [String: Any]?
    var isAssertionsFileReadable: Bool { get }
}

/// Reads `<home>/Library/DoNotDisturb/DB/{Assertions,ModeConfigurations}.json`, uncached; any failure is nil.
public struct FileFocusStore: FocusStoreReading {
    private let directory: URL
    public init(homeDirectory: URL) {
        directory = homeDirectory.appendingPathComponent("Library/DoNotDisturb/DB", isDirectory: true)
    }
    private func read(_ name: String) -> [String: Any]? {
        guard let data = try? Data(contentsOf: directory.appendingPathComponent(name), options: [.uncached]) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }
    public func readAssertions() -> [String: Any]? { read("Assertions.json") }
    public func readModeConfigurations() -> [String: Any]? { read("ModeConfigurations.json") }
    public var isAssertionsFileReadable: Bool {
        FileManager.default.isReadableFile(atPath: directory.appendingPathComponent("Assertions.json").path)
    }
}

/// An Accessibility element of Control Center's menu bar, abstracted for the bounded search.
public protocol MenuBarNode {
    var identifier: String? { get }
    var children: [MenuBarNode] { get }
    /// `AXDescription`, `AXTitle`, `AXValue`, `AXHelp`, `AXValueDescription`, in that order.
    var textAttributes: [String?] { get }
}

public protocol ControlCenterFocusReading: Sendable {
    /// False stands for `AXIsProcessTrusted()` false or no running `com.apple.controlcenter`.
    func menuBarRoots() -> [MenuBarNode]?
    var localizedDefaultModeName: String { get }
}

public enum ControlCenterFocusFallback {
    public static let nodeBudget = 80
    public static let depthLimit = 4
    public static let identifierNeedle = "focusmode"
    public static let noItemText = "<menu bar has no Focus item>"

    public static func findFocusItem(roots: [MenuBarNode]) -> MenuBarNode? {
        var budget = nodeBudget
        for root in roots {
            if let found = search(root, depth: 0, budget: &budget) { return found }
        }
        return nil
    }

    private static func search(_ node: MenuBarNode, depth: Int, budget: inout Int) -> MenuBarNode? {
        guard depth < depthLimit, budget > 0 else { return nil }
        budget -= 1
        if node.identifier?.localizedCaseInsensitiveContains(identifierNeedle) == true { return node }
        for child in node.children {
            if let found = search(child, depth: depth + 1, budget: &budget) { return found }
        }
        return nil
    }

    public static func itemText(_ node: MenuBarNode) -> String {
        node.textAttributes.compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " | ")
    }

    public static func modeIdentifier(text: String, localizedName: String) -> String {
        if text.localizedCaseInsensitiveContains(localizedName) || text.localizedCaseInsensitiveContains("Do Not Disturb") {
            return FocusModeReason.doNotDisturbIdentifier
        }
        return "menu-bar:" + text
    }
}

public final class FocusModeDetector: @unchecked Sendable {
    private let store: FocusStoreReading
    private let controlCenter: ControlCenterFocusReading?
    private let calendar: Calendar
    private let log: ContextLog
    private let lock = NSLock()
    private var lastMenuBarText: String?

    public init(store: FocusStoreReading, controlCenter: ControlCenterFocusReading?,
                calendar: Calendar = .current, log: @escaping ContextLog = SystemContextLog.none) {
        self.store = store
        self.controlCenter = controlCenter
        self.calendar = calendar
        self.log = log
    }

    /// A readable store with no result means no Focus.
    public func resolve(at date: Date) -> FocusModeReason? {
        if let root = store.readAssertions(), let mode = FocusStoreParser.assertedMode(in: root) {
            return .manuallyEnabled(mode)
        }
        if let root = store.readModeConfigurations() {
            let parts = calendar.dateComponents([.hour, .minute, .weekday], from: date)
            if let hour = parts.hour, let minute = parts.minute, let weekday = parts.weekday,
               let mode = FocusStoreParser.scheduledMode(in: root, hour: hour, minute: minute, weekday: weekday) {
                return .scheduled(mode)
            }
        }
        if store.isAssertionsFileReadable { return nil }
        return controlCenterFallback()
    }

    private func controlCenterFallback() -> FocusModeReason? {
        guard let controlCenter, let roots = controlCenter.menuBarRoots() else { return nil }
        guard let item = ControlCenterFocusFallback.findFocusItem(roots: roots) else {
            logIfChanged(ControlCenterFocusFallback.noItemText)
            return nil
        }
        let text = ControlCenterFocusFallback.itemText(item)
        logIfChanged(text)
        return .shownInMenuBar(ControlCenterFocusFallback.modeIdentifier(text: text, localizedName: controlCenter.localizedDefaultModeName))
    }

    private func logIfChanged(_ text: String) {
        lock.lock()
        let changed = lastMenuBarText != text
        lastMenuBarText = text
        lock.unlock()
        if changed { log("FocusMode", "Focus store unreadable. Menu bar Focus item reads: \(text)") }
    }
}
