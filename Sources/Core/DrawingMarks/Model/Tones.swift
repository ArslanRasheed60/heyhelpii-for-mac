import Foundation

/// The named ink colours and the colour arithmetic built on them.
public enum Tones {
    public static let screen: [String: String] = [
        "ink": "#30333A", "white": "#FFFFFF", "grey": "#7E838D", "butter": "#FFD84D", "sun": "#FFB930", "orange": "#FF9A3C",
        "peach": "#FFB59A", "coral": "#F2706B", "red": "#E5484D", "pink": "#F59AB5", "lilac": "#A897F5", "violet": "#6E5BD8",
        "sky": "#5AA8F5", "blue": "#1F5FCC", "mint": "#7ED6A0", "leaf": "#3E9E5C", "brown": "#A0673D", "tan": "#D9A877", "cream": "#FFF3D6",
    ]

    // The colours things of that name have in a photo, for 3D `figure()` only
    public static let real: [String: String] = [
        "ink": "#2C2E33", "white": "#E8E6E1", "grey": "#8B8E93", "butter": "#E0C477", "sun": "#D6A83C", "orange": "#C9692E",
        "peach": "#D8A287", "coral": "#C1604F", "red": "#A8352D", "pink": "#C7848F", "lilac": "#9E92C0", "violet": "#5D4D90",
        "sky": "#8AAFCC", "blue": "#2F5689", "mint": "#94BCA2", "leaf": "#53794A", "brown": "#6D4A2F", "tan": "#B9946F", "cream": "#E4D9C2",
    ]

    /// Bare tone names a program may write as identifiers.
    public static let names: [String] = [
        "ink", "white", "grey", "butter", "sun", "orange", "peach", "coral", "red", "pink", "lilac", "violet", "sky", "blue", "mint", "leaf", "brown", "tan", "cream",
    ]

    /// Palette lookup, else the string itself, else the fallback, else ink.
    public static func resolve(_ tone: String?, fallback: String? = nil) -> String {
        if let tone, let hex = screen[tone] { return hex }
        return tone.truthy ?? fallback.truthy ?? screen["ink"]!
    }

    public static func resolveReal(_ tone: String?, fallback: String? = nil) -> String {
        if let tone, let hex = real[tone] { return hex }
        return tone.truthy ?? fallback.truthy ?? real["ink"]!
    }

    /// `#RRGGBB` or `RRGGBB`, either case.
    static func channels(_ hex: String) -> (r: Int, g: Int, b: Int)? {
        let body = hex.hasPrefix("#") ? hex.dropFirst() : Substring(hex)
        guard body.utf8.count == 6, body.utf8.allSatisfy({ ($0 >= 48 && $0 <= 57) || ($0 >= 65 && $0 <= 70) || ($0 >= 97 && $0 <= 102) }),
              let value = Int(body, radix: 16) else { return nil }
        return (value >> 16 & 255, value >> 8 & 255, value & 255)
    }

    private static func hexPair(_ v: Double) -> String {
        let n = Int(v)
        return (n < 16 ? "0" : "") + String(n, radix: 16)
    }

    /// Each channel × (1−k), rounded, lowercase. Anything that is not a hex colour passes through.
    public static func shade(_ hex: String, _ k: Double) -> String {
        guard let c = channels(hex) else { return hex }
        let f = { (v: Int) in hexPair(JS.round(Double(v) * (1 - k))) }
        return "#" + f(c.r) + f(c.g) + f(c.b)
    }

    /// The paint-time mix: `round(a·(1−k) + b·k)`, lowercase. Returns `a` unless both are hex.
    public static func mix(_ a: String, _ b: String, _ k: Double) -> String {
        guard let x = channels(a), let y = channels(b) else { return a }
        let f = { (p: Int, q: Int) in hexPair(JS.round(Double(p) * (1 - k) + Double(q) * k)) }
        return "#" + f(x.r, y.r) + f(x.g, y.g) + f(x.b, y.b)
    }

    /// The pieces' mix: `round(a + (b−a)·t)`, uppercase.
    public static func mixUppercase(_ a: String, _ b: String, _ t: Double) -> String {
        guard let x = channels(a), let y = channels(b) else { return a }
        let f = { (p: Int, q: Int) in hexPair(JS.round(Double(p) + Double(q - p) * t)) }
        return ("#" + f(x.r, y.r) + f(x.g, y.g) + f(x.b, y.b)).uppercased()
    }

    /// `(0.2126R + 0.7152G + 0.0722B) / 255`, for a tone name or hex; nil when neither.
    public static func luma(_ colour: String?) -> Double? {
        let text = JS.trim(screen[colour ?? ""] ?? colour ?? "")
        guard let c = channels(text) else { return nil }
        return (0.2126 * Double(c.r) + 0.7152 * Double(c.g) + 0.0722 * Double(c.b)) / 255
    }

    /// Channel spread above 40.
    public static func isChromatic(_ hex: String) -> Bool {
        guard let c = channels(hex) else { return false }
        return Swift.max(c.r, c.g, c.b) - Swift.min(c.r, c.g, c.b) > 40
    }

    private static let colourWords: [String: String] = [
        "yellow": "sun", "gold": "sun", "golden": "sun", "purple": "violet", "lavender": "lilac", "green": "leaf", "lightgreen": "mint", "darkgreen": "leaf",
        "lightblue": "sky", "darkblue": "blue", "navy": "blue", "black": "ink", "gray": "grey", "lightgrey": "grey", "lightgray": "grey", "beige": "cream",
        "rose": "pink", "magenta": "pink", "salmon": "peach", "skyblue": "sky", "lime": "mint", "teal": "#2A9D8F", "turquoise": "#2EC4B6",
    ]

    /// A colour word from an edit or 3D program, lowered to a tone name or left as the trimmed input.
    public static func normalize(_ colour: String?) -> String? {
        guard let colour else { return nil }
        let key = String(colour.lowercased().unicodeScalars.filter { !JS.isWhitespace($0) && $0 != "_" && $0 != "-" }.map(Character.init))
        if screen[key] != nil { return key }
        return colourWords[key] ?? JS.trim(colour)
    }

    private static let darkerTones: [String: String] = [
        "butter": "orange", "sun": "orange", "orange": "brown", "peach": "coral", "coral": "red", "red": "#A32A2E", "pink": "coral", "lilac": "violet",
        "violet": "#4A3AA8", "sky": "blue", "blue": "#173F8A", "mint": "leaf", "leaf": "#2A6E40", "brown": "#5E3A1F", "tan": "brown", "cream": "tan",
        "white": "grey", "grey": "ink", "ink": "ink",
    ]

    /// The tonal line for a recoloured fill; other hex colours × 0.62 per channel.
    public static func darker(_ colour: String) -> String {
        if let tone = darkerTones[colour] { return tone }
        guard let c = channels(screen[colour] ?? colour) else { return colour }
        let f = { (v: Int) in hexPair(JS.round(Double(v) * 0.62)) }
        return "#" + f(c.r) + f(c.g) + f(c.b)
    }

    /// Reverse lookup: the tone name for a hex colour, else the colour itself.
    static func name(of colour: String) -> String {
        names.first { screen[$0]!.lowercased() == colour.lowercased() } ?? colour
    }
}

/// Helpii's ink and every colour derived from it.
public struct InkPalette: Sendable, Hashable {
    public static let defaultInk = "#3380FF"
    public static let lightText = "#FFFFFF"
    public static let darkText = "#15171C"
    public static let shadow = "#1C1E24"

    public let ink: String
    public let gelTop: String
    public let gelMid: String
    public let gelLow: String
    public let gelRim: String
    public let paperCard: String
    public let paperNews: String
    public let paperPrint: String
    public let washColour: String
    public let washAlpha: Double

    /// Accepts `#RRGGBB` in any case and uppercases it; anything else gives the default ink.
    public static func normalize(ink: String?) -> String {
        guard let ink, ink.hasPrefix("#"), Tones.channels(ink) != nil else { return defaultInk }
        return ink.uppercased()
    }

    public init(ink rawInk: String?) {
        let ink = InkPalette.normalize(ink: rawInk)
        self.ink = ink
        switch ink {
        case "#3380FF":
            (gelTop, gelMid, gelLow, gelRim) = ("#EDF4FF", "#A2C7FF", "#A2D2F7", "#221898")
            (paperCard, paperNews, paperPrint) = ("#EFF2F6", "#E8ECF1", "#E9EEF4")
            (washColour, washAlpha) = ("#0F7FFF", 0.08)
        case "#FF4C4C":
            (gelTop, gelMid, gelLow, gelRim) = ("#FFF1EF", "#FFB8B0", "#FFC8C0", "#7A1E1E")
            (paperCard, paperNews, paperPrint) = ("#F9EFEA", "#F2E7E2", "#F5E9E4")
            (washColour, washAlpha) = ("#FF5A4C", 0.08)
        case "#D4A017":
            (gelTop, gelMid, gelLow, gelRim) = ("#FFF8E2", "#FFDF8A", "#FFE9A8", "#6E4E00")
            (paperCard, paperNews, paperPrint) = ("#FAF5EA", "#F3EEE4", "#F4EEDF")
            (washColour, washAlpha) = ("#FEEA3D", 0.12)
        case "#26C281":
            (gelTop, gelMid, gelLow, gelRim) = ("#EFFBF2", "#C9F0CF", "#B4E8C5", "#17603F")
            (paperCard, paperNews, paperPrint) = ("#EFF4EB", "#E7EEE3", "#E9F1E5")
            (washColour, washAlpha) = ("#26C281", 0.1)
        default:
            gelTop = Tones.mixUppercase(ink, "#FFFFFF", 0.9)
            gelMid = Tones.mixUppercase(ink, "#FFFFFF", 0.55)
            gelLow = Tones.mixUppercase(ink, "#FFFFFF", 0.5)
            gelRim = Tones.mixUppercase(ink, "#000000", 0.55)
            paperCard = Tones.mixUppercase("#FAF5EA", ink, 0.05)
            paperNews = Tones.mixUppercase("#F3EEE4", ink, 0.05)
            paperPrint = Tones.mixUppercase("#F4EEDF", ink, 0.05)
            (washColour, washAlpha) = (ink, 0.09)
        }
    }

    /// A sticky or ticket paper by name; `white` and `news` take the ink's paper tones.
    public func paper(named name: String?) -> String? {
        switch name {
        case "butter": return "#FFE27A"
        case "mint": return "#BFEFCF"
        case "peach": return "#FFD0BC"
        case "lilac": return "#D9D1FB"
        case "sky": return "#CFE6FF"
        case "white": return paperCard
        case "news": return paperNews
        default: return nil
        }
    }
}
