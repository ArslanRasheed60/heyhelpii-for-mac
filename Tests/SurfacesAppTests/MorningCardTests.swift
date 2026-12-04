import AppKit
import NotchCore
import PortraitsKit
import SwiftUI
import Testing

@testable import SurfacesApp

/// The morning card: which variant shows, and pictures for a look when `HEYHELPII_RENDER_DIR` is set.
@MainActor @Suite struct MorningCardTests {
    private func card(paper: Bool, headline: String?, line: String?, faces: [String] = []) -> NotchMorningCard {
        NotchMorningCard(
            title: MorningCardCopy.suggestionsTitle(count: 3), subtitle: MorningCardCopy.suggestionsSubtitle, headline: headline, headlineLine: line,
            primary: .init(title: "", symbol: nil, help: ""), secondary: .init(title: "", symbol: nil, help: ""), hasPaperToday: paper, faces: faces)
    }

    /// Motion is frozen for the picture: the faces then stand arrived and still, so an off-screen render shows them.
    private func picture(_ card: NotchMorningCard, size: CGSize, name: String) -> NSBitmapImageRep? {
        let view = NotchMorningSuggestionsSurface(card: card, top: 32, appearance: { PortraitRoster.defaultAppearance(forSlug: $0) }, primary: {}, secondary: {})
            .frame(width: size.width, height: size.height)
            .background(Color.black)
            .environment(\.colorScheme, .dark)
            .environment(\.homeSpaceAmbientMotionFrozen, true)
        let host = NSHostingView(rootView: view)
        host.appearance = NSAppearance(named: .darkAqua)
        host.frame = NSRect(origin: .zero, size: size)
        host.layoutSubtreeIfNeeded()
        guard let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return nil }
        host.cacheDisplay(in: host.bounds, to: bitmap)
        if let folder = ProcessInfo.processInfo.environment["HEYHELPII_RENDER_DIR"] {
            try? bitmap.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name).png"))
        }
        return bitmap
    }

    private func hasLightInk(_ bitmap: NSBitmapImageRep) -> Bool {
        for y in stride(from: 0, to: bitmap.pixelsHigh, by: 2) {
            for x in stride(from: bitmap.pixelsWide / 3, to: bitmap.pixelsWide, by: 2) {
                if let color = bitmap.colorAt(x: x, y: y), color.brightnessComponent > 0.6 { return true }
            }
        }
        return false
    }

    @Test func thePaperVariantDrawsWhenThereIsAPaperToday() throws {
        let bitmap = try #require(picture(
            card(paper: true, headline: "Three launches worth a look this week", line: "Plus a deadline that moved up"),
            size: CGSize(width: 540, height: 162), name: "morning-card-paper"))
        #expect(hasLightInk(bitmap))
    }

    @Test func theSuggestionsVariantDrawsOtherwise() throws {
        let bitmap = try #require(picture(card(paper: false, headline: nil, line: nil, faces: ["mila", "otto"]), size: CGSize(width: 440, height: 124), name: "morning-card-suggestions"))
        #expect(hasLightInk(bitmap))
    }
}
