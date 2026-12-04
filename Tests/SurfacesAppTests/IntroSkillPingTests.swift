import CoreGraphics
import Foundation
import NotchCore
import Testing

@testable import SurfacesApp

/// The skill ping under the notch.
@MainActor @Suite struct IntroSkillPingTests {
    @Test func theBiasGrowsAndShrinksWithinItsBounds() {
        #expect(IntroSkillPingMotion.bumpedScaleBias(0, added: true) == 0.09)
        #expect(IntroSkillPingMotion.bumpedScaleBias(0.4, added: true) == 0.42)
        #expect(IntroSkillPingMotion.bumpedScaleBias(0, added: false) == -0.1)
        #expect(IntroSkillPingMotion.bumpedScaleBias(-0.15, added: false) == -0.18)
        #expect(IntroSkillPingMotion.settleDelaySeconds == 0.85 && IntroSkillPingMotion.settleSeconds == 1.05)
        #expect(IntroSkillPingMotion.bumpResponse == 0.24 && IntroSkillPingMotion.bumpDamping == 0.76 && IntroSkillPingMotion.hideDelaySeconds == 5)
    }

    @Test func aSwitchShowsThePingSettlesItAndHidesItFiveSecondsAfterTheLast() {
        let h = Harness()
        defer { h.cleanUp() }
        h.startCursorAndNotch()
        let notch = h.surfaces.notch
        notch.playIntroSkillPing(added: true)
        #expect(notch.shell.presenter.introSkillPingActive)
        #expect(notch.shell.presenter.introSkillPingScaleBias == 0.09)
        #expect(notch.shell.presenter.introSkillPingWiggleToken == 1)
        h.scheduler.advance(by: 0.86)
        #expect(notch.shell.presenter.introSkillPingScaleBias == 0)
        #expect(notch.shell.presenter.introSkillPingActive)
        // A second switch restarts the five seconds.
        h.scheduler.advance(by: 3)
        notch.playIntroSkillPing(added: false)
        #expect(notch.shell.presenter.introSkillPingScaleBias == -0.1)
        h.scheduler.advance(by: 3)
        #expect(notch.shell.presenter.introSkillPingActive)
        h.scheduler.advance(by: 2.1)
        #expect(!notch.shell.presenter.introSkillPingActive)
        #expect(notch.shell.presenter.introSkillPingScaleBias == 0)
    }
}
