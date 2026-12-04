/// The ink delay that waits for the pen to fly to a mark, and the landing barrier behind it.
///
/// This delays ink only. The cursor's actual travel belongs to the pen controller, and the pacer does not know
/// about any of this: a line's marks can run far past the line's end purely from flights. Canvas units throughout.
public struct PenFlightTracker: Sendable, Equatable {
    /// Where the pen last went. Survives continuation; resets only with a new stream.
    public private(set) var penAt: CanvasPoint?
    /// Moves only when a mark has a flight, and is not extended by stroke length. So a flight starts only after the
    /// previous flight landed, a flightless mark also waits for the last landing, and a stroke still drawing delays
    /// nothing.
    public private(set) var penLandsAt = 0.0

    public init() {}

    /// Returns 0 without moving the pen for marks the cursor does not visit.
    public mutating func flight(before mark: PacedMark) -> Double {
        if Self.isExcluded(mark) { return 0 }
        guard let box = mark.box else { return 0 }
        let center = box.center
        let from = penAt
        penAt = center
        guard let from else { return PacingConstants.firstFlight }
        return Self.flight(distance: ((center.x - from.x) * (center.x - from.x) + (center.y - from.y) * (center.y - from.y)).squareRoot())
    }

    /// `far < 110 → 0`, else `min(0.55, 0.2 + far/2400)`.
    public static func flight(distance far: Double) -> Double {
        guard far >= PacingConstants.flightThreshold else { return 0 }
        return min(PacingConstants.flightCap, PacingConstants.flightBase + far / PacingConstants.flightUnitsPerSecond)
    }

    /// `st0` of a paced mark released at `now`. Ink never starts before `max(rt + 0.02, landing) + flight`.
    public mutating func inkStart(for mark: PacedMark, releasedAt now: Double) -> (start: Double, flight: Double) {
        var clock = now + PacingConstants.painterStartOffset
        let flight = flight(before: mark)
        clock = max(clock, penLandsAt)
        if flight != 0 {
            clock += flight
            penLandsAt = clock
        }
        return (clock, flight)
    }

    private static func isExcluded(_ mark: PacedMark) -> Bool {
        if let role = mark.role {
            switch role {
            case .type, .copy, .open, .handoff:
                return true
            case .button where mark.isDot:
                return true
            default:
                break
            }
        }
        if case .dot(let radius) = mark.shape, (radius.flatMap { $0 != 0 ? $0 : nil } ?? 3) < 1 { return true }
        return false
    }
}
