import Foundation

/// Plan animation data for the view layer. Springs are (response, dampingFraction).
public enum PlanMotion {
    public struct Spring: Equatable, Sendable {
        public var response: Double
        public var dampingFraction: Double

        public init(response: Double, dampingFraction: Double) {
            self.response = response
            self.dampingFraction = dampingFraction
        }
    }

    public static let rowStagger: TimeInterval = 0.09
    public static let tickingHoldTail: TimeInterval = 0.35 + 0.35
    public static let toAnswerSpring = Spring(response: 0.42, dampingFraction: 0.82)
    public static let answerHold: TimeInterval = 1.35
    public static let toGoneSpring = Spring(response: 0.42, dampingFraction: 0.86)
    public static let goneHold: TimeInterval = 0.12
    public static let cascadeSpring = Spring(response: 0.3, dampingFraction: 0.62)
    public static let strikeEaseOut: TimeInterval = 0.26
    public static let strikeDelay: TimeInterval = 0.08

    public static let tickBoxSize: Double = 15
    public static let tickBoxCornerRadius: Double = 4
    public static let checkLineWidths: (Double, Double) = (2, 1.4)
    public static let strikeHeight: Double = 1.2
    public static let foldOffsets: (Double, Double) = (8, -6)

    public enum FoldPhase: String, Sendable { case ticking, answer, gone }

    /// Timeline of the plan folding into the answer.
    public struct FoldStep: Equatable, Sendable {
        public var phase: FoldPhase
        /// Seconds after the fold began at which this phase is entered.
        public var at: TimeInterval
        public var spring: Spring?
    }

    public static func tickingHold(remainingRows: Int) -> TimeInterval {
        Double(max(0, remainingRows)) * rowStagger + tickingHoldTail
    }

    public static func foldTimeline(remainingRows: Int) -> [FoldStep] {
        let answerAt = tickingHold(remainingRows: remainingRows)
        return [
            FoldStep(phase: .ticking, at: 0, spring: nil),
            FoldStep(phase: .answer, at: answerAt, spring: toAnswerSpring),
            FoldStep(phase: .gone, at: answerAt + answerHold, spring: toGoneSpring),
        ]
    }

    /// When `onFinished` fires.
    public static func foldDuration(remainingRows: Int) -> TimeInterval {
        tickingHold(remainingRows: remainingRows) + answerHold + goneHold
    }

    /// Time at which each row of a cascade ticks.
    public static func cascadeTimes(rows: Int) -> [TimeInterval] {
        (0..<max(0, rows)).map { Double($0) * rowStagger }
    }
}
