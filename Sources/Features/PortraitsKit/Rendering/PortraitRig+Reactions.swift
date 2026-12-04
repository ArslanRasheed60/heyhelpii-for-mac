import CoreGraphics
import QuartzCore

extension HelpiiPortraitRig {
    private static let rotationZ = "transform.rotation.z"
    private static let translationY = "transform.translation.y"

    private func keyframes(_ layer: CALayer, _ keyPath: String, _ values: [CGFloat], _ times: [Double]? = nil, duration: CFTimeInterval) {
        PortraitAnimator.keyframes(layer, keyPath: keyPath, values: values, keyTimes: times, duration: duration, prefix: PortraitAnimationKey.reactionPrefix)
    }

    /// Plays one reaction. Each starts by cancelling the previous limb motion.
    public func play(_ reaction: HelpiiPortraitReaction) {
        let armRotation = (arms[1].presentation()?.value(forKeyPath: Self.rotationZ) as? NSNumber).map { CGFloat($0.doubleValue) } ?? 0
        for layer in arms + wrists {
            keyframes(layer, Self.rotationZ, [0, 0], duration: 0.28)
            keyframes(layer, Self.translationY, [0, 0], duration: 0.28)
        }
        let roll = expression.roll

        switch reaction {
        case .wave:
            if isCloud {
                morphMouth(to: .happy)
                keyframes(head, Self.rotationZ, [roll, -0.09, 0.08, -0.04, roll], duration: 1.15)
                keyframes(head, Self.translationY, [0, -6, -3, 0], duration: 1.15)
            } else {
                let lead: CGFloat = armRotation >= -0.2 ? 0.07 : armRotation
                keyframes(arms[1], Self.rotationZ, [0, lead, -1.55, -1.58, -1.48, 0], [0, 0.08, 0.29, 0.65, 0.78, 1], duration: 1.45)
                keyframes(wrists[1], Self.rotationZ, [0, 0.1, -0.3, 0.32, -0.26, 0.24, 0.04, 0], [0, 0.22, 0.36, 0.47, 0.58, 0.69, 0.82, 1], duration: 1.45)
                keyframes(arms[0], Self.rotationZ, [0, 0.05, 0], [0, 0.3, 1], duration: 1.45)
                headNod(-0.04)
            }

        case .wink:
            if !eyesClosedByExpression, let eye = eyes.first, let lid = closedLids.first {
                keyframes(eye, "opacity", [1, 0, 0, 1], [0, 0.18, 0.65, 1], duration: 0.6)
                keyframes(lid, "opacity", [0, 1, 1, 0], [0, 0.18, 0.65, 1], duration: 0.6)
            }
            headNod(-0.065)

        case .boop:
            blink()
            for layer in [head, hairBack] {
                keyframes(layer, "transform.scale", [1, 0.96, 1], duration: 0.38)
            }
            for cheek in cheeks {
                let now = CGFloat(cheek.opacity)
                keyframes(cheek, "opacity", [now, 0.8, now], duration: 0.65)
            }

        case .giggle:
            morphMouth(to: .laughing)
            blink()
            for layer in [head, hairBack] {
                keyframes(layer, Self.rotationZ, [roll, -0.055, 0.055, -0.035, roll], duration: 0.65)
            }
            for (index, arm) in arms.enumerated() {
                keyframes(arm, Self.translationY, [0, -2.5, 0, -1.5, 0], duration: 0.72)
                keyframes(wrists[index], Self.rotationZ, [0, index == 0 ? 0.14 : -0.14, 0], [0, 0.46, 1], duration: 0.8)
            }

        case .celebrate:
            morphMouth(to: .excited)
            keyframes(arms[0], Self.rotationZ, [0, -0.05, 1.62, 1.58, 0], [0, 0.1, 0.35, 0.65, 1], duration: 1.12)
            keyframes(arms[1], Self.rotationZ, [0, 0.05, -1.66, -1.6, 0], [0, 0.08, 0.3, 0.69, 1], duration: 1.12)
            for (index, wrist) in wrists.enumerated() {
                let sign: CGFloat = index == 0 ? 1 : -1
                keyframes(wrist, Self.rotationZ, [0, sign * -0.12, sign * 0.27, sign * 0.08, 0], [0, 0.23, 0.43, 0.73, 1], duration: 1.2)
            }
            for layer in [body, bodyForeground, head, hairBack] {
                keyframes(layer, Self.translationY, [0, 1, -6, 0], [0, 0.12, 0.4, 1], duration: 0.92)
            }

        case .dance:
            for layer in [body, bodyForeground, head, hairBack] {
                let rest: CGFloat = layer === head || layer === hairBack ? roll : 0
                keyframes(layer, Self.rotationZ, [rest, -0.06, 0.06, -0.06, 0.06, rest], duration: 1.35)
            }
            keyframes(arms[0], Self.rotationZ, [0, 0.7, 0.18, 0.65, 0], [0, 0.22, 0.48, 0.72, 1], duration: 1.35)
            keyframes(arms[1], Self.rotationZ, [0, -0.18, -0.7, -0.18, 0], [0, 0.26, 0.52, 0.76, 1], duration: 1.35)
            keyframes(wrists[0], Self.rotationZ, [0, -0.2, 0.2, -0.16, 0], [0, 0.3, 0.56, 0.8, 1], duration: 1.42)
            keyframes(wrists[1], Self.rotationZ, [0, 0.16, -0.2, 0.16, 0], [0, 0.32, 0.58, 0.82, 1], duration: 1.42)
        }
    }

    /// Brief mouth change returning to the current expression.
    private func morphMouth(to target: HelpiiPortraitExpression) {
        let rest = PortraitFaceGeometry.mouthPath(expression)
        let shape = PortraitFaceGeometry.mouthPath(target)
        let animation = CAKeyframeAnimation(keyPath: "path")
        animation.values = [mouth.presentation()?.path ?? rest, shape, shape, rest]
        animation.keyTimes = [0, 0.18, 0.7, 1]
        animation.duration = 0.75
        animation.timingFunctions = (0..<3).map { _ in CAMediaTimingFunction(name: .easeInEaseOut) }
        mouth.add(animation, forKey: "reaction:path")
    }

    /// Small nod through head and hair.
    private func headNod(_ amount: CGFloat) {
        let base = expression.roll + gaze.x * 0.035
        keyframes(head, Self.rotationZ, [base, base + amount, base], [0, 0.38, 1], duration: 0.56)
        keyframes(hairBack, Self.rotationZ, [base, base + amount * 0.85, base], [0, 0.48, 1], duration: 0.56)
        keyframes(hairFront, Self.rotationZ, [0, amount * 0.2, 0], [0, 0.48, 1], duration: 0.56)
    }
}
