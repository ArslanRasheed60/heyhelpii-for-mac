import HelpiiDesign
import Foundation

/// Spreadsheets reach Quick Look unless the app provides `spreadsheetExtensions`.
public enum HeyHelpiiDocumentRoute: Equatable, Sendable {
    case pdf, image, html, markdown, spreadsheet, quickLook

    public static let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "gif", "tiff", "heic", "webp", "bmp", "svg"]
    public static let htmlExtensions: Set<String> = ["html", "htm", "xhtml"]
    public static let defaultMarkdownExtensions: Set<String> = ["md", "markdown"]

    public static func route(path: String, spreadsheetExtensions: Set<String> = []) -> Self {
        let ext = (path as NSString).pathExtension.lowercased()
        if ext == "pdf" { return .pdf }
        if imageExtensions.contains(ext) { return .image }
        if htmlExtensions.contains(ext) { return .html }
        if defaultMarkdownExtensions.contains(ext) { return .markdown }
        if spreadsheetExtensions.contains(ext) { return .spreadsheet }
        return .quickLook
    }
}

/// Thumbnails (`HomeSpaceArtifactThumbnailLoader`).
public enum HeyHelpiiThumbnailLimits {
    public static let maxConcurrent = 2
    public static let cacheTotalCost = 32 * 1024 * 1024
    public static let cacheCount = 128
    public static let targetSize = CGSize(width: 158, height: 116)
    public static let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "gif", "tiff", "heic", "webp", "bmp"]
}

/// Style of a file's badge and label. The app can supply its own table.
public struct HeyHelpiiFileTypeStyle: Equatable, Sendable {
    public var symbolName: String
    public var tintHex: String
    public var kindLabel: String

    public init(symbolName: String, tintHex: String, kindLabel: String) {
        self.symbolName = symbolName
        self.tintHex = tintHex
        self.kindLabel = kindLabel
    }

    public static func guessed(forPath path: String) -> Self {
        let style = HelpiiFileTypeStyle.style(forEntry: path)
        return Self(symbolName: style.symbolName, tintHex: style.tintHex, kindLabel: style.kindLabel)
    }
}
