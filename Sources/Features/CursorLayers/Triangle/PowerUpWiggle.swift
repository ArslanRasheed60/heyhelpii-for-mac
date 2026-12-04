import CoreGraphics
import Foundation

/// A skill added or removed animates the cursor.
public enum PowerUpWiggle {
    public enum Direction: Int, Sendable, Hashable {
        case added = 0
        case removed = 1
    }

    /// One cubic keyframe: the value reached and the length of its own segment.
    public struct Keyframe: Sendable, Hashable {
        public var value: Double
        public var duration: Double

        public init(_ value: Double, _ duration: Double) {
            self.value = value
            self.duration = duration
        }
    }

    public struct Tracks: Sendable, Hashable {
        public var scale: [Keyframe]
        public var angle: [Keyframe]
        public var yOffset: [Keyframe]
        public var xOffset: [Keyframe]

        public var duration: Double {
            [scale, angle, yOffset, xOffset].map { $0.reduce(0) { $0 + $1.duration } }.max() ?? 0
        }
    }

    public static func tracks(_ direction: Direction) -> Tracks {
        switch direction {
        case .added:
            Tracks(
                scale: [.init(0.82, 0.04), .init(1.45, 0.14), .init(1.12, 0.18), .init(1, 0.30)],
                angle: [.init(0, 0.04), .init(-7, 0.10), .init(5, 0.12), .init(-2, 0.10), .init(0, 0.26)],
                yOffset: [.init(-7, 0.04), .init(-11, 0.12), .init(5, 0.26), .init(0, 0.24)],
                xOffset: [.init(0, 0.04), .init(2, 0.10), .init(-1, 0.14), .init(0, 0.28)])
        case .removed:
            Tracks(
                scale: [.init(1, 0.04), .init(0.84, 0.12), .init(0.94, 0.12), .init(1, 0.22)],
                angle: [.init(0, 0.04), .init(7, 0.08), .init(-8, 0.10), .init(3, 0.08), .init(0, 0.18)],
                yOffset: [.init(0, 0.04), .init(-2, 0.10), .init(2, 0.14), .init(0, 0.20)],
                xOffset: [.init(0, 0.04), .init(-2, 0.08), .init(2, 0.10), .init(0, 0.20)])
        }
    }

    public static let maximumBias = 0.42
    public static let minimumBias = -0.18
    public static let addedBiasStep = 0.09
    public static let removedBiasStep = 0.1
    public static let biasSpringResponse = 0.24
    public static let biasSpringDamping = 0.76
    public static let biasSettleDelay = 0.85
    public static let biasSettleDuration = 1.05

    public static func nextBias(_ bias: Double, direction: Direction) -> Double {
        switch direction {
        case .added: min(maximumBias, bias + addedBiasStep)
        case .removed: max(minimumBias, bias - removedBiasStep)
        }
    }

    public struct Values: Sendable, Hashable {
        public var scale: Double = 1
        public var angle: Double = 0
        public var xOffset: Double = 0
        public var yOffset: Double = 0

        public init() {}
    }
}
