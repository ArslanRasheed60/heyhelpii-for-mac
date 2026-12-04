import HelpiiDesign
import SwiftUI

/// `HelpiiPlanCascade { plan, startingFrom, rows }` with `shownDone` and `cascade`: the rows see the plan with its done
/// flags taken from `shownDone`, and a step's "now" waits until the done steps before it have ticked. When the plan's
/// done set grows, the new ones tick in ascending order, the first at once and then 0.09 s apart, each in `spring(0.3,
/// 0.62)`; a step no longer done leaves at once. The tick box, check and strike animate themselves.
public struct HelpiiPlanCascade<Rows: View>: View {
    let plan: HelpiiArcPlan
    let startingFrom: Set<Int>?
    let rows: (HelpiiArcPlan) -> Rows
    @ViewState private var shownDone: Set<Int>?
    @ViewState private var cascade: Task<Void, Never>?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(plan: HelpiiArcPlan, startingFrom: Set<Int>? = nil, @ViewBuilder rows: @escaping (HelpiiArcPlan) -> Rows) {
        self.plan = plan
        self.startingFrom = startingFrom
        self.rows = rows
    }

    public static var stagger: TimeInterval { 0.09 }
    public static var spring: Animation { .spring(response: 0.3, dampingFraction: 0.62) }

    /// The done steps of the plan, by index.
    public static func done(_ plan: HelpiiArcPlan) -> Set<Int> { Set(plan.steps.indices.filter { plan.steps[$0].isDone }) }

    /// What still has to tick: done and not yet shown, in order.
    public static func pending(done: Set<Int>, shown: Set<Int>) -> [Int] { done.subtracting(shown).sorted() }

    /// The plan the rows draw.
    public static func shown(_ plan: HelpiiArcPlan, shownDone: Set<Int>) -> HelpiiArcPlan {
        var steps = plan.steps
        for index in steps.indices {
            steps[index].isDone = shownDone.contains(index)
            let behind = (0..<index).contains { plan.steps[$0].isDone && !shownDone.contains($0) }
            steps[index].isNow = plan.steps[index].isNow && !behind
        }
        return HelpiiArcPlan(steps: steps)
    }

    public var body: some View {
        rows(Self.shown(plan, shownDone: shownDone ?? startingFrom ?? Self.done(plan)))
            .onAppear {
                if shownDone == nil { shownDone = startingFrom ?? Self.done(plan) }
                run()
            }
            .onChange(of: Self.done(plan)) { _, _ in run() }
            .onDisappear { cascade?.cancel() }
    }

    private func run() {
        let done = Self.done(plan)
        let shown = (shownDone ?? done).intersection(done)
        shownDone = shown
        let pending = Self.pending(done: done, shown: shown)
        cascade?.cancel()
        guard !pending.isEmpty else { return }
        if reduceMotion {
            shownDone = done
            return
        }
        cascade = Task { @MainActor in
            for (position, index) in pending.enumerated() {
                if position > 0 { try? await Task.sleep(nanoseconds: UInt64(Self.stagger * 1_000_000_000)) }
                if Task.isCancelled { return }
                _ = withAnimation(Self.spring) { shownDone?.insert(index) }
            }
        }
    }
}
