import CoreGraphics
import QuartzCore

extension HelpiiPortraitRig {
    /// Eyes stay shut for sleepy and laughing, and for sad on classic clouds.
    var eyesClosedByExpression: Bool {
        expression.closesEyes || (pack == .classicClouds && expression == .sad)
    }

    /// Applies an expression to every part.
    public func apply(_ newExpression: HelpiiPortraitExpression, animated: Bool) {
        expression = newExpression

        let targets: [CALayer] = eyes + closedLids + [mouth]
        for layer in targets {
            for key in layer.animationKeys() ?? [] where key.hasPrefix("blink:") || key.hasPrefix("reaction:") {
                layer.removeAnimation(forKey: key)
            }
        }

        let closed = eyesClosedByExpression
        for (index, eye) in eyes.enumerated() {
            eye.removeAnimation(forKey: "blink:transform.scale.y")
            PortraitAnimator.animate(eye, keyPath: "transform.scale.y", to: expression.eyeScaleY(eye: index), animated: animated)
            PortraitAnimator.animate(eye, keyPath: "opacity", to: closed ? 0 : 1, animated: animated)
        }

        for (index, lid) in closedLids.enumerated() {
            let x: CGFloat = index == 0 ? 108 : 217
            let path: CGPath
            if pack == .classicClouds {
                let center = PortraitFaceGeometry.classicEyeCenter(
                    eye: index,
                    restingGaze: appearance.classicCloudTraits.restingGazeDirection
                )
                path = PortraitFaceGeometry.caretPath(center: center, height: PortraitFaceGeometry.classicLidHeight(expression))
            } else if isCloud {
                path = cloudLidPath(center: CGPoint(x: x, y: 164), expression: expression)
            } else {
                path = PortraitFaceGeometry.humanLid(x: x, storybook: pack == .storybookSpirits, expression: expression)
            }
            PortraitAnimator.animate(lid, keyPath: "path", to: path, animated: animated)

            let opacity: Double
            if !closed {
                opacity = 0
            } else if pack != .classicClouds || expression == .laughing {
                opacity = 1
            } else {
                opacity = 0.58
            }
            PortraitAnimator.animate(lid, keyPath: "opacity", to: opacity, animated: animated)
        }

        for heart in hearts {
            PortraitAnimator.animate(heart, keyPath: "opacity", to: expression == .loving ? 1 : 0, animated: animated)
        }

        for (index, pupil) in pupils.enumerated() {
            if isCloud {
                PortraitAnimator.animate(pupil, keyPath: "path", to: PortraitFaceGeometry.openCaret(expression, eye: index), animated: animated)
            }
            let hidesForHeart = expression == .loving && !isCloud
            PortraitAnimator.animate(pupil, keyPath: "opacity", to: hidesForHeart ? 0 : 1, animated: animated)
        }

        let cheekFloor: Float = pack == .storybookSpirits ? 0.32 : 0
        for cheek in cheeks {
            PortraitAnimator.animate(cheek, keyPath: "opacity", to: max(expression.cheekOpacity, cheekFloor), animated: animated)
        }

        for (index, brow) in brows.enumerated() {
            let visible = pack == .kiCrew || expression.showsBrowsOutsideKiCrew
            PortraitAnimator.animate(brow, keyPath: "opacity", to: visible ? 1 : 0, animated: animated)
            PortraitAnimator.animate(brow, keyPath: "transform.rotation.z", to: expression.browRotation(eye: index), animated: animated)
            PortraitAnimator.animate(brow, keyPath: "transform.translation.y", to: expression.browTranslationY, animated: animated)
        }

        PortraitAnimator.animate(mouth, keyPath: "path", to: PortraitFaceGeometry.mouthPath(expression), animated: animated)
        updateHeadRoll(animated: animated)
    }

    /// Head and back hair tilt: `roll + gaze.x * .035`.
    func updateHeadRoll(animated: Bool) {
        let rotation = expression.roll + gaze.x * 0.035
        for layer in [head, hairBack] {
            PortraitAnimator.animate(layer, keyPath: "transform.rotation.z", to: rotation, animated: animated)
        }
    }

    /// Moves the eyes and hair parallax. Normalizes the target, and skips tiny animated changes.
    public func setGaze(_ target: CGPoint, animated: Bool) {
        guard target.x.isFinite, target.y.isFinite else { return }
        let length = max(hypot(target.x, target.y), 1)
        let normalized = CGPoint(x: target.x / length, y: target.y / length)
        let change = abs(normalized.x - gaze.x) + abs(normalized.y - gaze.y)
        if change <= 0.008, animated { return }
        gaze = normalized

        let classic = pack == .classicClouds
        let movers: [CALayer] = isCloud ? eyes + closedLids : pupils
        for layer in movers {
            PortraitAnimator.animate(layer, keyPath: "transform.translation.x", to: normalized.x * (classic ? 19.2 : 6), animated: animated)
            PortraitAnimator.animate(layer, keyPath: "transform.translation.y", to: normalized.y * (classic ? 11.52 : 4.5), animated: animated)
        }
        for layer in [hairBack, hairFront] {
            PortraitAnimator.animate(layer, keyPath: "transform.translation.x", to: normalized.x * 0.9, animated: animated, duration: 0.28)
        }
        updateHeadRoll(animated: animated)
    }

    /// One blink. Does nothing while the expression keeps the eyes shut.
    public func blink() {
        guard !eyesClosedByExpression else { return }
        let opacityTimes = [0, 0.16, 0.26, 0.38, 0.65, 1]
        for (index, eye) in eyes.enumerated() {
            let scale = expression.eyeScaleY(eye: index)
            PortraitAnimator.keyframes(
                eye,
                keyPath: "transform.scale.y",
                values: [scale, 0.025, 0.025, scale],
                keyTimes: [0, 0.26, 0.38, 1],
                duration: 0.19,
                prefix: PortraitAnimationKey.blinkPrefix
            )
            PortraitAnimator.keyframes(
                eye,
                keyPath: "opacity",
                values: [1, 1, 0, 0, 1, 1],
                keyTimes: opacityTimes,
                duration: 0.19,
                prefix: PortraitAnimationKey.blinkPrefix
            )
            PortraitAnimator.keyframes(
                closedLids[index],
                keyPath: "opacity",
                values: [0, 0, 1, 1, 0, 0],
                keyTimes: opacityTimes,
                duration: 0.19,
                prefix: PortraitAnimationKey.blinkPrefix
            )
        }
    }

    /// Adds the looping float if it is not already there.
    func startBreathing() {
        for layer in [body, bodyForeground, head, hairBack] where layer.animation(forKey: PortraitAnimationKey.breathing) == nil {
            let animation = CABasicAnimation(keyPath: "transform.translation.y")
            animation.fromValue = 0
            animation.toValue = layer === head || layer === hairBack ? -1.4 : -0.5
            animation.duration = 2.5
            animation.autoreverses = true
            animation.repeatCount = .infinity
            animation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            layer.add(animation, forKey: PortraitAnimationKey.breathing)
        }
    }

    func stopAllAnimations() {
        PortraitAnimator.removeAllAnimations(in: root)
    }
}
