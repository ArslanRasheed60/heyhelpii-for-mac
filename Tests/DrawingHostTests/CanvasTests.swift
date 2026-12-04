import AppKit
@testable import DrawingPacing
import DrawingPen
import QuartzCore
import Testing
@testable import DrawingHost

@MainActor @Suite struct CanvasLifecycleTests {
    @Test func beginOpensOnePanelWithFallbackBacking() {
        let rig = Rig()
        #expect(rig.canvas.beginStream(rig.capture))
        #expect(rig.engine.lastScale == 2.0)
        #expect(rig.panel.isVisible)
        #expect(rig.canvas.defersScreenChangesUntilFirstLine)
        #expect(rig.watches.count == 1)
        #expect(rig.watches[0].frame == rig.capture.displayFrame)
        #expect(rig.engine.stageLayer.position == .zero)
        rig.engine.stageHeight = 800
        rig.canvas.beginStream(rig.capture)
        #expect(rig.engine.stageLayer.position == CGPoint(x: 0, y: 100))
        #expect(rig.panel.destroys == 0)
    }
    @Test func hiddenPanelIsDestroyedOnReopen() {
        let rig = Rig()
        rig.canvas.beginStream(rig.capture)
        rig.panel.orderOut()
        rig.canvas.beginStream(rig.capture)
        #expect(rig.panel.destroys == 1)
    }
    @Test func loadFailureDrawsNothing() {
        let rig = Rig()
        let canvas = DrawingCanvas(services: .init(makeEngine: { nil }, panel: rig.panel, scheduler: rig.scheduler, makeStaleWatch: { _, _ in nil }, log: { rig.logs.append($0) }))
        #expect(!canvas.beginStream(rig.capture))
        #expect(rig.logs == ["drawing engine did not load: nothing will be drawn"])
    }
    @Test func feedSanitizesAndTracksState() {
        let rig = Rig()
        rig.engine.nextAnalysis = { _, _ in analysis(lines: ["a"], marks: 2, picture: true, pointing: [0]) }
        rig.canvas.beginStream(rig.capture)
        // A citation between statements goes; one inside a literal stays for the engine.
        _ = rig.canvas.feed(code: "Sure!\n[y](https://c.d)\nsay('[x](https://a.b)');", done: false)
        #expect(rig.engine.fed.last?.code == "say('[x](https://a.b)');")
        #expect(rig.canvas.latestAnswerPointsAtScreen)
        #expect(rig.canvas.liveDrawing?.markCount == 2)
        #expect(rig.canvas.liveDrawing?.drawsPicture == true)
    }
    @Test func lineClearsDeferAndStaleBlocksIt() {
        let rig = Rig()
        rig.open(picture: false)
        rig.canvas.line(0)
        #expect(!rig.canvas.defersScreenChangesUntilFirstLine)
        #expect(rig.engine.calls.contains("line0"))
        rig.canvas.handleStale(.windowMoved)
        rig.engine.calls = []
        rig.canvas.line(1)
        #expect(rig.engine.calls.isEmpty)
        #expect(rig.logs.last == "line 1 not drawn: the screen moved on beneath the drawing")
    }
    @Test func lineLengthOnlyWhenPositive() {
        let rig = Rig()
        rig.open()
        rig.engine.calls = []
        rig.canvas.lineLength(0, seconds: 0)
        rig.canvas.lineLength(0, seconds: 2)
        #expect(rig.engine.calls == ["length0=2.00"])
    }
    @Test func fadedClearUsesExactTimes() {
        let rig = Rig()
        rig.open()
        var left = 0
        rig.canvas.onDrawingDidLeaveScreen = { left += 1 }
        rig.engine.calls = []
        rig.canvas.clear(fade: true)
        #expect(left == 1)
        #expect(rig.engine.calls == ["fade0.45"])
        #expect(rig.scheduler.entries.last?.delay == 0.48)
        #expect(rig.panel.isVisible)
        rig.scheduler.runAll()
        #expect(rig.engine.calls == ["fade0.45", "clear"])
        #expect(!rig.panel.isVisible)
        #expect(rig.canvas.liveDrawing == nil)
    }
    @Test func hardClearHasNoFade() {
        let rig = Rig()
        rig.open()
        rig.engine.calls = []
        rig.canvas.clear(fade: false)
        #expect(rig.scheduler.entries.last?.delay == 0)
        #expect(!rig.engine.calls.contains { $0.hasPrefix("fade") })
    }
    @Test func hiddenPanelClearsEngineOnly() {
        let rig = Rig()
        rig.open()
        rig.panel.orderOut()
        rig.engine.calls = []
        rig.canvas.clear(fade: true)
        #expect(rig.engine.calls == ["clear"])
        #expect(rig.scheduler.entries.isEmpty)
    }
    @Test func reopeningCancelsAPendingClear() {
        let rig = Rig()
        rig.open()
        rig.canvas.clear(fade: true)
        rig.canvas.beginStream(rig.capture)
        rig.engine.calls = []
        rig.scheduler.runAll()
        #expect(!rig.engine.calls.contains("clear"))
    }
    @Test func bargeInKeepsEscapeFadesOthersRemove() {
        let rig = Rig()
        rig.open()
        rig.canvas.apply(.forInterrupt("ptt_start"))
        #expect(rig.canvas.liveDrawing != nil)
        rig.engine.calls = []
        rig.canvas.escape()
        #expect(rig.engine.calls.starts(with: ["pageClear", "fade0.45"]))
        #expect(rig.canvas.liveDrawing == nil)
    }
    @Test func nothingClearsAFinishedDrawingOnATimer() {
        let rig = Rig()
        rig.open()
        rig.canvas.finish()
        #expect(rig.scheduler.entries.isEmpty)
        #expect(rig.canvas.isDrawingOnScreen)
    }
    @Test func narrationIDGuardsEnd() {
        let rig = Rig()
        let first = rig.canvas.beginNarration()
        let second = rig.canvas.beginNarration()
        rig.canvas.endNarration(id: first)
        #expect(rig.canvas.isStreamingNarration)
        rig.canvas.endNarration(id: second)
        #expect(!rig.canvas.isStreamingNarration)
    }
    @Test func cancelStreamKeepsInk() {
        let rig = Rig()
        rig.open()
        _ = rig.canvas.beginNarration()
        rig.engine.calls = []
        rig.canvas.cancelStream()
        #expect(rig.engine.calls.isEmpty)
        #expect(rig.canvas.liveDrawing != nil)
        #expect(!rig.canvas.isStreamingNarration)
    }
    @Test func tourLevelTogglesOnPanel() {
        let rig = Rig()
        rig.canvas.setTourLevel(true)
        #expect(rig.panel.levelIsTour)
    }
}

@MainActor @Suite struct CanvasStaleTests {
    @Test func toldStaysAndRearms() {
        let rig = Rig()
        rig.open(picture: true)
        _ = rig.canvas.beginNarration()
        rig.watches[0].fire(.appSwitch)
        #expect(rig.canvas.liveDrawing != nil)
        #expect(rig.watches.count == 2)
        #expect(rig.watches[0].watch.stopped)
    }
    @Test func finishedPictureScrollDropsPointingThenNotesOnly() {
        let rig = Rig()
        rig.open(picture: true)
        rig.canvas.line(0)
        rig.watches[0].fire(.scroll)
        #expect(rig.engine.calls.contains("dropPointing"))
        #expect(rig.canvas.liveDrawing?.isNotesOnly == true)
        #expect(rig.watches.count == 2)
        rig.engine.calls = []
        rig.watches[1].fire(.windowMoved)
        #expect(!rig.engine.calls.contains("dropPointing"))
        #expect(rig.canvas.liveDrawing != nil)
        #expect(rig.watches.count == 3)
        rig.watches[2].fire(.click)
        #expect(rig.canvas.liveDrawing == nil)
        #expect(rig.canvas.isStale)
        #expect(rig.canvas.staleReason == .click)
    }
    @Test func nothingLeftAfterDropClears() {
        let rig = Rig()
        rig.open(picture: true)
        rig.canvas.line(0)
        rig.engine.dropResult = DropPointingResult(dropped: 3, left: 0)
        rig.watches[0].fire(.scroll)
        #expect(rig.canvas.liveDrawing == nil)
        #expect(rig.canvas.isStale)
    }
    @Test func finishedNoPictureClearsAtOnceWithoutFade() {
        let rig = Rig()
        rig.open(picture: false)
        rig.canvas.line(0)
        rig.engine.calls = []
        rig.watches[0].fire(.windowClosed)
        #expect(rig.canvas.liveDrawing == nil)
        #expect(rig.scheduler.entries.last?.delay == 0)
        #expect(rig.logs.contains("the screen moved on beneath the drawing (window closed): clearing it"))
    }
    @Test func beforeFirstLineIsTold() {
        let rig = Rig()
        rig.open(picture: false)
        rig.watches[0].fire(.click)
        #expect(rig.canvas.liveDrawing != nil)
    }
}

@MainActor @Suite struct ButtonGateTests {
    @Test func readyBeforeOrAfterRegistration() {
        let rig = Rig()
        rig.canvas.beginStream(rig.capture)
        var shown: [Int] = []
        rig.engine.onButtonReady?(0, 1)
        rig.canvas.registerWaitingButton(mark: 1) { shown.append(1) }
        #expect(shown == [1])
        rig.canvas.registerWaitingButton(mark: 2) { shown.append(2) }
        #expect(shown == [1])
        rig.engine.onButtonReady?(0.01, 2)
        #expect(shown == [1, 2])
    }
    @Test func delayedShowChecksGeneration() {
        let rig = Rig()
        rig.open()
        var shown = 0
        rig.canvas.registerWaitingButton(mark: 1) { shown += 1 }
        rig.engine.onButtonReady?(0.5, 1)
        #expect(rig.scheduler.entries.last?.delay == 0.5)
        let before = rig.canvas.actionButtonGeneration
        rig.canvas.clear(fade: false)
        #expect(rig.canvas.actionButtonGeneration == before + 1)
        rig.scheduler.runAll()
        #expect(shown == 0)
    }
}

@MainActor @Suite struct ContinuationTests {
    func result(first: Int = 2) -> ContinuationResult {
        ContinuationResult(firstLine: first, marks: 3, code: "x;\n__turn(2, 3);", keep: 3, turn: 2, start: 3, releasedIndices: [0, 1, 2])
    }
    @Test func canContinueNeedsSameFrameAndSize() {
        let rig = Rig()
        #expect(!rig.canvas.canContinue(with: rig.capture))
        rig.open()
        #expect(rig.canvas.canContinue(with: rig.capture))
        var moved = rig.capture
        moved.displayFrame.origin.x = 5
        #expect(!rig.canvas.canContinue(with: moved))
        var sized = rig.capture
        sized.screenshotWidthInPixels = 100
        #expect(!rig.canvas.canContinue(with: sized))
    }
    @Test func continueResetsNotesOnly() {
        let rig = Rig()
        rig.open(picture: true)
        rig.canvas.line(0)
        rig.watches[0].fire(.scroll)
        #expect(rig.canvas.liveDrawing?.isNotesOnly == true)
        rig.engine.continuation = result()
        #expect(rig.canvas.continueTurn(capture: rig.capture)?.firstLine == 2)
        #expect(rig.canvas.liveDrawing?.isNotesOnly == false)
    }
    @Test func failureLogsAndStartsFresh() {
        let rig = Rig()
        rig.open()
        #expect(rig.canvas.continueTurn(capture: rig.capture) == nil)
        #expect(rig.logs.last == "continueStream failed: next drawing begins from scratch")
    }
}

@MainActor final class FakeSystem: StaleWatchSystem {
    final class Poll: StaleTimer { func invalidate() { invalidated = true }; var invalidated = false }
    var frontmostPID: Int32? = 7
    var ownBundleID: String? = "own.bundle"
    var isTakeOverActive = false
    var lastScreenshotShortcut: Double?
    var now = 100.0
    var firstScreenHeight: CGFloat = 1000
    var appActivated: ((Int32, String?, String?) -> Void)?
    var spaceChanged: (() -> Void)?
    var input: ((StaleInputEvent) -> Void)?
    var tick: (() -> Void)?
    let poll = Poll()
    var interval = 0.0
    var windows: [WatchedWindowInfo] = []
    var captureUp = false
    func install(appActivated: @escaping @MainActor (Int32, String?, String?) -> Void, spaceChanged: @escaping @MainActor () -> Void, input: @escaping @MainActor (StaleInputEvent) -> Void) -> AnyObject {
        self.appActivated = { a, b, c in MainActor.assumeIsolated { appActivated(a, b, c) } }
        self.spaceChanged = { MainActor.assumeIsolated { spaceChanged() } }
        self.input = { e in MainActor.assumeIsolated { input(e) } }
        return NSObject()
    }
    func schedulePoll(every interval: Double, _ tick: @escaping @MainActor () -> Void) -> any StaleTimer {
        self.interval = interval
        self.tick = { MainActor.assumeIsolated { tick() } }
        return poll
    }
    func windowList() async -> [WatchedWindowInfo] { windows }
    func isCaptureUIUp(at location: CGPoint) async -> Bool { captureUp }
}

@MainActor @Suite struct StaleWatchTests {
    let frame = CGRect(x: 0, y: 0, width: 1000, height: 1000)
    func settle() async { for _ in 0..<10 { await Task.yield() } }

    func make(_ system: FakeSystem) -> (DrawingStaleWatch, () -> [StaleReason]) {
        var fired: [StaleReason] = []
        let watch = DrawingStaleWatch(displayFrame: frame, system: system) { fired.append($0) }
        return (watch, { fired })
    }

    @Test func pollIsHalfASecondAndOneShot() {
        let system = FakeSystem()
        let (watch, fired) = make(system)
        #expect(system.interval == 0.5)
        system.spaceChanged?()
        system.spaceChanged?()
        #expect(fired() == [.spaceChange])
        #expect(watch.hasFired)
        #expect(system.poll.invalidated)
    }
    @Test func appActivationExemptions() {
        let system = FakeSystem()
        let (watch, fired) = make(system)
        defer { withExtendedLifetime(watch) {} }
        system.appActivated?(9, "own.bundle", "Helpii")
        system.appActivated?(9, "com.apple.screencaptureui", nil)
        system.appActivated?(9, nil, "Screenshot")
        system.appActivated?(7, "com.other", "Same pid")
        #expect(fired().isEmpty)
        system.appActivated?(9, "com.other", "Other")
        #expect(fired() == [.appSwitch])
    }
    @Test func scrollAccumulatesToTwentyFourInsideDisplayOnly() {
        let system = FakeSystem()
        let (watch, fired) = make(system)
        defer { withExtendedLifetime(watch) {} }
        let inside = CGPoint(x: 5, y: 5)
        system.input?(StaleInputEvent(kind: .scroll(dx: 0, dy: 23, isPrecise: true), location: CGPoint(x: 5000, y: 5)))
        system.input?(StaleInputEvent(kind: .scroll(dx: 0, dy: 23, isPrecise: true), location: inside))
        #expect(fired().isEmpty)
        system.input?(StaleInputEvent(kind: .scroll(dx: 0, dy: 40, isPrecise: true), location: inside, sourceUserData: StaleWindowRules.ownEventTag))
        #expect(fired().isEmpty)
        system.input?(StaleInputEvent(kind: .scroll(dx: 0, dy: 1, isPrecise: true), location: inside))
        #expect(fired() == [.scroll])
    }
    @Test func coarseScrollMultiplies() {
        let system = FakeSystem()
        let (watch, fired) = make(system)
        defer { withExtendedLifetime(watch) {} }
        system.input?(StaleInputEvent(kind: .scroll(dx: 1, dy: 1, isPrecise: false), location: CGPoint(x: 5, y: 5)))
        #expect(fired() == [.scroll])
    }
    @Test func takeOverSilences() {
        let system = FakeSystem()
        system.isTakeOverActive = true
        let (watch, fired) = make(system)
        system.spaceChanged?()
        #expect(fired().isEmpty)
        #expect(!watch.hasFired)
    }
    @Test func clickRules() async {
        let system = FakeSystem()
        let (watch, fired) = make(system)
        defer { withExtendedLifetime(watch) {} }
        let click = StaleInputEvent(kind: .click, location: CGPoint(x: 5, y: 5))
        system.lastScreenshotShortcut = 98.5
        system.input?(click)
        await settle()
        #expect(fired().isEmpty)
        system.lastScreenshotShortcut = 98
        system.captureUp = true
        system.input?(click)
        await settle()
        #expect(fired().isEmpty)
        system.captureUp = false
        system.input?(click)
        await settle()
        #expect(fired() == [.click])
    }
    @Test func pollFindsWatchedWindowMoved() async {
        let system = FakeSystem()
        let window = WatchedWindowInfo(number: 1, ownerPID: 7, layer: 0, bounds: CGRect(x: 0, y: 0, width: 500, height: 500))
        system.windows = [window]
        let (watch, fired) = make(system)
        await watch.resolveWatchedWindow()
        system.tick?()
        await settle()
        #expect(fired().isEmpty)
        var moved = window
        moved.bounds.origin.x = 50
        system.windows = [moved]
        system.tick?()
        await settle()
        #expect(fired() == [.windowMoved])
    }
}

final class ManualWake: ClockWakeScheduling {
    final class Token: ClockWakeToken {
        var cancelled = false
        func cancel() { cancelled = true }
    }
    var delays: [Double] = []
    var pending: (() -> Void)?
    var token: Token?
    func wake(after delay: Double, _ fire: @escaping @MainActor () -> Void) -> any ClockWakeToken {
        delays.append(delay)
        let token = Token()
        self.token = token
        pending = { MainActor.assumeIsolated { fire() } }
        return token
    }
    func fire() { if token?.cancelled == false { pending?() } }
}

final class TimeBox: @unchecked Sendable { var value = 0.0 }

@MainActor @Suite struct ClockTests {
    @Test func drainsInOrderWithLookahead() {
        let wake = ManualWake()
        let time = TimeBox()
        let clock = HostClock(time: { time.value }, scheduler: wake)
        var ran: [String] = []
        clock.schedule(at: 2) { ran.append("b") }
        clock.schedule(at: 1) { ran.append("a") }
        clock.schedule(at: 1.0004) { ran.append("near") }
        let last = clock.schedule(at: 5) { ran.append("cancelled") }
        clock.cancel(last)
        #expect(wake.delays.last == 1)
        time.value = 1
        wake.fire()
        #expect(ran == ["a", "near"])
        #expect(wake.delays.last == 1)
        time.value = 3
        wake.fire()
        #expect(ran == ["a", "near", "b"])
        #expect(clock.pendingEventCount == 0)
        #expect(!clock.isPaused)
    }
}

@MainActor @Suite struct PanelAndCaptionTests {
    @Test func panelMatchesContractWithoutBeingShown() throws {
        let stage = CALayer(), pen = CALayer(), caption = CALayer()
        let holder = DrawingCanvasPanel(layersBottomToTop: { [stage, pen, caption] })
        var registered = false
        let panel = DrawingCanvasPanel(layersBottomToTop: { [stage, pen, caption] }, registerCaptureExcluded: { _ in registered = true })
        _ = holder
        let frame = CGRect(x: 0, y: 0, width: 300, height: 200)
        panel.ensure(frame: frame)
        let window = try #require(panel.nsWindow)
        #expect(!window.isVisible)
        #expect(registered)
        #expect(window.level.rawValue == 999)
        #expect(window.collectionBehavior.rawValue == 1 | 0x10 | 0x40 | 0x100)
        #expect(window.styleMask.rawValue == 0x80)
        #expect(window.ignoresMouseEvents)
        #expect(!window.isOpaque)
        #expect(!window.hasShadow)
        #expect(!window.hidesOnDeactivate)
        #expect(window.sharingType == .readOnly)
        #expect(panel.root?.sublayers == [stage, pen, caption])
        panel.setTourLevel(true)
        #expect(window.level.rawValue == 25)
        panel.setTourLevel(false)
        let moved = CGRect(x: 10, y: 10, width: 400, height: 300)
        panel.ensure(frame: moved)
        #expect(panel.frame == moved)
        #expect(panel.root?.frame.size == moved.size)
        panel.destroy()
        #expect(!panel.exists)
    }
    @Test func captionBuildsPlateAndWordMasks() {
        let caption = LiveCaptionLayer(time: { 100 })
        caption.show(text: "  one two three  ", panelSize: CGSize(width: 1000, height: 600), backing: 2, reveal: 0.1, hold: 0)
        #expect(caption.isShowing)
        #expect(caption.layer.position == CGPoint(x: 500, y: 48))
        #expect(caption.plate.cornerRadius == min(18, caption.plate.bounds.height / 2))
        #expect(caption.plate.bounds.width <= 700)
        let bright = caption.currentWords?.sublayers?.last
        #expect(caption.currentWords?.sublayers?.first?.opacity == 0.34)
        #expect(bright?.mask?.sublayers?.count == 3)
        caption.hide()
        #expect(!caption.isShowing)
        #expect(caption.plate.opacity == 0)
    }
    @Test func emptyCaptionIsIgnored() {
        let caption = LiveCaptionLayer()
        caption.show(text: "   ", panelSize: CGSize(width: 100, height: 100), backing: 2, reveal: 1, hold: 1)
        caption.show(text: "x", panelSize: .zero, backing: 2, reveal: 1, hold: 1)
        #expect(!caption.isShowing)
    }
}
