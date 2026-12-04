import CoreGraphics
import Foundation

/// Pixel size and bit rate of a drawing video.
public struct DrawingVideoGeometry: Sendable, Equatable {
    public static let maximumWidth = 3840.0
    public static let maximumHeight = 2160.0
    public static let bitsPerPixelPerSecond = 6.0
    public static let framesPerSecond: Int32 = 30
    public static let queueDepth = 6

    public var width: Int
    public var height: Int

    public init(width: Int, height: Int) {
        self.width = width
        self.height = height
    }

    /// Scaled to the backing, shrunk to fit 4K, floored to even numbers for H.264.
    public init(rect: CGRect, scale: CGFloat) {
        let pixelWidth = (Double(rect.width) * Double(scale)).rounded()
        let pixelHeight = (Double(rect.height) * Double(scale)).rounded()
        let fit = min(1, Self.maximumWidth / pixelWidth, Self.maximumHeight / pixelHeight)
        width = 2 * Int((pixelWidth * fit / 2).rounded(.down))
        height = 2 * Int((pixelHeight * fit / 2).rounded(.down))
    }

    public var averageBitRate: Int {
        Int(Double(width * height) * Self.bitsPerPixelPerSecond)
    }
}

/// The video's name in Downloads.
public enum DrawingVideoFileName {
    public static let emptyTitle = "HeyHelpii drawing"
    public static let maximumCharacters = 80

    /// Forbidden characters become word breaks, joined by one space, then trimmed and cut to 80.
    public static func baseName(title: String) -> String {
        let forbidden = CharacterSet(charactersIn: "/\\:?%*|\"<>")
        let joined = title.components(separatedBy: forbidden).joined(separator: " ")
        let trimmed = joined.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? emptyTitle : String(trimmed.prefix(maximumCharacters))
    }

    public static func unique(baseName: String, exists: (String) -> Bool) -> String {
        let first = "\(baseName).mp4"
        guard exists(first) else { return first }
        var number = 2
        while exists("\(baseName) \(number).mp4") {
            number += 1
        }
        return "\(baseName) \(number).mp4"
    }
}
