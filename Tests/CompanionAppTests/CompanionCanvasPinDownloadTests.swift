import CoreGraphics
import DrawingMarks
import DrawingRender
import Foundation
import ImageIO
import Testing

@testable import CompanionApp

/// Card pin and download.
@MainActor @Suite(.serialized) struct CompanionCanvasPinDownloadTests {
    static let program = "```js\nsay('Look.');\nconst c = card(100,100,400,200,{title:'Notes'});\nnote('a',{in:c});\n```"

    private func drawn(_ recorder: SurfaceRecorder) async -> CompanionRig {
        let rig = CompanionRig(replies: [FakeTransport.text(Self.program)]) { $0.canvasSurfaceFactory = recorder.factory }
        rig.holdAndRelease()
        await rig.finishTurn()
        return rig
    }

    private var stamp: String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        return f.string(from: Date(timeIntervalSince1970: 0))
    }

    @Test func aPinPressThroughTheWindowButtonsPinsTheCard() async throws {
        let recorder = SurfaceRecorder()
        let presenter = RecordingPinnedPresenter()
        let rig = await drawn(recorder)
        defer { rig.cleanUp() }
        let c = rig.composition!
        let surfaces = c.canvasSurfaces
        surfaces.pinnedCardPresenter = presenter
        let mapping = try #require(surfaces.mapping())
        let card = DraggableCard(box: Box(10, 10, 100, 100), marks: [0], units: [], window: nil)
        surfaces.windowButton(.pin, card: card)
        #expect(surfaces.pinnedCards.cards.count == 1)
        #expect(presenter.shown == 1)
        #expect(presenter.lastStack === surfaces.pinnedCards)
        // It flies from the card's own place on screen, in points.
        #expect(presenter.lastFrame == mapping.screenRect(card.box.cgRect))
        #expect(surfaces.lastLog?.hasPrefix("the user docked a card at the screen edge (") == true)
    }

    /// A full-screen card goes back at once and is looked up again 0.45 s later before it is pictured. A card the
    /// re-lookup no longer finds is not pinned. (The rig's engine lists no cards, so the found case is the plain path.)
    @Test func aFullScreenCardGoesBackFirstAndIsLookedUpAgain() async throws {
        let recorder = SurfaceRecorder()
        let presenter = RecordingPinnedPresenter()
        let rig = await drawn(recorder)
        defer { rig.cleanUp() }
        let c = rig.composition!
        let surfaces = c.canvasSurfaces
        surfaces.pinnedCardPresenter = presenter
        let card = DraggableCard(box: Box(10, 10, 100, 100), marks: [0], units: [], window: nil)
        surfaces.zoomCard(card)
        #expect(surfaces.zoomedCardMarks == [0])
        surfaces.windowButton(.pin, card: card)
        #expect(surfaces.zoomedCardMarks == nil)
        #expect(surfaces.pinnedCards.cards.isEmpty)  // Not at once: the 0.45 s re-lookup comes first.
        // Let the test scheduler run the delayed lookup; the card is not on the board, so nothing is pinned.
        try await Task.sleep(nanoseconds: 50_000_000)
        #expect(surfaces.pinnedCards.cards.isEmpty)
        #expect(presenter.shown == 0)
    }

    @Test func downloadNamesKeepTheFirstSixtyCharactersAndInnerSpaces() {
        let folder = URL(fileURLWithPath: "/nowhere")
        let date = Date(timeIntervalSince1970: 0)
        func name(_ title: String?) -> String {
            CompanionCanvasSurfaces.downloadTarget(title: title, folder: folder, date: date, exists: { _ in false }).lastPathComponent
        }
        let long = String(repeating: "x", count: 70)
        #expect(name(long) == String(repeating: "x", count: 60) + " \(stamp).png")
        // Trimmed at the ends before the cut; a space at the cut stays.
        #expect(name("  " + String(repeating: "y", count: 59) + " tail  ") == String(repeating: "y", count: 59) + "  \(stamp).png")
        #expect(name("a  b") == "a  b \(stamp).png")
        #expect(name(nil) == "HeyHelpii drawing \(stamp).png")
        #expect(name(" \n\t ") == "HeyHelpii drawing \(stamp).png")
        #expect(name("<|>") == "HeyHelpii drawing \(stamp).png")
    }

    @Test func downloadResolutionIsNeverBelowSeventyTwo() throws {
        #expect(CompanionCanvasSurfaces.downloadDPI(pixelsPerPoint: 0.5) == 72)
        #expect(CompanionCanvasSurfaces.downloadDPI(pixelsPerPoint: 1) == 72)
        #expect(CompanionCanvasSurfaces.downloadDPI(pixelsPerPoint: 2) == 144)
        let context = try #require(
            CGContext(data: nil, width: 4, height: 4, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let image = try #require(context.makeImage())
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("dpi-\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: url) }
        #expect(CompanionCanvasSurfaces.writePNG(image, to: url, pixelsPerPoint: 0.5))
        let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
        let properties = try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        #expect((properties[kCGImagePropertyDPIWidth] as? Double).map { abs($0 - 72) < 0.5 } == true)
        #expect(CGImageSourceGetType(source) as String? == "public.png")
    }
}
