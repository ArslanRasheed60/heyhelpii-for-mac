import CoreGraphics
import DrawingMarks
import Foundation

/// Wash and grain bitmaps. Row 0 of each image is the smallest canvas y.
public enum FilterRasters {
    /// The filled path at `pxu`, displaced whole pixels by turbulence (no interpolation), transparent out of bounds.
    /// `rect` is the layer's rect, `path` in canvas coordinates.
    public static func wash(path: CGPath, colour: CSSColor, rect: CGRect, pxu: Double) -> CGImage? {
        let w = Int((rect.width * pxu).rounded(.up)), h = Int((rect.height * pxu).rounded(.up))
        guard w > 0, h > 0, let ctx = bitmap(w, h) else { return nil }
        ctx.translateBy(x: 0, y: CGFloat(h))
        ctx.scaleBy(x: pxu, y: -pxu)
        ctx.translateBy(x: -rect.minX, y: -rect.minY)
        ctx.addPath(path)
        ctx.setFillColor(colour.cgColor)
        ctx.fillPath()
        guard let data = ctx.data else { return nil }
        let bytes = ctx.bytesPerRow
        let source = data.bindMemory(to: UInt8.self, capacity: bytes * h)
        var out = [UInt8](repeating: 0, count: bytes * h)
        let noise = WashFilter.noise()
        for y in 0..<h {
            for x in 0..<w {
                let at = WashFilter.samplePosition(pixelX: x, pixelY: y, pixelsPerUnit: pxu)
                let shift = WashFilter.shift(sample: noise.sample(x: at.x, y: at.y), pixelsPerUnit: pxu)
                let sx = x + shift, sy = y + shift
                guard sx >= 0, sy >= 0, sx < w, sy < h else { continue }
                let from = sy * bytes + sx * 4, to = y * bytes + x * 4
                for c in 0..<4 { out[to + c] = source[from + c] }
            }
        }
        return image(&out, w, h, bytes)
    }

    /// `alpha = clamp(1.1 − 1.2·n, 0, 1)` over the rect. Where the noise is sampled is taken from the wash rule.
    public static func grain(rect: CGRect, pxu: Double) -> CGImage? {
        let w = Int((rect.width * pxu).rounded(.up)), h = Int((rect.height * pxu).rounded(.up))
        guard w > 0, h > 0 else { return nil }
        let noise = GrainFilter.noise()
        var out = [UInt8](repeating: 0, count: w * h * 4)
        for y in 0..<h {
            for x in 0..<w {
                let at = WashFilter.samplePosition(pixelX: x, pixelY: y, pixelsPerUnit: pxu)
                let a = UInt8((GrainFilter.alpha(sample: noise.sample(x: at.x, y: at.y)) * 255).rounded())
                let i = (y * w + x) * 4
                out[i] = a
                out[i + 1] = a
                out[i + 2] = a
                out[i + 3] = a
            }
        }
        return image(&out, w, h, w * 4)
    }

    private static func bitmap(_ w: Int, _ h: Int) -> CGContext? {
        CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    }

    private static func image(_ bytes: inout [UInt8], _ w: Int, _ h: Int, _ row: Int) -> CGImage? {
        let provider = CGDataProvider(data: Data(bytes) as CFData)!
        return CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: row, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue), provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }
}
