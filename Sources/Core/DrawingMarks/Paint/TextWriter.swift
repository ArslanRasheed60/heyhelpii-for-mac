import CoreGraphics
import Foundation

/// A text style's font list and default size.
public enum TextFaces {
    public static let hand = "'Patrick Hand', cursive"
    public static let ui = "system-ui, sans-serif"
    public static let serif = "Georgia, 'Times New Roman', serif"
    /// Library cards only, when a card's program sets its card-type flag.
    public static let card = "'Barlow', sans-serif"

    /// `faceFor(style)`; `usesCardType` is `__helpiiCardType === true`.
    public static func family(forStyle style: String?, usesCardType: Bool = false) -> String {
        if usesCardType, style != TextStyle.ui { return card }
        switch style {
        case TextStyle.ui: return ui
        case TextStyle.serif: return serif
        default: return hand
        }
    }

    public static func defaultSize(forStyle style: String) -> Double {
        switch style {
        case TextStyle.title: return 24
        case TextStyle.body: return 17
        case TextStyle.caps: return 14
        default: return 20
        }
    }

    /// `ui` words are sized in points, so their floor is 8pt; everything else floors at 13 units.
    public static func minimumSize(forStyle style: String, unitPoints: Double) -> Double {
        style == TextStyle.ui ? 8 / (unitPoints > 0 ? unitPoints : 1) : 13
    }

    /// Upper case with U+200A between units: JavaScript splits by UTF-16 unit, so its length is `2n−1`. A surrogate
    /// pair stays whole here, because a Swift string cannot hold half of one.
    public static func capsText(_ text: String) -> String {
        var out = String.UnicodeScalarView()
        var first = true
        for scalar in text.uppercased().unicodeScalars {
            if !first { out.append("\u{200A}") }
            out.append(scalar)
            first = false
        }
        return String(out)
    }

    /// The `2n − 1` a caps mark's `write` duration uses, whatever its surrogates.
    static func capsLength(_ text: String) -> Int {
        let n = JS.length(text.uppercased())
        return n == 0 ? 0 : 2 * n - 1
    }

    /// Greedy wrap on spaces by host text width.
    public static func wrapped(_ line: String, maxWidth: Double, width: (String) -> Double) -> [String] {
        var out: [String] = []
        var current = ""
        for word in line.split(separator: " ", omittingEmptySubsequences: false).map(String.init) {
            let next = current.isEmpty ? word : current + " " + word
            if !current.isEmpty, width(next) > maxWidth {
                out.append(current)
                current = word
            } else {
                current = next
            }
        }
        out.append(current)
        return out
    }
}

/// What the host's text path does to a resolved face.
public enum TextShaping {
    /// The face a family token resolves to. `barlow` picks its Regular, Medium or SemiBold cut by weight.
    public enum Face: Sendable, Hashable {
        case patrickHand, barlow, systemUI, appleChancery, helvetica, times, courier, papyrus, georgia, timesNewRoman
    }

    /// First match in the comma-separated, unquoted, lowercased family list.
    public static func face(forFamily family: String) -> Face {
        for token in family.split(separator: ",") {
            let name = JS.trim(String(token)).trimmingCharacters(in: CharacterSet(charactersIn: "'\"")).lowercased()
            switch name {
            case "patrick hand": return .patrickHand
            case "barlow": return .barlow
            case "system-ui": return .systemUI
            case "cursive": return .appleChancery
            case "sans-serif": return .helvetica
            case "serif": return .times
            case "monospace": return .courier
            case "fantasy": return .papyrus
            case "georgia": return .georgia
            case "times new roman": return .timesNewRoman
            default: continue
            }
        }
        return .helvetica
    }

    /// The offset added to y for a `dominant-baseline`, given the font's metrics. Constants are read.
    public static func baselineOffset(_ baseline: String, ascent: Double, descent: Double, xHeight: Double) -> Double {
        switch baseline {
        case "middle": return xHeight / 2
        case "central": return (ascent - descent) / 2
        case "hanging": return 0.8 * ascent
        case "mathematical": return ascent / 2
        case "text-before-edge", "text-top", "before-edge": return ascent
        case "text-after-edge", "text-bottom", "after-edge", "ideographic": return -descent
        default: return 0
        }
    }

    /// `middle` subtracts half the advance, `end` all of it.
    public static func anchorOffset(_ anchor: TextAnchor, advance: Double) -> Double {
        switch anchor {
        case .start: return 0
        case .middle: return -advance / 2
        case .end: return -advance
        }
    }

    /// `fs·(1/24 − t/96)` with `t = clamp((fs−9)/27, 0, 1)`, for weight ≥ 600 on a face that is not truly bold.
    public static func syntheticBoldWidth(fontSize fs: Double) -> Double {
        let t = Swift.max(0, Swift.min(1, (fs - 9) / 27))
        return fs * (1.0 / 24 - t / 96)
    }

    /// `px = 0.0128·fs·ppu`, capped at 0.7; `px/ppu` when above 0.01, else 0.
    public static func dilation(fontSize fs: Double, pixelsPerUnit ppu: Double) -> Double {
        let px = Swift.min(0.7, 0.0128 * fs * ppu)
        return px > 0.01 ? px / ppu : 0
    }

    /// The final glyph stroke width, in the fill colour with round joins.
    public static func glyphStrokeWidth(fontSize fs: Double, pixelsPerUnit ppu: Double, syntheticBold: Bool) -> Double {
        dilation(fontSize: fs, pixelsPerUnit: ppu) + (syntheticBold ? syntheticBoldWidth(fontSize: fs) : 0)
    }

    /// Glyphs snap only with no transform, or one whose linear part is exactly identity, and a positive pixel scale.
    public static func snapsGlyphs(linearPartIsIdentity: Bool, pixelsPerUnit ppu: Double) -> Bool { linearPartIsIdentity && ppu > 0 }

    /// One device pixel when `fs·ppu ≥ 33.5`, else half a pixel.
    public static func glyphGridPixels(fontSize fs: Double, pixelsPerUnit ppu: Double) -> Double {
        fs * ppu >= 33.5 ? 1 : 0.5
    }

    /// A position floored to the grid, with the `+0.001` nudge. Grid in device pixels, position in the same space.
    public static func snapped(_ value: Double, gridPixels: Double) -> Double {
        ((value + 0.001) / gridPixels).rounded(.down) * gridPixels
    }

    /// CSS weights map to a system font weight; 400 is 0. Text is shaped at size 12 and scaled.
    public static let systemWeights: [Int: Double] = [100: -0.8, 200: -0.6, 300: -0.4, 400: 0, 500: 0.23, 600: 0.3, 700: 0.4, 800: 0.56, 900: 0.62]

    /// One soft shadow of a text glow.
    public struct TextShadow: Sendable, Hashable {
        public var colour: String
        public var opacity: Double
        public var radius: Double
        public var offsetY: Double
    }

    /// Keyed on the exact fill string; others have none. Radii and offsets are in canvas units.
    public static func textGlow(forFill fill: String) -> (tight: TextShadow, wide: TextShadow)? {
        switch fill {
        case "#FFFFFF":
            return (TextShadow(colour: "#080E1E", opacity: 0.95, radius: 0.6, offsetY: 0), TextShadow(colour: "#080E1E", opacity: 0.55, radius: 1.5, offsetY: 1))
        case "#15171C":
            return (TextShadow(colour: "#FFFFFF", opacity: 0.95, radius: 0.7, offsetY: 0), TextShadow(colour: "#FFFFFF", opacity: 0.6, radius: 2, offsetY: 0))
        default:
            return nil
        }
    }
}

/// The per-letter writing animation: the host's real `write`, linear in writing distance with no easing across the
/// word.
public struct TextWritePlan: Sendable, Hashable {
    /// A laid-out line as the shaper returned it.
    public struct Line: Sendable, Hashable {
        public var x: Double
        public var baseline: Double
        public var width: Double
        public var glyphs: [Glyph]

        public init(x: Double, baseline: Double, width: Double, glyphs: [Glyph]) {
            self.x = x
            self.baseline = baseline
            self.width = width
            self.glyphs = glyphs
        }
    }

    public struct Glyph: Sendable, Hashable {
        public var x: Double
        public var advance: Double

        public init(x: Double, advance: Double) {
            self.x = x
            self.advance = advance
        }
    }

    /// One letter's layer: anchored at `centre`, hidden until `begin`.
    public struct Letter: Sendable, Hashable {
        public var centre: CGPoint
        public var along: Double
        public var begin: Double
    }

    /// The stroke the cursor follows along a line.
    public struct PenLine: Sendable, Hashable {
        public var alongStart: Double
        public var alongEnd: Double
        public var y: Double
        public var x0: Double
        public var x1: Double
        public var begin: Double
        /// `max(0.05, begin(alongEnd) − begin(alongStart))`. The stroke's curve is linear.
        public var duration: Double
    }

    public static let letterCurve = CubicBezier.letter
    public static let startScale = 0.86
    public static let startRise = 0.06 // of the font size, unscaled
    public static let centreRise = 0.32
    public static let penLineRise = 0.3
    public static let lineBreakDistance = 0.8 // of the font size

    public var letters: [Letter]
    public var penLines: [PenLine]
    public var total: Double
    public var letterDuration: Double
    public var span: Double

    /// `D` is the spec duration `(0.4+0.015·len)·max(pace,0.35)` to 0.01 s, `B` the spec begin. Every glyph carries its own advance.
    public init(lines: [Line], fontSize fs: Double, duration D: Double, begin B: Double) {
        var along = 0.0
        var raw: [(centre: CGPoint, along: Double)] = []
        var rawPen: [(start: Double, end: Double, y: Double, x0: Double, x1: Double)] = []
        for line in lines {
            let start = along
            for glyph in line.glyphs {
                raw.append((CGPoint(x: line.x + glyph.x + glyph.advance / 2, y: line.baseline - TextWritePlan.centreRise * fs), along + glyph.advance / 2))
                along += glyph.advance
            }
            rawPen.append((start, along, line.baseline - TextWritePlan.penLineRise * fs, line.x, line.x + line.width))
            along += TextWritePlan.lineBreakDistance * fs
        }
        let total = Swift.max(1, along - TextWritePlan.lineBreakDistance * fs)
        let letterDuration = Swift.min(0.16, Swift.max(0.07, 0.22 * D))
        let span = Swift.max(0.01, D - letterDuration)
        let begin = { (a: Double) in B + span * Swift.max(0, Swift.min(1, a / total)) }
        self.total = total
        self.letterDuration = letterDuration
        self.span = span
        letters = raw.map { Letter(centre: $0.centre, along: $0.along, begin: begin($0.along)) }
        penLines = rawPen.filter { $0.x0 != $0.x1 }.map {
            PenLine(alongStart: $0.start, alongEnd: $0.end, y: $0.y, x0: $0.x0, x1: $0.x1, begin: begin($0.start) + 0.5 * letterDuration, duration: Swift.max(0.05, begin($0.end) - begin($0.start)))
        }
    }

    /// The opacity and transform a letter starts from: scale 0.86, then translate `(0, 0.06·fs)` unscaled. Ends at opacity 1, identity.
    public static func startTransform(fontSize fs: Double) -> (opacity: Double, scale: Double, translateY: Double) {
        (0, startScale, startRise * fs)
    }
}
