import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

@MainActor
public final class AnnotatedCaptureTwins {
    public static let limit = 4
    public private(set) var pairs: [(annotated: Data, original: Data)] = []

    public init() {}

    public func remember(annotated: Data, original: Data) {
        pairs.append((annotated, original))
        if pairs.count > Self.limit { pairs.removeFirst(pairs.count - Self.limit) }
    }

    public func annotatedTwin(of original: Data) -> Data? {
        pairs.last { $0.original == original }?.annotated
    }
}

/// Burns the whole stroke into a screenshot, with no fade. The live panels are excluded from capture, which is why this
/// exists.
public enum AnnotationComposite {
    public static let touchInset: CGFloat = -8
    public static let jpegQuality: CGFloat = 0.8
    public static let underAlpha: CGFloat = 0.22
    public static let underWidthFactor: CGFloat = 1.35
    public static let overAlpha: CGFloat = 0.55

    public static func touches(strokes: [AnnotationStroke], displayFrame: CGRect) -> Bool {
        let frame = displayFrame.insetBy(dx: touchInset, dy: touchInset)
        return strokes.contains { $0.points.contains(where: frame.contains) }
    }

    /// A CG bitmap's origin is at the bottom left like AppKit's, so the y flip is implicit here.
    public static func composite(imageData: Data, displayFrame: CGRect, strokes: [AnnotationStroke], color: DriveColor) -> Data? {
        guard displayFrame.width > 0, displayFrame.height > 0,
            let source = CGImageSourceCreateWithData(imageData as CFData, nil),
            let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
            let context = CGContext(
                data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        let bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        context.draw(image, in: bounds)

        let scaleX = bounds.width / displayFrame.width
        let scaleY = bounds.height / displayFrame.height
        let width = AnnotationConstants.highlighterLineWidth * scaleX
        context.setLineCap(.round)
        context.setLineJoin(.round)
        for stroke in strokes where stroke.points.count >= 2 {
            let path = CGMutablePath()
            path.addLines(between: stroke.points.map {
                CGPoint(x: ($0.x - displayFrame.minX) * scaleX, y: ($0.y - displayFrame.minY) * scaleY)
            })
            for (alpha, lineWidth) in [(underAlpha, width * underWidthFactor), (overAlpha, width)] {
                context.setLineWidth(lineWidth)
                context.setStrokeColor(CGColor(srgbRed: color.red, green: color.green, blue: color.blue, alpha: alpha))
                context.addPath(path)
                context.strokePath()
            }
        }
        guard let output = context.makeImage() else { return nil }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, output, [kCGImageDestinationLossyCompressionQuality: jpegQuality] as CFDictionary)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }
}
