import CoreGraphics
import Foundation

/// `ScreenDrawingCSSColor`: an sRGB colour parsed from a CSS string.
public struct CSSColor: Sendable, Hashable {
    public var red: Double
    public var green: Double
    public var blue: Double
    public var alpha: Double

    public init(red: Double, green: Double, blue: Double, alpha: Double = 1) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }

    public enum Parsed: Sendable, Hashable {
        /// `none` and `transparent`: paint nothing.
        case noColour
        case colour(CSSColor)
        /// Not a colour the parser knows.
        case invalid
    }

    public var cgColor: CGColor {
        CGColor(srgbRed: red, green: green, blue: blue, alpha: alpha)
    }

    /// Alpha multiplied by `opacity` clamped to 0…1.
    public func multiplied(by opacity: Double) -> CSSColor {
        var out = self
        out.alpha = alpha * Swift.max(0, Swift.min(1, opacity))
        return out
    }

    /// A fill as painted: `value` (or `fallback` when nil) times `opacity`. Nil means no colour.
    public static func paint(_ value: String?, opacity: Double = 1, fallback: CSSColor? = nil) -> CSSColor? {
        guard let value else { return fallback?.multiplied(by: opacity) }
        switch parse(value) {
        case .noColour: return nil
        case .colour(let c): return c.multiplied(by: opacity)
        case .invalid: return fallback?.multiplied(by: opacity)
        }
    }

    public static func parse(_ raw: String) -> Parsed {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = text.lowercased()
        if lower == "none" || lower == "transparent" { return .noColour }
        if lower.hasPrefix("#") { return hex(String(lower.dropFirst())) }
        if lower.hasPrefix("rgb") { return functional(lower, hsl: false) }
        if lower.hasPrefix("hsl") { return functional(lower, hsl: true) }
        if let packed = named[lower] {
            return .colour(CSSColor(red: Double((packed >> 16) & 255) / 255, green: Double((packed >> 8) & 255) / 255, blue: Double(packed & 255) / 255))
        }
        return .invalid
    }

    private static func hex(_ digits: String) -> Parsed {
        guard [3, 4, 6, 8].contains(digits.count), digits.allSatisfy(\.isHexDigit) else { return .invalid }
        var pairs: [Double] = []
        let chars = Array(digits)
        if chars.count <= 4 {
            pairs = chars.map { Double(Int(String([$0, $0]), radix: 16)!) / 255 }
        } else {
            for i in stride(from: 0, to: chars.count, by: 2) { pairs.append(Double(Int(String(chars[i...(i + 1)]), radix: 16)!) / 255) }
        }
        return .colour(CSSColor(red: pairs[0], green: pairs[1], blue: pairs[2], alpha: pairs.count == 4 ? pairs[3] : 1))
    }

    private static func functional(_ text: String, hsl: Bool) -> Parsed {
        guard let open = text.firstIndex(of: "("), let close = text.lastIndex(of: ")"), open < close else { return .invalid }
        let inner = text[text.index(after: open)..<close].replacingOccurrences(of: "/", with: " / ").replacingOccurrences(of: ",", with: " ")
        var tokens = inner.split(separator: " ").map(String.init)
        var alpha = 1.0
        if let slash = tokens.firstIndex(of: "/") {
            guard slash + 1 < tokens.count, let a = number(tokens[slash + 1], percentScale: 1) else { return .invalid }
            alpha = a
            tokens.removeSubrange(slash...)
        } else if tokens.count == 4 {
            guard let a = number(tokens[3], percentScale: 1) else { return .invalid }
            alpha = a
            tokens.removeLast()
        }
        guard tokens.count == 3 else { return .invalid }
        alpha = Swift.max(0, Swift.min(1, alpha))
        if hsl {
            guard let h = number(tokens[0].replacingOccurrences(of: "deg", with: ""), percentScale: 360),
                  let s = number(tokens[1], percentScale: 1), let l = number(tokens[2], percentScale: 1) else { return .invalid }
            let (r, g, b) = hslToRGB(h, s, l)
            return .colour(CSSColor(red: r, green: g, blue: b, alpha: alpha))
        }
        guard let r = number(tokens[0], percentScale: 255), let g = number(tokens[1], percentScale: 255), let b = number(tokens[2], percentScale: 255) else { return .invalid }
        let unit = { (v: Double) in Swift.max(0, Swift.min(1, v / 255)) }
        return .colour(CSSColor(red: unit(r), green: unit(g), blue: unit(b), alpha: alpha))
    }

    private static func number(_ token: String, percentScale: Double) -> Double? {
        if token.hasSuffix("%") { return Double(token.dropLast()).map { $0 / 100 * percentScale } }
        return Double(token)
    }

    private static func hslToRGB(_ hue: Double, _ sIn: Double, _ lIn: Double) -> (Double, Double, Double) {
        let s = Swift.max(0, Swift.min(1, sIn)), l = Swift.max(0, Swift.min(1, lIn))
        let h = (hue.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360) / 360
        let q = l < 0.5 ? l * (1 + s) : l + s - l * s
        let p = 2 * l - q
        func channel(_ tIn: Double) -> Double {
            var t = tIn
            if t < 0 { t += 1 }
            if t > 1 { t -= 1 }
            if t < 1.0 / 6 { return p + (q - p) * 6 * t }
            if t < 0.5 { return q }
            if t < 2.0 / 3 { return p + (q - p) * (2.0 / 3 - t) * 6 }
            return p
        }
        return (channel(h + 1.0 / 3), channel(h), channel(h - 1.0 / 3))
    }

    /// The CSS named colours. `aliceblue` is confirmed in it. This is the public CSS list.
    static let named: [String: UInt32] = [
        "aliceblue": 0xF0F8FF, "antiquewhite": 0xFAEBD7, "aqua": 0x00FFFF, "aquamarine": 0x7FFFD4, "azure": 0xF0FFFF, "beige": 0xF5F5DC, "bisque": 0xFFE4C4,
        "black": 0x000000, "blanchedalmond": 0xFFEBCD, "blue": 0x0000FF, "blueviolet": 0x8A2BE2, "brown": 0xA52A2A, "burlywood": 0xDEB887, "cadetblue": 0x5F9EA0,
        "chartreuse": 0x7FFF00, "chocolate": 0xD2691E, "coral": 0xFF7F50, "cornflowerblue": 0x6495ED, "cornsilk": 0xFFF8DC, "crimson": 0xDC143C, "cyan": 0x00FFFF,
        "darkblue": 0x00008B, "darkcyan": 0x008B8B, "darkgoldenrod": 0xB8860B, "darkgray": 0xA9A9A9, "darkgreen": 0x006400, "darkgrey": 0xA9A9A9, "darkkhaki": 0xBDB76B,
        "darkmagenta": 0x8B008B, "darkolivegreen": 0x556B2F, "darkorange": 0xFF8C00, "darkorchid": 0x9932CC, "darkred": 0x8B0000, "darksalmon": 0xE9967A,
        "darkseagreen": 0x8FBC8F, "darkslateblue": 0x483D8B, "darkslategray": 0x2F4F4F, "darkslategrey": 0x2F4F4F, "darkturquoise": 0x00CED1, "darkviolet": 0x9400D3,
        "deeppink": 0xFF1493, "deepskyblue": 0x00BFFF, "dimgray": 0x696969, "dimgrey": 0x696969, "dodgerblue": 0x1E90FF, "firebrick": 0xB22222, "floralwhite": 0xFFFAF0,
        "forestgreen": 0x228B22, "fuchsia": 0xFF00FF, "gainsboro": 0xDCDCDC, "ghostwhite": 0xF8F8FF, "gold": 0xFFD700, "goldenrod": 0xDAA520, "gray": 0x808080,
        "green": 0x008000, "greenyellow": 0xADFF2F, "grey": 0x808080, "honeydew": 0xF0FFF0, "hotpink": 0xFF69B4, "indianred": 0xCD5C5C, "indigo": 0x4B0082, "ivory": 0xFFFFF0,
        "khaki": 0xF0E68C, "lavender": 0xE6E6FA, "lavenderblush": 0xFFF0F5, "lawngreen": 0x7CFC00, "lemonchiffon": 0xFFFACD, "lightblue": 0xADD8E6, "lightcoral": 0xF08080,
        "lightcyan": 0xE0FFFF, "lightgoldenrodyellow": 0xFAFAD2, "lightgray": 0xD3D3D3, "lightgreen": 0x90EE90, "lightgrey": 0xD3D3D3, "lightpink": 0xFFB6C1,
        "lightsalmon": 0xFFA07A, "lightseagreen": 0x20B2AA, "lightskyblue": 0x87CEFA, "lightslategray": 0x778899, "lightslategrey": 0x778899, "lightsteelblue": 0xB0C4DE,
        "lightyellow": 0xFFFFE0, "lime": 0x00FF00, "limegreen": 0x32CD32, "linen": 0xFAF0E6, "magenta": 0xFF00FF, "maroon": 0x800000, "mediumaquamarine": 0x66CDAA,
        "mediumblue": 0x0000CD, "mediumorchid": 0xBA55D3, "mediumpurple": 0x9370DB, "mediumseagreen": 0x3CB371, "mediumslateblue": 0x7B68EE, "mediumspringgreen": 0x00FA9A,
        "mediumturquoise": 0x48D1CC, "mediumvioletred": 0xC71585, "midnightblue": 0x191970, "mintcream": 0xF5FFFA, "mistyrose": 0xFFE4E1, "moccasin": 0xFFE4B5,
        "navajowhite": 0xFFDEAD, "navy": 0x000080, "oldlace": 0xFDF5E6, "olive": 0x808000, "olivedrab": 0x6B8E23, "orange": 0xFFA500, "orangered": 0xFF4500, "orchid": 0xDA70D6,
        "palegoldenrod": 0xEEE8AA, "palegreen": 0x98FB98, "paleturquoise": 0xAFEEEE, "palevioletred": 0xDB7093, "papayawhip": 0xFFEFD5, "peachpuff": 0xFFDAB9, "peru": 0xCD853F,
        "pink": 0xFFC0CB, "plum": 0xDDA0DD, "powderblue": 0xB0E0E6, "purple": 0x800080, "rebeccapurple": 0x663399, "red": 0xFF0000, "rosybrown": 0xBC8F8F, "royalblue": 0x4169E1,
        "saddlebrown": 0x8B4513, "salmon": 0xFA8072, "sandybrown": 0xF4A460, "seagreen": 0x2E8B57, "seashell": 0xFFF5EE, "sienna": 0xA0522D, "silver": 0xC0C0C0, "skyblue": 0x87CEEB,
        "slateblue": 0x6A5ACD, "slategray": 0x708090, "slategrey": 0x708090, "snow": 0xFFFAFA, "springgreen": 0x00FF7F, "steelblue": 0x4682B4, "tan": 0xD2B48C, "teal": 0x008080,
        "thistle": 0xD8BFD8, "tomato": 0xFF6347, "turquoise": 0x40E0D0, "violet": 0xEE82EE, "wheat": 0xF5DEB3, "white": 0xFFFFFF, "whitesmoke": 0xF5F5F5, "yellow": 0xFFFF00,
        "yellowgreen": 0x9ACD32,
    ]
}
