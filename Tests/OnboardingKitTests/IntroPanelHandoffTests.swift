import AppKit
import SwiftUI
import Testing
@testable import OnboardingKit

/// Something a page holds, so the page being let go can be seen.
private final class Held {}

/// A page with the animated logo on it, as the intro's pages have.
private struct LogoPage: View {
    let held: Held
    var body: some View { OnboardingLogoTile(side: 18) }
}

/// The intro panel after the hand-off to the notch. The panel is built here and never put on screen.
@MainActor @Suite struct IntroPanelHandoffTests {
    @Test func theHandOffTakesThePanelOffScreenAndReleasesItsContent() async {
        let controller = PreSignInIntroWindowController()
        weak var held: Held?
        let panel: PreSignInIntroPanel = autoreleasepool {
            let page = Held()
            held = page
            return controller.install(content: LogoPage(held: page))
        }
        #expect(controller.panel === panel)
        #expect(autoreleasepool { panel.contentView != nil })
        #expect(held != nil)

        autoreleasepool { controller.orderOutForHandoff() }
        #expect(autoreleasepool { panel.contentView == nil })
        #expect(!panel.isVisible && panel.alphaValue == 1)
        // The page and what it held go with the content, at the latest on the next turns of the main thread.
        for _ in 0..<200 where held != nil { try? await Task.sleep(nanoseconds: 5_000_000) }
        #expect(held == nil)
    }

    /// After a reset the intro is shown again: fresh content goes into the panel that is already there.
    @Test func freshContentGoesIntoTheSamePanelAfterTheHandOff() {
        let controller = PreSignInIntroWindowController()
        let panel = controller.install(content: LogoPage(held: Held()))
        controller.orderOutForHandoff()
        #expect(controller.install(content: LogoPage(held: Held())) === panel)
        #expect(panel.contentView != nil && !panel.isVisible)
    }

    @Test func withNoPanelTheHandOffDoesNothing() {
        let controller = PreSignInIntroWindowController()
        controller.orderOutForHandoff()
        controller.bringForward()
        #expect(controller.panel == nil)
    }
}
