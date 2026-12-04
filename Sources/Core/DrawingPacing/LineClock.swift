/// The bridge's record of what the voice has reported.
struct LineClock: Sendable {
    var lastLine = -1
    var starts: [Int: Double] = [:]
    var lengths: [Int: Double] = [:]
    var startedInEngine: Set<Int> = []

    /// The line that `line(k)` has to end first: the previous one, when no length is known for it.
    func lineToEnd(beforeHearing k: Int) -> Int? {
        guard lastLine >= 0, lastLine < k, lengths[lastLine] == nil else { return nil }
        return lastLine
    }

    var lineToEndAtFinish: Int? {
        guard lastLine >= 0, lengths[lastLine] == nil else { return nil }
        return lastLine
    }
}
