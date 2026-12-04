import HelpiiDesign
import Foundation

/// Theme colors with their defaults.
struct SpreadsheetThemeColors {
    static let defaultSchemeColors = [
        "000000", "FFFFFF", "44546A", "E7E6E6", "4472C4", "ED7D31",
        "A5A5A5", "FFC000", "5B9BD5", "70AD47", "0563C1", "954F72",
    ]
    private static let schemeNames = [
        "dk1", "lt1", "dk2", "lt2", "accent1", "accent2",
        "accent3", "accent4", "accent5", "accent6", "hlink", "folHlink",
    ]

    var schemeColors = SpreadsheetThemeColors.defaultSchemeColors

    init() {}

    init(themeXML: Data) {
        guard let root = SpreadsheetXMLNode.parse(themeXML),
              let scheme = root.child("themeElements")?.child("clrScheme")
        else { return }
        for (index, name) in Self.schemeNames.enumerated() {
            guard let node = scheme.child(name) else { continue }
            if let value = node.child("srgbClr")?.attribute("val") ?? node.child("sysClr")?.attribute("lastClr") {
                schemeColors[index] = value
            }
        }
    }

    /// Excel's theme index swaps the light and dark pairs.
    func color(themeIndex: Int) -> String? {
        let mapped = switch themeIndex {
        case 0: 1
        case 1: 0
        case 2: 3
        case 3: 2
        default: themeIndex
        }
        return schemeColors.indices.contains(mapped) ? schemeColors[mapped] : nil
    }
}

enum SpreadsheetColor {
    static let indexedColors = [
        "000000", "FFFFFF", "FF0000", "00FF00", "0000FF", "FFFF00", "FF00FF", "00FFFF",
        "000000", "FFFFFF", "FF0000", "00FF00", "0000FF", "FFFF00", "FF00FF", "00FFFF",
        "800000", "008000", "000080", "808000", "800080", "008080", "C0C0C0", "808080",
        "9999FF", "993366", "FFFFCC", "CCFFFF", "660066", "FF8080", "0066CC", "CCCCFF",
        "000080", "FF00FF", "FFFF00", "00FFFF", "800080", "800000", "008080", "0000FF",
        "00CCFF", "CCFFFF", "CCFFCC", "FFFF99", "99CCFF", "FF99CC", "CC99FF", "FFCC99",
        "3366FF", "33CCCC", "99CC00", "FFCC00", "FF9900", "FF6600", "666699", "969696",
        "003366", "339966", "003300", "333300", "993300", "993366", "333399", "333333",
    ]

    /// ARGB or RGB hex.
    static func hex(_ text: String) -> HelpiiColorValue? {
        var digits = text.trimmingCharacters(in: .whitespaces)
        if digits.hasPrefix("#") { digits.removeFirst() }
        if digits.count == 8 { digits.removeFirst(2) }
        guard digits.count == 6, let value = UInt32(digits, radix: 16) else { return nil }
        return HelpiiColorValue(
            red: Double((value >> 16) & 0xFF) / 255,
            green: Double((value >> 8) & 0xFF) / 255,
            blue: Double(value & 0xFF) / 255
        )
    }

    /// Tint through HLS.
    static func tinted(_ color: HelpiiColorValue, tint: Double) -> HelpiiColorValue {
        let (r, g, b) = (color.red, color.green, color.blue)
        let maximum = max(r, g, b)
        let minimum = min(r, g, b)
        var lightness = (maximum + minimum) / 2
        var saturation = 0.0
        var hue = 0.0
        if maximum != minimum {
            let delta = maximum - minimum
            saturation = lightness <= 0.5 ? delta / (maximum + minimum) : delta / (2 - maximum - minimum)
            if maximum == r {
                hue = (g - b) / delta + (g < b ? 6 : 0)
            } else if maximum == g {
                hue = (b - r) / delta + 2
            } else {
                hue = (r - g) / delta + 4
            }
            hue /= 6
        }
        lightness = tint >= 0 ? lightness * (1 - tint) + tint : lightness * (tint + 1)
        guard saturation != 0 else { return HelpiiColorValue(red: lightness, green: lightness, blue: lightness) }
        let q = lightness >= 0.5 ? lightness + saturation - lightness * saturation : lightness * (saturation + 1)
        let p = lightness * 2 - q
        func channel(_ input: Double) -> Double {
            var t = input
            if t < 0 { t += 1 }
            if t > 1 { t -= 1 }
            if t < 1.0 / 6 { return p + (q - p) * 6 * t }
            if t < 0.5 { return q }
            if t < 2.0 / 3 { return p + (q - p) * (2.0 / 3 - t) * 6 }
            return p
        }
        return HelpiiColorValue(red: channel(hue + 1.0 / 3), green: channel(hue), blue: channel(hue - 1.0 / 3))
    }

    static func resolve(
        _ node: SpreadsheetXMLNode?,
        theme: SpreadsheetThemeColors,
        indexedOverride: [String]?
    ) -> HelpiiColorValue? {
        guard let node else { return nil }
        if spreadsheetXMLIsTrue(node.attribute("auto")) { return nil }
        var base: HelpiiColorValue?
        if let rgb = node.attribute("rgb") {
            base = hex(rgb)
        } else if let index = node.attribute("theme").flatMap(Int.init) {
            base = theme.color(themeIndex: index).flatMap(hex)
        } else if let index = node.attribute("indexed").flatMap(Int.init) {
            if index == 0x40 || index == 0x41 { return nil } // system foreground and background
            let table = indexedOverride ?? indexedColors
            base = table.indices.contains(index) ? hex(table[index]) : nil
        }
        guard let base else { return nil }
        guard let tint = node.attribute("tint").flatMap(Double.init), tint != 0 else { return base }
        return tinted(base, tint: tint)
    }
}

/// `xl/styles.xml` to one style per `cellXfs/xf`.
enum SpreadsheetStylesReader {
    static let fontScale = 1.17
    static let defaultFontPoints = 11.0

    private struct FontStyle {
        var isBold = false
        var isItalic = false
        var isUnderlined = false
        var isStruckThrough = false
        var size = SpreadsheetCellStyle.defaultFontSize
        var color: HelpiiColorValue?
    }

    static func read(_ data: Data?, theme: SpreadsheetThemeColors) -> [SpreadsheetCellStyle] {
        guard let data, let root = SpreadsheetXMLNode.parse(data) else { return [SpreadsheetCellStyle()] }

        let indexed = root.child("colors")?.child("indexedColors")?.all("rgbColor").compactMap { $0.attribute("rgb") }
        let indexedOverride = indexed?.isEmpty == false ? indexed : nil
        func color(_ node: SpreadsheetXMLNode?) -> HelpiiColorValue? {
            SpreadsheetColor.resolve(node, theme: theme, indexedOverride: indexedOverride)
        }

        var customFormats: [Int: String] = [:]
        for format in root.child("numFmts")?.all("numFmt") ?? [] {
            if let id = format.attribute("numFmtId").flatMap(Int.init), let code = format.attribute("formatCode") {
                customFormats[id] = code
            }
        }

        let fonts = (root.child("fonts")?.all("font") ?? []).map { font($0, color: color) }
        let fills = (root.child("fills")?.all("fill") ?? []).map { fill($0, color: color) }
        let borders = (root.child("borders")?.all("border") ?? []).map { node in
            (left: edge(node.child("left"), color: color), right: edge(node.child("right"), color: color),
             top: edge(node.child("top"), color: color), bottom: edge(node.child("bottom"), color: color))
        }

        let styles = (root.child("cellXfs")?.all("xf") ?? []).map { xf -> SpreadsheetCellStyle in
            var style = SpreadsheetCellStyle()
            if let index = xf.attribute("fontId").flatMap(Int.init), fonts.indices.contains(index) {
                let font = fonts[index]
                style.isBold = font.isBold
                style.isItalic = font.isItalic
                style.isUnderlined = font.isUnderlined
                style.isStruckThrough = font.isStruckThrough
                style.fontSize = font.size
                style.textColor = font.color
            }
            if let index = xf.attribute("fillId").flatMap(Int.init), fills.indices.contains(index) {
                style.fillColor = fills[index]
            }
            if let index = xf.attribute("borderId").flatMap(Int.init), borders.indices.contains(index) {
                style.leftBorder = borders[index].left
                style.rightBorder = borders[index].right
                style.topBorder = borders[index].top
                style.bottomBorder = borders[index].bottom
            }
            if let id = xf.attribute("numFmtId").flatMap(Int.init) {
                style.numberFormatCode = customFormats[id] ?? SpreadsheetNumberFormat.builtInCode(id) ?? "General"
            }
            if let alignment = xf.child("alignment") {
                style.horizontalAlignment = switch alignment.attribute("horizontal") {
                case "left", "fill", "justify", "distributed": .left
                case "center", "centerContinuous": .center
                case "right": .right
                default: .general
                }
                style.verticalAlignment = switch alignment.attribute("vertical") {
                case "top": .top
                case "center", "justify", "distributed": .center
                default: .bottom
                }
                style.wrapsText = spreadsheetXMLIsTrue(alignment.attribute("wrapText"))
                style.indentLevel = alignment.attribute("indent").flatMap(Int.init) ?? 0
            }
            return style
        }
        return styles.isEmpty ? [SpreadsheetCellStyle()] : styles
    }

    private static func flag(_ node: SpreadsheetXMLNode?) -> Bool {
        guard let node else { return false }
        guard let value = node.attribute("val") else { return true }
        return spreadsheetXMLIsTrue(value)
    }

    private static func font(_ node: SpreadsheetXMLNode, color: (SpreadsheetXMLNode?) -> HelpiiColorValue?) -> FontStyle {
        var font = FontStyle()
        font.isBold = flag(node.child("b"))
        font.isItalic = flag(node.child("i"))
        font.isStruckThrough = flag(node.child("strike"))
        if let underline = node.child("u") {
            font.isUnderlined = underline.attribute("val") != "none"
        }
        let points = node.child("sz")?.attribute("val").flatMap(Double.init) ?? defaultFontPoints
        font.size = points * fontScale
        font.color = color(node.child("color"))
        return font
    }

    private static func fill(_ node: SpreadsheetXMLNode, color: (SpreadsheetXMLNode?) -> HelpiiColorValue?) -> HelpiiColorValue? {
        if let pattern = node.child("patternFill") {
            switch pattern.attribute("patternType") {
            case "none", "gray125", "gray0625": return nil
            default: return color(pattern.child("fgColor")) ?? color(pattern.child("bgColor"))
            }
        }
        if let gradient = node.child("gradientFill") {
            return color(gradient.all("stop").first?.child("color"))
        }
        return nil
    }

    private static func edge(_ node: SpreadsheetXMLNode?, color: (SpreadsheetXMLNode?) -> HelpiiColorValue?) -> SpreadsheetBorderEdge? {
        guard let node, let style = node.attribute("style"), style != "none" else { return nil }
        let width: Double = switch style {
        case "medium", "mediumDashed", "mediumDashDot", "mediumDashDotDot", "slantDashDot": 2
        case "thick", "double": 3
        default: 1
        }
        let lowered = style.lowercased()
        return SpreadsheetBorderEdge(
            width: width,
            color: color(node.child("color")) ?? .black,
            isDashed: lowered.contains("dash") || lowered == "dotted" || lowered == "hair"
        )
    }
}
