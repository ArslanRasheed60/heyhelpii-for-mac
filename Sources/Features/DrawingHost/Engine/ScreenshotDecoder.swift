import CoreGraphics
import DrawingMarks
import Foundation
import ImageIO

public enum ScreenshotDecoder {
    public static func decode(_ data: Data?, width w: Int, height h: Int) -> ScreenPixels? {
        guard let data, w >= 1, h >= 1,
            let source = CGImageSourceCreateWithData(data as CFData, nil),
            let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
            let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        let drew = bytes.withUnsafeMutableBytes { raw -> Bool in
            guard let context = CGContext(
                data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.interpolationQuality = .high
            // Bitmap contexts address memory top row first, so row 0 of `bytes` is the image's top.
            context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        return drew ? ScreenPixels(width: w, height: h, rgba: bytes) : nil
    }
}
