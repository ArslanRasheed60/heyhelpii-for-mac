import Combine
import CoreGraphics
import CursorMotionKit
import QuartzCore
import Testing

@testable import CursorLayers

private typealias G = WaveformBarsGeometry

@Suite struct WaveformGeometryTests {
    @Test func layoutConstants() {
        let scope = LayerTestScope()
        defer { scope.end() }
        #expect(G.barCount == 5)
        #expect(G.barWidth == 2)
        #expect(G.barGap == 2)
        #expect(G.barPitch == 4)
        #expect(G.totalWidth == 18)
        #expect(G.swiftUIFrame == CGSize(width: 18, height: 14.5))
        #expect(G.viewSize == CGSize(width: 58, height: 54.5))
        #expect(G.restingHeight == 3.75)
    }

    @Test func barXPositionsCentreOnTheView() {
        let scope = LayerTestScope()
        defer { scope.end() }
        #expect((0..<5).map { G.barX($0, midX: 29) } == [21, 25, 29, 33, 37])
    }

    @Test func levelMappingVectors() {
        let scope = LayerTestScope()
        defer { scope.end() }
        #expect(G.heights(level: 0).allSatisfy { $0 == 3.75 })
        #expect(G.heights(level: 0.008).allSatisfy { $0 == 3.75 })
        #expect(G.heights(level: 1) == [7.75, 10.75, 13.75, 10.75, 7.75])
        // a = 0.192, b = 0.5472, c = b^0.76
        let c = pow(0.5472, 0.76)
        let heights = G.heights(level: 0.2)
        #expect(close(heights[2], 10 * c + 3.75, tolerance: 1e-9))
        #expect(close(heights[0], 10 * c * 0.4 + 3.75, tolerance: 1e-9))
        #expect(close(G.easedLevel(0.008 + 1 / 2.85), 1, tolerance: 1e-9))  // the gain saturates here
    }

    @Test func maximumVisualHeightIsTheSwiftUIFrame() {
        let scope = LayerTestScope()
        defer { scope.end() }
        #expect(G.height(level: 1, bar: 2) + G.headroom == G.swiftUIFrame.height)
    }

    @Test func breathKeyframes() {
        let scope = LayerTestScope()
        defer { scope.end() }
        let values = G.breathValues
        #expect(values.count == 49)
        #expect(close(values[0], 0, tolerance: 1e-12))
        #expect(close(values[12], 0.75, tolerance: 1e-9))
        #expect(close(values[36], -0.75, tolerance: 1e-9))
        #expect(close(values[48], 0, tolerance: 1e-9))
        #expect(G.breathKeyTimes.first == 0)
        #expect(G.breathKeyTimes.last == 1)
        #expect(close(G.breathDuration, 1.7453, tolerance: 1e-4))
    }

    @Test func breathOffsetKeepsWindowsInPhaseAndLeadsEachBar() {
        let scope = LayerTestScope()
        defer { scope.end() }
        let t = 100.0
        let duration = G.breathDuration
        let expected = duration * (t * 3.6).truncatingRemainder(dividingBy: 2 * .pi) / (2 * .pi)
        #expect(close(G.breathTimeOffset(wallClock: t, bar: 0), expected))
        let next = G.breathTimeOffset(wallClock: t, bar: 1)
        let step = duration * 0.35 / (2 * .pi)
        let difference = (next - expected).truncatingRemainder(dividingBy: duration)
        #expect(close(difference < 0 ? difference + duration : difference, step, tolerance: 1e-9))
    }
}

@Suite struct WaveformLayersTests {
    private func make() -> (WaveformBarsLayers, ManualCursorScheduler) {
        let scheduler = ManualCursorScheduler(now: 50)
        let bars = WaveformBarsLayers(scheduler: scheduler, wallClock: { 1000 })
        bars.layout(bounds: CGRect(x: 0, y: 0, width: 58, height: 54.5))
        return (bars, scheduler)
    }

    @Test func construction() {
        let scope = LayerTestScope()
        defer { scope.end() }
        let (bars, _) = make()
        #expect(bars.barLayers.count == 5)
        #expect(bars.glowContainer.shadowOpacity == 0.6)
        #expect(bars.glowContainer.shadowRadius == 6)
        #expect(bars.glowContainer.shadowOffset == .zero)
        for (index, bar) in bars.barLayers.enumerated() {
            #expect(bar.bounds == CGRect(x: 0, y: 0, width: 2, height: 3.75))
            #expect(bar.contentsCenter == CGRect(x: 0, y: 0.4, width: 1, height: 0.2))
            #expect(bar.position == CGPoint(x: 21 + CGFloat(index) * 4, y: 27.25))
        }
    }

    @Test func barImageIsTwoByFourPointsAtTwiceTheBackingScale() throws {
        let scope = LayerTestScope()
        defer { scope.end() }
        let (bars, _) = make()
        bars.setTint(.green, backingScale: 2)
        let image = try #require(bars.barImage)
        #expect(image.width == 8)
        #expect(image.height == 16)
        #expect(bars.barLayers[0].contentsScale == 4)
        #expect(bars.glowContainer.shadowColor == OverlayCursorColorChoice.green.cgColor)
        let first = image
        bars.setTint(.green, backingScale: 2)
        #expect(bars.barImage === first)  // unchanged inputs do not re-render
        bars.setTint(.green, backingScale: 1)
        #expect(bars.barImage?.width == 4)
    }

    @Test func animatedLevelAddsAdditiveEaseWithSerialKeys() throws {
        let scope = LayerTestScope()
        defer { scope.end() }
        let (bars, _) = make()
        bars.apply(level: 1, animated: true)
        #expect(bars.barLayers[2].bounds.height == 13.75)
        #expect(bars.levelEaseSerialNumber == 5)
        let ease = try #require(basic(bars.barLayers[2], WaveformBarsLayers.levelEaseKey(serial: 3)))
        #expect(ease.keyPath == "bounds.size.height")
        #expect(ease.isAdditive)
        #expect(number(ease.fromValue) == 3.75 - 13.75)
        #expect(number(ease.toValue) == 0)
        #expect(close(ease.duration, 0.08))
        #expect(close(ease.beginTime, 50))
    }

    @Test func unanimatedOrUnchangedLevelsAddNothing() {
        let scope = LayerTestScope()
        defer { scope.end() }
        let (bars, _) = make()
        bars.apply(level: 1, animated: false)
        #expect(bars.barLayers[2].bounds.height == 13.75)
        #expect(bars.barLayers[2].animationKeys() == nil)
        bars.apply(level: 1, animated: true)
        #expect(bars.barLayers[2].animationKeys() == nil)
        #expect(bars.levelEaseSerialNumber == 0)
    }

    @Test func idleBreathIsAdditiveAndPhaseLocked() throws {
        let scope = LayerTestScope()
        defer { scope.end() }
        let (bars, _) = make()
        bars.startIdleBreath()
        for (index, bar) in bars.barLayers.enumerated() {
            let breath = try #require(keyframes(bar, WaveformBarsLayers.idleBreathKey))
            #expect(breath.keyPath == "bounds.size.height")
            #expect(breath.isAdditive)
            #expect(breath.values?.count == 49)
            #expect(breath.keyTimes?.count == 49)
            #expect(breath.calculationMode == .linear)
            #expect(breath.repeatCount == .infinity)
            #expect(breath.isRemovedOnCompletion == false)
            #expect(close(breath.duration, G.breathDuration))
            #expect(close(breath.beginTime, 50))
            #expect(close(breath.timeOffset, G.breathTimeOffset(wallClock: 1000, bar: index)))
        }
        bars.startIdleBreath()
        #expect(bars.barLayers[0].animationKeys() == [WaveformBarsLayers.idleBreathKey])
    }

    @Test func subscriptionAppliesFirstValueQuietlyAndDeduplicates() {
        let scope = LayerTestScope()
        defer { scope.end() }
        let (bars, _) = make()
        let model = CursorAudioLevelModel(level: 0.1)
        bars.subscribe(to: model) { true }
        let first = G.height(level: 0.1, bar: 2)
        #expect(bars.barLayers[2].bounds.height == first)
        #expect(bars.levelEaseSerialNumber == 0)
        model.level = 0.1
        #expect(bars.levelEaseSerialNumber == 0)
        model.level = 1
        #expect(bars.levelEaseSerialNumber == 5)
        bars.subscribe(to: model) { true }  // same object, no re-application
        #expect(bars.levelEaseSerialNumber == 5)
    }
}
