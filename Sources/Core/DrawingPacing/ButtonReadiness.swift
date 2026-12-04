/// Buttons wait for everything their beat draws, then come up a moment after the last painted end.
struct ButtonTracker: Sendable {
    struct Pending: Sendable, Equatable {
        var index: Int
        var beat: Int
    }

    var pending: [Pending] = []
    var beatDrawnUntil: [Int: Double] = [:]
    /// `nil` until the program is done, which leaves the final beat's range open.
    var programMarkCount: Int?

    /// The marks of a beat. An open end means the final beat of an unfinished program.
    func range(ofBeat beat: Int, says: [ProgramSay]) -> (start: Int, end: Int?) {
        let start = beat == 0 || !says.indices.contains(beat) ? 0 : says[beat].at
        let end = says.indices.contains(beat + 1) ? says[beat + 1].at : programMarkCount
        return (start, end)
    }

    /// Buttons whose beat is fully drawn, or is before `throughBeat`. Pass `Int.max` for every button.
    mutating func release(
        through throughBeat: Int, now: Double, says: [ProgramSay], isDrawn: (Int) -> Bool
    ) -> [(mark: Int, delay: Double)] {
        var ready: [(mark: Int, delay: Double)] = []
        var waiting: [Pending] = []
        for button in pending {
            let (start, end) = range(ofBeat: button.beat, says: says)
            var done = button.beat < throughBeat
            if !done, let end {
                done = start >= end || (start..<end).allSatisfy(isDrawn)
            }
            guard done else {
                waiting.append(button)
                continue
            }
            let until = beatDrawnUntil[button.beat] ?? now
            ready.append((button.index, max(0, until - now) + PacingConstants.buttonSettle))
        }
        pending = waiting
        return ready
    }
}
