import AppKit
import CoreText
import DrawingMarks
import Foundation

/// One shaped glyph. `path` is in y-down canvas scale with the origin on the baseline at the glyph's pen position.
public struct ShapedGlyph: @unchecked Sendable {
    public var x: Double
    public var advance: Double
    public var path: CGPath?
    /// A colour-font glyph, painted to a bitmap.
    public var bitmapFont: CTFont?
    public var glyph: CGGlyph
}

public struct ShapedLine: @unchecked Sendable {
    public var x: Double
    public var baseline: Double
    public var width: Double
    public var glyphs: [ShapedGlyph]
}

/// `TextLayout`: lines, box and the synthetic bold width.
public struct ShapedText: @unchecked Sendable {
    public var size: Double
    public var ascent: Double
    public var descent: Double
    public var xHeight: Double
    public var lines: [ShapedLine]
    public var syntheticBoldWidth: Double
    public var box: CGRect
}

/// What the painter asks of a shaper. Tests may inject fixed metrics.
public protocol CanvasTextShaping: Sendable {
    func shape(_ description: TextDescription) -> ShapedText
}

/// Bundled fonts come through an injected loader by name. Assets are never copied here.
public protocol DrawFontProviding: Sendable {
    /// `HelpiiDraw-PatrickHand`, `HelpiiDraw-Barlow-Regular`, `-Medium`, `-SemiBold`: the font file's bytes.
    func fontData(named name: String) -> Data?
}

/// Core Text behind `CanvasTextShaping` and `DrawingMarks.TextMeasuring`. Lines cache under `family|size|weight`.
public final class CoreTextShaper: CanvasTextShaping, TextMeasuring, @unchecked Sendable {
    public static func barlowCut(weight: Int) -> String {
        let cuts = [(400, "HelpiiDraw-Barlow-Regular"), (500, "HelpiiDraw-Barlow-Medium"), (600, "HelpiiDraw-Barlow-SemiBold")]
        return cuts.min { abs($0.0 - weight) < abs($1.0 - weight) }!.1
    }

    /// CSS weight to `kCTFontWeightTrait`, by the hundred's midpoints.
    static func weightTrait(_ weight: Int) -> Double {
        switch weight {
        case ..<150: return -0.8
        case ..<250: return -0.6
        case ..<350: return -0.4
        case ..<450: return 0
        case ..<550: return 0.23
        case ..<650: return 0.3
        case ..<750: return 0.4
        case ..<850: return 0.56
        default: return 0.62
        }
    }

    /// A named family at a weight: family attribute with the weight trait, then a bold copy at 600 and up if the face
    /// has no bold.
    static func familyFont(_ family: String, weight: Int, size: Double) -> CTFont {
        let trait = weightTrait(weight)
        let attributes: [CFString: Any] = [kCTFontFamilyNameAttribute: family, kCTFontTraitsAttribute: [kCTFontWeightTrait: trait]]
        let font = CTFontCreateWithFontDescriptor(CTFontDescriptorCreateWithAttributes(attributes as CFDictionary), size, nil)
        if weight > 599, !CTFontGetSymbolicTraits(font).contains(.traitBold),
            let bold = CTFontCreateCopyWithSymbolicTraits(font, size, nil, .traitBold, .traitBold)
        {
            return bold
        }
        return font
    }

    /// Faces whose heavier weights are real, so no synthetic stroke.
    public static func defaultIsTrulyBold(_ face: TextShaping.Face) -> Bool {
        face == .barlow || face == .systemUI
    }

    private let fonts: (any DrawFontProviding)?
    private let lock = NSLock()
    private var fontCache: [String: CTFont] = [:]
    private var lineCache: [String: [ShapedGlyph]] = [:]

    public init(fonts: (any DrawFontProviding)? = nil) {
        self.fonts = fonts
    }

    private static let shapingSize = 12.0

    private func font(family: String, weight: Int) -> (CTFont, TextShaping.Face) {
        let face = TextShaping.face(forFamily: family)
        let key = "\(face)|\(weight)"
        lock.lock()
        defer { lock.unlock() }
        if let cached = fontCache[key] { return (cached, face) }
        let made = makeFont(face, weight: weight)
        fontCache[key] = made
        return (made, face)
    }

    private func makeFont(_ face: TextShaping.Face, weight: Int) -> CTFont {
        let size = CoreTextShaper.shapingSize
        func bundled(_ name: String) -> CTFont? {
            guard let data = fonts?.fontData(named: name),
                  let descriptor = CTFontManagerCreateFontDescriptorFromData(data as CFData) else {
                NSLog("native engine: font %@.ttf is missing", name)
                return nil
            }
            return CTFontCreateWithFontDescriptor(descriptor, size, nil)
        }
        let helvetica = CTFontCreateWithName("Helvetica" as CFString, size, nil)
        switch face {
        case .patrickHand: return bundled("HelpiiDraw-PatrickHand") ?? helvetica
        case .barlow: return bundled(CoreTextShaper.barlowCut(weight: weight)) ?? helvetica
        case .systemUI:
            let w = TextShaping.systemWeights[weight] ?? 0
            return NSFont.systemFont(ofSize: size, weight: NSFont.Weight(rawValue: w)) as CTFont
        case .appleChancery: return CoreTextShaper.familyFont("Apple Chancery", weight: weight, size: size)
        case .helvetica: return CoreTextShaper.familyFont("Helvetica", weight: weight, size: size)
        case .times: return CoreTextShaper.familyFont("Times", weight: weight, size: size)
        case .courier: return CoreTextShaper.familyFont("Courier", weight: weight, size: size)
        case .papyrus: return CoreTextShaper.familyFont("Papyrus", weight: weight, size: size)
        case .georgia: return CoreTextShaper.familyFont("Georgia", weight: weight, size: size)
        case .timesNewRoman: return CoreTextShaper.familyFont("Times New Roman", weight: weight, size: size)
        }
    }

    private func glyphs(of text: String, font: CTFont, family: String, size: Double, weight: Int) -> [ShapedGlyph] {
        let key = "\(family)|\(size)|\(weight)|\(text)"
        lock.lock()
        if let cached = lineCache[key] {
            lock.unlock()
            return cached
        }
        lock.unlock()
        let scale = size / CoreTextShaper.shapingSize
        let attributed = NSAttributedString(string: text, attributes: [kCTFontAttributeName as NSAttributedString.Key: font])
        let line = CTLineCreateWithAttributedString(attributed)
        var out: [ShapedGlyph] = []
        let runs = CTLineGetGlyphRuns(line) as? [CTRun] ?? []
        for run in runs {
            let count = CTRunGetGlyphCount(run)
            guard count > 0 else { continue }
            let attributes = CTRunGetAttributes(run) as NSDictionary
            let runFont = attributes[kCTFontAttributeName as NSAttributedString.Key] as! CTFont
            let isColour = CTFontGetSymbolicTraits(runFont).contains(.traitColorGlyphs)
            var ids = [CGGlyph](repeating: 0, count: count)
            var positions = [CGPoint](repeating: .zero, count: count)
            var advances = [CGSize](repeating: .zero, count: count)
            CTRunGetGlyphs(run, CFRange(location: 0, length: 0), &ids)
            CTRunGetPositions(run, CFRange(location: 0, length: 0), &positions)
            CTRunGetAdvances(run, CFRange(location: 0, length: 0), &advances)
            for i in 0..<count {
                var transform = CGAffineTransform(scaleX: scale, y: -scale)
                let path = isColour ? nil : CTFontCreatePathForGlyph(runFont, ids[i], &transform)
                out.append(ShapedGlyph(x: positions[i].x * scale, advance: advances[i].width * scale, path: path, bitmapFont: isColour ? runFont : nil, glyph: ids[i]))
            }
        }
        lock.lock()
        lineCache[key] = out
        lock.unlock()
        return out
    }

    public func shape(_ d: TextDescription) -> ShapedText {
        let (font, face) = font(family: d.family, weight: d.weight)
        let scale = d.size / CoreTextShaper.shapingSize
        let ascent = CTFontGetAscent(font) * scale, descent = CTFontGetDescent(font) * scale, xHeight = CTFontGetXHeight(font) * scale
        let offset = TextShaping.baselineOffset(d.baseline, ascent: ascent, descent: descent, xHeight: xHeight)
        var baseline = d.y + offset
        var lines: [ShapedLine] = []
        var box = CGRect.null
        for line in d.lines {
            baseline += line.dy
            let shaped = glyphs(of: line.text, font: font, family: d.family, size: d.size, weight: d.weight)
            let width = shaped.reduce(0) { $0 + $1.advance }
            let x = (line.x ?? d.x) + TextShaping.anchorOffset(d.anchor, advance: width)
            lines.append(ShapedLine(x: x, baseline: baseline, width: width, glyphs: shaped))
            box = box.union(CGRect(x: x, y: baseline - ascent, width: width, height: ascent + descent))
        }
        // A real bold face takes no extra stroke.
        let realBold = CTFontGetSymbolicTraits(font).contains(.traitBold)
        let synthetic = d.weight >= 600 && !realBold && !CoreTextShaper.defaultIsTrulyBold(face) ? TextShaping.syntheticBoldWidth(fontSize: d.size) : 0
        return ShapedText(size: d.size, ascent: ascent, descent: descent, xHeight: xHeight, lines: lines, syntheticBoldWidth: synthetic, box: box.isNull ? .zero : box)
    }

    // MARK: TextMeasuring

    public func width(of text: String, family: String, size: Double, weight: Int) -> Double {
        let (font, _) = font(family: family, weight: weight)
        return glyphs(of: text, font: font, family: family, size: size, weight: weight).reduce(0) { $0 + $1.advance }
    }

    public func box(of description: TextDescription) -> Box {
        let r = shape(description).box
        return Box(r.minX, r.minY, r.width, r.height)
    }
}
