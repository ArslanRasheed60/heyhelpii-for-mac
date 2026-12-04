import Foundation

/// Injected clock and randomness, so every rule that depends on them is deterministic in tests.
public struct JobEnvironment: Sendable {
    public var now: @Sendable () -> Date
    public var makeUUID: @Sendable () -> UUID
    /// Returns an index in `0..<count`. Only called with `count > 0`.
    public var randomIndex: @Sendable (_ count: Int) -> Int
    /// Returns a value in `0..<1`.
    public var randomUnit: @Sendable () -> Double
    public var calendar: Calendar
    public var timeZone: TimeZone

    public init(
        now: @escaping @Sendable () -> Date = { Date() },
        makeUUID: @escaping @Sendable () -> UUID = { UUID() },
        randomIndex: @escaping @Sendable (Int) -> Int = { Int.random(in: 0..<$0) },
        randomUnit: @escaping @Sendable () -> Double = { Double.random(in: 0..<1) },
        calendar: Calendar = .current,
        timeZone: TimeZone = .current
    ) {
        self.now = now
        self.makeUUID = makeUUID
        self.randomIndex = randomIndex
        self.randomUnit = randomUnit
        self.calendar = calendar
        self.timeZone = timeZone
    }

    public static let live = JobEnvironment()
}
