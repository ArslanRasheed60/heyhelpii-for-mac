import Foundation

/// The stray-word filter waits until 10 presses are remembered and then trusts any script seen in at least two of them.
public struct HeardScripts: @unchecked Sendable {
    public static let key = "helpii.oneBrain.heardScripts.v1"
    public static let limit = 30
    /// Presses remembered before the filter runs at all.
    public static let learningPresses = 10
    /// Presses a script must appear in to be trusted.
    public static let recurrence = 2

    private let defaults: UserDefaults

    public init(defaults: UserDefaults) {
        self.defaults = defaults
    }

    /// The remembered presses, oldest first.
    public func load() -> [[String]] {
        defaults.array(forKey: Self.key) as? [[String]] ?? []
    }

    /// A kept press's scripts. Nothing is written for a press with no letters.
    public func record(_ scripts: Set<EarsScript>) {
        guard !scripts.isEmpty else { return }
        var history = load()
        history.append(Self.names(scripts))
        defaults.set(Array(history.suffix(Self.limit)), forKey: Self.key)
    }

    public func record(text: String) { record(EarsLanguage.scripts(in: text)) }

    /// Whether enough presses are remembered for the filter to run.
    public var hasLearned: Bool { load().count >= Self.learningPresses }

    /// Scripts named in at least two remembered presses, each press counted once.
    public static func recurring(in history: [[String]]) -> Set<EarsScript> {
        var counts: [String: Int] = [:]
        for entry in history {
            for name in Set(entry) { counts[name, default: 0] += 1 }
        }
        return Set(counts.filter { $0.value >= recurrence }.keys.compactMap(EarsScript.init(rawValue:)))
    }

    static func names(_ scripts: Set<EarsScript>) -> [String] { scripts.map(\.rawValue).sorted() }
}

/// The filter's second chance: a press dropped whole for scripts the person doesn't use is held for three minutes; if
/// another whole press in one of those scripts comes in that time, it is believed: the held scripts are remembered and
/// that press is kept unfiltered. Any kept press clears what was held.
public struct StrayPressConfirmation: Sendable {
    public static let window: TimeInterval = 180

    private var pending: (scripts: Set<EarsScript>, at: Date)?

    public init() {}

    public var isHolding: Bool { pending != nil }

    /// The press's text after the filter, and what to remember (nil for nothing).
    public mutating func judge(_ transcript: String, allowed: Set<EarsScript>, now: Date) -> (text: String, dropped: EarsLanguage.Dropped?, learn: Set<EarsScript>?) {
        let filtered = EarsLanguage.filter(transcript, allowed: allowed)
        guard filtered.dropped == .wholePress else {
            pending = nil
            return (filtered.text, filtered.dropped, nil)
        }
        let unexpected = EarsLanguage.scripts(in: transcript).subtracting(allowed.union([.latin]))
        if let held = pending, now.timeIntervalSince(held.at) <= Self.window, !held.scripts.isDisjoint(with: unexpected) {
            pending = nil
            return (transcript, nil, held.scripts)
        }
        pending = (unexpected, now)
        return ("", .wholePress, nil)
    }
}
