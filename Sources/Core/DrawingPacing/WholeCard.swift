/// A program drawn in one go: no pacer, no flights, no voice.
///
/// No product path uses this yet; it would need a lesson record.
public struct WholeCardReport: Sendable, Equatable {
    public struct Mark: Sendable, Equatable {
        public var index: Int
        public var mark: PacedMark
        /// `nil` when `__turn` or an earlier edit skipped it.
        public var schedule: PaintedSchedule?
        public var pace: Double
    }

    public var marks: [Mark] = []
    public var errors: [String] = []
    public var warnings: [String] = []
    public var erasures: [EraseMotion] = []
    public var visibleCount = 0
    public var inkCount = 0

    init(run: ProgramRun, releasedIndices: Set<Int>?, hooks: DrawingSession.Hooks) {
        var ledger = CardLedger()
        ledger.records = run.output.marks.map { MarkRecord(mark: $0) }
        Self.dropUndrawn(&ledger, releasedIndices: releasedIndices)

        for index in ledger.records.indices {
            guard let operation = ledger.records[index].mark.editOperation, operation.kind != .turn else { continue }
            let mark = ledger.records[index].mark
            if let hook = hooks.planEdit, let estimate = hook(mark, index) {
                ledger.records[index].mark.editEstimate = estimate
            } else if mark.editEstimate == nil {
                ledger.records[index].mark.editEstimate = ledger.plannedEstimate(for: operation, index: index)
            }
        }

        var stepTotals: [StepKey: Double] = [:]
        for record in ledger.records {
            stepTotals[record.mark.stepKey, default: 0] += Self.estimate(record.mark)
        }

        var clock = PacingConstants.wholeCardStartClock
        var lastStep: StepKey?
        for index in ledger.records.indices {
            let mark = ledger.records[index].mark
            if ledger.records[index].skip {
                ledger.records[index].passed = true
                marks.append(Mark(index: index, mark: mark, schedule: nil, pace: 1))
                continue
            }
            let key = mark.stepKey
            let total = stepTotals[key] ?? 0
            let pace = min(1, PacingConstants.wholeCardStepBudget / (total != 0 ? total : 1))
            if mark.step != nil, let last = lastStep, last != key { clock += PacingConstants.wholeCardStepGap }
            if mark.step != nil { lastStep = key }

            let plan: PaintPlan
            if let operation = mark.editOperation {
                let took: Double
                if operation.kind == .turn {
                    took = 0
                } else if let perform = hooks.performEdit {
                    let outcome = perform(mark, index, clock, pace)
                    took = outcome.took
                    for erased in outcome.erased where ledger.records.indices.contains(erased) {
                        ledger.records[erased].erased = true
                        ledger.records[erased].skip = true
                    }
                } else {
                    let outcome = ledger.perform(
                        operation, index: index, estimate: mark.editEstimate ?? 0.3, delay: clock, pace: pace)
                    took = outcome.took
                    erasures += outcome.motions
                }
                plan = PaintPlan(steps: [], duration: took / max(pace, PacingConstants.painterPaceFloor))
            } else {
                plan = mark.resolvedPaintedGeometry().plan()
            }

            let schedule = PaintedSchedule(plan: plan, start: clock, pace: pace, declaredAt: 0)
            ledger.records[index].placed = schedule.placed
            ledger.records[index].hasNodes = !schedule.animations.isEmpty
            ledger.records[index].released = true
            marks.append(Mark(index: index, mark: mark, schedule: schedule, pace: pace))

            let advanceFactor = mark.isDot ? PacingConstants.wholeCardDotAdvance : PacingConstants.wholeCardAdvance
            clock += plan.clockShift + plan.duration * advanceFactor * pace
        }

        errors = run.error.map { [$0] } ?? []
        warnings = run.output.warnings
        visibleCount = ledger.visibleCount
        inkCount = ledger.inkCount
    }

    /// `est(m)`: the budget a step is measured against.
    public static func estimate(_ mark: PacedMark) -> Double {
        switch mark.shape {
        case .dot:
            return 0.05
        case .text(let text), .label3d(let text):
            return 0.3 + Double(text.utf16.count) * 0.01
        case .molecule:
            return 0.6
        case .part3d, .stage3d:
            return 0.12
        case .motion3d, .camera3d, .tick3d:
            return 0
        case .edit:
            return mark.editEstimate ?? 0.3
        default:
            return 0.3
        }
    }

    /// A program drawn whole keeps what its live drawing did at each `__turn(n, keep)`.
    ///
    /// Without a release record, a `keep` reused by a later continuation would also skip marks that were really drawn.
    /// With `releasedIndices` those marks stay.
    private static func dropUndrawn(_ ledger: inout CardLedger, releasedIndices: Set<Int>?) {
        for index in ledger.records.indices {
            guard let operation = ledger.records[index].mark.editOperation, operation.kind == .turn,
                let keep = operation.keep, max(0, keep) < index
            else { continue }
            for earlier in max(0, keep)..<index {
                if ledger.records[earlier].mark.isTurnMark { continue }
                if releasedIndices?.contains(earlier) == true { continue }
                ledger.records[earlier].skip = true
                ledger.records[earlier].erased = true
                ledger.records[earlier].dropped = true
            }
        }
    }
}
