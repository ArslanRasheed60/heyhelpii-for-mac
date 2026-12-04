import AppKit
import SwiftUI
import Testing
@testable import EdgeDeckKit

@MainActor @Suite struct RequestFooterTests {
    @Test func accentsAreFixed() {
        #expect(HelpiiCardFooterRequest.userStep(step: "x").accentHex == "#E8930C")
        for request in [HelpiiCardFooterRequest.computerUse(reason: nil), .failed(reason: nil), .extraUsage] {
            #expect(request.accentHex == "#D9543D" && request.accentOpacity == 1)
        }
        #expect(HelpiiCardFooterRequest.stopped(.cutOff).accentHex == "#1C1E24" && HelpiiCardFooterRequest.stopped(.cutOff).accentOpacity == 0.45)
    }

    @Test func buttonsAndTheirColours() {
        func row(_ request: HelpiiCardFooterRequest) -> [String] { request.buttons.map { "\($0.title)\($0.isPrimary ? "*" : "")" } }
        #expect(row(.computerUse(reason: nil)) == ["Let HeyHelpii drive*", "Not now"])
        #expect(row(.extraUsage) == ["Always approve*", "Approve once"])
        #expect(HelpiiCardFooterRequest.extraUsage.buttons[0].symbol == "infinity")
        #expect(row(.failed(reason: nil)) == ["Retry*"] && row(.stopped(.stoppedByYou)) == ["Retry*"])
        // "I'm done" only on a job's row.
        #expect(HelpiiCardFooterRequest.userStep(step: "x").buttons(isJob: true).map(\.title) == ["I'm done"])
        #expect(HelpiiCardFooterRequest.userStep(step: "x").buttons(isJob: false).isEmpty)
    }

    @Test func aRequestFooterDrawsItsCircleTextsAndButtons() throws {
        var content = HelpiiArcCardContent(railKey: "job:1", title: "Plan the Lisbon trip", state: .needsYou)
        content.jobID = "1"
        content.request = .extraUsage
        let view = HelpiiArcCard(content: content, isLive: false, showsCover: false)
            .frame(width: HelpiiArcCard.innerSize.width + 14, height: HelpiiArcCard.innerSize.height + 14)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2
        let image = try #require(renderer.cgImage)
        if let folder = ProcessInfo.processInfo.environment["HEYHELPII_RENDER_DIR"] {
            try NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?
                .write(to: URL(fileURLWithPath: folder).appendingPathComponent("request-footer.png"))
        }
        let footer = NSHostingView(rootView: HelpiiCardFooter(content: content, actions: ArcCardActions()).frame(width: HelpiiArcCard.innerSize.width).fixedSize(horizontal: false, vertical: true))
        // 12, the circle and two lines, 9, a row of buttons, 12.
        #expect(footer.fittingSize.height > 80 && footer.fittingSize.height < 130)
    }
}
