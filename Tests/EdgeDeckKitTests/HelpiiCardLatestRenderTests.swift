import AppKit
import SwiftUI
import Testing
@testable import EdgeDeckKit

/// With `HEYHELPII_RENDER_DIR` set, the PNG lands there.
@MainActor @Suite struct HelpiiCardLatestRenderTests {
    @Test func aRestingHelpiiCardShowsItsLatestLine() throws {
        var content = HelpiiArcCardContent(railKey: "helpii:ada", title: "Ada", state: .needsYou)
        content.latestLabel = "Waiting for your answer"
        content.summary = "Which day suits you for the venue visit?"
        #expect(content.face == .summary)
        let view = HelpiiArcCard(content: content, isLive: false, showsCover: false)
            .frame(width: HelpiiArcCard.innerSize.width + 14, height: HelpiiArcCard.innerSize.height + 14)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2
        let image = try #require(renderer.cgImage)
        if let folder = ProcessInfo.processInfo.environment["HEYHELPII_RENDER_DIR"] {
            try NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?
                .write(to: URL(fileURLWithPath: folder).appendingPathComponent("helpii-card-latest.png"))
        }
        #expect(image.width > 0)
    }
}
