import AppKit
import CoreGraphics
import ImageIO

/// JPEG output for lesson files.
public enum LessonJPEG {
    public static let lessonQuality = 0.86
    public static let whiteBoardQuality = 0.9
    public static let posterMaximumWidth = 1800
    public static let photoMaximumWidth = 1100

    /// The size an image is redrawn to, or nil when it already fits: `max × round(h × max / w)`.
    public static func scaledSize(width: Int, height: Int, maximumWidth: Int) -> (width: Int, height: Int)? {
        guard width > maximumWidth else { return nil }
        let scaled = roundedAwayFromZero(Double(height) * Double(maximumWidth) / Double(width))
        return (maximumWidth, Int(scaled))
    }

    /// nil when the image can't be redrawn or encoded. The folder writer treats that as "skip this file".
    public static func encode(_ image: CGImage, maximumWidth: Int, quality: Double = lessonQuality) -> Data? {
        var source = image
        if let size = scaledSize(width: image.width, height: image.height, maximumWidth: maximumWidth) {
            guard let context = makeContext(width: size.width, height: size.height) else { return nil }
            context.interpolationQuality = .high
            context.draw(image, in: CGRect(x: 0, y: 0, width: size.width, height: size.height))
            guard let redrawn = context.makeImage() else { return nil }
            source = redrawn
        }
        return encodeUnscaled(source, quality: quality)
    }

    /// A blank white page the size of the canvas, each side at least 1.
    public static func whiteBoard(canvasWidth: Int, canvasHeight: Int) -> Data? {
        let width = max(1, canvasWidth)
        let height = max(1, canvasHeight)
        guard let context = makeContext(width: width, height: height) else { return nil }
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        guard let image = context.makeImage() else { return nil }
        return encodeUnscaled(image, quality: whiteBoardQuality)
    }

    public static func decode(_ data: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    static func makeContext(width: Int, height: Int) -> CGContext? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        return CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )
    }

    private static func encodeUnscaled(_ image: CGImage, quality: Double) -> Data? {
        NSBitmapImageRep(cgImage: image).representation(using: .jpeg, properties: [.compressionFactor: quality])
    }
}

/// A photo's file name under `photos/`, from its loader key.
public enum LessonPhotoNames {
    public static let maximumSlugCharacters = 80

    public static func fileName(forKey key: String) -> String {
        let normalized = key.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let slug = normalized.unicodeScalars
            .map { CharacterSet.alphanumerics.contains($0) ? String($0) : "-" }
            .joined()
        guard slug.count > maximumSlugCharacters else { return "\(slug).jpg" }
        // djb2 over the normalized key, so two long queries sharing a prefix don't collide.
        let hash = normalized.unicodeScalars.reduce(UInt64(5381)) { $0 &* 33 &+ UInt64($1.value) }
        return "\(slug.prefix(maximumSlugCharacters))-\(String(hash, radix: 16)).jpg"
    }

    /// Whether a saved program uses this photo: the key without `nopeople:`, inside the lowercased program.
    public static func program(_ lowercasedProgram: String, mentions key: String) -> Bool {
        var query = key
        let prefix = "nopeople:"
        if query.hasPrefix(prefix) {
            query = String(query.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
        }
        return !query.isEmpty && lowercasedProgram.contains(query)
    }
}

/// The picture kept with a lesson: the canvas window's capture over the screenshot the program drew on.
public enum LessonFinalPicture {
    /// White stands in when the screenshot can't be decoded.
    public static func composite(window: CGImage, screenJPEG: Data) -> CGImage? {
        guard let context = LessonJPEG.makeContext(width: window.width, height: window.height) else { return nil }
        let rect = CGRect(x: 0, y: 0, width: window.width, height: window.height)
        context.interpolationQuality = .high
        if let screen = LessonJPEG.decode(screenJPEG) {
            context.draw(screen, in: rect)
        } else {
            context.setFillColor(CGColor(gray: 1, alpha: 1))
            context.fill(rect)
        }
        context.draw(window, in: rect)
        return context.makeImage()
    }
}
