/// The stream filter and throttle in front of the mixer. Throttles compare scheduled times, not wall-clock.
public struct DrawingSoundFilter: Sendable, Equatable {
    public static let perSoundInterval = 2.0
    public static let accentInterval = 1.0
    public static let ambientInterval = 0.8

    public private(set) var lastSoundTimeByID: [String: Double] = [:]
    public private(set) var lastAccentSoundTime = -Double.infinity
    public private(set) var lastAmbientSoundTime = -Double.infinity

    public init() {}

    /// Keeps strokes only with pen sounds on and events only from the gain table, then throttles events in
    /// time order. The result is the kept strokes followed by the kept events, each with its table gain.
    public mutating func apply(_ items: [DrawingSoundItem], penSoundsEnabled: Bool) -> [DrawingSoundItem] {
        var strokes: [DrawingSoundItem] = []
        var events: [DrawingSoundEventItem] = []
        for item in items {
            switch item {
            case .stroke:
                if penSoundsEnabled { strokes.append(item) }
            case .event(var event):
                guard let gain = DrawingSoundCatalog.streamGains[event.soundID] else { continue }
                event.gain = gain
                events.append(event)
            }
        }
        let inTimeOrder = events.enumerated().sorted { lhs, rhs in
            lhs.element.beginTime == rhs.element.beginTime ? lhs.offset < rhs.offset : lhs.element.beginTime < rhs.element.beginTime
        }
        return strokes + inTimeOrder.compactMap { admit($0.element) ? .event($0.element) : nil }
    }

    public mutating func reset() {
        self = DrawingSoundFilter()
    }

    private mutating func admit(_ event: DrawingSoundEventItem) -> Bool {
        let time = event.beginTime
        if let last = lastSoundTimeByID[event.soundID], abs(time - last) < Self.perSoundInterval {
            return false
        }
        if DrawingSoundCatalog.accentSoundIDs.contains(event.soundID) {
            if abs(time - lastAccentSoundTime) < Self.accentInterval { return false }
            lastAccentSoundTime = time
        } else {
            if abs(time - lastAmbientSoundTime) < Self.ambientInterval { return false }
            lastAmbientSoundTime = time
        }
        lastSoundTimeByID[event.soundID] = time
        return true
    }
}
