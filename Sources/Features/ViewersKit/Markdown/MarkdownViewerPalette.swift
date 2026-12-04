import AppKit
import SwiftUI

/// Dynamic white-level pairs.
public enum MarkdownViewerPalette {
    static func white(dark: CGFloat, light: CGFloat) -> NSColor {
        dynamic(dark: NSColor(srgbRed: dark, green: dark, blue: dark, alpha: 1),
                light: NSColor(srgbRed: light, green: light, blue: light, alpha: 1))
    }

    static func dynamic(dark: NSColor, light: NSColor) -> NSColor {
        NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
        }
    }

    public static let pageBackground = white(dark: 0.105, light: 0.995)
    public static let copyPillForeground = white(dark: 0.56, light: 0.45)
    public static let copyPillFill = white(dark: 0.17, light: 0.93)
    public static let heading = white(dark: 0.97, light: 0.08)
    public static let body = white(dark: 0.88, light: 0.16)
    public static let secondary = white(dark: 0.56, light: 0.45)
    public static let link = dynamic(
        dark: NSColor(srgbRed: 0.42, green: 0.63, blue: 0.98, alpha: 1),
        light: NSColor(srgbRed: 0, green: 0.4, blue: 0.86, alpha: 1)
    )
    public static let inlineCodeBackground = white(dark: 0.2, light: 0.925)
    public static let codeBlockBackground = white(dark: 0.155, light: 0.955)
    public static let rule = white(dark: 0.24, light: 0.86)
    public static let quotePlateFill = white(dark: 0.137255, light: 0.965)
    public static let quotePlateStroke = white(dark: 0.254902, light: 0.86)
    public static let quoteAccentBar = white(dark: 0.6, light: 0.55)
}
