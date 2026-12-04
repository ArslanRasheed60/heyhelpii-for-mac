import AppKit
import HelpiiDesign
import NotchChatUI
import SwiftUI

/// `HelpiiHandoffChip`: a tilted paper sheet with a small drawing and a taped corner. A `ZStack` of the sheet
/// `HelpiiSketchRect(radius: size·5/24, seed, jitter 0.7)` filled with the stock's paper, its outline
/// `HelpiiSketchRect(…, seed + 9, jitter 0.6)` stroked in the stock's ink at 0.55 (width 1.1, butt caps, round joins,
/// miter 10), and the glyph (`HelpiiHandoffGlyphView`) in a box 0.68 of the size, drawn in the ink with a 1.9 line;
/// framed to the size, rotated `seed % 7 − 3` degrees, with the tape on top-leading: a rectangle in the paper at 0.9,
/// 0.62 × 0.24 of the size, −32°, offset (−0.16, −0.02)·size, shadow black 0.25 radius 0.6 y 0.4, shown by opacity,
/// never hit.
public struct HelpiiHandoffChip: View {
    public static let stocks: [(paper: String, ink: String)] = [
        ("#D7E5FF", "#1B3A8C"), ("#FEEEC7", "#5A3A00"), ("#D3F0DC", "#1D5A33"), ("#E3DEFF", "#2B3990"),
        ("#FFDDC9", "#8A3B0F"), ("#FFC7E1", "#7A1F35"), ("#EEE3CF", "#5A3D16"),
    ]
    public static let otherStock = (paper: "#F3E9CC", ink: "#2D5BE3")
    /// The glyph's box against the chip's size, and its line.
    public static let glyphScale: CGFloat = 0.68
    public static let glyphLineWidth: CGFloat = 1.9

    public static func colors(stock: Int) -> (paper: Color, ink: Color) {
        let pair = stocks.indices.contains(stock) ? stocks[stock] : otherStock
        return (Color(nsColor: NSColor(hexString: pair.paper)), Color(nsColor: NSColor(hexString: pair.ink)))
    }

    public var glyph: HelpiiHandoffGlyph
    public var paper: Color
    public var ink: Color
    public var seed: Int
    public var size: CGFloat
    public var showsTape: Bool

    public init(glyph: HelpiiHandoffGlyph = .drive, stock: Int = 0, seed: Int = 11, size: CGFloat = 28, showsTape: Bool = true) {
        let colors = Self.colors(stock: stock)
        self.init(glyph: glyph, paper: colors.paper, ink: colors.ink, seed: seed, size: size, showsTape: showsTape)
    }

    /// A work's own paper and ink (the notch update card's request chip).
    public init(glyph: HelpiiHandoffGlyph, paper: Color, ink: Color, seed: Int = 11, size: CGFloat = 28, showsTape: Bool = true) {
        self.glyph = glyph
        self.paper = paper
        self.ink = ink
        self.seed = seed
        self.size = size
        self.showsTape = showsTape
    }

    static func rotationDegrees(seed: Int) -> Double { Double(seed % 7) - 3 }

    public var body: some View {
        ZStack {
            HelpiiSketchRect(radius: size * 5 / 24, seed: seed, jitter: 0.7).fill(paper)
            HelpiiSketchRect(radius: size * 5 / 24, seed: seed + 9, jitter: 0.6)
                .stroke(ink.opacity(0.55), style: StrokeStyle(lineWidth: 1.1, lineCap: .butt, lineJoin: .round, miterLimit: 10))
            HelpiiHandoffGlyphView(glyph: glyph, ink: ink, size: size * Self.glyphScale, lineWidth: Self.glyphLineWidth)
        }
        .frame(width: size, height: size)
        .rotationEffect(.degrees(Self.rotationDegrees(seed: seed)))
        .overlay(alignment: .topLeading) {
            Rectangle()
                .fill(paper.opacity(0.9))
                .frame(width: size * 0.62, height: size * 0.24)
                .rotationEffect(.degrees(-32))
                .offset(x: -size * 0.16, y: -size * 0.02)
                .shadow(color: .black.opacity(0.25), radius: 0.6, x: 0, y: 0.4)
                .opacity(showsTape ? 1 : 0)
                .allowsHitTesting(false)
        }
        .accessibilityHidden(true)
    }
}

/// Skill avatar: hashed colour, first letter, corner radius `size × 0.24`. The pinned surface asks for size 20.
public struct SurfacesPowerUpFace: View {
    static let palette = ["#6366F1", "#8B5CF6", "#EC4899", "#F97316", "#06B6D4", "#3B82F6", "#10B981", "#84CC16", "#F59E0B", "#EF4444"]
    public var name: String
    public var size: CGFloat

    public init(name: String, size: CGFloat = NotchSkillPinnedMetrics.avatarSize) {
        self.name = name
        self.size = size
    }

    static func colorHex(for name: String) -> String {
        var hash: UInt64 = 5381
        for byte in name.utf8 { hash = hash &* 33 &+ UInt64(byte) }
        return palette[Int(hash % UInt64(palette.count))]
    }

    public var body: some View {
        RoundedRectangle(cornerRadius: size * 0.24)
            .fill(Color(nsColor: NSColor(hexString: Self.colorHex(for: name))))
            .overlay(Text(String(name.prefix(1)).uppercased()).font(.system(size: size * 0.5, weight: .bold)).foregroundStyle(.white))
            .frame(width: size, height: size)
    }
}

public enum NotchSkillPinnedMetrics {
    public static let avatarSize: CGFloat = 20
}

/// `HelpiiHandoffGlyph`: who has the wheel. `drive` is the face's working loop, `macStep` a laptop with the face on its
/// screen, `yourTurn` a raised hand and `heyHelpii` the still face.
public enum HelpiiHandoffGlyph: Int, CaseIterable, Sendable {
    case drive, macStep, yourTurn, heyHelpii

    /// What a glyph is drawn with.
    public enum Drawing: Equatable, Sendable {
        /// The brand mark's working loop.
        case workingMark
        /// `HelpiiHandoffLaptopShape` with the still face inside its screen.
        case laptopWithFace
        /// An SF Symbol by name.
        case symbol(String)
        /// The still face, `HelpiiBrandMarkShape`.
        case face
    }

    public var drawing: Drawing {
        switch self {
        case .drive: .workingMark
        case .macStep: .laptopWithFace
        case .yourTurn: .symbol("hand.raised")
        case .heyHelpii: .face
        }
    }
}

/// A laptop outline: a rounded screen and a base that widens below it, drawn in unit fractions of the rect.
public struct HelpiiHandoffLaptopShape: Shape {
    public init() {}

    /// The screen's outer edge.
    public static func screenRect(in rect: CGRect) -> CGRect {
        CGRect(x: rect.minX + rect.width * 0.14, y: rect.minY + rect.height * 0.16, width: rect.width * 0.72, height: rect.height * 0.52)
    }

    /// Where the face sits, well inside the screen.
    public static func faceRect(in rect: CGRect) -> CGRect {
        let screen = screenRect(in: rect)
        return screen.insetBy(dx: screen.width * 0.18, dy: screen.height * 0.2)
    }

    public func path(in rect: CGRect) -> Path {
        let screen = Self.screenRect(in: rect)
        var path = Path(roundedRect: screen, cornerRadius: rect.width * 0.07)
        let baseY = rect.minY + rect.height * 0.82
        path.move(to: CGPoint(x: screen.minX, y: screen.maxY))
        path.addLine(to: CGPoint(x: rect.minX + rect.width * 0.02, y: baseY))
        path.addLine(to: CGPoint(x: rect.minX + rect.width * 0.98, y: baseY))
        path.addLine(to: CGPoint(x: screen.maxX, y: screen.maxY))
        return path
    }
}

/// A hand-off glyph in a `size` square, in the ink with a `lineWidth` line. The working loop holds still under Reduce
/// Motion.
public struct HelpiiHandoffGlyphView: View {
    public var glyph: HelpiiHandoffGlyph
    public var ink: Color
    public var size: CGFloat
    public var lineWidth: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(glyph: HelpiiHandoffGlyph, ink: Color, size: CGFloat, lineWidth: CGFloat = HelpiiHandoffChip.glyphLineWidth) {
        self.glyph = glyph
        self.ink = ink
        self.size = size
        self.lineWidth = lineWidth
    }

    /// The face's line inside the laptop's screen.
    static let faceLineScale: CGFloat = 0.6

    private var line: StrokeStyle {
        StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round, miterLimit: 10)
    }

    public var body: some View {
        Group {
            switch glyph.drawing {
            case .workingMark:
                let markWidth = size * 0.92
                HelpiiBrandMarkLayerView(
                    markWidth: markWidth,
                    strokeColor: ink,
                    isStatic: reduceMotion,
                    isWorking: true,
                    strokeWeight: HelpiiBrandMarkLayerGeometry.strokeWeight(markWidth: markWidth, lineWidth: lineWidth)
                )
            case .laptopWithFace:
                Canvas { context, canvasSize in
                    let rect = CGRect(origin: .zero, size: canvasSize)
                    context.stroke(HelpiiHandoffLaptopShape().path(in: rect), with: .color(ink), style: line)
                    var faceLine = line
                    faceLine.lineWidth = lineWidth * Self.faceLineScale
                    context.stroke(HelpiiBrandMarkShape().path(in: HelpiiHandoffLaptopShape.faceRect(in: rect)), with: .color(ink), style: faceLine)
                }
            case .symbol(let name):
                Image(systemName: name)
                    .font(.system(size: size * 0.8, weight: .semibold))
                    .foregroundStyle(ink)
            case .face:
                HelpiiBrandMarkShape()
                    .stroke(ink, style: line)
                    .padding(size * 0.07)
            }
        }
        .frame(width: size, height: size)
    }
}

/// The "you" stamp beside the consent card's title.
public struct HelpiiConsentYouStamp: View {
    public init() {}

    public var body: some View {
        NotchHeyHelpiiChatStamp(word: "you", status: .needsYou, seed: 11)
    }
}
