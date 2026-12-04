import CoreGraphics
import CursorMotionKit
import QuartzCore
import Testing

@testable import CursorLayers

private typealias H = VoiceWaveformHistory

@Suite struct VoiceWaveformTests {
    @Test func capacityRule() {
        let scope = LayerTestScope()
        defer { scope.end() }
        #expect(H.capacity(width: 10) == 8)
        #expect(H.capacity(width: 32) == 8)
        #expect(H.capacity(width: 100) == 25)
        #expect(H.capacity(width: 103) == 25)
    }

    @Test func historyClampsAndDropsOldest() {
        let scope = LayerTestScope()
        defer { scope.end() }
        var history = H()
        history.append(2, width: 10)
        history.append(-1, width: 10)
        #expect(history.levels == [1, 0])
        for _ in 0..<10 { history.append(0.5, width: 10) }
        #expect(history.levels.count == 8)
    }

    @Test func barFrameVectors() {
        let scope = LayerTestScope()
        defer { scope.end() }
        #expect(H.barFrame(index: 0, level: 0, viewHeight: 40) == CGRect(x: 0, y: 18.5, width: 2, height: 3))
        #expect(H.barFrame(index: 3, level: 1, viewHeight: 40) == CGRect(x: 12, y: 10, width: 2, height: 20))
        #expect(H.alpha(level: 0) == 0.55)
        #expect(close(H.alpha(level: 1), 1))
    }

    @Test func layersSampleOnATimerOnlyWhileRunning() {
        let scope = LayerTestScope()
        defer { scope.end() }
        let scheduler = ManualCursorScheduler()
        var level: CGFloat = 0.5
        var alphas: [CGFloat] = []
        let waveform = VoiceWaveformLayers(
            scheduler: scheduler,
            themeColor: { alpha in
                alphas.append(alpha)
                return CGColor(gray: 1, alpha: alpha)
            },
            currentLevel: { level })
        waveform.resized(to: CGSize(width: 40, height: 40))
        scheduler.advance(by: 1)
        #expect(waveform.barLayers.isEmpty)  // not running
        waveform.setRunning(true)
        scheduler.advance(by: 0.05)
        #expect(waveform.barLayers.count == 1)
        #expect(waveform.barLayers[0].frame == H.barFrame(index: 0, level: 0.5, viewHeight: 40))
        #expect(waveform.barLayers[0].cornerRadius == 1)
        #expect(alphas.last == H.alpha(level: 0.5))
        #expect(waveform.barLayers[0].animation(forKey: "voiceWaveform.enterOpacity") != nil)
        level = 1
        scheduler.advance(by: 0.05)
        #expect(waveform.barLayers.count == 2)
        scheduler.advance(by: 1)
        #expect(waveform.barLayers.count == H.capacity(width: 40))  // capped at 10
        waveform.setRunning(false)
        let count = waveform.history.levels
        scheduler.advance(by: 1)
        #expect(waveform.history.levels == count)
    }

    @Test func shrinkingRemovesExtraBarsAndAHeightChangeIsUnanimated() {
        let scope = LayerTestScope()
        defer { scope.end() }
        let scheduler = ManualCursorScheduler()
        let waveform = VoiceWaveformLayers(
            scheduler: scheduler, themeColor: { CGColor(gray: 1, alpha: $0) }, currentLevel: { 0 })
        waveform.resized(to: CGSize(width: 100, height: 40))
        for _ in 0..<25 { waveform.sample() }
        #expect(waveform.barLayers.count == 25)
        waveform.resized(to: CGSize(width: 100, height: 60))
        #expect(waveform.barLayers[0].frame.midY == 30)
    }
}

@Suite struct ShimmerSweepTests {
    @Test func gradientAndSweepMatchTheContract() throws {
        let scope = LayerTestScope()
        defer { scope.end() }
        let shimmer = ShimmerSweepLayers(peakWhiteOpacity: 0.4, sweepDurationSeconds: 1.8)
        shimmer.update(bounds: CGRect(x: 0, y: 0, width: 200, height: 40))
        #expect(shimmer.root.masksToBounds)
        let gradient = shimmer.gradient
        #expect(gradient.startPoint == CGPoint(x: 0, y: 0.5))
        #expect(gradient.endPoint == CGPoint(x: 1, y: 0.5))
        let colors = try #require(gradient.colors as? [CGColor])
        #expect(colors.map(\.alpha) == [0, 0.4, 0])
        #expect(gradient.bounds.size == CGSize(width: 300, height: 40))
        #expect(gradient.position == CGPoint(x: 100 - 300, y: 20))
        let sweep = try #require(basic(gradient, ShimmerSweepLayers.key))
        #expect(sweep.keyPath == "position.x")
        #expect(number(sweep.fromValue) == -200)
        #expect(number(sweep.toValue) == 400)
        #expect(close(sweep.duration, 1.8))
        #expect(sweep.repeatCount == .infinity)
        #expect(sweep.isRemovedOnCompletion == false)
    }

    @Test func restartsOnlyOnASizeChange() throws {
        let scope = LayerTestScope()
        defer { scope.end() }
        let shimmer = ShimmerSweepLayers(peakWhiteOpacity: 0.4, sweepDurationSeconds: 1)
        shimmer.update(bounds: CGRect(x: 0, y: 0, width: 200, height: 40))
        shimmer.update(bounds: CGRect(x: 0, y: 0, width: 200, height: 40))
        #expect(number(try #require(basic(shimmer.gradient, ShimmerSweepLayers.key)).toValue) == 400)
        shimmer.update(bounds: CGRect(x: 0, y: 0, width: 100, height: 40))
        #expect(number(try #require(basic(shimmer.gradient, ShimmerSweepLayers.key)).toValue) == 200)
    }
}
