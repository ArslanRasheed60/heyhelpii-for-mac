import CoreGraphics
import Foundation
import QuartzCore

/// Builds the glow's layer tree. No window is involved, so the tree can be inspected directly.
public enum DriveGlowLayers {
    public static let fadeInKey = "fadeIn"
    public static let breatheKey = "breathe"
    public static let flowKey = "flow"

    public struct Tree {
        public var holder: CALayer
        public var mask: CALayer
        public var gradient: CAGradientLayer
    }

    public static func cgColor(_ color: DriveColor) -> CGColor {
        CGColor(srgbRed: color.red, green: color.green, blue: color.blue, alpha: color.alpha)
    }

    public static func makeTree(spec: DriveGlowSpec, accent: DriveColor, reduceMotion: Bool, contentsScale: CGFloat) -> Tree {
        let bounds = CGRect(origin: .zero, size: spec.viewSize)

        let holder = CALayer()
        holder.frame = bounds
        holder.opacity = DriveGlowSpec.restingOpacity
        holder.add(fadeIn(), forKey: fadeInKey)

        let mask = CALayer()
        mask.frame = bounds
        mask.contents = makeMaskImage(spec: spec)
        mask.contentsGravity = .resize
        mask.contentsScale = contentsScale
        holder.mask = mask

        let gradient = CAGradientLayer()
        gradient.type = .conic
        let side = spec.gradientSide
        gradient.bounds = CGRect(x: 0, y: 0, width: side, height: side)
        gradient.position = CGPoint(x: bounds.midX, y: bounds.midY)
        gradient.startPoint = CGPoint(x: 0.5, y: 0.5)
        gradient.endPoint = CGPoint(x: 0.5, y: 0)
        gradient.colors = DriveGlowSpec.gradientColors(accent: accent).map(cgColor)
        holder.addSublayer(gradient)

        if !reduceMotion {
            mask.add(breathe(), forKey: breatheKey)
            gradient.add(flow(), forKey: flowKey)
        }
        return Tree(holder: holder, mask: mask, gradient: gradient)
    }

    static func fadeIn() -> CABasicAnimation {
        let animation = CABasicAnimation(keyPath: "opacity")
        animation.fromValue = 0
        animation.toValue = DriveGlowSpec.restingOpacity
        animation.duration = DriveGlowSpec.fadeInDuration
        animation.timingFunction = CAMediaTimingFunction(name: .easeOut)
        return animation
    }

    static func breathe() -> CABasicAnimation {
        let animation = CABasicAnimation(keyPath: "opacity")
        animation.fromValue = DriveGlowSpec.breatheFromOpacity
        animation.toValue = DriveGlowSpec.breatheToOpacity
        animation.duration = DriveGlowSpec.breatheDuration
        animation.autoreverses = true
        animation.repeatCount = .infinity
        animation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        return animation
    }

    static func flow() -> CAAnimationGroup {
        let spinIn = CABasicAnimation(keyPath: "transform.rotation.z")
        spinIn.fromValue = Double.pi
        spinIn.toValue = 0
        spinIn.duration = DriveGlowSpec.spinInDuration
        let curve = DriveGlowSpec.spinInCurve
        spinIn.timingFunction = CAMediaTimingFunction(controlPoints: curve.0, curve.1, curve.2, curve.3)

        let orbit = CABasicAnimation(keyPath: "transform.rotation.z")
        orbit.fromValue = 0
        orbit.toValue = -2 * Double.pi
        orbit.duration = DriveGlowSpec.orbitDuration
        orbit.beginTime = DriveGlowSpec.spinInDuration
        orbit.repeatCount = .infinity

        let group = CAAnimationGroup()
        group.animations = [spinIn, orbit]
        group.duration = .infinity
        return group
    }

    /// The mask: a half-resolution image whose ring lies outside the bitmap, so only its shadow falls inward and
    /// follows the display corners.
    public static func makeMaskImage(spec: DriveGlowSpec) -> CGImage? {
        let (width, height) = spec.maskPixelSize
        guard width > 0, height > 0,
            let context = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        let bounds = CGRect(x: 0, y: 0, width: width, height: height)
        let path = CGMutablePath()
        path.addRect(bounds.insetBy(dx: -spec.bleed, dy: -spec.bleed))
        let radius = min(spec.maskCornerRadius, min(bounds.width, bounds.height) / 2)
        path.addPath(CGPath(roundedRect: bounds, cornerWidth: radius, cornerHeight: radius, transform: nil))
        for pass in spec.maskShadowPasses {
            context.saveGState()
            context.setShadow(offset: .zero, blur: pass.blur, color: CGColor(gray: 1, alpha: pass.alpha))
            context.setFillColor(CGColor(gray: 1, alpha: 1))
            context.addPath(path)
            context.fillPath(using: .evenOdd)
            context.restoreGState()
        }
        return context.makeImage()
    }
}
