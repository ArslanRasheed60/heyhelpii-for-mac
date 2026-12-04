import CoreGraphics
import CoreImage
import Foundation

/// The soft mesh painted inside a classic cloud. Pure function of the appearance, cached per look.
public enum ClassicMeshImage {
    public static let width = 320
    public static let height = 237
    static let blurRadius = 51.2
    static let cacheCountLimit = 32
    static let cacheCostLimit = 0xC0_0000

    private final class Holder: @unchecked Sendable {
        let cache: NSCache<NSString, CGImage>
        let context: CIContext

        init() {
            cache = NSCache()
            cache.countLimit = cacheCountLimit
            cache.totalCostLimit = cacheCostLimit
            context = CIContext(options: [.cacheIntermediates: false])
        }
    }

    private static let holder = Holder()

    /// Cached mesh for a classic appearance, nil when Core Image cannot render it.
    public static func image(for appearance: HelpiiPortraitAppearance) -> CGImage? {
        let key = "\(appearance.hairstyle.displayName):\(appearance.hairColor.colorwayName)" as NSString
        if let cached = holder.cache.object(forKey: key) { return cached }
        guard let image = render(appearance) else { return nil }
        holder.cache.setObject(image, forKey: key, cost: image.bytesPerRow * image.height)
        return image
    }

    static func render(_ appearance: HelpiiPortraitAppearance) -> CGImage? {
        let extent = CGRect(x: 0, y: 0, width: width, height: height)
        let trio = PortraitPalette.classicTrio(appearance.hairColor)
        var result = CIImage(color: CIColor(cgColor: trio.mid.cgColor)).cropped(to: extent)

        for (index, blob) in appearance.classicCloudTraits.colorBlobs.enumerated() {
            let size = CGFloat(width) * blob.diameter
            let rect = CGRect(
                x: CGFloat(width) * blob.centerX - size / 2,
                y: CGFloat(height) * blob.centerY - size / 2,
                width: size,
                height: size
            )
            // Only position and diameter of a blob matter here; colour comes from the trio in this order.
            let tone: PortraitColor
            switch index {
            case 0: tone = trio.deep
            case 1: tone = trio.light
            default: tone = trio.mid
            }
            guard
                let gradient = CIFilter(name: "CIRadialGradient", parameters: [
                    "inputCenter": CIVector(x: rect.midX, y: rect.midY),
                    "inputRadius0": size / 2 - 0.5,
                    "inputRadius1": size / 2 + 0.5,
                    "inputColor0": CIColor(cgColor: tone.cgColor),
                    "inputColor1": CIColor.clear,
                ])?.outputImage
            else { return nil }
            let blurred = gradient
                .cropped(to: rect.insetBy(dx: -1, dy: -1))
                .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: blurRadius])
            result = blurred.composited(over: result).cropped(to: extent)
        }

        return holder.context.createCGImage(
            result,
            from: extent,
            format: .RGBA8,
            colorSpace: CGColorSpace(name: CGColorSpace.sRGB)
        )
    }
}
