/// Everything the session knows about one mark that has arrived.
struct MarkRecord: Sendable {
    var mark: PacedMark
    var released = false
    /// `__skip`: an edit or a drop took it away before it was drawn.
    var skip = false
    var erased = false
    var dropped = false
    /// `__passed`: its turn came while it was skipped.
    var passed = false
    /// Painted at least one animated element.
    var hasNodes = false
    var placed: PlacedInterval?
    /// Where the painter says it really is. Preferred over `mark.box` once drawn.
    var drawnBox: CanvasBox?

    init(mark: PacedMark, released: Bool = false) {
        self.mark = mark
        self.released = released
    }
}

/// The marks on a card and what has happened to them. Program index is identity, stable across turns.
struct CardLedger: Sendable {
    var records: [MarkRecord] = []

    func isDrawn(_ index: Int) -> Bool {
        records[index].hasNodes && !records[index].erased
    }

    /// Counts released marks with nodes, whether or not their ink has started.
    var visibleIndices: [Int] {
        records.indices.filter { !records[$0].mark.isEdit && isDrawn($0) }
    }

    var visibleCount: Int { visibleIndices.count }

    /// Visible marks that show ink, leaving out the invisible dots helpers leave where the app acts.
    var inkCount: Int {
        visibleIndices.lazy.filter { !records[$0].mark.isHostSpot }.count
    }

    /// Prefers the painter's box. Only a drawn mark has one. Falls back to the mark's own data.
    func box(_ index: Int) -> CanvasBox? {
        (isDrawn(index) ? records[index].drawnBox : nil) ?? records[index].mark.box
    }

    /// What `startOver` takes off the paper: every earlier non-edit mark not yet erased, drawn or still pending.
    func everything(before index: Int) -> [Int] {
        records.indices.prefix(min(index, records.count)).filter {
            !records[$0].mark.isEdit && !records[$0].erased
        }
    }

    /// The pen runs backwards over each mark, last drawn first. Marks still pending just never draw.
    mutating func erase(
        _ indices: [Int], at start: Double, brisk: Bool, pace: Double = 1
    ) -> (motions: [EraseMotion], end: Double) {
        let order = Array(indices.reversed())
        let drawnCount = order.reduce(0) { $0 + (isDrawn($1) ? 1 : 0) }
        let stagger = NaturalTiming.eraseStagger(count: drawnCount, brisk: brisk)
        let duration = PacingConstants.eraseDuration * pace
        var time = start
        var end = start
        var motions: [EraseMotion] = []
        for index in order {
            if isDrawn(index) {
                let steps = records[index].mark.resolvedPaintedGeometry().plan().steps
                motions.append(
                    EraseMotion(
                        index: index, delay: time, duration: duration,
                        runsPenBack: steps.contains { $0.name == .pen },
                        fades: steps.contains { $0.name != .pen }))
                end = time + duration
                time += stagger
            }
            records[index].erased = true
            records[index].skip = true
        }
        return (motions, end)
    }

    /// `planMark`: how long an edit will take, decided on arrival.
    func plannedEstimate(for operation: EditOperation, index: Int, pen: PenProfile = .screen) -> Double {
        let touched: [Int]?
        if operation.kind == .startOver {
            touched = everything(before: index)
        } else {
            touched = operation.touched?.filter { candidate in
                records.indices.contains(candidate) && candidate < index && !records[candidate].mark.isEdit
                    && !records[candidate].erased
            }
        }
        return NaturalTiming.editEstimate(
            kind: operation.kind, touched: touched?.map { records[$0].mark }, pen: pen)
    }

    /// The marks an edit acts on when it runs. `nil` when the mapping layer did not resolve them. An edit changes what
    /// was on the card before it, never what the program draws after it.
    private func targets(of operation: EditOperation, index: Int) -> [Int]? {
        operation.touched?.filter { candidate in
            records.indices.contains(candidate) && candidate < index && !records[candidate].mark.isEdit
                && !records[candidate].erased
        }
    }

    /// Runs an edit mark's timing with no editor plugged in, and returns `took` and any erase it caused.
    mutating func perform(
        _ operation: EditOperation, index: Int, estimate: Double, delay: Double, pace: Double, pen: PenProfile = .screen
    ) -> (took: Double, motions: [EraseMotion]) {
        switch operation.kind {
        case .turn:
            return (0, [])
        case .startOver:
            let erased = erase(everything(before: index), at: delay, brisk: true, pace: pace)
            return (max(0, erased.end - delay), erased.motions)
        default:
            break
        }

        guard let targets = targets(of: operation, index: index) else {
            return (EditTiming.took(kind: operation.kind, count: nil, estimate: estimate, pace: pace), [])
        }
        guard !targets.isEmpty else { return (0, []) }  // nothing left to change: the edit fails and takes no time

        switch operation.kind {
        case .erase:
            let erased = erase(targets, at: delay, brisk: false, pace: pace)
            return (max(0, erased.end - delay), erased.motions)
        case .move, .moveTo:
            return (glideTime(targets, pace: pace), [])
        case .scale:
            let inFigure = targets.allSatisfy { index in
                if case .part3d = records[index].mark.shape { return true }
                return false
            }
            return (inFigure ? repaintTime(targets, pace: pace, delay: delay, pen: pen) : glideTime(targets, pace: pace), [])
        case .recolor, .restyle:
            let repainted = targets.filter { index in
                switch records[index].mark.shape {
                case .stage3d, .motion3d, .camera3d:
                    return false
                default:
                    return true
                }
            }
            return (repaintTime(repainted, pace: pace, delay: delay, pen: pen), [])
        default:
            return (EditTiming.took(kind: operation.kind, count: targets.count, estimate: estimate, pace: pace), [])
        }
    }

    private func glideTime(_ targets: [Int], pace: Double) -> Double {
        targets.contains { isDrawn($0) } ? PacingConstants.glideDuration * pace : 0
    }

    /// Draws the marks again over themselves at `0.55·p`, then lifts the old strokes off. Text, dots and the like
    /// crossfade instead.
    private func repaintTime(_ targets: [Int], pace: Double, delay: Double, pen: PenProfile) -> Double {
        let repaintPace = PacingConstants.repaintPace * pace
        var time = delay
        var end = delay
        for index in targets where isDrawn(index) {
            let mark = records[index].mark
            let plan = mark.resolvedPaintedGeometry().plan(pen: pen)
            let painted = plan.duration * max(repaintPace, PacingConstants.painterPaceFloor)
            let crossfades: Bool
            switch mark.shape {
            case .text, .dot, .molecule, .highlight:
                crossfades = true
            default:
                crossfades = false
            }
            let liftAt = crossfades ? time : time + painted
            let lift = crossfades ? max(0.2, painted) : 0.08
            end = max(end, time + painted, liftAt + lift)
            let advance = mark.isDot ? PacingConstants.wholeCardDotAdvance : PacingConstants.wholeCardAdvance
            time += plan.duration * advance * repaintPace
        }
        return end - delay
    }
}
