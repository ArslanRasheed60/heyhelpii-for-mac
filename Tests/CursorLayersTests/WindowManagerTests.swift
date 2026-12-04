import AppKit
import CursorMotionKit
import Testing

@testable import CursorLayers

@MainActor
private final class FakeEntry: OverlayWindowEntry {
    let display: CursorDisplay
    let isFirstAppearance: Bool
    var orderedFront = 0
    var orderedOut = 0
    var tornDown: [Bool] = []
    var fades: [TimeInterval] = []
    var fadeCompletion: (() -> Void)?

    init(display: CursorDisplay, isFirstAppearance: Bool) {
        self.display = display
        self.isFirstAppearance = isFirstAppearance
    }

    func orderFrontRegardless() { orderedFront += 1 }
    func orderOut() { orderedOut += 1 }
    func fadeOut(duration: TimeInterval, completion: @escaping () -> Void) {
        fades.append(duration)
        fadeCompletion = completion
    }
    func tearDown(isRebuildingForDisplayChange: Bool) { tornDown.append(isRebuildingForDisplayChange) }
}

@MainActor
private final class FakePanel: DetachedClickPanelHosting {
    var frames: [CGRect] = []
    var hidden = 0
    var onHover: ((Bool) -> Void)?
    var onClick: (() -> Void)?

    func install(onHoverChanged: ((Bool) -> Void)?, onClicked: (() -> Void)?) {
        onHover = onHoverChanged
        onClick = onClicked
    }
    func show(frame: CGRect) { frames.append(frame) }
    func hide() { hidden += 1 }
}

@MainActor
private final class Rig {
    let scheduler = ManualCursorScheduler()
    let lifecycle: OverlayWindowLifecycle
    let center = NotificationCenter()
    var displays = [
        CursorDisplay(frame: CGRect(x: 0, y: 0, width: 1440, height: 900)),
        CursorDisplay(frame: CGRect(x: 1440, y: 0, width: 1920, height: 1080)),
    ]
    var created: [FakeEntry] = []
    var panels: [FakePanel] = []
    private(set) var manager: OverlayWindowManager!

    init() {
        lifecycle = OverlayWindowLifecycle(scheduler: scheduler)
        manager = OverlayWindowManager(
            lifecycle: lifecycle, displays: { [unowned self] in self.displays },
            makeEntry: { [unowned self] display, first in
                let entry = FakeEntry(display: display, isFirstAppearance: first)
                self.created.append(entry)
                return entry
            },
            makeDetachedPanel: { [unowned self] in
                let panel = FakePanel()
                self.panels.append(panel)
                return panel
            }, notificationCenter: center)
    }
}

@Suite @MainActor struct OverlayWindowManagerTests {
    @Test func oneWindowPerDisplayAndOnlyTheFirstShowIsFirstAppearance() {
        let scope = LayerTestScope()
        defer { scope.end() }
        let rig = Rig()
        rig.lifecycle.show()
        #expect(rig.manager.entries.count == 2)
        #expect(rig.created.map(\.isFirstAppearance) == [true, true])
        #expect(rig.created.allSatisfy { $0.orderedFront == 1 })
        rig.lifecycle.show()
        #expect(rig.created.suffix(2).map(\.isFirstAppearance) == [false, false])
        // Creating tears the old ones down first, not as a display rebuild.
        #expect(rig.created.prefix(2).allSatisfy { $0.tornDown == [false] && $0.orderedOut == 1 })
        #expect(rig.manager.entries.count == 2)
    }

    @Test func displayChangeRebuildsWithoutTheManagerTeardownAndClearsAfter15Seconds() {
        let scope = LayerTestScope()
        defer { scope.end() }
        let rig = Rig()
        rig.lifecycle.show()
        var logs: [String] = []
        rig.manager.onLog = { logs.append($0) }
        rig.manager.startObservingScreenChanges()
        rig.displays = [CursorDisplay(frame: CGRect(x: 0, y: 0, width: 2560, height: 1440))]
        rig.center.post(name: NSApplication.didChangeScreenParametersNotification, object: nil)
        #expect(rig.lifecycle.isRebuildingOverlayForDisplayChange)
        #expect(rig.created.prefix(2).allSatisfy { $0.tornDown == [true] })
        #expect(rig.manager.entries.count == 1)
        #expect(rig.created.last?.display.frame.width == 2560)
        #expect(rig.created.last?.isFirstAppearance == false)
        #expect(logs == ["display_rebuild"])
        rig.scheduler.advance(by: 1.49)
        #expect(rig.lifecycle.isRebuildingOverlayForDisplayChange)
        rig.scheduler.advance(by: 0.02)
        #expect(!rig.lifecycle.isRebuildingOverlayForDisplayChange)
        rig.manager.stopObservingScreenChanges()
        rig.center.post(name: NSApplication.didChangeScreenParametersNotification, object: nil)
        #expect(rig.manager.entries.count == 1)
        #expect(rig.created.count == 3)
    }

    @Test func compatibilityModeSuppressesTheRebuild() {
        let scope = LayerTestScope()
        defer { scope.end() }
        let rig = Rig()
        rig.lifecycle.show()
        rig.lifecycle.isCompatibilityModeActive = true
        var logs: [String] = []
        rig.manager.onLog = { logs.append($0) }
        rig.lifecycle.displayParametersChanged()
        #expect(rig.manager.entries.isEmpty)
        #expect(logs == ["overlay_hide:display_rebuild_suppressed"])
        rig.lifecycle.show()
        #expect(rig.manager.entries.isEmpty)
    }

    @Test func hideOrdersOutTearsDownAndHidesThePanel() {
        let scope = LayerTestScope()
        defer { scope.end() }
        let rig = Rig()
        rig.lifecycle.show()
        rig.manager.showDetachedPanel(around: CGRect(x: 0, y: 0, width: 44, height: 44), onHoverChanged: { _ in }, onClicked: {})
        rig.lifecycle.hide()
        #expect(rig.manager.entries.isEmpty)
        #expect(rig.created.allSatisfy { $0.orderedOut == 1 && $0.tornDown == [false] })
        #expect(rig.panels[0].hidden == 1)
        #expect(rig.panels[0].onClick == nil)
    }

    @Test func fadeClearsEntriesAtOnceAndFinishesInTheCompletion() {
        let scope = LayerTestScope()
        defer { scope.end() }
        let rig = Rig()
        rig.lifecycle.show()
        rig.lifecycle.fadeOut(duration: 0.3)
        #expect(rig.manager.entries.isEmpty)
        #expect(rig.created.allSatisfy { $0.fades == [0.3] && $0.orderedOut == 0 })
        rig.created.forEach { $0.fadeCompletion?() }
        #expect(rig.created.allSatisfy { $0.orderedOut == 1 && $0.tornDown == [false] })
    }

    @Test func windowPickerYieldOrdersOutAndBack() {
        let scope = LayerTestScope()
        defer { scope.end() }
        let rig = Rig()
        rig.lifecycle.show()
        rig.lifecycle.setYieldingToWindowPicker(true)
        #expect(rig.created.allSatisfy { $0.orderedOut == 1 })
        rig.lifecycle.refresh()
        // Windows made while yielding are not ordered front.
        #expect(rig.created.suffix(2).allSatisfy { $0.orderedFront == 0 })
        rig.lifecycle.setYieldingToWindowPicker(false)
        #expect(rig.created.suffix(2).allSatisfy { $0.orderedFront == 1 })
    }

    @Test func detachedPanelIsLazySixtySquareAndForwardsEvents() {
        let scope = LayerTestScope()
        defer { scope.end() }
        let rig = Rig()
        var hovers: [Bool] = []
        var clicks = 0
        let rect = CGRect(x: 100, y: 200, width: 44, height: 44)
        rig.manager.showDetachedPanel(around: rect, onHoverChanged: { hovers.append($0) }, onClicked: { clicks += 1 })
        rig.manager.showDetachedPanel(around: rect, onHoverChanged: { hovers.append($0) }, onClicked: { clicks += 1 })
        #expect(rig.panels.count == 1)
        #expect(rig.panels[0].frames.last == CGRect(x: 92, y: 192, width: 60, height: 60))
        rig.panels[0].onHover?(true)
        rig.panels[0].onClick?()
        #expect(hovers == [true])
        #expect(clicks == 1)
        rig.manager.hideDetachedPanel()
        #expect(rig.panels[0].onHover == nil)
        #expect(rig.panels[0].hidden == 1)
    }
}

/// The real panels cannot be created here without opening a window, so these test what they are built from.
@Suite @MainActor struct WindowConfigurationTests {
    @Test func overlayPanelValuesMapToTheAppKitOptionsOfTheContract() {
        let scope = LayerTestScope()
        defer { scope.end() }
        #expect(
            NSWindow.StyleMask(rawValue: OverlayWindowConfiguration.styleMaskRawValue) == [.borderless, .nonactivatingPanel])
        #expect(
            NSWindow.CollectionBehavior(rawValue: OverlayWindowConfiguration.collectionBehaviorRawValue)
                == [.canJoinAllSpaces, .transient, .fullScreenAuxiliary])
        #expect(NSWindow.BackingStoreType(rawValue: OverlayWindowConfiguration.backingStoreRawValue) == .buffered)
        #expect(OverlayWindowConfiguration.level == Int(CGWindowLevelForKey(.screenSaverWindow)))
        #expect(OverlayWindowConfiguration.ignoresMouseEvents)
        #expect(!OverlayWindowConfiguration.isOpaque)
        #expect(OverlayWindowConfiguration.isFloatingPanel)
        #expect(!OverlayWindowConfiguration.hasShadow)
        #expect(!OverlayWindowConfiguration.hidesOnDeactivate)
        #expect(!OverlayWindowConfiguration.canBecomeKey)
        #expect(!OverlayWindowConfiguration.canBecomeMain)
    }

    @Test func clickPanelValues() {
        let scope = LayerTestScope()
        defer { scope.end() }
        #expect(DetachedCursorClickPanelConfiguration.side == 60)
        #expect(!DetachedCursorClickPanelConfiguration.ignoresMouseEvents)
        #expect(
            NSTrackingArea.Options(rawValue: DetachedCursorClickPanelConfiguration.trackingAreaOptionsRawValue)
                == [.mouseEnteredAndExited, .activeAlways, .inVisibleRect])
    }

    @Test func catcherForwardsItsEvents() throws {
        let scope = LayerTestScope()
        defer { scope.end() }
        let catcher = DetachedCursorClickCatcherView(frame: NSRect(x: 0, y: 0, width: 60, height: 60))
        var hovers: [Bool] = []
        var clicks = 0
        catcher.onHoverChanged = { hovers.append($0) }
        catcher.onClicked = { clicks += 1 }
        let event = try #require(
            NSEvent.mouseEvent(
                with: .leftMouseDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                eventNumber: 0, clickCount: 1, pressure: 1))
        catcher.mouseEntered(with: event)
        catcher.mouseExited(with: event)
        catcher.mouseDown(with: event)
        #expect(hovers == [true, false])
        #expect(clicks == 1)
        catcher.updateTrackingAreas()
        #expect(catcher.trackingAreas.count == 1)
        #expect(catcher.trackingAreas[0].options == [.mouseEnteredAndExited, .activeAlways, .inVisibleRect])
        catcher.updateTrackingAreas()
        #expect(catcher.trackingAreas.count == 1)
    }

    @Test func displayFromValuesKeepsItsFrames() {
        let scope = LayerTestScope()
        defer { scope.end() }
        let display = CursorDisplay(frame: CGRect(x: 0, y: 0, width: 100, height: 100))
        #expect(DetachedCursorClickPanelConfiguration.frame(around: display.frame) == CGRect(x: 20, y: 20, width: 60, height: 60))
    }
}
