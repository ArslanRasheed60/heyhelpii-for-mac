import AppKit
import SwiftUI
import Testing
@testable import InkNotesUI

@MainActor @Suite struct PaperPiecesTests {
    @Test func theRandomIsSeeded() {
        var a = InkPaperRandom(seed: 7), b = InkPaperRandom(seed: 7), c = InkPaperRandom(seed: 8)
        let first = a.next()
        #expect(first == b.next() && first != c.next())
        var unit = InkPaperRandom(seed: 1)
        for _ in 0..<100 { let v = unit.unit(); #expect(v >= 0 && v < 1) }
    }

    @Test func theGrainIsFaintWarmNoise() throws {
        let grain = try #require(InkPaperTextures.grain)
        #expect(grain.width == 160 && grain.height == 160)
        // min(1, v^2.2 × 0.3) never passes 0.3 alpha.
        let rep = NSBitmapImageRep(cgImage: grain)
        var maxAlpha: CGFloat = 0
        for y in stride(from: 0, to: 160, by: 7) { for x in stride(from: 0, to: 160, by: 7) { maxAlpha = max(maxAlpha, rep.colorAt(x: x, y: y)?.alphaComponent ?? 0) } }
        #expect(maxAlpha > 0 && maxAlpha <= 0.31)
    }

    @Test func barsAndStripesFollowTheRules() {
        #expect(InkPaperProgressBar.fillWidth(fraction: 0, width: 96, height: 6) == 6)
        #expect(InkPaperProgressBar.fillWidth(fraction: 0.5, width: 96, height: 6) == 48)
        #expect(InkPaperProgressBar.fillWidth(fraction: 3, width: 96, height: 6) == 96)
        #expect(!InkPaperStripes(spacing: 10, width: 5).path(in: CGRect(x: 0, y: 0, width: 80, height: 20)).isEmpty)
        #expect(InkThingStatus.working.word == "WRITING" && InkThingStatus.ready.hex == 0x1F8A4C && InkPaperStatus.done.hex == 0x6B7285)
    }

    @Test func thePiecesDraw() throws {
        let view = VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                InkPaperStatusTag(status: .watching, text: "Every day at 9:00")
                InkPaperStatusTag(status: .working, text: "Writing")
                InkPaperStatusTag(status: .ready, text: "Ready")
                InkPaperStatusTag(status: .needsYou, text: "Needs you")
            }
            HStack(spacing: 14) {
                InkPaperStamp(status: .writing)
                InkPaperStamp(status: .ready)
                InkPaperProgressBar(fraction: 0.6, width: 96, height: 6, color: Color(inkHex: 0x2D5BE3), track: Color(inkHex: 0x2B2620, opacity: 0.12))
            }
        }
        .padding(16)
        .background(ZStack { Color(red: 0.98, green: 0.96, blue: 0.9); InkPaperGrain(opacity: 0.8) })
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2
        let image = try #require(renderer.cgImage)
        if let folder = ProcessInfo.processInfo.environment["HEYHELPII_RENDER_DIR"] {
            try NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?
                .write(to: URL(fileURLWithPath: folder).appendingPathComponent("paper-pieces.png"))
        }
        #expect(image.width > 0)
    }
}
