import CoreGraphics
import CoreText
import Foundation

/// The polaroid's two bitmaps: paper and photo, and the title on a clear sheet so it can fade in alone.
public enum LessonPrintImages {
    public static let paperColor = CGColor(srgbRed: 0.992, green: 0.988, blue: 0.972, alpha: 1)
    public static let placeholderColor = CGColor(srgbRed: 0.93, green: 0.94, blue: 0.96, alpha: 1)
    public static let titleInk = CGColor(srgbRed: 0.17, green: 0.18, blue: 0.2, alpha: 1)

    public static let titleFontName = "Patrick Hand"
    public static let titleSizeShare = 0.46
    public static let minimumTitleSize = 11.0
    public static let titleWidthShare = 0.94
    public static let titleBaselineShare = 0.28
    public static let photoHairlineAlpha = 0.07
    public static let paperHairlineAlpha = 0.08
    public static let hairlineWidth = 0.8
    public static let hairlineInset = 0.4

    /// SRGB, 8 bits, premultiplied, scaled to the backing. Nil for a zero-sized card.
    private static func makeContext(layout: LessonPrintLayout, scale: CGFloat) -> CGContext? {
        let width = Int(layout.cardSize.width * scale)
        let height = Int(layout.cardSize.height * scale)
        guard width > 0, height > 0, let context = LessonJPEG.makeContext(width: width, height: height) else { return nil }
        context.scaleBy(x: scale, y: scale)
        return context
    }

    public static func card(picture: CGImage?, layout: LessonPrintLayout, scale: CGFloat) -> CGImage? {
        guard let context = makeContext(layout: layout, scale: scale) else { return nil }
        let paperPath = CGPath(
            roundedRect: CGRect(origin: .zero, size: layout.cardSize),
            cornerWidth: LessonPrintLayout.paperCornerRadius,
            cornerHeight: LessonPrintLayout.paperCornerRadius,
            transform: nil
        )
        context.addPath(paperPath)
        context.setFillColor(paperColor)
        context.fillPath()

        context.saveGState()
        context.addPath(CGPath(
            roundedRect: layout.photoRect,
            cornerWidth: LessonPrintLayout.photoCornerRadius,
            cornerHeight: LessonPrintLayout.photoCornerRadius,
            transform: nil
        ))
        context.clip()
        if let picture {
            context.interpolationQuality = .high
            context.draw(picture, in: layout.photoRect)
        } else {
            context.setFillColor(placeholderColor)
            context.fill(layout.photoRect)
        }
        context.restoreGState()

        context.setStrokeColor(CGColor(gray: 0, alpha: photoHairlineAlpha))
        context.setLineWidth(hairlineWidth)
        context.stroke(layout.photoRect.insetBy(dx: hairlineInset, dy: hairlineInset))
        context.addPath(paperPath)
        context.setStrokeColor(CGColor(gray: 0, alpha: paperHairlineAlpha))
        context.strokePath()
        return context.makeImage()
    }

    public static func titleFontSize(layout: LessonPrintLayout) -> Double {
        max(minimumTitleSize, Double(layout.captionRect.height) * titleSizeShare)
    }

    /// Centred in the caption strip, cut with `…` to fit.
    public static func title(_ text: String, layout: LessonPrintLayout, scale: CGFloat, font makeFont: (CGFloat) -> CTFont) -> CGImage? {
        guard let context = makeContext(layout: layout, scale: scale) else { return nil }
        let size = titleFontSize(layout: layout)
        let attributes: [CFString: Any] = [
            kCTFontAttributeName: makeFont(CGFloat(size)),
            kCTForegroundColorAttributeName: titleInk,
        ]
        func line(_ string: String) -> CTLine {
            CTLineCreateWithAttributedString(CFAttributedStringCreate(nil, string as CFString, attributes as CFDictionary))
        }

        var drawn = line(text)
        let limit = Double(layout.captionRect.width) * titleWidthShare
        if CTLineGetTypographicBounds(drawn, nil, nil, nil) > limit,
           let truncated = CTLineCreateTruncatedLine(drawn, limit, .end, line("…")) {
            drawn = truncated
        }
        let width = CTLineGetTypographicBounds(drawn, nil, nil, nil)
        context.textPosition = CGPoint(
            x: Double(layout.captionRect.midX) - width / 2,
            y: Double(layout.captionRect.midY) - size * titleBaselineShare
        )
        CTLineDraw(drawn, context)
        return context.makeImage()
    }

    /// Falls back through CoreText's own substitution when the font isn't registered.
    public static func defaultTitleFont(size: CGFloat) -> CTFont {
        CTFontCreateWithName(titleFontName as CFString, size, nil)
    }
}
