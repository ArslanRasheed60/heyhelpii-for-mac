import Foundation
import CoreGraphics
import Testing
@testable import SystemContext

@Suite struct CaptureUIStateTests {
    let display = CGRect(x: 0, y: 0, width: 1000, height: 1000)
    func w(_ layer: Int, _ rect: CGRect) -> CaptureUIWindowDescription { .init(ownerName: "screencapture", layer: layer, bounds: rect) }

    @Test func coverageThreshold() {
        let exact = w(5, CGRect(x: 0, y: 0, width: 1000, height: 900))
        #expect(CaptureUIAnalyzer.state(windows: [exact], displays: [display]) == .init(isCaptureUIOnScreen: true, isWindowSelectionActive: false))
        let under = w(5, CGRect(x: 0, y: 0, width: 1000, height: 899))
        #expect(CaptureUIAnalyzer.state(windows: [under], displays: [display]) == .init(), "capture windows without coverage read false, false")
    }

    @Test func selectionActiveWhenAnyWindowIsNotTopCovering() {
        let top = w(5, display)
        #expect(CaptureUIAnalyzer.state(windows: [top, w(5, display)], displays: [display]).isWindowSelectionActive == false)
        let extra = w(3, CGRect(x: 0, y: 0, width: 10, height: 10))
        #expect(CaptureUIAnalyzer.state(windows: [top, extra], displays: [display]) == .init(isCaptureUIOnScreen: true, isWindowSelectionActive: true))
        let lowerCovering = w(3, display)
        #expect(CaptureUIAnalyzer.state(windows: [top, lowerCovering], displays: [display]).isWindowSelectionActive)
        let sameLayerSmall = w(5, CGRect(x: 0, y: 0, width: 10, height: 10))
        #expect(CaptureUIAnalyzer.state(windows: [top, sameLayerSmall], displays: [display]).isWindowSelectionActive)
    }

    @Test func zeroAreaDisplayIgnored() {
        #expect(CaptureUIAnalyzer.state(windows: [w(5, display)], displays: [.zero]) == .init())
    }

    @Test func ownerFilterIsExactScreencapture() {
        let list = [WindowListEntry(ownerName: "ScreenCapture", bounds: display),
                    WindowListEntry(ownerName: "screencaptureui", bounds: display),
                    WindowListEntry(ownerName: "screencapture")]
        #expect(CaptureUIAnalyzer.captureWindows(in: list) == [.init(ownerName: "ScreenCapture", layer: 0, bounds: display)])
    }

    @Test func readEdges() {
        #expect(CaptureUIAnalyzer.read(windows: nil, displays: [display]) == .init())
        #expect(CaptureUIAnalyzer.read(windows: [], displays: [display]) == .init())
        let list = [WindowListEntry(layer: 25, ownerName: "screencapture", bounds: CGRect(x: 1.9, y: 2, width: 3, height: 4))]
        #expect(CaptureUIAnalyzer.read(windows: list, displays: nil) == .init())
        let reading = CaptureUIAnalyzer.read(windows: list, displays: [display])
        #expect(reading.layout == "25:1,2 3x4 / displays 0,0 1000x1000")
    }
}

@MainActor
@Suite struct YieldSetTests {
    @Test func postsOnlyOnChangeAndConsumersDiffer() {
        let center = NotificationCenter()
        var posts = 0
        let token = center.addObserver(forName: .helpiiSystemWindowPickerYieldDidChange, object: nil, queue: nil) { _ in posts += 1 }
        defer { center.removeObserver(token) }
        let y = SystemWindowPickerYield(center: center)
        y.set(false, reason: .missionControl)
        #expect(posts == 0)
        y.set(true, reason: .missionControl)
        y.set(true, reason: .missionControl)
        #expect(posts == 1)
        #expect(y.isAny && !y.isWindowPicker)
        #expect(!y.shouldStepAside(.notchPanels), "Mission Control alone does nothing to the notch")
        #expect(y.shouldStepAside(.overlayWindows) && y.shouldStepAside(.edgeShelf) && y.shouldStepAside(.launchFlights) && y.shouldStepAside(.takeoverOverlay))
        y.set(true, reason: .windowPicker)
        #expect(y.shouldStepAside(.notchPanels))
        y.set(false, reason: .missionControl)
        #expect(y.isAny)
    }
}

final class ScriptedCaptureUI: CaptureUIReading, @unchecked Sendable {
    var script: [CaptureUISnapshot]
    private(set) var reads = 0
    init(_ script: [CaptureUISnapshot]) { self.script = script }
    func read() async -> CaptureUISnapshot {
        defer { reads += 1 }
        return reads < script.count ? script[reads] : (script.last ?? .init())
    }
}

@MainActor
@Suite struct WindowPickerMonitorTests {
    let on = CaptureUISnapshot(state: .init(isCaptureUIOnScreen: true, isWindowSelectionActive: false), layout: "crosshair")
    let pick = CaptureUISnapshot(state: .init(isCaptureUIOnScreen: true, isWindowSelectionActive: true), layout: "pick")

    @Test func neverSeenEndsAfterThreeSeconds() async {
        let clock = ManualClock(auto: true)
        let y = SystemWindowPickerYield(center: NotificationCenter())
        var summary: WindowPickerWatchSummary?
        let monitor = WindowPickerMonitor(reader: ScriptedCaptureUI([.init()]), yield: y, clock: clock) { summary = $0 }
        let start = clock.now()
        monitor.start()
        await monitor.watchTask?.value
        #expect(abs(clock.now().timeIntervalSince(start) - 3.0) < 0.11)
        #expect(clock.sleeps.allSatisfy { $0 == 0.1 })
        #expect(summary == .init(sawCaptureUI: false, steppedAside: false, captureUILayout: ""))
        #expect(monitor.watchTask == nil)
    }

    @Test func yieldsThenEndsPointThreeAfterLastSeen() async {
        let clock = ManualClock(auto: true)
        let center = NotificationCenter()
        let y = SystemWindowPickerYield(center: center)
        var summary: WindowPickerWatchSummary?
        var sawOn = false
        let token = center.addObserver(forName: .helpiiSystemWindowPickerYieldDidChange, object: nil, queue: nil) { _ in
            MainActor.assumeIsolated { if y.isWindowPicker { sawOn = true } }
        }
        defer { center.removeObserver(token) }
        let reader = ScriptedCaptureUI([on, pick, pick, .init()])
        let monitor = WindowPickerMonitor(reader: reader, yield: y, clock: clock) { summary = $0 }
        monitor.start()
        await monitor.watchTask?.value
        #expect(sawOn)
        #expect(!y.isWindowPicker, "off at finish")
        #expect(summary == .init(sawCaptureUI: true, steppedAside: true, captureUILayout: "pick"))
        // Last seen at read 3 (0.2 s). Finished at the first read with now - lastSeen >= 0.3.
        #expect(reader.reads == 6)
    }

    @Test func layoutKeptOnlyBeforeStepOrWhileSelecting() async {
        let clock = ManualClock(auto: true)
        var summary: WindowPickerWatchSummary?
        let reader = ScriptedCaptureUI([pick, on, .init()])
        let monitor = WindowPickerMonitor(reader: reader, yield: SystemWindowPickerYield(center: NotificationCenter()), clock: clock) { summary = $0 }
        monitor.start()
        await monitor.watchTask?.value
        #expect(summary?.captureUILayout == "pick")
    }

    @Test func layoutPrefix400AndCap() async {
        let clock = ManualClock(auto: true)
        var summary: WindowPickerWatchSummary?
        let long = CaptureUISnapshot(state: .init(isCaptureUIOnScreen: true), layout: String(repeating: "x", count: 500))
        let monitor = WindowPickerMonitor(reader: ScriptedCaptureUI([long]), yield: SystemWindowPickerYield(center: NotificationCenter()), clock: clock) { summary = $0 }
        let start = clock.now()
        monitor.start()
        await monitor.watchTask?.value
        #expect(summary?.captureUILayout.count == 400)
        #expect(clock.now().timeIntervalSince(start) >= 600 && clock.now().timeIntervalSince(start) < 600.2)
    }
}

final class ScriptedDock: MissionControlProbing, @unchecked Sendable {
    var script: [[DockChildIdentifierRead]?]
    private var index = 0
    init(_ script: [[DockChildIdentifierRead]?]) { self.script = script }
    func dockChildren() async -> [DockChildIdentifierRead]? {
        defer { index += 1 }
        return index < script.count ? script[index] : script.last ?? nil
    }
}

@MainActor
@Suite struct MissionControlTests {
    @Test func classifier() {
        #expect(MissionControlClassifier.classify(nil) == .unknown)
        #expect(MissionControlClassifier.classify([.identifier("mc"), .failure]) == .open)
        #expect(MissionControlClassifier.classify([.identifier("spaces"), .failure]) == .unknown)
        #expect(MissionControlClassifier.classify([.identifier("MC"), .ignored]) == .closed, "exact match")
        #expect(MissionControlClassifier.classify([]) == .closed)
    }

    func run(_ script: [[DockChildIdentifierRead]?]) async -> (TimeInterval, SystemWindowPickerYield, ManualClock) {
        let clock = ManualClock(auto: true)
        let y = SystemWindowPickerYield(center: NotificationCenter())
        let monitor = MissionControlMonitor(probe: ScriptedDock(script), yield: y, clock: clock)
        let start = clock.now()
        monitor.ownWindowLostVisibility()
        monitor.ownWindowLostVisibility() // ignored while running
        await monitor.watchTask?.value
        #expect(monitor.watchTask == nil)
        return (clock.now().timeIntervalSince(start), y, clock)
    }

    @Test func neverOpenEndsAtPointSevenFive() async {
        let (elapsed, y, clock) = await run([[]])
        #expect(elapsed >= 0.75 && elapsed < 0.91)
        #expect(!y.isAny)
        #expect(clock.sleeps.allSatisfy { $0 == 0.15 })
    }

    @Test func openThenClosedEndsPointThreeLater() async {
        let open: [DockChildIdentifierRead] = [.identifier("mc")]
        let (elapsed, y, _) = await run([open, open, [], [], [], []])
        // Closed first seen at 0.30, so finish at the first tick with 0.3 elapsed: 0.60.
        #expect(elapsed >= 0.60 && elapsed < 0.76)
        #expect(!y.isAny)
    }

    @Test func unknownResetsClosedClock() async {
        let open: [DockChildIdentifierRead] = [.identifier("mc")]
        let (elapsed, _, _) = await run([open, [], nil, [], [], []])
        // closed at 0.15, unknown at 0.30 resets, closed again at 0.45, finish one tick after 0.75 at most.
        #expect(elapsed >= 0.75 && elapsed < 0.91)
    }

    @Test func capAtThreeHundred() async {
        let (elapsed, _, _) = await run([[.identifier("mc")]])
        #expect(elapsed >= 300 && elapsed < 300.2)
    }
}
