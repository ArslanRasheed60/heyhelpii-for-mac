import CoreGraphics
import CursorMotionKit
import QuartzCore
import Testing

@testable import CursorLayers

@Suite struct FlightTriangleTests {
    @Test func treeAndRestingStyle() {
        let scope = LayerTestScope()
        defer { scope.end() }
        let f = FlightTriangleLayers()
        #expect(f.container.sublayers == [f.hover])
        #expect(f.hover.sublayers == [f.pulse])
        #expect(f.pulse.sublayers == [f.bloom])
        #expect(f.bloom.sublayers == [f.triangle])
        for layer in [f.hover, f.pulse, f.bloom] {
            #expect(layer.bounds == CGRect(x: -8, y: -8, width: 16, height: 16))
            #expect(layer.masksToBounds == false)
            #expect(layer.position == .zero)
        }
        #expect(f.triangle.shadowOpacity == 1)
        #expect(f.triangle.shadowRadius == 8)
        #expect(f.triangle.shadowOffset == .zero)
        #expect(f.triangle.path != nil)
        #expect(f.triangle.shadowPath == f.triangle.path)
        #expect(f.bloom.shadowOpacity == 0)
        #expect(f.bloom.shadowRadius == 0)
        #expect(f.hover.isHidden)
        let radians = -0.6108652
        #expect(close(f.triangle.transform.m11, cos(radians), tolerance: 1e-6))
        #expect(close(f.triangle.transform.m12, sin(radians), tolerance: 1e-6))
    }

    @Test func layoutFlipsTheContainerAgainstTheHost() {
        let scope = LayerTestScope()
        defer { scope.end() }
        let f = FlightTriangleLayers()
        let bounds = CGRect(x: 0, y: 0, width: 360, height: 260)
        f.layout(bounds: bounds, hostContentsAreFlipped: false, localAnchor: CGPoint(x: 180, y: 110))
        #expect(f.container.isGeometryFlipped)
        #expect(f.hover.position == CGPoint(x: 180, y: 110))
        f.layout(bounds: bounds, hostContentsAreFlipped: true, localAnchor: CGPoint(x: 180, y: 110))
        #expect(f.container.isGeometryFlipped == false)
    }

    @Test func tintReachesFillShadowAndBloomAt045() {
        let scope = LayerTestScope()
        defer { scope.end() }
        let f = FlightTriangleLayers()
        f.setTint(.red)
        #expect(f.triangle.fillColor == OverlayCursorColorChoice.red.cgColor)
        #expect(f.triangle.shadowColor == OverlayCursorColorChoice.red.cgColor)
        #expect(close(f.bloom.shadowColor!.alpha, 0.45, tolerance: 1e-6))
    }

    @Test func flightVisualsGroupTransformAndShadow() throws {
        let scope = LayerTestScope()
        defer { scope.end() }
        let f = FlightTriangleLayers()
        let path = PointingFlightPath(from: CGPoint(x: 100, y: 500), to: CGPoint(x: 900, y: 200))
        let visuals = StandInFlightVisuals(path: path, poses: path.poses(), beginTime: 10, startRotationDegrees: -35)
        f.apply(visuals)
        let group = try #require(f.triangle.animation(forKey: "cursor.flight") as? CAAnimationGroup)
        #expect(close(group.beginTime, 10))
        #expect(close(group.duration, path.duration))
        let parts = try #require(group.animations as? [CAKeyframeAnimation])
        #expect(parts.map(\.keyPath) == ["transform", "shadowRadius"])
        #expect(parts[0].values?.count == visuals.keyframes.count)
        #expect(doubles(parts[1].keyTimes) == visuals.keyTimes)
        #expect(numbers(parts[1].values)[0] == 8)
        let peak = numbers(parts[1].values).max()!
        #expect(close(peak, 14, tolerance: 0.01))
        // Model holds the final rotation at scale 1, radius 8, so a removal shows the resting pose.
        #expect(f.triangle.shadowRadius == 8)
        let expected = CATransform3D.pose(rotationDegrees: visuals.restingRotationDegrees, scale: 1)
        #expect(CATransform3DEqualToTransform(f.triangle.transform, expected))
    }

    @Test func freezeHoldsThePoseWithoutAnimations() {
        let scope = LayerTestScope()
        defer { scope.end() }
        let f = FlightTriangleLayers()
        let path = PointingFlightPath(from: .zero, to: CGPoint(x: 900, y: 0))
        f.apply(StandInFlightVisuals(path: path, poses: path.poses(), beginTime: 0, startRotationDegrees: -35))
        f.freeze(rotationDegrees: 20, scale: 1.2, shadowRadius: 12)
        #expect(f.triangle.animationKeys() == nil)
        #expect(f.triangle.shadowRadius == 12)
        #expect(CATransform3DEqualToTransform(f.triangle.transform, .pose(rotationDegrees: 20, scale: 1.2)))
    }

    @Test func settleAnimatesRotationZ() throws {
        let scope = LayerTestScope()
        defer { scope.end() }
        let f = FlightTriangleLayers()
        f.apply(StandInSettleAnimation(fromDegrees: 45, toDegrees: -35))
        let settle = try #require(basic(f.triangle, "cursor.settle"))
        #expect(settle.keyPath == "transform.rotation.z")
        #expect(close(number(settle.fromValue)!, 45 * .pi / 180))
        #expect(close(number(settle.toValue)!, -35 * .pi / 180))
        #expect(close(settle.duration, 0.3))
        #expect(f.triangle.shadowRadius == 8)
    }

    @Test func clearRemovesAnimationsAndHides() {
        let scope = LayerTestScope()
        defer { scope.end() }
        let f = FlightTriangleLayers()
        f.setShown(true)
        f.apply(StandInSettleAnimation(fromDegrees: 45, toDegrees: -35))
        f.clear()
        #expect(f.hover.isHidden)
        #expect(f.triangle.animationKeys() == nil)
    }

    @Test func detachedEnterInstallsFinalModelsThenSpringsAndPulse() throws {
        let scope = LayerTestScope()
        defer { scope.end() }
        let f = FlightTriangleLayers()
        f.apply(DetachedLookPlan(tint: .blue, rotationDegrees: -35, isHovered: false, entering: true, now: 20))
        #expect(CATransform3DIsIdentity(f.hover.transform))
        #expect(CATransform3DIsIdentity(f.pulse.transform))
        #expect(close(f.bloom.transform.m11, 1.2))
        #expect(f.bloom.shadowOpacity == 1)
        #expect(f.bloom.shadowRadius == 28)
        #expect(f.triangle.shadowRadius == 14)

        let expected: [(CALayer, String, String, Double, Double)] = [
            (f.bloom, "cursor.detachedEnterScale", "transform.scale", 1, 1.2),
            (f.bloom, "cursor.detachedEnterBloomRadius", "shadowRadius", 0, 28),
            (f.bloom, "cursor.detachedEnterBloomOpacity", "shadowOpacity", 0, 1),
            (f.triangle, "cursor.detachedEnterGlow", "shadowRadius", 8, 14),
        ]
        let spring = CursorSpring(response: 0.4, dampingFraction: 0.75)
        for (layer, key, keyPath, from, to) in expected {
            let animation = try #require(layer.animation(forKey: key) as? CASpringAnimation)
            #expect(animation.keyPath == keyPath)
            #expect(close(number(animation.fromValue)!, from, tolerance: 1e-9))
            #expect(close(number(animation.toValue)!, to, tolerance: 1e-6))
            #expect(close(animation.stiffness, spring.stiffness, tolerance: 1e-6))
            #expect(close(animation.damping, spring.damping, tolerance: 1e-6))
            #expect(animation.mass == 1)
            #expect(close(animation.duration, spring.settlingDuration))
            #expect(animation.isRemovedOnCompletion)
        }

        let pulses: [(CALayer, String, String, Double, Double)] = [
            (f.pulse, "cursor.detachedPulseScale", "transform.scale", 1, 1.0333333333333334),
            (f.triangle, "cursor.detachedPulseGlow", "shadowRadius", 14, 22),
            (f.bloom, "cursor.detachedPulseBloom", "shadowRadius", 28, 36),
        ]
        for (layer, key, keyPath, from, to) in pulses {
            let pulse = try #require(basic(layer, key))
            #expect(pulse.keyPath == keyPath)
            #expect(close(number(pulse.fromValue)!, from))
            #expect(close(number(pulse.toValue)!, to, tolerance: 1e-9))
            #expect(close(pulse.duration, 0.9))
            #expect(pulse.autoreverses)
            #expect(pulse.repeatCount == .infinity)
            #expect(pulse.isRemovedOnCompletion == false)
            #expect(close(pulse.beginTime, 20.9))
        }
    }

    @Test func reappliedLookHasNoEntryAndPulsesNow() throws {
        let scope = LayerTestScope()
        defer { scope.end() }
        let f = FlightTriangleLayers()
        f.apply(DetachedLookPlan(tint: .blue, rotationDegrees: -35, isHovered: true, entering: false, now: 20))
        #expect(f.bloom.animation(forKey: "cursor.detachedEnterScale") == nil)
        #expect(close(try #require(basic(f.pulse, "cursor.detachedPulseScale")).beginTime, 20))
        // Hovered base: rotate 6°, scale 1.083.
        let rotation = 6 * Double.pi / 180
        #expect(close(f.hover.transform.m11, cos(rotation) * 1.083, tolerance: 1e-9))
        #expect(close(f.hover.transform.m12, sin(rotation) * 1.083, tolerance: 1e-9))
    }

    @Test func hoverSpringsTheHoverLayerTransform() throws {
        let scope = LayerTestScope()
        defer { scope.end() }
        let f = FlightTriangleLayers()
        f.apply(DetachedHoverAnimation(isHovered: true))
        let hover = try #require(f.hover.animation(forKey: "cursor.detachedHover") as? CASpringAnimation)
        #expect(hover.keyPath == "transform")
        let spring = CursorSpring(response: 0.32, dampingFraction: 0.55)
        #expect(close(hover.stiffness, spring.stiffness, tolerance: 1e-6))
        #expect(close(hover.damping, spring.damping, tolerance: 1e-6))
        #expect(close(f.hover.transform.m11, cos(6 * Double.pi / 180) * 1.083, tolerance: 1e-9))
        f.apply(DetachedHoverAnimation(isHovered: false))
        #expect(CATransform3DIsIdentity(f.hover.transform))
    }

    @Test func exitResetsModelsAndSpringsFromFallbacks() throws {
        let scope = LayerTestScope()
        defer { scope.end() }
        let f = FlightTriangleLayers()
        f.apply(DetachedLookPlan(tint: .blue, rotationDegrees: -35, isHovered: true, entering: false, now: 0))
        f.apply(DetachedExitPlan())
        #expect(CATransform3DIsIdentity(f.hover.transform))
        #expect(CATransform3DIsIdentity(f.pulse.transform))
        #expect(CATransform3DIsIdentity(f.bloom.transform))
        #expect(f.bloom.shadowRadius == 0)
        #expect(f.bloom.shadowOpacity == 0)
        #expect(f.triangle.shadowRadius == 8)
        #expect(f.pulse.animation(forKey: "cursor.detachedPulseScale") == nil)
        let expected: [(CALayer, String, Double, Double)] = [
            (f.pulse, "cursor.detachedExitPulse", 1, 1),
            (f.bloom, "cursor.detachedExitScale", 1.2, 1),
            (f.bloom, "cursor.detachedExitBloomRadius", 28, 0),
            (f.bloom, "cursor.detachedExitBloomOpacity", 1, 0),
            (f.triangle, "cursor.detachedExitGlow", 14, 8),
        ]
        for (layer, key, from, to) in expected {
            let animation = try #require(layer.animation(forKey: key) as? CASpringAnimation)
            #expect(close(number(animation.fromValue)!, from, tolerance: 1e-6))
            #expect(number(animation.toValue) == to)
        }
        let hover = try #require(f.hover.animation(forKey: "cursor.detachedExitHover") as? CASpringAnimation)
        #expect(close(hover.stiffness, CursorSpring.standInHover.stiffness, tolerance: 1e-6))
    }

    @Test func floatAmplitudeFollowsTheSuperlayersFlip() throws {
        let scope = LayerTestScope()
        defer { scope.end() }
        let parent = CALayer()
        let layer = CALayer()
        parent.addSublayer(layer)
        FloatLayerAnimator.add(FloatAnimation(beginTime: 5), to: layer)
        let up = try #require(basic(layer, FloatAnimation.key))
        #expect(number(up.fromValue) == 4)  // not flipped: s = −1
        #expect(number(up.toValue) == -4)
        #expect(up.keyPath == "transform.translation.y")
        #expect(up.isAdditive)
        #expect(up.autoreverses)
        #expect(close(up.duration, 1.6))
        #expect(up.repeatCount == .infinity)
        #expect(up.fillMode == .backwards)
        #expect(up.isRemovedOnCompletion == false)
        #expect(close(up.beginTime, 5))

        parent.isGeometryFlipped = true
        FloatLayerAnimator.add(FloatAnimation(beginTime: 5), to: layer)
        let down = try #require(basic(layer, FloatAnimation.key))
        #expect(number(down.fromValue) == -4)
        #expect(number(down.toValue) == 4)
    }

    @Test func stoppingAFloatWithoutOffsetAddsNoSettle() {
        let scope = LayerTestScope()
        defer { scope.end() }
        let layer = CALayer()
        FloatLayerAnimator.add(FloatAnimation(beginTime: 0), to: layer)
        FloatLayerAnimator.stop(on: layer)
        #expect(layer.animationKeys() == nil)
    }

    @Test func standInOpacityFadesOnlyWhenAskedAndClamps() throws {
        let scope = LayerTestScope()
        defer { scope.end() }
        let layer = CALayer()
        StandInOpacity.apply(0.5, fade: nil, to: layer)
        #expect(layer.opacity == 0.5)
        #expect(layer.animationKeys() == nil)
        StandInOpacity.apply(
            2, fade: CursorValueAnimation(target: 1, duration: 0.25, curve: .easeIn), to: layer)
        #expect(layer.opacity == 1)
        let fade = try #require(basic(layer, "cursor.standInFade"))
        #expect(fade.keyPath == "opacity")
        #expect(number(fade.fromValue) == 0.5)
        #expect(number(fade.toValue) == 1)
        #expect(close(fade.duration, 0.25))
    }
}
