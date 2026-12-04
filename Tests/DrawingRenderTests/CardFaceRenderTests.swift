import AppKit
import CoreText
import DrawingMarks
import Foundation
import Testing

@testable import DrawingRender

private struct BundledFonts: DrawFontProviding {
    let folder: URL

    func fontData(named name: String) -> Data? { try? Data(contentsOf: folder.appendingPathComponent(name + ".ttf")) }
}

/// The same words in a screen drawing's hand (Patrick Hand) and on a Library card (Barlow), drawn through the shaper.
/// With `HEYHELPII_RENDER_DIR` set, the PNG lands there.
@Suite struct CardFaceRenderTests {
    private let fonts = BundledFonts(
        folder: URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../Resources/Fonts").standardized)

    @Test func aLibraryCardIsSetInBarlowAndAScreenDrawingInTheHand() throws {
        let shaper = CoreTextShaper(fonts: fonts)
        func shaped(_ style: String, cardType: Bool, y: Double) -> ShapedText {
            let family = TextFaces.family(forStyle: style, usesCardType: cardType)
            let weight = style == "title" ? 600 : 400
            return shaper.shape(TextDescription(family: family, size: 30, weight: weight, anchor: .start, baseline: "auto", x: 20, y: y, lines: [.init(x: 20, dy: 0, text: "Chapter one: the river")]))
        }
        let rows = [shaped("hand", cardType: false, y: 50), shaped("hand", cardType: true, y: 110), shaped("title", cardType: true, y: 170)]
        // The two faces set the same words to different widths.
        let widths = rows.map { $0.lines.first?.width ?? 0 }
        #expect(widths[0] > 0 && widths[1] > 0 && abs(widths[0] - widths[1]) > 1)
        #expect(rows.allSatisfy { $0.lines.first?.glyphs.contains { $0.path != nil } == true })

        let size = CGSize(width: 420, height: 200)
        let context = try #require(CGContext(data: nil, width: Int(size.width) * 2, height: Int(size.height) * 2, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(NSColor(white: 0.97, alpha: 1).cgColor)
        context.fill(CGRect(x: 0, y: 0, width: size.width * 2, height: size.height * 2))
        context.scaleBy(x: 2, y: -2)
        context.translateBy(x: 0, y: -size.height)
        context.setFillColor(NSColor(white: 0.12, alpha: 1).cgColor)
        for row in rows {
            for line in row.lines {
                for glyph in line.glyphs {
                    guard let path = glyph.path else { continue }
                    context.saveGState()
                    context.translateBy(x: line.x + glyph.x, y: line.baseline)
                    context.addPath(path)
                    context.fillPath()
                    context.restoreGState()
                }
            }
        }
        let image = try #require(context.makeImage())
        if let folder = ProcessInfo.processInfo.environment["HEYHELPII_RENDER_DIR"] {
            try NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: folder).appendingPathComponent("library-card-barlow.png"))
        }
    }
}
