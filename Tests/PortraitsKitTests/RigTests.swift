import CoreGraphics
import Foundation
import ImageIO
import QuartzCore
import Testing
@testable import PortraitsKit

@MainActor
private func keyframe(_ layer: CALayer, _ key: String) -> CAKeyframeAnimation? {
    layer.animation(forKey: key) as? CAKeyframeAnimation
}

private func numbers(_ values: [Any]?) -> [Double] {
    (values ?? []).compactMap { ($0 as? NSNumber)?.doubleValue }
}

private func close(_ a: [Double], _ b: [Double]) -> Bool {
    a.count == b.count && zip(a, b).allSatisfy { abs($0 - $1) < 1e-6 }
}

@MainActor
private func make(_ style: HelpiiPortraitHairstyle, _ colorway: HelpiiPortraitColorway = .blue) -> HelpiiPortraitRig {
    HelpiiPortraitRig(appearance: HelpiiPortraitAppearance(hairstyle: style, colorway: colorway), framing: .faceOnly)
}

@MainActor
@Suite struct RigStructureTests {
    @Test func canvasOrderAndNames() {
        let rig = make(.bob)
        #expect(rig.root.bounds == CGRect(x: 0, y: 0, width: 320, height: 400))
        #expect(rig.root.sublayers?.map(\.name) == ["backHair", "body", "head", "arms"])
        #expect(rig.head.anchorPoint == CGPoint(x: 0.5, y: 0.48))
        #expect(rig.head.position == CGPoint(x: 160, y: 192))
        #expect(rig.head.shadowRadius == 7)
        #expect(rig.head.shadowOffset == CGSize(width: 0, height: 4))
    }

    @Test func everyHairstyleBuildsWithTwoEyes() {
        for style in HelpiiPortraitHairstyle.allCases {
            let rig = make(style)
            #expect(rig.eyes.count == 2, "\(style)")
            #expect(rig.closedLids.count == 2, "\(style)")
            #expect(rig.pupils.count == 2, "\(style)")
        }
    }

    @Test func nonCloudArmsAndWristsPlacement() {
        let rig = make(.bob)
        #expect(rig.arms[0].position == CGPoint(x: 141, y: 255))
        #expect(rig.arms[1].position == CGPoint(x: 191, y: 255))
        #expect(rig.arms[0].anchorPoint == CGPoint(x: 141.0 / 320, y: 0.6375))
        #expect(rig.wrists[0].position == CGPoint(x: 118, y: 316))
        #expect(rig.wrists[1].position == CGPoint(x: 214, y: 316))
        #expect(rig.wrists[0].anchorPoint == CGPoint(x: 118.0 / 320, y: 0.79))
        #expect(rig.wrists[0].name == "wrist")
    }

    @Test func classicCloudHasPaintShadowPathNoCheeksAndNoMouthLayer() {
        let rig = make(.classicSky)
        let paint = rig.head.sublayers?.first { $0.name == "cloudPaint" }
        #expect(abs((paint?.frame.minY ?? 0) - 45.6) < 1e-9)
        #expect(abs((paint?.frame.height ?? 0) - 236.8) < 1e-9)
        #expect(paint?.frame.width == 320)
        #expect(paint?.mask != nil)
        #expect(rig.head.shadowPath != nil)
        #expect(rig.cheeks.isEmpty)
        #expect(rig.mouth.superlayer == nil)
        #expect(rig.faceSkin.fillColor == nil)
        #expect(rig.faceSkin.strokeColor == nil)
    }

    @Test func cloudClubGradient() throws {
        let rig = make(.cloudCumulus)
        let paint = try #require(rig.root.sublayers?.flatMap { $0.sublayers ?? [] }.first { $0.name == "cloudPaint" } as? CAGradientLayer)
        #expect(numbers(paint.locations) == [0, 0.5, 1])
        #expect(paint.startPoint == CGPoint(x: 0.35, y: 0.13))
        #expect(paint.endPoint == CGPoint(x: 0.65, y: 0.66))
        #expect(paint.colors?.count == 3)
        #expect(rig.cheeks.count == 2)
        #expect(rig.mouth.superlayer != nil)
        #expect(rig.head.shadowPath == nil)
    }

    @Test func detailVisibilityForNormalFace() {
        let rig = make(.bob)
        #expect(rig.body.isHidden)
        #expect(rig.bodyForeground.isHidden)
        #expect(rig.head.shadowOpacity == 0)
    }

    @Test func classicShadowDependsOnAvatarBackground() {
        let rig = make(.classicSky)
        rig.setAvatarBackgroundVisible(true)
        #expect(rig.head.shadowOpacity == 0.2)
        rig.setAvatarBackgroundVisible(false)
        #expect(rig.head.shadowOpacity == 0)
    }

    @Test func hairDetailMasksBackHair() {
        let rig = make(.bob)
        rig.layout(in: CGSize(width: 100, height: 100), framing: .hairDetail)
        #expect(rig.hairBack.mask === rig.hairDetailMask)
        #expect(!rig.hairBack.isHidden)
        rig.layout(in: CGSize(width: 100, height: 100), framing: .eyesDetail)
        #expect(rig.hairBack.isHidden)
        #expect(rig.faceSkin.isHidden)
        #expect(rig.eyes.allSatisfy { !$0.isHidden })
    }

    @Test func layoutTransformsRoot() {
        let rig = make(.bob)
        rig.layout(in: CGSize(width: 160, height: 160), framing: .faceOnly)
        #expect(rig.root.position == CGPoint(x: 80, y: 110))
        #expect(rig.root.transform.m11 == 0.5 && rig.root.transform.m22 == 0.5)
    }

    @Test func setAppearanceRebuildsOnlyOnChange() {
        let rig = make(.bob)
        let same = HelpiiPortraitAppearance(hairstyle: .bob, colorway: .blue)
        #expect(!rig.setAppearance(same))
        #expect(rig.setAppearance(HelpiiPortraitAppearance(hairstyle: .classicSky, colorway: .blue)))
        #expect(rig.isCloud)
    }

    @Test func rebuildKeepsExpressionAndGaze() {
        let rig = make(.bob)
        rig.apply(.thinking, animated: false)
        rig.setGaze(CGPoint(x: 0.5, y: 0), animated: false)
        rig.setAppearance(HelpiiPortraitAppearance(hairstyle: .pixie, colorway: .mint))
        #expect(rig.expression == .thinking)
        #expect(rig.gaze == CGPoint(x: 0.5, y: 0))
        let moved = rig.pupils[0].value(forKeyPath: "transform.translation.x") as? NSNumber
        #expect(abs((moved?.doubleValue ?? 0) - 3) < 1e-6)
    }
}

@MainActor
@Suite struct RigExpressionTests {
    @Test func closedRule() {
        #expect(make(.bob).eyesClosedOnly(.sleepy))
        #expect(make(.bob).eyesClosedOnly(.laughing))
        #expect(!make(.bob).eyesClosedOnly(.sad))
        #expect(make(.classicSky).eyesClosedOnly(.sad))
        #expect(!make(.cloudCumulus).eyesClosedOnly(.sad))
    }

    @Test func closedLidOpacities() {
        let classic = make(.classicSky)
        classic.apply(.laughing, animated: false)
        #expect(classic.closedLids[0].opacity == 1)
        classic.apply(.sleepy, animated: false)
        #expect(abs(classic.closedLids[0].opacity - 0.58) < 1e-6)
        #expect(classic.eyes[0].opacity == 0)
        classic.apply(.happy, animated: false)
        #expect(classic.closedLids[0].opacity == 0)
        #expect(classic.eyes[0].opacity == 1)
        let human = make(.bob)
        human.apply(.sleepy, animated: false)
        #expect(human.closedLids[0].opacity == 1)
    }

    @Test func heartEyesHidePupilsOnlyOnNonCloud() {
        let human = make(.bob)
        human.apply(.loving, animated: false)
        #expect(human.hearts.allSatisfy { $0.opacity == 1 })
        #expect(human.pupils.allSatisfy { $0.opacity == 0 })
        let cloud = make(.classicSky)
        cloud.apply(.loving, animated: false)
        #expect(cloud.pupils.allSatisfy { $0.opacity == 1 })
    }

    @Test func cheekFloorForStorybook() {
        let story = make(.seedHood)
        story.apply(.curious, animated: false)
        #expect(story.cheeks.allSatisfy { abs($0.opacity - 0.32) < 1e-6 })
        story.apply(.shy, animated: false)
        #expect(story.cheeks.allSatisfy { abs($0.opacity - 0.6) < 1e-6 })
    }

    @Test func browVisibility() {
        let puff = make(.bob)
        puff.apply(.curious, animated: false)
        #expect(puff.brows.allSatisfy { $0.opacity == 0 })
        puff.apply(.skeptical, animated: false)
        #expect(puff.brows.allSatisfy { $0.opacity == 1 })
        let ki = make(.flame)
        ki.apply(.curious, animated: false)
        #expect(ki.brows.allSatisfy { $0.opacity == 1 })
    }

    @Test func eyeScaleApplied() {
        let rig = make(.bob)
        rig.apply(.skeptical, animated: false)
        let left = rig.eyes[0].value(forKeyPath: "transform.scale.y") as? NSNumber
        let right = rig.eyes[1].value(forKeyPath: "transform.scale.y") as? NSNumber
        #expect(abs((left?.doubleValue ?? 0) - 0.66) < 1e-6)
        #expect(abs((right?.doubleValue ?? 0) - 1.02) < 1e-6)
    }

    @Test func animatedChangeUsesEaseOutPointTwoUnderKeyPath() throws {
        let rig = make(.bob)
        rig.apply(.happy, animated: false)
        rig.apply(.excited, animated: true)
        let animation = try #require(rig.mouth.animation(forKey: "path") as? CABasicAnimation)
        #expect(animation.duration == 0.2)
        #expect(animation.timingFunction == CAMediaTimingFunction(name: .easeOut))
    }

    @Test func applyClearsBlinkAndReactionKeysOnFaceLayers() {
        let rig = make(.bob)
        rig.blink()
        rig.play(.giggle)
        #expect(rig.eyes[0].animation(forKey: "blink:opacity") != nil)
        #expect(rig.mouth.animation(forKey: "reaction:path") != nil)
        rig.apply(.happy, animated: false)
        #expect(rig.eyes[0].animation(forKey: "blink:opacity") == nil)
        #expect(rig.closedLids[0].animation(forKey: "blink:opacity") == nil)
        #expect(rig.mouth.animation(forKey: "reaction:path") == nil)
    }

    @Test func headRollAddsGaze() {
        let rig = make(.bob)
        rig.apply(.thinking, animated: false)
        rig.setGaze(CGPoint(x: 0.5, y: 0), animated: false)
        let rotation = rig.head.value(forKeyPath: "transform.rotation.z") as? NSNumber
        #expect(abs((rotation?.doubleValue ?? 0) - (-0.06 + 0.5 * 0.035)) < 1e-6)
    }
}

@MainActor
@Suite struct RigGazeTests {
    private func translation(_ layer: CALayer, _ axis: String) -> Double {
        (layer.value(forKeyPath: "transform.translation.\(axis)") as? NSNumber)?.doubleValue ?? .nan
    }

    @Test func normalizedAndClamped() {
        let rig = make(.bob)
        rig.setGaze(CGPoint(x: 3, y: 4), animated: false)
        #expect(abs(rig.gaze.x - 0.6) < 1e-9 && abs(rig.gaze.y - 0.8) < 1e-9)
    }

    @Test func rejectsNonFinite() {
        let rig = make(.bob)
        rig.setGaze(CGPoint(x: 0.5, y: 0), animated: false)
        rig.setGaze(CGPoint(x: CGFloat.nan, y: 0), animated: false)
        #expect(rig.gaze == CGPoint(x: 0.5, y: 0))
    }

    @Test func skipsChangesAtThreshold() {
        let rig = make(.bob)
        rig.setGaze(CGPoint(x: 0.5, y: 0), animated: true)
        rig.setGaze(CGPoint(x: 0.503, y: 0.003), animated: true)
        #expect(rig.gaze == CGPoint(x: 0.5, y: 0))
        rig.setGaze(CGPoint(x: 0.51, y: 0), animated: true)
        #expect(rig.gaze == CGPoint(x: 0.51, y: 0))
    }

    @Test func pupilTravelOnNonCloud() {
        let rig = make(.bob)
        rig.setGaze(CGPoint(x: 0.5, y: 0.5), animated: false)
        #expect(abs(translation(rig.pupils[0], "x") - 3) < 1e-6)
        #expect(abs(translation(rig.pupils[0], "y") - 2.25) < 1e-6)
        #expect(translation(rig.eyes[0], "x") == 0)
    }

    @Test func classicMovesEyesAndLidsFurther() {
        let rig = make(.classicSky)
        rig.setGaze(CGPoint(x: 0.5, y: 0.5), animated: false)
        #expect(abs(translation(rig.eyes[0], "x") - 9.6) < 1e-6)
        #expect(abs(translation(rig.closedLids[1], "y") - 5.76) < 1e-6)
    }

    @Test func cloudClubUsesStandardTravelOnEyes() {
        let rig = make(.cloudCumulus)
        rig.setGaze(CGPoint(x: 0.5, y: 0.5), animated: false)
        #expect(abs(translation(rig.eyes[0], "x") - 3) < 1e-6)
    }

    @Test func hairParallaxAndDuration() throws {
        let rig = make(.bob)
        rig.setGaze(CGPoint(x: 0.5, y: 0), animated: true)
        #expect(abs(translation(rig.hairBack, "x") - 0.45) < 1e-6)
        let animation = try #require(rig.hairFront.animation(forKey: "transform.translation.x") as? CABasicAnimation)
        #expect(animation.duration == 0.28)
    }
}

@MainActor
@Suite struct RigBlinkAndBreathingTests {
    @Test func blinkKeyframes() throws {
        let rig = make(.bob)
        rig.apply(.curious, animated: false)
        rig.blink()
        let scale = try #require(keyframe(rig.eyes[1], "blink:transform.scale.y"))
        #expect(scale.duration == 0.19)
        #expect(close(numbers(scale.values), [0.96, 0.025, 0.025, 0.96]))
        #expect(numbers(scale.keyTimes) == [0, 0.26, 0.38, 1])
        let eye = try #require(keyframe(rig.eyes[0], "blink:opacity"))
        #expect(numbers(eye.values) == [1, 1, 0, 0, 1, 1])
        #expect(numbers(eye.keyTimes) == [0, 0.16, 0.26, 0.38, 0.65, 1])
        let lid = try #require(keyframe(rig.closedLids[0], "blink:opacity"))
        #expect(numbers(lid.values) == [0, 0, 1, 1, 0, 0])
        #expect(eye.timingFunctions?.allSatisfy { $0 == CAMediaTimingFunction(name: .easeInEaseOut) } == true)
    }

    @Test func noBlinkWhileEyesClosed() {
        let rig = make(.bob)
        rig.apply(.sleepy, animated: false)
        rig.blink()
        #expect(rig.eyes[0].animation(forKey: "blink:opacity") == nil)
    }

    @Test func breathingConstants() throws {
        let rig = make(.bob)
        rig.startBreathing()
        let head = try #require(rig.head.animation(forKey: "breathing") as? CABasicAnimation)
        #expect(head.keyPath == "transform.translation.y")
        #expect(head.toValue as? Double == -1.4)
        #expect(head.duration == 2.5)
        #expect(head.autoreverses)
        #expect(head.repeatCount == .infinity)
        #expect((rig.hairBack.animation(forKey: "breathing") as? CABasicAnimation)?.toValue as? Double == -1.4)
        #expect((rig.body.animation(forKey: "breathing") as? CABasicAnimation)?.toValue as? Double == -0.5)
        #expect((rig.bodyForeground.animation(forKey: "breathing") as? CABasicAnimation)?.toValue as? Double == -0.5)
    }

    @Test func stopRemovesEverythingFromDescendants() {
        let rig = make(.bob)
        rig.startBreathing()
        rig.blink()
        rig.stopAllAnimations()
        #expect(rig.head.animationKeys() == nil)
        #expect(rig.eyes[0].animationKeys() == nil)
    }
}

@MainActor
@Suite struct RigReactionTests {
    private let rz = "reaction:transform.rotation.z"
    private let ty = "reaction:transform.translation.y"

    @Test func waveNonCloud() throws {
        let rig = make(.bob)
        rig.play(.wave)
        let arm = try #require(keyframe(rig.arms[1], rz))
        #expect(close(numbers(arm.values), [0, 0.07, -1.55, -1.58, -1.48, 0]))
        #expect(numbers(arm.keyTimes) == [0, 0.08, 0.29, 0.65, 0.78, 1])
        #expect(arm.duration == 1.45)
        let wrist = try #require(keyframe(rig.wrists[1], rz))
        #expect(close(numbers(wrist.values), [0, 0.1, -0.3, 0.32, -0.26, 0.24, 0.04, 0]))
        #expect(numbers(wrist.keyTimes) == [0, 0.22, 0.36, 0.47, 0.58, 0.69, 0.82, 1])
        let other = try #require(keyframe(rig.arms[0], rz))
        #expect(close(numbers(other.values), [0, 0.05, 0]))
        #expect(rig.arms[0].animation(forKey: ty) != nil)
    }

    @Test func nodValues() throws {
        let rig = make(.bob)
        rig.apply(.happy, animated: false)
        rig.play(.wave)
        let head = try #require(keyframe(rig.head, rz))
        #expect(close(numbers(head.values), [0, -0.04, 0]))
        #expect(numbers(head.keyTimes) == [0, 0.38, 1])
        #expect(head.duration == 0.56)
        let back = try #require(keyframe(rig.hairBack, rz))
        #expect(close(numbers(back.values), [0, -0.034, 0]))
        #expect(numbers(back.keyTimes) == [0, 0.48, 1])
        let front = try #require(keyframe(rig.hairFront, rz))
        #expect(close(numbers(front.values), [0, -0.008, 0]))
    }

    @Test func waveCloud() throws {
        let rig = make(.cloudCumulus)
        rig.apply(.curious, animated: false)
        rig.play(.wave)
        let head = try #require(keyframe(rig.head, rz))
        #expect(close(numbers(head.values), [-0.035, -0.09, 0.08, -0.04, -0.035]))
        #expect(head.duration == 1.15)
        let lift = try #require(keyframe(rig.head, ty))
        #expect(close(numbers(lift.values), [0, -6, -3, 0]))
        #expect(rig.mouth.animation(forKey: "reaction:path") != nil)
    }

    @Test func winkOpenAndClosed() throws {
        let rig = make(.bob)
        rig.apply(.happy, animated: false)
        rig.play(.wink)
        let eye = try #require(keyframe(rig.eyes[0], "reaction:opacity"))
        #expect(numbers(eye.values) == [1, 0, 0, 1])
        #expect(numbers(eye.keyTimes) == [0, 0.18, 0.65, 1])
        #expect(eye.duration == 0.6)
        #expect(numbers(keyframe(rig.closedLids[0], "reaction:opacity")?.values) == [0, 1, 1, 0])
        #expect(rig.eyes[1].animation(forKey: "reaction:opacity") == nil)

        let sleepy = make(.bob)
        sleepy.apply(.sleepy, animated: false)
        sleepy.play(.wink)
        #expect(sleepy.eyes[0].animation(forKey: "reaction:opacity") == nil)
        #expect(close(numbers(keyframe(sleepy.head, rz)?.values), [0.07, 0.07 - 0.065, 0.07]))
    }

    @Test func boop() throws {
        let rig = make(.bob)
        rig.apply(.shy, animated: false)
        rig.play(.boop)
        #expect(rig.eyes[0].animation(forKey: "blink:opacity") != nil)
        let scale = try #require(keyframe(rig.head, "reaction:transform.scale"))
        #expect(close(numbers(scale.values), [1, 0.96, 1]))
        #expect(scale.duration == 0.38)
        #expect(rig.hairBack.animation(forKey: "reaction:transform.scale") != nil)
        let cheek = try #require(keyframe(rig.cheeks[0], "reaction:opacity"))
        #expect(close(numbers(cheek.values), [0.6, 0.8, 0.6]))
        #expect(cheek.duration == 0.65)
    }

    @Test func giggle() throws {
        let rig = make(.bob)
        rig.apply(.happy, animated: false)
        rig.play(.giggle)
        let head = try #require(keyframe(rig.head, rz))
        #expect(close(numbers(head.values), [0, -0.055, 0.055, -0.035, 0]))
        #expect(head.duration == 0.65)
        let hop = try #require(keyframe(rig.arms[0], ty))
        #expect(close(numbers(hop.values), [0, -2.5, 0, -1.5, 0]))
        #expect(hop.duration == 0.72)
        #expect(close(numbers(keyframe(rig.wrists[0], rz)?.values), [0, 0.14, 0]))
        #expect(close(numbers(keyframe(rig.wrists[1], rz)?.values), [0, -0.14, 0]))
        #expect(keyframe(rig.wrists[1], rz)?.duration == 0.8)
        #expect(rig.eyes[0].animation(forKey: "blink:opacity") != nil)
    }

    @Test func celebrate() throws {
        let rig = make(.bob)
        rig.play(.celebrate)
        #expect(close(numbers(keyframe(rig.arms[0], rz)?.values), [0, -0.05, 1.62, 1.58, 0]))
        #expect(numbers(keyframe(rig.arms[0], rz)?.keyTimes) == [0, 0.1, 0.35, 0.65, 1])
        #expect(close(numbers(keyframe(rig.arms[1], rz)?.values), [0, 0.05, -1.66, -1.6, 0]))
        #expect(numbers(keyframe(rig.arms[1], rz)?.keyTimes) == [0, 0.08, 0.3, 0.69, 1])
        #expect(close(numbers(keyframe(rig.wrists[0], rz)?.values), [0, -0.12, 0.27, 0.08, 0]))
        #expect(close(numbers(keyframe(rig.wrists[1], rz)?.values), [0, 0.12, -0.27, -0.08, 0]))
        #expect(keyframe(rig.wrists[0], rz)?.duration == 1.2)
        for layer in [rig.body, rig.bodyForeground, rig.head, rig.hairBack] {
            #expect(close(numbers(keyframe(layer, ty)?.values), [0, 1, -6, 0]))
            #expect(keyframe(layer, ty)?.duration == 0.92)
        }
    }

    @Test func dance() throws {
        let rig = make(.bob)
        rig.apply(.thinking, animated: false)
        rig.play(.dance)
        #expect(close(numbers(keyframe(rig.head, rz)?.values), [-0.06, -0.06, 0.06, -0.06, 0.06, -0.06]))
        #expect(close(numbers(keyframe(rig.body, rz)?.values), [0, -0.06, 0.06, -0.06, 0.06, 0]))
        #expect(keyframe(rig.body, rz)?.duration == 1.35)
        #expect(close(numbers(keyframe(rig.arms[0], rz)?.values), [0, 0.7, 0.18, 0.65, 0]))
        #expect(close(numbers(keyframe(rig.arms[1], rz)?.values), [0, -0.18, -0.7, -0.18, 0]))
        #expect(close(numbers(keyframe(rig.wrists[0], rz)?.values), [0, -0.2, 0.2, -0.16, 0]))
        #expect(close(numbers(keyframe(rig.wrists[1], rz)?.values), [0, 0.16, -0.2, 0.16, 0]))
        #expect(keyframe(rig.wrists[1], rz)?.duration == 1.42)
    }

    @Test func mouthMorphTiming() throws {
        let rig = make(.bob)
        rig.play(.celebrate)
        let morph = try #require(rig.mouth.animation(forKey: "reaction:path") as? CAKeyframeAnimation)
        #expect(morph.duration == 0.75)
        #expect(numbers(morph.keyTimes) == [0, 0.18, 0.7, 1])
        #expect(morph.values?.count == 4)
    }

    @Test func everyReactionRunsOnEveryPack() {
        for style in [HelpiiPortraitHairstyle.bob, .flame, .heroCap, .cloudCumulus, .classicSky, .seedHood] {
            let rig = make(style)
            for reaction in HelpiiPortraitReaction.allCases { rig.play(reaction) }
        }
    }
}

@MainActor
private extension HelpiiPortraitRig {
    func eyesClosedOnly(_ expression: HelpiiPortraitExpression) -> Bool {
        apply(expression, animated: false)
        return eyesClosedByExpression
    }
}

@Suite struct MeshImageTests {
    private let sky = HelpiiPortraitAppearance(hairstyle: .classicSky, colorway: .blue)

    @Test func sizeAndConstants() throws {
        let image = try #require(ClassicMeshImage.render(sky))
        #expect(image.width == 320)
        #expect(image.height == 237)
    }

    @Test func cacheReturnsSameObject() throws {
        let first = try #require(ClassicMeshImage.image(for: sky))
        let second = try #require(ClassicMeshImage.image(for: sky))
        #expect(first === second)
    }

    @Test func colourwaysDiffer() throws {
        let blue = try #require(ClassicMeshImage.render(sky))
        let honey = try #require(ClassicMeshImage.render(HelpiiPortraitAppearance(hairstyle: .classicSunbeam, colorway: .honey)))
        #expect(blue.dataProvider?.data != honey.dataProvider?.data)
    }

    @Test func imageIsOpaqueUnderBlobs() throws {
        let image = try #require(ClassicMeshImage.render(sky))
        let data = try #require(image.dataProvider?.data as Data?)
        // RGBA8: the mid colour base means every pixel is fully covered.
        #expect(data[image.bytesPerRow * 100 + 4 * 160 + 3] == 255)
    }
}

/// The accent paints the outfit trim and, with armour and space suits, the hands; a picture of two accents side by
/// side.
@MainActor
@Suite struct AccentPictureTests {
    @Test func twoAccentsDrawDifferently() throws {
        func image(_ accent: HelpiiPortraitColorway) throws -> CGImage {
            var look = HelpiiPortraitAppearance(hairstyle: .bob, colorway: .blue)
            look.outfitStyle = .knightArmor
            look.accentColor = accent
            let rig = HelpiiPortraitRig(appearance: look, framing: .faceOnly)
            rig.root.removeAllAnimations()
            rig.body.isHidden = false
            rig.bodyForeground.isHidden = false
            let size = rig.root.bounds.size == .zero ? CGSize(width: 320, height: 400) : rig.root.bounds.size
            let context = try #require(CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
                                                 space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.setFillColor(CGColor(gray: 0.15, alpha: 1))
            context.fill(CGRect(origin: .zero, size: size))
            context.translateBy(x: 0, y: size.height)
            context.scaleBy(x: 1, y: -1)
            rig.root.render(in: context)
            return try #require(context.makeImage())
        }
        let ember = try image(.ember)
        let mint = try image(.mint)
        #expect(ember.dataProvider?.data as Data? != mint.dataProvider?.data as Data?)
        if let folder = ProcessInfo.processInfo.environment["HEYHELPII_RENDER_DIR"] {
            for (name, picture) in [("accent-ember", ember), ("accent-mint", mint)] {
                let url = URL(fileURLWithPath: folder).appendingPathComponent("\(name).png") as CFURL
                if let destination = CGImageDestinationCreateWithURL(url, "public.png" as CFString, 1, nil) {
                    CGImageDestinationAddImage(destination, picture, nil)
                    CGImageDestinationFinalize(destination)
                }
            }
        }
    }
}
