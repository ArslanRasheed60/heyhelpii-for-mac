import Foundation
import SwiftUI

/// `color` turns it into the SwiftUI color views draw with.
public struct HelpiiColorValue: Hashable, Sendable {
    public var red: Double
    public var green: Double
    public var blue: Double
    public var opacity: Double

    public init(red: Double, green: Double, blue: Double, opacity: Double = 1) {
        self.red = red
        self.green = green
        self.blue = blue
        self.opacity = opacity
    }

    public init(white: Double, opacity: Double = 1) {
        self.init(red: white, green: white, blue: white, opacity: opacity)
    }

    /// Channels given on the 0...255 scale, as the home palette helper takes them.
    public init(red255: Double, green255: Double, blue255: Double) {
        self.init(red: red255 / 255, green: green255 / 255, blue: blue255 / 255)
    }

    /// Text with no leading hex digits scans as 0, so it becomes opaque black. Only the low 24 bits are read and
    /// opacity is always 1.
    public init(hex: String) {
        let digits = hex
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "#", with: "")
        let value = Scanner(string: digits).scanUInt64(representation: .hexadecimal) ?? 0
        self.init(
            red: Double((value & 0xFF0000) >> 16) / 255,
            green: Double((value & 0x00FF00) >> 8) / 255,
            blue: Double(value & 0x0000FF) / 255
        )
    }

    public static let white = HelpiiColorValue(white: 1)
    public static let black = HelpiiColorValue(white: 0)
    public static let clear = HelpiiColorValue(white: 0, opacity: 0)

    /// `Color.opacity(_:)` semantics: multiplies the existing opacity.
    public func opacity(_ factor: Double) -> HelpiiColorValue {
        HelpiiColorValue(red: red, green: green, blue: blue, opacity: opacity * factor)
    }

    /// Mixes each channel toward white by `amount` and returns an opaque color.
    public func lightened(by amount: Double) -> HelpiiColorValue {
        HelpiiColorValue(
            red: red + (1 - red) * amount,
            green: green + (1 - green) * amount,
            blue: blue + (1 - blue) * amount
        )
    }

    public var color: Color {
        Color(.sRGB, red: red, green: green, blue: blue, opacity: opacity)
    }

    public var nsColor: NSColor {
        NSColor(srgbRed: red, green: green, blue: blue, alpha: opacity)
    }
}

extension Color {
    /// See `HelpiiColorValue.init(hex:)`.
    public init(hex: String) {
        self = HelpiiColorValue(hex: hex).color
    }
}
