import CoreGraphics
import CursorMotionKit
import QuartzCore
import Testing

@testable import CursorLayers

private typealias K = ThinkingDotsLayers.Key
private typealias G = ThinkingDotsGeometry

private final class Rig {
    let scheduler = ManualCursorScheduler(now: 100)
    let dots: ThinkingDotsLayers
    var holds: [Bool] = []

    init() {
        dots = ThinkingDotsLayers(scheduler: scheduler)
        dots.layout(bounds: CGRect(x: 0, y: 0, width: 64, height: 64), isYDown: true)
        dots.onCursorBodyHoldChange = { [unowned self] in self.holds.append($0) }
        dots.configure(isThinking: false, mergesIntoTriangleWhenDone: true, tint: .blue, isInWindow: true)
    }

    func think() { dots.configure(isThinking: true, mergesIntoTriangleWhenDone: true, tint: .blue, isInWindow: true) }

    func stop(merges: Bool = true, inWindow: Bool = true) {
        dots.configure(isThinking: false, mergesIntoTriangleWhenDone: merges, tint: .blue, isInWindow: inWindow)
    }
}

@Suite struct ThinkingDotsLayersTests {
    @Test func constructionMatchesTheContract() {
        let scope = LayerTestScope()
        defer { scope.end() }
        let rig = Rig()
        let dots = rig.dots
        #expect(dots.dotLayers.count == 3)
        for dot in dots.dotLayers {
            #expect(close(dot.bounds.width, 4.6))
            #expect(close(dot.bounds.height, 4.6))
            #expect(dot.opacity == 0)
        }
        #expect(dots.joinedShapeLayer.opacity == 0)
        #expect(dots.glowContainer.shadowOpacity == 1)
        #expect(dots.glowContainer.shadowRadius == 8)
        #expect(dots.glowContainer.shadowOffset == .zero)
        #expect(dots.glowContainer.masksToBounds == false)
        #expect(dots.glowContainer.sublayers?.count == 4)
        #expect(ThinkingDotsLayers.viewSize == CGSize(width: 64, height: 64))
        #expect(ThinkingDotsLayers.swiftUIFrame == CGSize(width: 24, height: 24))
    }

    @Test func tintGoesToFillAndShadow() {
        let scope = LayerTestScope()
        defer { scope.end() }
        let rig = Rig()
        rig.dots.configure(isThinking: false, mergesIntoTriangleWhenDone: true, tint: .red, isInWindow: true)
        let red = OverlayCursorColorChoice.red.cgColor
        #expect(rig.dots.glowContainer.shadowColor == red)
        #expect(rig.dots.joinedShapeLayer.fillColor == red)
        #expect(rig.dots.dotLayers.allSatisfy { $0.fillColor == red })
    }

    @Test func firstConfigureNotThinkingDoesNotHold() {
        let scope = LayerTestScope()
        defer { scope.end() }
        let rig = Rig()
        #expect(rig.dots.isHoldingCursorBody == false)
        #expect(rig.holds.isEmpty)
    }

    @Test func thinkingHoldsAndStartsWithSplitThenOrbit() {
        let scope = LayerTestScope()
        defer { scope.end() }
        let rig = Rig()
        rig.think()
        #expect(rig.holds == [true])
        #expect(rig.dots.isLoopRunning)
        #expect(rig.dots.hasPlayedSplitThisTurn)
        #expect(close(rig.dots.loopStartLayerTime, 100.5))
        #expect(rig.dots.joinedShapeLayer.opacity == 0)
        for (index, dot) in rig.dots.dotLayers.enumerated() {
            #expect(dot.opacity == 1)
            #expect(close(dot.position, rig.dots.layerPoint(G.polar(radius: 8.2, slot: index))))
            #expect(CATransform3DIsIdentity(dot.transform))
        }
    }

    @Test func splitKeyframesMatchTheTimeline() throws {
        let scope = LayerTestScope()
        defer { scope.end() }
        let rig = Rig()
        rig.think()
        let joined = rig.dots.joinedShapeLayer
        let path = try #require(keyframes(joined, K.joinedPath))
        #expect(path.keyPath == "path")
        #expect(path.values?.count == 20)
        #expect(path.calculationMode == .linear)
        #expect(close(path.duration, 0.31))
        #expect(close(path.beginTime, 100))
        let opacity = try #require(keyframes(joined, K.joinedOpacity))
        #expect(numbers(opacity.values) == [1, 0])
        #expect(doubles(opacity.keyTimes) == [0, 0.62, 1])
        #expect(opacity.calculationMode == .discrete)
        #expect(close(opacity.duration, 0.5))

        for dot in rig.dots.dotLayers {
            let dotOpacity = try #require(keyframes(dot, K.dotOpacity))
            #expect(numbers(dotOpacity.values) == [0, 1])
            #expect(doubles(dotOpacity.keyTimes) == [0, 0.62, 1])
            #expect(close(dotOpacity.duration, 0.5))
            let settle = try #require(keyframes(dot, K.settlePosition))
            #expect(settle.values?.count == 12)
            #expect(close(settle.duration, 0.19))
            #expect(close(settle.beginTime, 100.31))
            #expect(settle.fillMode == .backwards)
            let settleTransform = try #require(keyframes(dot, K.settleTransform))
            #expect(close(settleTransform.duration, 0.19))
            #expect(settleTransform.fillMode == .backwards)
            let first = try #require(settleTransform.values?.first as? NSValue).caTransform3DValue
            #expect(close(first.m11, 0.92))
            #expect(close(first.m22, 0.92))
        }
    }

    @Test func orbitLoopsForeverAndCloses() throws {
        let scope = LayerTestScope()
        defer { scope.end() }
        let rig = Rig()
        rig.think()
        for dot in rig.dots.dotLayers {
            let position = try #require(keyframes(dot, K.loopPosition))
            #expect(position.values?.count == 131)
            #expect(close(position.duration, 2.16))
            #expect(position.repeatCount == .infinity)
            #expect(position.isRemovedOnCompletion == false)
            #expect(close(position.beginTime, 100.5))
            let first = try #require(position.values?.first as? NSValue).pointValue
            let last = try #require(position.values?.last as? NSValue).pointValue
            #expect(first == last)
            let transform = try #require(keyframes(dot, K.loopTransform))
            #expect(transform.repeatCount == .infinity)
            #expect(transform.isRemovedOnCompletion == false)
        }
    }

    @Test func notInWindowHoldsButDoesNotAnimateUntilMoved() throws {
        let scope = LayerTestScope()
        defer { scope.end() }
        let rig = Rig()
        rig.dots.configure(isThinking: true, mergesIntoTriangleWhenDone: true, tint: .blue, isInWindow: false)
        #expect(rig.holds == [true])
        #expect(rig.dots.isLoopRunning == false)
        #expect(rig.dots.joinedShapeLayer.animation(forKey: K.joinedPath) == nil)
        rig.dots.movedToWindow(isInWindow: true)
        #expect(rig.dots.joinedShapeLayer.animation(forKey: K.joinedPath) != nil)
    }

    @Test func movingWindowsRestartsWithoutSplitOncePlayed() {
        let scope = LayerTestScope()
        defer { scope.end() }
        let rig = Rig()
        rig.think()
        rig.scheduler.advance(by: 1)
        rig.dots.movedToWindow(isInWindow: true)
        #expect(rig.dots.joinedShapeLayer.animation(forKey: K.joinedPath) == nil)
        #expect(close(rig.dots.loopStartLayerTime, 101))
        #expect(rig.dots.dotLayers[0].animation(forKey: K.loopPosition) != nil)
    }

    @Test func mergeGathersThenReleasesWithOverlap() throws {
        let scope = LayerTestScope()
        defer { scope.end() }
        let rig = Rig()
        rig.think()
        rig.scheduler.advance(by: 1)
        rig.stop()
        #expect(rig.dots.isLoopRunning == false)
        #expect(rig.dots.dotLayers.allSatisfy { $0.animation(forKey: K.loopPosition) == nil })
        let elapsed = 1 - 0.5
        for (index, dot) in rig.dots.dotLayers.enumerated() {
            let start = G.pose(loopTime: elapsed, index: index)
            let position = try #require(basic(dot, K.gatherPosition))
            #expect(close(position.duration, 0.16))
            #expect(close(position.beginTime, 101))
            let from = try #require(position.fromValue as? NSValue).pointValue
            #expect(close(from, rig.dots.layerPoint(start.center), tolerance: 1e-9))
            let to = try #require(position.toValue as? NSValue).pointValue
            #expect(close(to, rig.dots.layerPoint(G.polar(radius: 7.544, slot: start.slot)), tolerance: 1e-9))
            let transform = try #require(basic(dot, K.gatherTransform))
            let target = try #require(transform.toValue as? NSValue).caTransform3DValue
            #expect(close(target.m11, 0.92))
            #expect(close(transform.duration, 0.16))
            let opacity = try #require(keyframes(dot, K.dotOpacity))
            #expect(numbers(opacity.values) == [1, 0])
            #expect(close(doubles(opacity.keyTimes)[1], 0.16 / 0.47))
            #expect(close(opacity.duration, 0.47))
            #expect(dot.opacity == 0)
        }
        let joined = rig.dots.joinedShapeLayer
        #expect(joined.opacity == 1)
        let path = try #require(keyframes(joined, K.joinedPath))
        #expect(close(path.beginTime, 101.16))
        #expect(close(path.duration, 0.31))
        #expect(path.fillMode == .backwards)
        let opacity = try #require(keyframes(joined, K.joinedOpacity))
        #expect(numbers(opacity.values) == [0, 1])

        #expect(rig.holds == [true])
        rig.scheduler.advance(by: 0.46)
        #expect(rig.holds == [true])
        rig.scheduler.advance(by: 0.02)
        #expect(rig.holds == [true, false])
        #expect(joined.opacity == 1)
        rig.scheduler.advance(by: 0.1)
        #expect(joined.opacity == 0)
        #expect(joined.animation(forKey: K.joinedPath) == nil)
    }

    @Test func stoppingEarlyInTheSplitShowsTheTriangleAtOnce() {
        let scope = LayerTestScope()
        defer { scope.end() }
        let rig = Rig()
        rig.think()
        rig.scheduler.advance(by: 0.1)  // elapsed = −0.4, before dots are visible
        rig.stop()
        #expect(rig.dots.joinedShapeLayer.opacity == 1)
        #expect(rig.dots.dotLayers.allSatisfy { $0.opacity == 0 })
        #expect(rig.dots.dotLayers.allSatisfy { $0.animation(forKey: K.gatherPosition) == nil })
        rig.scheduler.advance(by: 0)
        #expect(rig.holds == [true, false])
    }

    @Test func stoppingAfterMinus019AnimatesTheMerge() {
        let scope = LayerTestScope()
        defer { scope.end() }
        let rig = Rig()
        rig.think()
        rig.scheduler.advance(by: 0.32)  // elapsed = −0.18
        rig.stop()
        #expect(rig.dots.dotLayers[0].animation(forKey: K.gatherPosition) != nil)
    }

    @Test func thinkingAgainCancelsAPendingRelease() {
        let scope = LayerTestScope()
        defer { scope.end() }
        let rig = Rig()
        rig.think()
        rig.scheduler.advance(by: 1)
        rig.stop()
        rig.scheduler.advance(by: 0.2)
        rig.think()
        rig.scheduler.advance(by: 1)
        #expect(rig.holds == [true])
        #expect(rig.dots.isHoldingCursorBody)
    }

    @Test func notMergingFadesAndReleasesImmediately() throws {
        let scope = LayerTestScope()
        defer { scope.end() }
        let rig = Rig()
        rig.think()
        rig.scheduler.advance(by: 1)
        rig.stop(merges: false)
        #expect(rig.holds == [true, false])
        #expect(rig.dots.joinedShapeLayer.opacity == 0)
        for dot in rig.dots.dotLayers {
            let fade = try #require(basic(dot, K.fade))
            #expect(fade.keyPath == "opacity")
            #expect(close(fade.duration, 0.15))
            #expect(number(fade.toValue) == 0)
            #expect(dot.opacity == 0)
            #expect(dot.animation(forKey: K.loopPosition) == nil)
        }
    }

    @Test func finishingOutOfAWindowHidesEverything() {
        let scope = LayerTestScope()
        defer { scope.end() }
        let rig = Rig()
        rig.think()
        rig.stop(inWindow: false)
        #expect(rig.holds == [true, false])
        #expect(rig.dots.joinedShapeLayer.opacity == 0)
        #expect(rig.dots.dotLayers.allSatisfy { $0.opacity == 0 && $0.animationKeys() == nil })
    }

    @Test func dismantleReleasesAndCancelsPendingWork() {
        let scope = LayerTestScope()
        defer { scope.end() }
        let rig = Rig()
        rig.think()
        rig.scheduler.advance(by: 1)
        rig.stop()
        rig.dots.dismantle()
        #expect(rig.holds == [true, false])
        rig.scheduler.advance(by: 1)
        #expect(rig.holds == [true, false])
        #expect(rig.dots.joinedShapeLayer.opacity == 1)  // the stale cleanup did not run
    }

    @Test func layerCoordinatesFollowFlippedness() {
        let scope = LayerTestScope()
        defer { scope.end() }
        let rig = Rig()
        #expect(close(rig.dots.layerPoint(CGPoint(x: 1, y: 2)), CGPoint(x: 33, y: 34)))
        let pose = G.DotPose(center: .zero, stretchAlong: 1.32, stretchAcross: 0.87, travelAngle: 0.5, scale: 1, slot: 0)
        let down = rig.dots.poseTransform(pose)
        rig.dots.layout(bounds: CGRect(x: 0, y: 0, width: 64, height: 64), isYDown: false)
        #expect(close(rig.dots.layerPoint(CGPoint(x: 1, y: 2)), CGPoint(x: 33, y: 30)))
        let up = rig.dots.poseTransform(pose)
        #expect(close(up.m12, -down.m12))  // the rotation negates
        #expect(close(up.m11, down.m11))
    }

    @Test func poseTransformScalesThenRotates() {
        let scope = LayerTestScope()
        defer { scope.end() }
        let rig = Rig()
        let t = rig.dots.poseTransform(
            G.DotPose(center: .zero, stretchAlong: 2, stretchAcross: 0.5, travelAngle: .pi / 2, scale: 1, slot: 0))
        // Concat(scale, rotation): x stretches by 2, then that axis turns onto y.
        #expect(close(t.m12, 2, tolerance: 1e-9))
        #expect(close(t.m21, -0.5, tolerance: 1e-9))
    }

    @Test func flippingWhileRunningRebuildsTheAnimations() {
        let scope = LayerTestScope()
        defer { scope.end() }
        let rig = Rig()
        rig.think()
        rig.scheduler.advance(by: 1)
        rig.dots.layout(bounds: CGRect(x: 0, y: 0, width: 64, height: 64), isYDown: false)
        #expect(rig.dots.animationsBuiltForYDown == false)
        #expect(close(rig.dots.loopStartLayerTime, 101))  // past the split, so no replay
        #expect(rig.dots.joinedShapeLayer.animation(forKey: K.joinedPath) == nil)
    }
}
