import CoreGraphics
import SwiftUI

public enum DS {
    /// Colors as plain values. Use `DS.Colors.x` in views and `DS.Values.x` where numbers are needed.
    public enum Values {
        public static let background = HelpiiColorValue(hex: "#191A1F")
        public static let surface1 = HelpiiColorValue(hex: "#1F2025")
        public static let surface2 = HelpiiColorValue(hex: "#26272D")
        public static let surface3 = HelpiiColorValue(hex: "#2E2F36")
        public static let surface4 = HelpiiColorValue(hex: "#36373F")
        public static let unmapped1A1A1A = HelpiiColorValue(hex: "#1A1A1A")
        public static let borderSubtle = HelpiiColorValue.white.opacity(0.08)
        public static let borderStrong = HelpiiColorValue.white.opacity(0.14)
        public static let textPrimary = HelpiiColorValue(hex: "#ECECEF")
        public static let textSecondary = HelpiiColorValue(hex: "#9093A0")
        public static let textTertiary = HelpiiColorValue(hex: "#5C5E6A")
        /// HeyHelpii's own, for the glass look: the two greys above, bright enough to read over glass.
        public static let textSecondaryOnGlass = HelpiiColorValue(hex: "#CCCED9")
        public static let textTertiaryOnGlass = HelpiiColorValue(hex: "#ADB0BD")
        public static let textOnAccent = HelpiiColorValue.white
        public static let blue50 = HelpiiColorValue(hex: "#eff6ff")
        public static let blue100 = HelpiiColorValue(hex: "#dbeafe")
        public static let blue200 = HelpiiColorValue(hex: "#bfdbfe")
        public static let blue300 = HelpiiColorValue(hex: "#93c5fd")
        public static let blue400 = HelpiiColorValue(hex: "#60a5fa")
        public static let blue500 = HelpiiColorValue(hex: "#3b82f6")
        public static let blue600 = HelpiiColorValue(hex: "#2563eb")
        public static let blue700 = HelpiiColorValue(hex: "#1d4ed8")
        public static let blue800 = HelpiiColorValue(hex: "#1e40af")
        public static let blue900 = HelpiiColorValue(hex: "#1e3a8a")
        public static let blue950 = HelpiiColorValue(hex: "#172554")
        public static let accent = HelpiiColorValue(hex: "#2563eb")
        public static let accentHover = HelpiiColorValue(hex: "#1d4ed8")
        public static let accentText = HelpiiColorValue(hex: "#60a5fa")
        public static let accentSubtle = HelpiiColorValue(hex: "#3b82f6").opacity(0.1)
        public static let destructive = HelpiiColorValue(hex: "#E5484D")
        public static let destructiveHover = HelpiiColorValue(hex: "#F2555A")
        public static let destructiveText = HelpiiColorValue(hex: "#FF6369")
        public static let success = HelpiiColorValue(hex: "#059669")
        public static let warning = HelpiiColorValue(hex: "#FFB224")
        public static let warningAlt = HelpiiColorValue(hex: "#F1A10D")
        public static let info = HelpiiColorValue(hex: "#70B8FF")
        public static let infoAlt = HelpiiColorValue(hex: "#9DC2FF")
        public static let purple = HelpiiColorValue(hex: "#8F46EB")
        public static let pink = HelpiiColorValue(hex: "#E84D9E")
        public static let orange = HelpiiColorValue(hex: "#FF8C33")
        /// A second static holding `#1e40af`.
        public static let aliasBlue800 = HelpiiColorValue(hex: "#1e40af")
        /// A second static holding `#1d4ed8`.
        public static let aliasBlue700 = HelpiiColorValue(hex: "#1d4ed8")
        public static let unmapped22232A = HelpiiColorValue(hex: "#22232A")
        public static let unmappedTextPrimary12 = HelpiiColorValue(hex: "#ECECEF").opacity(0.12)
        public static let unmappedTextPrimary38 = HelpiiColorValue(hex: "#ECECEF").opacity(0.38)
    }

    public enum Colors {
        public static let background = Values.background.color
        public static let surface1 = Values.surface1.color
        public static let surface2 = Values.surface2.color
        public static let surface3 = Values.surface3.color
        public static let surface4 = Values.surface4.color
        public static let unmapped1A1A1A = Values.unmapped1A1A1A.color
        public static let borderSubtle = Values.borderSubtle.color
        public static let borderStrong = Values.borderStrong.color
        public static let textPrimary = Values.textPrimary.color
        /// Brighter on glass: the greys below are made for pure black.
        public static let textSecondary = HelpiiGlassAwareColor.color(Values.textSecondary, onGlass: Values.textSecondaryOnGlass)
        public static let textTertiary = HelpiiGlassAwareColor.color(Values.textTertiary, onGlass: Values.textTertiaryOnGlass)
        public static let textOnAccent = Values.textOnAccent.color
        public static let blue50 = Values.blue50.color
        public static let blue100 = Values.blue100.color
        public static let blue200 = Values.blue200.color
        public static let blue300 = Values.blue300.color
        public static let blue400 = Values.blue400.color
        public static let blue500 = Values.blue500.color
        public static let blue600 = Values.blue600.color
        public static let blue700 = Values.blue700.color
        public static let blue800 = Values.blue800.color
        public static let blue900 = Values.blue900.color
        public static let blue950 = Values.blue950.color
        public static let accent = Values.accent.color
        public static let accentHover = Values.accentHover.color
        public static let accentText = Values.accentText.color
        public static let accentSubtle = Values.accentSubtle.color
        public static let destructive = Values.destructive.color
        public static let destructiveHover = Values.destructiveHover.color
        public static let destructiveText = Values.destructiveText.color
        public static let success = Values.success.color
        public static let warning = Values.warning.color
        public static let warningAlt = Values.warningAlt.color
        public static let info = Values.info.color
        public static let infoAlt = Values.infoAlt.color
        public static let purple = Values.purple.color
        public static let pink = Values.pink.color
        public static let orange = Values.orange.color
        public static let aliasBlue800 = Values.aliasBlue800.color
        public static let aliasBlue700 = Values.aliasBlue700.color
        public static let unmapped22232A = Values.unmapped22232A.color
        public static let unmappedTextPrimary12 = Values.unmappedTextPrimary12.color
        public static let unmappedTextPrimary38 = Values.unmappedTextPrimary38.color

        /// The overlay cursor tint: the hex stored under `overlayCursorColorHex`, or the default blue choice.
        public static func overlayCursorColorValue(defaults: UserDefaults = .standard) -> HelpiiColorValue {
            HelpiiColorValue(hex: defaults.string(forKey: overlayCursorColorHexKey) ?? defaultOverlayCursorHex)
        }

        public static let overlayCursorColorHexKey = "overlayCursorColorHex"
        /// settings "Cursor": `blue`, the choice used when the key is missing.
        public static let defaultOverlayCursorHex = "#3380FF"
    }

    public enum Spacing {
        public static let xs: CGFloat = 4
        public static let sm: CGFloat = 8
        public static let md: CGFloat = 12
        public static let lg: CGFloat = 16
        public static let xl: CGFloat = 20
        public static let xxl: CGFloat = 24
        public static let xxxl: CGFloat = 32
    }

    public enum CornerRadius {
        public static let small: CGFloat = 6
        public static let medium: CGFloat = 8
        public static let large: CGFloat = 10
        public static let extraLarge: CGFloat = 12
        public static let pill: CGFloat = .infinity
    }

    /// Durations from const data. Inside `DS`, write `SwiftUI.Animation` for the SwiftUI type.
    public enum Animation {
        public static let fast: Double = 0.15
        public static let normal: Double = 0.25
        public static let slow: Double = 0.4
    }

    /// Only the order is known; names follow it.
    public enum StateLayer {
        public static let hover: Double = 0.08
        public static let focus: Double = 0.12
        public static let pressed: Double = 0.12
        public static let dragged: Double = 0.16
    }
}
