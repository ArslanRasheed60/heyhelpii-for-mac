import QuartzCore

/// Keys the rig uses for its animations. `rig.apply` removes anything that starts with `blink:` or `reaction:`.
public enum PortraitAnimationKey {
    public static let breathing = "breathing"
    public static let blinkPrefix = "blink"
    public static let reactionPrefix = "reaction"
}

@MainActor
enum PortraitAnimator {
    nonisolated static let defaultDuration: CFTimeInterval = 0.2

    /// Runs without implicit animations.
    static func withoutActions(_ body: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        body()
        CATransaction.commit()
    }

    /// Set the model and, when animated, ease out from the presented value.
    static func animate(
        _ layer: CALayer,
        keyPath: String,
        to value: Any?,
        animated: Bool,
        duration: CFTimeInterval = defaultDuration
    ) {
        let current = layer.presentation()?.value(forKeyPath: keyPath) ?? layer.value(forKeyPath: keyPath)
        withoutActions { layer.setValue(value, forKeyPath: keyPath) }
        if animated, let current {
            let animation = CABasicAnimation(keyPath: keyPath)
            animation.fromValue = current
            animation.toValue = value
            animation.duration = duration
            animation.timingFunction = CAMediaTimingFunction(name: .easeOut)
            layer.add(animation, forKey: keyPath)
        } else {
            layer.removeAnimation(forKey: keyPath)
        }
    }

    /// Keyframes that start from the presented value when it is readable. Every segment eases in and out.
    @discardableResult
    static func keyframes(
        _ layer: CALayer,
        keyPath: String,
        values: [CGFloat],
        keyTimes: [Double]? = nil,
        duration: CFTimeInterval,
        prefix: String
    ) -> CAKeyframeAnimation {
        var resolved = values
        if let presented = layer.presentation()?.value(forKeyPath: keyPath) as? NSNumber, !resolved.isEmpty {
            resolved[0] = CGFloat(presented.doubleValue)
        }
        let animation = CAKeyframeAnimation(keyPath: keyPath)
        animation.values = resolved.map { NSNumber(value: Double($0)) }
        let times = keyTimes ?? resolved.indices.map { Double($0) / Double(max(resolved.count - 1, 1)) }
        animation.keyTimes = times.map { NSNumber(value: $0) }
        animation.duration = duration
        animation.timingFunctions = (1..<max(resolved.count, 2)).map { _ in CAMediaTimingFunction(name: .easeInEaseOut) }
        layer.add(animation, forKey: "\(prefix):\(keyPath)")
        return animation
    }

    static func removeAllAnimations(in layer: CALayer) {
        layer.removeAllAnimations()
        layer.sublayers?.forEach(removeAllAnimations)
    }
}
