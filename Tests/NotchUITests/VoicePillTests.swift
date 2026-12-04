import AppKit
import Combine
import NotchCore
import SwiftUI
import Testing

@testable import NotchUI

@MainActor @Suite struct VoicePillTests {
    private let phase = NotchActivityPhase.custom(label: "Listening")

    @Test func thePillShowsOnlyDuringTheAgentPeek() {
        #expect(NotchVoicePill.visiblePhase(phase: phase, isAgentPeek: false, placement: .notch, isHeldOpenByArc: false) == nil)
        #expect(NotchVoicePill.visiblePhase(phase: phase, isAgentPeek: true, placement: .notch, isHeldOpenByArc: false) == phase)
        #expect(NotchVoicePill.visiblePhase(phase: nil, isAgentPeek: true, placement: .notch, isHeldOpenByArc: false) == nil)
    }

    @Test func theArcCopyShowsWhileTheDeckHoldsTheNotchAndTheNotchCopyOtherwise() {
        #expect(NotchVoicePill.visiblePhase(phase: phase, isAgentPeek: true, placement: .arc, isHeldOpenByArc: true) == phase)
        #expect(NotchVoicePill.visiblePhase(phase: phase, isAgentPeek: true, placement: .notch, isHeldOpenByArc: true) == nil)
        #expect(NotchVoicePill.visiblePhase(phase: phase, isAgentPeek: true, placement: .arc, isHeldOpenByArc: false) == nil)
    }

    @Test func theChromeNumbersAreFixed() {
        #expect(NotchVoicePill.height == 24)
        #expect(NotchVoicePill.scale == 0.86)
        let scaled: CGFloat = 24 * 0.86
        #expect(abs(NotchVoicePill.scaledHeight - scaled) < 0.0001)
        #expect(NotchVoicePill.strokeOpacity == 0.14)
        #expect(NotchVoicePill.shadowOpacity == 0.45)
        #expect(NotchVoicePill.shadowRadius == 10)
        #expect(NotchVoicePill.shadowY == 3)
        #expect(NotchVoicePill.transitionScale == 0.8)
        #expect(NotchVoicePill.springResponse == 0.32)
        #expect(NotchVoicePill.springDamping == 0.82)
    }

    @Test func theFeedOnlyPublishesChanges() {
        let feed = NotchVoicePillFeed()
        var ticks = 0
        let token = feed.objectWillChange.sink { ticks += 1 }
        feed.update(phase: phase, isAgentPeek: true, isHeldOpenByArc: false)
        let afterFirst = ticks
        feed.update(phase: phase, isAgentPeek: true, isHeldOpenByArc: false)
        #expect(ticks == afterFirst)
        #expect(feed.phase == phase && feed.isAgentPeek && !feed.isHeldOpenByArc)
        token.cancel()
    }

    @Test func theChromeDrawsABlackCapsuleWithTheStripInside() throws {
        let view = NotchVoicePillChrome {
            Text("Listening").font(.system(size: 11, weight: .medium)).foregroundStyle(.white).padding(.horizontal, 12)
        }
        .padding(20)
        let renderer = ImageRenderer(content: view.frame(width: 160, height: 64).background(Color(white: 0.5)))
        renderer.scale = 2
        let rep = NSBitmapImageRep(cgImage: try #require(renderer.cgImage))
        if let folder = ProcessInfo.processInfo.environment["HEYHELPII_RENDER_DIR"] {
            try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: folder).appendingPathComponent("voice-pill.png"))
        }
        // The capsule is black at its top band, inside the 20.64 frame from the top padding.
        var sawBlack = false
        for x in stride(from: 0, to: rep.pixelsWide, by: 2) {
            if let color = rep.colorAt(x: x, y: 2 * 24), color.brightnessComponent < 0.1 { sawBlack = true }
        }
        #expect(sawBlack)
    }
}
