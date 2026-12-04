import CoreGraphics
import Foundation

/// Counts direction reversals and path length over a sliding window of pointer samples.
public struct ShakeDetector: Sendable, Hashable {
    public struct Configuration: Sendable, Hashable {
        public var windowSeconds: Double
        public var cooldownSeconds: Double
        public var directionNoiseFloor: CGFloat
        public var reversalCountThreshold: Int
        public var totalPathLengthThreshold: CGFloat
        /// Samples closer together than this are ignored.
        public var minimumSampleSpacing: Double
        public var minimumSamples: Int

        public init(
            windowSeconds: Double, cooldownSeconds: Double, directionNoiseFloor: CGFloat, reversalCountThreshold: Int,
            totalPathLengthThreshold: CGFloat, minimumSampleSpacing: Double, minimumSamples: Int = 4
        ) {
            self.windowSeconds = windowSeconds
            self.cooldownSeconds = cooldownSeconds
            self.directionNoiseFloor = directionNoiseFloor
            self.reversalCountThreshold = reversalCountThreshold
            self.totalPathLengthThreshold = totalPathLengthThreshold
            self.minimumSampleSpacing = minimumSampleSpacing
            self.minimumSamples = minimumSamples
        }

        public static let detach = Configuration(
            windowSeconds: 0.5, cooldownSeconds: 1.0, directionNoiseFloor: 2.0, reversalCountThreshold: 6,
            totalPathLengthThreshold: 260, minimumSampleSpacing: 0.016)

        /// The onboarding-skip gesture. The census finds no live caller of its detector, so nothing here drives it.
        public static let onboardingSkip = Configuration(
            windowSeconds: 1.0, cooldownSeconds: 1.5, directionNoiseFloor: 6, reversalCountThreshold: 8,
            totalPathLengthThreshold: 700, minimumSampleSpacing: 0)
    }

    public struct Sample: Sendable, Hashable {
        public var location: CGPoint
        public var time: Double
    }

    public let configuration: Configuration
    public private(set) var samples: [Sample] = []
    public private(set) var lastSampleTime = 0.0
    public private(set) var lastDetectedAt = 0.0

    public init(configuration: Configuration = .detach) {
        self.configuration = configuration
    }

    public mutating func addSample(_ location: CGPoint, at time: Double) {
        guard time - lastSampleTime >= configuration.minimumSampleSpacing else { return }
        lastSampleTime = time
        samples.append(Sample(location: location, time: time))
        let cutoff = time - configuration.windowSeconds
        if let firstKept = samples.firstIndex(where: { cutoff <= $0.time }) {
            samples.removeFirst(firstKept)
        } else {
            samples.removeAll()
        }
    }

    /// Without the enabled, idle and on-screen gates the caller holds.
    public func isShaking(at time: Double) -> Bool {
        guard samples.count >= configuration.minimumSamples else { return false }
        guard time - lastDetectedAt >= configuration.cooldownSeconds else { return false }
        var pathLength: CGFloat = 0
        var reversalsX = 0
        var reversalsY = 0
        var directionX = 0
        var directionY = 0
        for index in 1..<samples.count {
            let delta = samples[index].location - samples[index - 1].location
            pathLength += delta.length
            Self.count(delta.dx, floor: configuration.directionNoiseFloor, direction: &directionX, reversals: &reversalsX)
            Self.count(delta.dy, floor: configuration.directionNoiseFloor, direction: &directionY, reversals: &reversalsY)
        }
        return reversalsX + reversalsY >= configuration.reversalCountThreshold
            && pathLength >= configuration.totalPathLengthThreshold
    }

    private static func count(_ delta: CGFloat, floor: CGFloat, direction: inout Int, reversals: inout Int) {
        guard abs(delta) > floor else { return }
        let next = delta > 0 ? 1 : -1
        if direction != 0, next != direction { reversals += 1 }
        direction = next
    }

    /// Stamps the cooldown and forgets the samples.
    public mutating func markDetected(at time: Double) {
        lastDetectedAt = time
        samples.removeAll()
    }

    /// The 44 × 44 global rect centred on the body, handed to detach.
    public static func detachRect(bodyLocal: CGPoint, display: CursorDisplay) -> CGRect {
        let side = CursorConstants.shakeRectSide
        let center = display.global(fromLocal: bodyLocal)
        return CGRect(x: center.x - side / 2, y: center.y - side / 2, width: side, height: side)
    }
}
