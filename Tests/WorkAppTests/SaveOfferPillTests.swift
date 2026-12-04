import AppKit
import HelpiiDesign
import LessonsKit
import SwiftUI
import Testing
@testable import WorkApp

/// The after-a-drawing pill, drawn with the app's real chrome: `Clear` alone, and with `Save drawing`. With
/// `HEYHELPII_RENDER_DIR` set, the PNGs land there.
@MainActor @Suite struct SaveOfferPillTests {
    private func render(_ view: some View, name: String) throws -> NSBitmapImageRep {
        let renderer = ImageRenderer(content: view.background(Color(white: 0.35)).environment(\.colorScheme, .light))
        renderer.scale = 2
        let image = try #require(renderer.cgImage)
        let rep = NSBitmapImageRep(cgImage: image)
        if let folder = ProcessInfo.processInfo.environment["HEYHELPII_RENDER_DIR"] {
            try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name).png"))
        }
        return rep
    }

    @Test func theClearPillUsesTheCompactRoundGelButton() throws {
        let h = WorkHarness(); defer { h.cleanUp() }
        let chrome = h.work.lessons.chrome
        let clearOnly = try render(HelpiiDrawingSaveOfferView(saveTitle: nil, components: chrome, onSave: {}, onClear: {}), name: "after-drawing-clear-pill")
        let both = try render(HelpiiDrawingSaveOfferView(saveTitle: "Heart pump", components: chrome, onSave: {}, onClear: {}), name: "after-drawing-save-clear-pill")
        #expect(clearOnly.pixelsWide > 0 && both.pixelsWide > clearOnly.pixelsWide)
        #expect(HelpiiDrawingSaveOffer.buttonCornerRadius == 100)
    }
}
