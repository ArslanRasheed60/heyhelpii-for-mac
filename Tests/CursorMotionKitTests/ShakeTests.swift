import CoreGraphics
import Foundation
import Testing

@testable import CursorMotionKit

@Suite("Shake detection")
struct ShakeTests {
    /// A left-right zigzag sampled at `spacing`, starting after the default cooldown has passed.
    private func zigzag(
        into detector: inout ShakeDetector, count: Int, amplitude: CGFloat, spacing: Double = 0.02, start: Double = 100
    ) -> Double {
        var time = start
        for index in 0..<count {
            detector.addSample(CGPoint(x: index % 2 == 0 ? 0 : amplitude, y: 0), at: time)
            time += spacing
        }
        return time - spacing
    }

    /// `0.5, 1.0, 2.0, 6, 260` and `0.016, 4`.
    @Test func detachConfiguration() {
        let configuration = ShakeDetector.Configuration.detach
        #expect(configuration.windowSeconds == 0.5)
        #expect(configuration.cooldownSeconds == 1.0)
        #expect(configuration.directionNoiseFloor == 2.0)
        #expect(configuration.reversalCountThreshold == 6)
        #expect(configuration.totalPathLengthThreshold == 260)
        #expect(configuration.minimumSampleSpacing == 0.016)
        #expect(configuration.minimumSamples == 4)
    }

    /// Hidden feature: "window 1.0, cooldown 1.5, noise 6, reversals 8, path 700". No spacing gate at.
    @Test func onboardingSkipConfiguration() {
        let configuration = ShakeDetector.Configuration.onboardingSkip
        #expect(configuration.windowSeconds == 1.0)
        #expect(configuration.cooldownSeconds == 1.5)
        #expect(configuration.directionNoiseFloor == 6)
        #expect(configuration.reversalCountThreshold == 8)
        #expect(configuration.totalPathLengthThreshold == 700)
        #expect(configuration.minimumSampleSpacing == 0)
        #expect(configuration.minimumSamples == 4)
    }

    /// Eight points are seven segments and six reversals in x; 7 × 40 = 280 ≥ 260.
    @Test func detectsAtTheThresholds() {
        var detector = ShakeDetector()
        let end = zigzag(into: &detector, count: 8, amplitude: 40)
        #expect(detector.isShaking(at: end))
    }

    @Test func fiveReversalsAreNotEnough() {
        var detector = ShakeDetector()
        let end = zigzag(into: &detector, count: 7, amplitude: 100)
        #expect(!detector.isShaking(at: end))
    }

    @Test func pathLengthBelowThresholdFails() {
        var detector = ShakeDetector()
        let end = zigzag(into: &detector, count: 8, amplitude: 37)
        #expect(!detector.isShaking(at: end))
    }

    @Test func pathLengthJustOverThresholdPasses() {
        var detector = ShakeDetector()
        let end = zigzag(into: &detector, count: 8, amplitude: 37.2)
        #expect(detector.isShaking(at: end))
    }

    /// `reversalsX + reversalsY >= 6`: each axis is counted separately and they add.
    @Test func reversalsAddAcrossAxes() {
        var detector = ShakeDetector()
        var time = 100.0
        // A diagonal zigzag reverses both axes at once: four segments give three reversals on each axis.
        for index in 0..<5 {
            let coordinate: CGFloat = index % 2 == 0 ? 0 : 60
            detector.addSample(CGPoint(x: coordinate, y: coordinate), at: time)
            time += 0.02
        }
        #expect(detector.samples.count == 5)
        #expect(detector.isShaking(at: time - 0.02))
    }

    /// "if `|Δ| > 2.0`" moves at or under the floor do not change direction, though they still add path length.
    @Test func noiseDoesNotReverse() {
        var detector = ShakeDetector()
        let end = zigzag(into: &detector, count: 8, amplitude: 2)
        #expect(!detector.isShaking(at: end))

        var justOver = ShakeDetector()
        var time = 100.0
        for index in 0..<8 {
            // Add a long y run so the path passes, with x just above the floor reversing.
            justOver.addSample(CGPoint(x: index % 2 == 0 ? 0 : 2.5, y: CGFloat(index) * 50), at: time)
            time += 0.02
        }
        #expect(justOver.isShaking(at: time - 0.02))
    }

    /// A small move between reversals keeps the previous direction: a noise step does not reset the count.
    @Test func noiseKeepsThePreviousDirection() {
        var detector = ShakeDetector()
        let xs: [CGFloat] = [0, 100, 101, 0, 100, 0, 100, 0, 100]
        var time = 100.0
        for x in xs {
            detector.addSample(CGPoint(x: x, y: 0), at: time)
            time += 0.02
        }
        // Reversals: 100→101 is noise, so 101→0, 0→100, 100→0, 0→100, 100→0, 0→100 are six.
        #expect(detector.isShaking(at: time - 0.02))
    }

    /// "Require ≥ 4 samples".
    @Test func needsFourSamples() {
        var detector = ShakeDetector(
            configuration: ShakeDetector.Configuration(
                windowSeconds: 1, cooldownSeconds: 0, directionNoiseFloor: 0, reversalCountThreshold: 0,
                totalPathLengthThreshold: 0, minimumSampleSpacing: 0))
        detector.addSample(.zero, at: 100)
        detector.addSample(CGPoint(x: 1, y: 0), at: 100.1)
        detector.addSample(CGPoint(x: 2, y: 0), at: 100.2)
        #expect(!detector.isShaking(at: 100.2))
        detector.addSample(CGPoint(x: 3, y: 0), at: 100.3)
        #expect(detector.isShaking(at: 100.3))
    }

    /// "keep samples spaced ≥ 0.016 s".
    @Test func samplesAreSpaced() {
        var detector = ShakeDetector()
        detector.addSample(.zero, at: 100)
        detector.addSample(CGPoint(x: 1, y: 0), at: 100.015)
        #expect(detector.samples.count == 1)
        detector.addSample(CGPoint(x: 1, y: 0), at: 100.016)
        #expect(detector.samples.count == 2)
    }

    /// Window 0.5: older samples drop. A sample exactly at the cutoff stays.
    @Test func windowDropsOldSamples() {
        var detector = ShakeDetector()
        detector.addSample(.zero, at: 100)
        detector.addSample(.zero, at: 100.25)
        detector.addSample(.zero, at: 100.5)
        #expect(detector.samples.map(\.time) == [100, 100.25, 100.5])
        detector.addSample(.zero, at: 100.75)
        #expect(detector.samples.map(\.time) == [100.25, 100.5, 100.75])
    }

    /// "≥ 1.0 s since the last detection". Detection stamps the time and clears samples.
    @Test func cooldownAndClear() {
        var detector = ShakeDetector()
        let end = zigzag(into: &detector, count: 8, amplitude: 50)
        #expect(detector.isShaking(at: end))
        detector.markDetected(at: 200)
        #expect(detector.samples.isEmpty)
        #expect(detector.lastDetectedAt == 200)

        _ = zigzag(into: &detector, count: 8, amplitude: 50, start: 200.25)
        #expect(!detector.isShaking(at: 200.5))
        #expect(!detector.isShaking(at: 200.999))
        #expect(detector.isShaking(at: 201))
    }

    /// "a 44×44 global rect centred on the body".
    @Test func detachRect() {
        let display = CursorDisplay(frame: CGRect(x: 0, y: 0, width: 1440, height: 900))
        let rect = ShakeDetector.detachRect(bodyLocal: CGPoint(x: 100, y: 200), display: display)
        #expect(rect == CGRect(x: 78, y: 678, width: 44, height: 44))
    }
}
