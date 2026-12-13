import CoreGraphics
import Foundation
import Testing
@testable import NotchCore

/// An open notch closes by itself once the pointer has been on it, left, and stayed away for 3 seconds, unless
/// something still needs it open. An outside click closes it at once.
@Suite struct PointerAwayCloseTests {
    private let away = CGPoint(x: 5, y: 500)

    /// A chat open in the notch. With `visit` the pointer is on it first, then leaves at 1 s.
    private func openChat(visit: Bool = true) -> NotchShell {
        var shell = makeShell(mouse: away)
        shell.presenter.openChatSession(via: .doubleControl, now: t0)
        shell.presenter.tabs.select(.chat)
        _ = shell.takeCommands(now: t0)
        #expect(shell.presenter.presentation.isAgentPeek)
        if visit {
            let frame = shell.windows.instances[1]!.lastAppliedFrame
            shell.environment.mouseLocation = CGPoint(x: frame.midX, y: frame.midY)
            tick(&shell, at: 0.5)
            #expect(shell.hover.pointerWasOnOpenNotch)
            shell.environment.mouseLocation = away
        }
        tick(&shell, at: 1)
        return shell
    }

    private func tick(_ shell: inout NotchShell, at seconds: TimeInterval) {
        shell.hoverTick(now: at(seconds), pressedMouseButtons: 0, currentPanelFrames: [:]) { nil }
        _ = shell.takeCommands(now: at(seconds))
    }

    @Test func leavingTheOpenNotchClosesItThreeSecondsLater() {
        var shell = openChat()
        #expect(shell.hover.pointerAwayFromOpenNotchSince == at(1))
        tick(&shell, at: 3.9)
        #expect(shell.presenter.isNotchChatSessionOpen)
        tick(&shell, at: 4)
        #expect(!shell.presenter.isNotchChatSessionOpen)
        #expect(shell.hover.pointerAwayFromOpenNotchSince == nil)
    }

    @Test func theHoverTickIsAskedForExactlyWhenTheThreeSecondsEnd() {
        let shell = openChat()
        #expect(shell.hover.nextDeadline(hovered: false, collapseSuppressedUntil: .distantPast, now: at(1)) == at(4))
    }

    @Test func comingBackStartsTheWaitAgain() {
        var shell = openChat()
        let frame = shell.windows.instances[1]!.lastAppliedFrame
        shell.environment.mouseLocation = CGPoint(x: frame.midX, y: frame.midY)
        tick(&shell, at: 3)
        #expect(shell.hover.pointerAwayFromOpenNotchSince == nil)
        shell.environment.mouseLocation = away
        tick(&shell, at: 3.5)
        tick(&shell, at: 6)
        #expect(shell.presenter.isNotchChatSessionOpen)
        tick(&shell, at: 6.5)
        #expect(!shell.presenter.isNotchChatSessionOpen)
    }

    /// Opened from the keyboard, the notch waits for the pointer (or an outside click) however long it is away.
    @Test func aNotchThePointerNeverReachedStaysOpen() {
        var shell = openChat(visit: false)
        for second in stride(from: 2.0, through: 20, by: 1) { tick(&shell, at: second) }
        #expect(shell.presenter.isNotchChatSessionOpen)
        #expect(shell.hover.pointerAwayFromOpenNotchSince == nil)
    }

    @Test func aDraftKeepsItOpenUntilItIsGone() {
        var shell = openChat()
        shell.presenter.notchChatComposerHasDraft = true
        tick(&shell, at: 4)
        tick(&shell, at: 10)
        #expect(shell.presenter.isNotchChatSessionOpen)
        shell.presenter.notchChatComposerHasDraft = false
        tick(&shell, at: 12.9)
        #expect(shell.presenter.isNotchChatSessionOpen)
        tick(&shell, at: 13)
        #expect(!shell.presenter.isNotchChatSessionOpen)
    }

    @Test func anAnswerStillComingKeepsItOpen() {
        var shell = openChat()
        shell.presenter.world.notchTextResponseInProgress = true
        tick(&shell, at: 4)
        tick(&shell, at: 8)
        #expect(shell.presenter.isNotchChatSessionOpen)
    }

    @Test func theTourKeepsItOpen() {
        var shell = openChat()
        shell.presenter.world.tutorialPhase = .running(.finale)
        tick(&shell, at: 4)
        tick(&shell, at: 8)
        #expect(shell.presenter.isNotchChatSessionOpen)
    }

    @Test func anApprovalOrKeySettingsWindowKeepsItOpen() {
        var shell = openChat()
        shell.presenter.setAgentPeekHeldOpen(true, now: at(1))
        tick(&shell, at: 4)
        tick(&shell, at: 8)
        #expect(shell.presenter.presentation.isAgentPeek)
        #expect(shell.presenter.isNotchChatSessionOpen)
    }

    @Test func aClickOutsideClosesTheOpenChatAtOnce() {
        var shell = openChat()
        shell.outsideMouseDown(at: away, now: at(1.2))
        #expect(!shell.presenter.isNotchChatSessionOpen)
    }

    @Test func aClickOnTheNotchKeepsIt() {
        var shell = openChat()
        let frame = shell.windows.instances[1]!.lastAppliedFrame
        shell.outsideMouseDown(at: CGPoint(x: frame.midX, y: frame.midY), now: at(1.2))
        #expect(shell.presenter.isNotchChatSessionOpen)
    }
}
