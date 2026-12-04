import AppKit
import Foundation
import Testing

@testable import SurfacesApp

@MainActor @Suite struct NotchSettingsTabTests {
    @MainActor @Test func theHoldEndsWithTheSettingsView() {
        var changes: [Bool] = []
        let hold = NotchSettingsKeyHold(center: NotificationCenter()) { changes.append($0) }
        let host = NSObject()
        hold.attach(window: host)
        hold.received(from: host, isKey: true)
        hold.detach()
        #expect(changes == [true, false])
        hold.received(from: host, isKey: true)
        #expect(changes == [true, false]) // A later click on another surface must not hold the peek.
    }

    @Test func onlyTheHostWindowHoldsThePeek() {
        let center = NotificationCenter()
        var changes: [Bool] = []
        let hold = NotchSettingsKeyHold(center: center) { changes.append($0) }
        let host = NSObject()
        hold.attach(window: host)
        center.post(name: NSWindow.didBecomeKeyNotification, object: NSObject())
        #expect(changes.isEmpty)
        center.post(name: NSWindow.didBecomeKeyNotification, object: host)
        #expect(changes == [true])
        #expect(hold.isKey)
        center.post(name: NSWindow.didResignKeyNotification, object: host)
        #expect(changes == [true, false])
    }

    @Test func theSectionLivesOnTheTabsAndAKeyWindowHoldsThePresenter() {
        let h = Harness()
        defer { h.cleanUp() }
        let notch = h.surfaces.notch
        let binding = notch.settingsSectionBinding
        binding.wrappedValue = 3
        #expect(notch.shell.presenter.tabs.settingsSectionIndex == 3)
        let host = NSObject()
        notch.settingsKeyHold.attach(window: host)
        notch.settingsKeyHold.received(from: host, isKey: true)
        #expect(notch.shell.presenter.isNotchAgentPeekHeldOpen)
        notch.settingsKeyHold.received(from: host, isKey: false)
        #expect(!notch.shell.presenter.isNotchAgentPeekHeldOpen)
    }
}
