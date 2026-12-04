import InkNotesKit
import SwiftUI

/// The pen renderer's numbers.
enum InkPenInk {
    static let wetDuration = 0.5  // wet ink lerp
    static let strikeWidth: CGFloat = 1.6
    static let strikeHeight: CGFloat = 0.42 // of x height
    static let struckFade = 0.55           // struck text dims to this
    static let vanishDuration = 0.5
    static let wobbleAmplitude: CGFloat = 0.5
    static let wobbleWavelength: CGFloat = 18
}

/// What one run of pen text does on the clock. `HelpiiInkPenAttribute{wet, tint}`.
@available(macOS 15, *)
struct InkPenAttribute: TextAttribute {
    var struck: InkTimeRange?
    var vanishesAt: Double?
}

/// Draws struck lines and vanishing words. `HelpiiInkPenRenderer`.
@available(macOS 15, *)
struct InkPenRenderer: TextRenderer {
    var clock: Double
    var strikeColor: Color

    func draw(layout: Text.Layout, in context: inout GraphicsContext) {
        for line in layout {
            for run in line {
                guard let attribute = run[InkPenAttribute.self] else {
                    context.draw(run)
                    continue
                }
                var copy = context
                if let vanishesAt = attribute.vanishesAt {
                    let t = InkEase.progress(clock, from: vanishesAt, to: vanishesAt + InkPenInk.vanishDuration)
                    copy.opacity = 1 - t
                    copy.translateBy(x: 0, y: -2 * t)
                }
                if let struck = attribute.struck {
                    let t = InkEase.progress(clock, from: struck.lowerBound, to: struck.upperBound)
                    copy.opacity *= 1 - (1 - InkPenInk.struckFade) * t
                    copy.draw(run)
                    if t > 0 {
                        let bounds = run.typographicBounds.rect
                        let y = bounds.maxY - run.typographicBounds.descent - run.typographicBounds.ascent * InkPenInk.strikeHeight
                        copy.stroke(Self.wobblyLine(from: bounds.minX, to: bounds.minX + bounds.width * t, y: y, seed: bounds.minX), with: .color(strikeColor), lineWidth: InkPenInk.strikeWidth)
                    }
                } else {
                    copy.draw(run)
                }
            }
        }
    }

    static func wobblyLine(from start: CGFloat, to end: CGFloat, y: CGFloat, seed: CGFloat) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: start, y: y))
        var x = start
        while x < end {
            x = min(end, x + 3)
            path.addLine(to: CGPoint(x: x, y: y + sin((x + seed) / InkPenInk.wobbleWavelength * .pi * 2) * InkPenInk.wobbleAmplitude))
        }
        return path
    }
}

/// Styled text for words at a clock.
enum InkTextBuilder {
    /// One line of pen text. Letters the pen hasn't reached stay in the layout, clear, so the page doesn't reflow.
    static func text(_ words: InkLiveNote.Words, clock: Double, font: Font, color: Color?, style: InkStyle) -> Text {
        var result = Text("")
        for segment in words.segments {
            if let vanishesAt = segment.vanishesAt, clock >= vanishesAt + InkPenInk.vanishDuration { continue }
            let shown = segment.charactersWritten(at: clock)
            let characters = Array(segment.text)
            let head = String(characters.prefix(shown))
            let tail = String(characters.dropFirst(shown))
            let base = ink(for: segment, clock: clock, color: color, style: style)
            for run in InkInline.runs(in: head) {
                result = result + styled(run, segment: segment, font: font, color: base, style: style)
            }
            if !tail.isEmpty {
                result = result + Text(InkInlineMarker.strip(tail)).font(font).foregroundColor(.clear)
            }
        }
        return result
    }

    /// `fresh` for words of the newest edit; just-written ink starts fresh and dries to the base colour over 0.5 s.
    private static func ink(for segment: InkLiveNote.Segment, clock: Double, color: Color?, style: InkStyle) -> Color {
        let dry = color ?? style.ink
        guard let written = segment.written else { return dry }
        if let edit = segment.edit, edit == style.latestEdit, segment.struck == nil { return style.fresh }
        let age = clock - written.upperBound
        return age < InkPenInk.wetDuration ? blend(style.fresh, dry, age / InkPenInk.wetDuration) : dry
    }

    private static func blend(_ from: Color, _ to: Color, _ t: Double) -> Color {
        let amount = min(1, max(0, t))
        let a = NSColor(from).usingColorSpace(.sRGB) ?? .black
        let b = NSColor(to).usingColorSpace(.sRGB) ?? .black
        return Color(.sRGB,
                     red: a.redComponent + (b.redComponent - a.redComponent) * amount,
                     green: a.greenComponent + (b.greenComponent - a.greenComponent) * amount,
                     blue: a.blueComponent + (b.blueComponent - a.blueComponent) * amount,
                     opacity: a.alphaComponent + (b.alphaComponent - a.alphaComponent) * amount)
    }

    private static func styled(_ run: InkInlineRun, segment: InkLiveNote.Segment, font: Font, color: Color, style: InkStyle) -> Text {
        var text = Text(run.text).font(run.isBold ? font.weight(.bold) : font).foregroundColor(run.isLink ? style.fresh : color)
        if run.isLink { text = text.underline() }
        if #available(macOS 15, *) {
            if segment.struck != nil || segment.vanishesAt != nil {
                text = text.customAttribute(InkPenAttribute(struck: segment.struck, vanishesAt: segment.vanishesAt))
            }
        } else if segment.struck != nil {
            text = text.strikethrough(true, color: color)
        }
        return text
    }
}

/// `HelpiiInkLine`: words on the clock.
struct InkLine: View {
    @Environment(\.inkClock) private var clock
    @Environment(\.inkStyle) private var style
    let words: InkLiveNote.Words
    var font: Font
    var color: Color?
    var lineSpacing: CGFloat = 0

    var body: some View {
        let text = InkTextBuilder.text(words, clock: clock, font: font, color: color, style: style)
            .lineSpacing(lineSpacing)
        if #available(macOS 15, *) {
            text.textRenderer(InkPenRenderer(clock: clock, strikeColor: style.ink))
        } else {
            text
        }
    }
}

/// Words that exist only as text, so previews and non-pen objects read the same.
extension InkLiveNote.Words {
    static func plain(_ text: String) -> InkLiveNote.Words {
        InkLiveNote.Words(segments: text.isEmpty ? [] : [InkLiveNote.Segment(text: text)])
    }
}

/// Plain strip of the markers for places that show text outside the pen.
func inkPlain(_ text: String) -> String { InkInlineMarker.strip(text) }
