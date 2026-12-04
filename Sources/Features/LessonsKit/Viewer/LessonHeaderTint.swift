import CoreGraphics
import Foundation
import ImageIO

/// A hue-saturation-brightness tint for a title bar, read from the lesson's poster.
public struct LessonHeaderTint: Sendable, Equatable {
    public var hue: Double
    public var saturation: Double
    public var brightness: Double

    public static let thumbnailMaxPixels = 256
    public static let gridSize = 32
    public static let hueBuckets = 24
    public static let minimumBrightness = 0.12
    public static let minimumChroma = 0.08
    public static let minimumWeight = 12.288

    public static let tintBrightness = 0.97
    public static let saturationScale = 0.55
    public static let saturationRange = 0.18...0.42

    public init(hue: Double, saturation: Double, brightness: Double) {
        self.hue = hue
        self.saturation = saturation
        self.brightness = brightness
    }

    /// Reads `poster.jpg` small and picks its dominant colour. Off the main actor by design; nil on any failure.
    public static func fromPoster(url: URL) -> LessonHeaderTint? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: thumbnailMaxPixels,
        ]
        guard let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return dominant(in: thumbnail)
    }

    /// Draws the image to a 32×32 device RGB grid at interpolation level 4, then votes.
    public static func dominant(in image: CGImage) -> LessonHeaderTint? {
        let side = gridSize
        var bytes = [UInt8](repeating: 0, count: side * side * 4)
        let drawn = bytes.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress,
                width: side,
                height: side,
                bitsPerComponent: 8,
                bytesPerRow: side * 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return false }
            context.interpolationQuality = CGInterpolationQuality(rawValue: 4) ?? .high
            context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        return drawn ? dominant(rgba: bytes) : nil
    }

    /// Pixels vivid and bright enough vote for one of 24 hues with weight saturation² × brightness. A hue's score adds
    /// its two neighbours at half weight, and must pass 12.288, which is 1.2% of a fully vivid grid. The result is the
    /// circular mean hue of the winning bucket alone. nil means a neutral picture.
    public static func dominant(rgba bytes: [UInt8]) -> LessonHeaderTint? {
        var weights = [Double](repeating: 0, count: hueBuckets)
        var saturationSums = [Double](repeating: 0, count: hueBuckets)
        var sines = [Double](repeating: 0, count: hueBuckets)
        var cosines = [Double](repeating: 0, count: hueBuckets)

        for offset in stride(from: 0, to: bytes.count - 3, by: 4) {
            let r = Double(bytes[offset]) / 255
            let g = Double(bytes[offset + 1]) / 255
            let b = Double(bytes[offset + 2]) / 255
            let brightness = max(r, g, b)
            let chroma = brightness - min(r, g, b)
            guard brightness > minimumBrightness, chroma > minimumChroma else { continue }

            var hue: Double
            if brightness == r {
                hue = ((g - b) / chroma).truncatingRemainder(dividingBy: 6)
            } else if brightness == g {
                hue = (b - r) / chroma + 2
            } else {
                hue = (r - g) / chroma + 4
            }
            hue /= 6
            if hue < 0 { hue += 1 }

            let saturation = chroma / brightness
            let weight = saturation * saturation * brightness
            let bucket = min(hueBuckets - 1, Int(hue * Double(hueBuckets)))
            weights[bucket] += weight
            saturationSums[bucket] += saturation * weight
            sines[bucket] += sin(hue * 2 * .pi) * weight
            cosines[bucket] += cos(hue * 2 * .pi) * weight
        }

        var bestBucket = -1
        var bestScore = 0.0
        for bucket in 0..<hueBuckets {
            let score = weights[bucket] + (weights[(bucket + 1) % hueBuckets] + weights[(bucket + hueBuckets - 1) % hueBuckets]) * 0.5
            if score > bestScore {
                bestBucket = bucket
                bestScore = score
            }
        }
        guard bestBucket >= 0, bestScore > minimumWeight, weights[bestBucket] > 0 else { return nil }

        var hue = atan2(sines[bestBucket], cosines[bestBucket]) / (2 * .pi)
        if hue < 0 { hue += 1 }
        return tint(hue: hue, saturation: saturationSums[bestBucket] / weights[bestBucket])
    }

    public static func tint(hue: Double, saturation: Double) -> LessonHeaderTint {
        let scaled = min(saturationRange.upperBound, max(saturationRange.lowerBound, saturation * saturationScale))
        return LessonHeaderTint(hue: hue, saturation: scaled, brightness: tintBrightness)
    }
}
