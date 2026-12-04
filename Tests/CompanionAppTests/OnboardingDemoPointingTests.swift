import HelpiiModel
import CoreGraphics
import Foundation
@testable import SystemContext
import Testing

@testable import CompanionApp

@MainActor @Suite(.serialized) struct OnboardingDemoPointingTests {
    @Test func theTagParsesWithThePointRegex() {
        let plain = OnboardingDemoPointing.parse("Nice chart there.\n[POINT:120, 40:the chart:screen2]\n")
        #expect(plain == .init(spoken: "Nice chart there.", x: 120, y: 40, label: "the chart", screen: 2))
        #expect(OnboardingDemoPointing.parse("Nothing.[POINT:none]") == nil)
        #expect(OnboardingDemoPointing.parse("No tag") == nil)
        #expect(OnboardingDemoPointing.parse("[POINT:1,2] and more") == nil)
    }

    @Test func aPointIsClampedScaledAndFlipped() {
        let capture = CompanionScreenCapture(
            imageData: Data(), label: "Screen", isCursorScreen: true, displayWidthInPoints: 1000, displayHeightInPoints: 500,
            displayFrame: CGRect(x: 100, y: 50, width: 1000, height: 500), screenshotWidthInPixels: 2000, screenshotHeightInPixels: 1000)
        let reply = OnboardingDemoPointing.Reply(spoken: "", x: 400, y: 200, label: nil, screen: nil)
        #expect(OnboardingDemoPointing.screenPoint(reply, capture: capture) == CGPoint(x: 300, y: 450))
        var over = reply
        over.x = 9_000
        over.y = 9_000
        #expect(OnboardingDemoPointing.screenPoint(over, capture: capture) == CGPoint(x: 1100, y: 50))
    }
}
