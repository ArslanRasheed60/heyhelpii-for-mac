import Foundation
import NotchCore
import Testing

@testable import SurfacesApp

/// The "your sound is off" card: 10 s in 0.1 s steps, a new notice starts again.
@MainActor @Suite struct MutedReplyNoticeTests {
    private func show(_ notch: NotchCoordinator, title: String, subtitle: String, action: String) {
        var inputs = notch.ownInputs
        inputs.mutedVoiceReplyNoticeSubtitle = subtitle
        inputs.mutedVoiceReplyNoticeActionTitle = action
        inputs.mutedVoiceReplyNoticeSerial += 1
        inputs.mutedVoiceReplyNoticeTitle = title
        notch.ownInputs = inputs
    }

    @Test func theCardCountsDownTenSecondsThenGoes() {
        let h = Harness()
        defer { h.cleanUp() }
        h.onboard()
        h.startCursorAndNotch()
        let notch = h.surfaces.notch
        show(notch, title: "Your Mac is muted", subtitle: "Your reply is copied. Press ⌘V to paste", action: "Unmute")
        #expect(notch.shell.presenter.presentation.liveEvent == .voiceReplyMutedCopiedToClipboard(title: "Your Mac is muted"))
        #expect(notch.notices.mutedReplyRemainingSeconds == 10)
        h.scheduler.advance(by: 4.05)
        let remaining = try? #require(notch.notices.mutedReplyRemainingSeconds)
        #expect(remaining.map { abs($0 - 6) < 0.15 } == true)
        h.scheduler.advance(by: 6.1)
        #expect(notch.ownInputs.mutedVoiceReplyNoticeTitle == nil)
        #expect(notch.notices.mutedReplyRemainingSeconds == nil)
    }

    @Test func theRingHoldsWhileThePointerIsOverTheNotch() {
        let h = Harness()
        defer { h.cleanUp() }
        h.onboard()
        h.startCursorAndNotch()
        let notch = h.surfaces.notch
        show(notch, title: "Your Mac is muted", subtitle: "Your reply is copied. Press ⌘V to paste", action: "Unmute")
        h.scheduler.advance(by: 2.05)
        h.mouse = CGPoint(x: 756, y: 975)
        notch.hoverTick()
        h.now = h.now.addingTimeInterval(1)
        notch.hoverTick()
        #expect(notch.shell.presenter.hoveredOverNotch)
        let held = notch.notices.mutedReplyRemainingSeconds
        h.scheduler.advance(by: 30)
        #expect(notch.notices.mutedReplyRemainingSeconds == held)
        #expect(notch.ownInputs.mutedVoiceReplyNoticeTitle != nil)
        h.mouse = CGPoint(x: 100, y: 100)
        notch.hoverTick()
        h.now = h.now.addingTimeInterval(1)
        notch.hoverTick()
        #expect(!notch.shell.presenter.hoveredOverNotch)
        h.scheduler.advance(by: 1.05)
        let after = try? #require(notch.notices.mutedReplyRemainingSeconds)
        #expect(after.map { abs($0 - ((held ?? 0) - 1)) < 0.15 } == true)
    }

    @Test func aNewNoticeStartsItsOwnTenSeconds() {
        let h = Harness()
        defer { h.cleanUp() }
        h.onboard()
        h.startCursorAndNotch()
        let notch = h.surfaces.notch
        show(notch, title: "Your Mac is muted", subtitle: "s", action: "Unmute")
        h.scheduler.advance(by: 8.05)
        show(notch, title: "Your Mac is muted", subtitle: "s", action: "Unmute")
        notch.refresh()
        #expect(notch.notices.mutedReplyRemainingSeconds == 10)
        h.scheduler.advance(by: 5)
        #expect(notch.ownInputs.mutedVoiceReplyNoticeTitle != nil)
    }

    @Test func closingTheCardStopsTheCountdown() {
        let h = Harness()
        defer { h.cleanUp() }
        h.onboard()
        h.startCursorAndNotch()
        let notch = h.surfaces.notch
        show(notch, title: "That reply wasn't heard", subtitle: "s", action: "")
        h.scheduler.advance(by: 1)
        notch.ownInputs.mutedVoiceReplyNoticeTitle = nil
        h.scheduler.advance(by: 0.2)
        #expect(notch.notices.mutedReplyRemainingSeconds == nil)
    }
}
