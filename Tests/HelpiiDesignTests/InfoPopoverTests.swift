import Testing
@testable import HelpiiDesign

/// An info button's popover opens on hover after a short pause, closes when the pointer leaves, and stays open when
/// clicked.
@Suite struct InfoPopoverTests {
    @Test func hoveringOpensItAndLeavingClosesIt() {
        var state = HelpiiInfoPopoverState()
        let enter = state.hoverChanged()
        state.pauseEnded(generation: enter, hovering: true)
        #expect(state.isShown)
        let leave = state.hoverChanged()
        state.pauseEnded(generation: leave, hovering: false)
        #expect(!state.isShown)
    }

    @Test func aPointerPassingOverDoesNotOpenIt() {
        var state = HelpiiInfoPopoverState()
        let enter = state.hoverChanged()
        let leave = state.hoverChanged()
        state.pauseEnded(generation: enter, hovering: true)
        #expect(!state.isShown)
        state.pauseEnded(generation: leave, hovering: false)
        #expect(!state.isShown)
    }

    @Test func aClickKeepsItOpenUntilTheNextClick() {
        var state = HelpiiInfoPopoverState()
        state.clicked()
        #expect(state.isShown && state.isPinned)
        let leave = state.hoverChanged()
        state.pauseEnded(generation: leave, hovering: false)
        #expect(state.isShown)
        state.clicked()
        #expect(!state.isShown && !state.isPinned)
    }

    @Test func closingFromOutsideUnpinsIt() {
        var state = HelpiiInfoPopoverState()
        state.clicked()
        state.dismissed()
        #expect(!state.isShown && !state.isPinned)
        #expect(HelpiiInfoPopoverTiming.standard.openAfter <= 0.2)
    }
}
