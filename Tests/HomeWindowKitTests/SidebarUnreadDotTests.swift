import AppKit
import HelpiiDesign
import QuartzCore
import Testing
@testable import HomeWindowKit

/// `HomeSpaceSidebarUnreadDot` and `HomeSpacePulsingDotView.DotView`.
@MainActor
@Suite struct SidebarUnreadDotTests {
    @Test func labelsFollowTheirPrecedence() {
        #expect(HomeSpaceSidebarUnreadDotState(isBreathing: true, needsAttention: true, isRoutineMessage: true).accessibilityLabel == "Running")
        #expect(HomeSpaceSidebarUnreadDotState(needsAttention: true, isRoutineMessage: true).accessibilityLabel == "Needs attention")
        #expect(HomeSpaceSidebarUnreadDotState(isRoutineMessage: true).accessibilityLabel == "New scheduled message")
        #expect(HomeSpaceSidebarUnreadDotState().accessibilityLabel == "Unread result")
    }

    @Test func fillIsBreathingThenRedThenTheHomeBlue() {
        #expect(HomeSpaceSidebarUnreadDotState(isBreathing: true, needsAttention: true).fill == .breathing)
        #expect(HomeSpaceSidebarUnreadDotState(needsAttention: true).fill == .red)
        #expect(HomeSpaceSidebarUnreadDotState(isRoutineMessage: true).fill == .blue)
        #expect(HomeSpaceSidebarUnreadDotState().fill == .blue)
        #expect(HomeSpaceWindowTheme.Token.link.dark == HelpiiColorValue(red255: 0, green255: 145, blue255: 255))
        #expect(HomeSpaceWindowTheme.Token.link.light == HelpiiColorValue(red255: 0, green255: 122, blue255: 255))
    }

    @Test func rowsWearTheDotTheirStateCallsFor() {
        func dot(_ state: HelpiiStickyHeaderState, routine: Bool = false) -> HomeSpaceSidebarUnreadDotState? {
            HeyHelpiiWindowSidebarEntry(key: "job:1", name: "n", state: state, recency: .init(isActive: false, date: .distantPast),
                                        symbolName: "checklist", isRoutineMessage: routine).unreadDot
        }
        for state in [HelpiiStickyHeaderState.queued, .working, .pinning] { #expect(dot(state)?.fill == .breathing) }
        for state in [HelpiiStickyHeaderState.needsYou, .failed] { #expect(dot(state)?.accessibilityLabel == "Needs attention") }
        #expect(dot(.new)?.accessibilityLabel == "Unread result")
        #expect(dot(.new, routine: true)?.accessibilityLabel == "New scheduled message")
        for state in [HelpiiStickyHeaderState.stopped, .done, .idle, .suggested] { #expect(dot(state) == nil) }
        #expect(HeyHelpiiWindowSidebarEntry.main(state: .working).unreadDot?.fill == .breathing)
        #expect(HeyHelpiiWindowSidebarEntry.main().unreadDot == nil)
    }

    @Test func theBreathFollowsItsKeyframes() throws {
        let animation = HomeSpacePulsingDotView.DotView.breathe()
        #expect(animation.keyPath == "opacity")
        #expect(animation.values as? [Float] == [0.3, 0.9, 0.3])
        #expect(animation.keyTimes == [0, 0.5, 1])
        #expect(animation.duration == 1.6)
        #expect(animation.repeatCount == .infinity)
        #expect(animation.isRemovedOnCompletion == false)
        var c1 = [Float](repeating: 0, count: 2), c2 = [Float](repeating: 0, count: 2)
        animation.timingFunction?.getControlPoint(at: 1, values: &c1)
        CAMediaTimingFunction(name: .easeInEaseOut).getControlPoint(at: 1, values: &c2)
        #expect(c1 == c2)
    }

    @Test func theLayerBreathesUntilMotionIsReduced() {
        let view = HomeSpacePulsingDotView.DotView(diameter: 7)
        #expect(view.intrinsicContentSize == NSSize(width: 7, height: 7))
        #expect(view.dotLayer.cornerRadius == 3.5)
        #expect(view.dotLayer.bounds.size == CGSize(width: 7, height: 7))
        #expect(view.dotLayer.animation(forKey: "breathe") != nil)
        #expect(view.dotLayer.opacity == 0.3)
        view.isStatic = true
        #expect(view.dotLayer.animation(forKey: "breathe") == nil)
        #expect(view.dotLayer.opacity == 0.9)
        view.isStatic = false
        #expect(view.dotLayer.animation(forKey: "breathe") != nil)
    }

    @Test func theDotIsWhiteInDarkAndInkInLight() throws {
        let dark = try #require(NSAppearance(named: .darkAqua)), light = try #require(NSAppearance(named: .aqua))
        #expect(HomeSpacePulsingDotView.DotView.dotColor.value(in: dark) == .white)
        #expect(HomeSpacePulsingDotView.DotView.dotColor.value(in: light) == HomeSpaceWindowTheme.Token.primaryText.light)
    }
}
