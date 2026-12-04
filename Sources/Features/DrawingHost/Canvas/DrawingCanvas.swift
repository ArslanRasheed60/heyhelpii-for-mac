import AppKit
import DrawingPacing
import DrawingPen
import DrawingRender
import Foundation

/// A capture a stream opens on. `screenshotWidthInPixels` and `…Height…` are also the program's `W` and `H`.
public struct DrawingCapture: Sendable, Equatable {
    public var displayFrame: CGRect
    public var screenshotWidthInPixels: Int
    public var screenshotHeightInPixels: Int
    public var imageData: Data?

    public init(displayFrame: CGRect, screenshotWidthInPixels: Int, screenshotHeightInPixels: Int, imageData: Data? = nil) {
        self.displayFrame = displayFrame
        self.screenshotWidthInPixels = screenshotWidthInPixels
        self.screenshotHeightInPixels = screenshotHeightInPixels
        self.imageData = imageData
    }
}

public final class LiveDrawing {
    public let displayFrame: CGRect
    public let canvasSize: CGSize
    public var code = ""
    public var spokenLines: [String] = []
    public var markCount = 0
    public var inkedMarkCount = 0
    public var drawsPicture = false
    public var isNotesOnly = false

    init(displayFrame: CGRect, canvasSize: CGSize) {
        self.displayFrame = displayFrame
        self.canvasSize = canvasSize
    }
}

/// The pen, as the canvas sees it. `PenCursorController` conforms below.
@MainActor public protocol CanvasPenControlling: AnyObject {
    func setDisplayFrame(_ frame: CGRect)
    /// "Pen cursor stop" of.
    func stopPen()
}

extension PenCursorController: CanvasPenControlling {
    public func stopPen() { requestHandBack() }
}

/// Host surfaces that die with the drawing: figure handles, action panels, card handles. The panels themselves are built by
/// the app from `DrawingRender`, since their services (open, copy, ask) are the app's.
@MainActor public protocol CanvasSurfaces: AnyObject {
    func tearDownSurfaces()
    /// A new turn: earlier next-question panels leave.
    func cleanUpForNewTurn()
    /// Card handles exist only when not streaming, not replaying, not stale, not faded, with a live drawing and a visible panel.
    func reevaluateCardHandles(allowed: Bool)
}

/// The single canvas: stream lifecycle, screen-change decisions, continuation, button readiness.
@MainActor public final class DrawingCanvas {
    public struct Services {
        public var makeEngine: () -> (any CanvasEngine)?
        public var panel: any CanvasPanelHosting
        public var pen: (any CanvasPenControlling)?
        public var caption: (any CaptionPresenting)?
        public var surfaces: (any CanvasSurfaces)?
        public var scheduler: any RenderScheduler
        public var makeStaleWatch: (CGRect, @escaping @MainActor (StaleReason) -> Void) -> (any StaleWatching)?
        public var backingScale: (CGRect) -> Double?
        public var now: () -> Double
        public var log: (String) -> Void
        /// `noteUserActed`: after a click or scroll, wait, recapture and compare; nil is unknown.
        public var screenChangedSinceCapture: ((DrawingCapture, StaleReason) async -> Bool?)?
        /// Lesson print job on clear.
        public var printLesson: (() -> Void)?

        public init(makeEngine: @escaping () -> (any CanvasEngine)?, panel: any CanvasPanelHosting, pen: (any CanvasPenControlling)? = nil,
                    caption: (any CaptionPresenting)? = nil, surfaces: (any CanvasSurfaces)? = nil,
                    scheduler: any RenderScheduler = RunLoopRenderScheduler(),
                    makeStaleWatch: @escaping (CGRect, @escaping @MainActor (StaleReason) -> Void) -> (any StaleWatching)?,
                    backingScale: @escaping (CGRect) -> Double? = { frame in NSScreen.screens.first { $0.frame == frame }.map { Double($0.backingScaleFactor) } },
                    now: @escaping () -> Double = { Date().timeIntervalSinceReferenceDate },
                    log: @escaping (String) -> Void = { _ in }) {
            self.makeEngine = makeEngine
            self.panel = panel
            self.pen = pen
            self.caption = caption
            self.surfaces = surfaces
            self.scheduler = scheduler
            self.makeStaleWatch = makeStaleWatch
            self.backingScale = backingScale
            self.now = now
            self.log = log
        }
    }

    public static let fallbackBacking = 2.0
    public static let fadeDuration = 0.45
    public static let fadeRemovalDelay = 0.48

    public private(set) var engine: (any CanvasEngine)?
    public private(set) var liveDrawing: LiveDrawing?
    public private(set) var isStale = false
    public private(set) var staleReason: StaleReason?
    public private(set) var isStreamingNarration = false {
        didSet {
            guard oldValue != isStreamingNarration else { return }
            refreshCardHandles()
        }
    }
    public private(set) var streamingNarrationID = 0
    public private(set) var latestLineReleasedAt: Double?
    public var narrationAudioEndsAt: Double?
    public var activeStreamTask: Task<Void, Never>?
    public var hidesLoneSources = false
    public private(set) var latestAnswerPointsAtScreen = false
    public private(set) var defersScreenChangesUntilFirstLine = false
    public private(set) var screenUnderDrawing: DrawingCapture?
    public private(set) var actionButtonGeneration = 0
    public private(set) var isReplayingLesson = false

    public var onDrawingDidLeaveScreen: (() -> Void)?
    public var onUserActedOnScreen: ((StaleReason) -> Void)?

    private let services: Services
    private var staleWatch: (any StaleWatching)?
    private var waitingActionButtons: [Int: () -> Void] = [:]
    private var actionButtonReadyTimes: [Int: Double] = [:]
    private var clearTimer: (any RenderTimer)?
    private var isFadedAway = false

    public init(services: Services) { self.services = services }

    public var panel: any CanvasPanelHosting { services.panel }

    // MARK: Ensure

    /// A load failure means nothing is drawn.
    @discardableResult private func ensure(frame: CGRect) -> Bool {
        if engine == nil {
            guard let made = services.makeEngine() else {
                services.log("drawing engine did not load: nothing will be drawn")
                return false
            }
            engine = made
            made.onButtonReady = { [weak self] seconds, index in self?.buttonReady(seconds: seconds, index: index) }
        }
        services.panel.ensure(frame: frame)
        return true
    }

    /// The drawn tour only.
    public func setTourLevel(_ isTour: Bool) { services.panel.setTourLevel(isTour) }

    // MARK: Stream

    /// Steps as in.
    @discardableResult public func beginStream(_ capture: DrawingCapture) -> Bool {
        if services.panel.exists, !services.panel.isVisible { services.panel.destroy() }
        guard ensure(frame: capture.displayFrame), let engine else { return false }
        isFadedAway = false
        cancelClearTimer()
        services.pen?.stopPen()
        isStale = false
        staleReason = nil
        isReplayingLesson = false

        let backing = services.backingScale(capture.displayFrame) ?? Self.fallbackBacking
        let opened = engine.beginStream(
            width: Double(capture.displayFrame.width), scale: backing, w: capture.screenshotWidthInPixels,
            h: capture.screenshotHeightInPixels, imageData: capture.imageData, hidesLoneSources: hidesLoneSources)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        engine.stageLayer.position = CGPoint(x: 0, y: capture.displayFrame.height - engine.stageHeight)
        CATransaction.commit()

        services.pen?.setDisplayFrame(capture.displayFrame)
        services.panel.orderFrontRegardless()

        defersScreenChangesUntilFirstLine = true
        latestAnswerPointsAtScreen = false
        screenUnderDrawing = capture
        startStaleWatch(capture.displayFrame)
        liveDrawing = opened
            ? LiveDrawing(displayFrame: capture.displayFrame, canvasSize: CGSize(width: capture.screenshotWidthInPixels, height: capture.screenshotHeightInPixels))
            : nil
        services.log("beginStream opened=\(opened) canvas=\(capture.screenshotWidthInPixels)x\(capture.screenshotHeightInPixels) display=\(capture.displayFrame) scale=\(backing)")
        refreshCardHandles()
        return opened
    }

    /// `earlier` steps a–g of.
    public func feed(code: String, done: Bool) -> DrawingPacing.ProgramAnalysis? {
        guard let engine else { return nil }
        engine.setHidesLoneSources(hidesLoneSources)
        guard let analysis = engine.feed(code: ProgramSanitizer.sanitize(code), done: done) else { return nil }
        if done, let error = analysis.error { services.log("engine error in program: \(error)") }
        if !analysis.pointingLines.isEmpty { latestAnswerPointsAtScreen = true }
        if let liveDrawing {
            liveDrawing.markCount = analysis.marks
            liveDrawing.inkedMarkCount = analysis.inked
            liveDrawing.drawsPicture = analysis.picture
            liveDrawing.spokenLines = analysis.lines
            liveDrawing.code = code
        }
        return analysis
    }

    public func line(_ k: Int) {
        guard !isStale else {
            services.log("line \(k) not drawn: the screen moved on beneath the drawing")
            return
        }
        defersScreenChangesUntilFirstLine = false
        latestLineReleasedAt = services.now()
        let accepted = engine?.line(k) ?? false
        services.log("line \(k) released accepted=\(accepted)")
    }

    public func lineLength(_ k: Int, seconds: Double) {
        guard seconds > 0 else { return }
        engine?.lineLength(k, seconds: seconds)
    }

    public func finish() { engine?.finish() }

    /// Does not clear ink.
    public func cancelStream() {
        activeStreamTask?.cancel()
        activeStreamTask = nil
        isStreamingNarration = false
        narrationAudioEndsAt = nil
    }

    public func beginNarration() -> Int {
        streamingNarrationID += 1
        isStreamingNarration = true
        latestLineReleasedAt = nil
        narrationAudioEndsAt = nil
        return streamingNarrationID
    }

    public func endNarration(id: Int) {
        guard id == streamingNarrationID else { return }
        isStreamingNarration = false
    }

    public func resetStaleState() {
        isStale = false
        staleReason = nil
        latestAnswerPointsAtScreen = false
    }

    public var isDrawingOnScreen: Bool {
        guard let liveDrawing else { return false }
        return liveDrawing.markCount >= 1 && !isStale && !isReplayingLesson && services.panel.isVisible
    }

    // MARK: Buttons

    /// A button that waits for `buttonReady`. If its time already came, it shows on that schedule.
    public func registerWaitingButton(mark: Int, show: @escaping () -> Void) {
        // The stored ready time less the time now.
        if let readyAt = actionButtonReadyTimes.removeValue(forKey: mark) {
            showButton(after: readyAt - services.now(), show)
        } else {
            waitingActionButtons[mark] = show
        }
    }

    private func buttonReady(seconds: Double, index: Int) {
        if let show = waitingActionButtons.removeValue(forKey: index) {
            showButton(after: seconds, show)
        } else {
            actionButtonReadyTimes[index] = services.now() + seconds
        }
    }

    private func showButton(after delay: Double, _ show: @escaping () -> Void) {
        guard delay > 0.01 else { show(); return }
        let generation = actionButtonGeneration
        services.scheduler.schedule(after: delay) { [weak self] in
            guard let self, self.actionButtonGeneration == generation else { return }
            show()
        }
    }

    // MARK: Clear

    /// `printLesson` is true only from the stale path and the lesson flow.
    public func clear(fade: Bool, printLesson: Bool = false) {
        isFadedAway = false
        let existed = liveDrawing != nil
        liveDrawing = nil
        screenUnderDrawing = nil
        latestAnswerPointsAtScreen = false
        defersScreenChangesUntilFirstLine = false
        if existed { onDrawingDidLeaveScreen?() }
        staleWatch?.stop()
        staleWatch = nil
        if printLesson, let job = services.printLesson, services.panel.isVisible {
            job()
            teardown(fade: false)
        } else {
            teardown(fade: fade)
        }
        refreshCardHandles()
    }

    public func apply(_ clearing: DrawingClearing) {
        switch clearing {
        case .keep: break
        case .fadeOut: clear(fade: true)
        case .removeAtOnce: clear(fade: false)
        }
    }

    /// Escape: page-clear at 0.55 if a drawing is up, then the fade.
    public func escape() {
        if isDrawingOnScreen { engine?.playPageClear() }
        clear(fade: true)
    }

    private func teardown(fade: Bool) {
        services.pen?.stopPen()
        services.caption?.hide()
        services.surfaces?.tearDownSurfaces()
        waitingActionButtons = [:]
        actionButtonReadyTimes = [:]
        actionButtonGeneration += 1
        cancelClearTimer()
        guard services.panel.isVisible, let engine else {
            engine?.clear()
            return
        }
        if fade { engine.fadeOut(duration: Self.fadeDuration) }
        clearTimer = services.scheduler.schedule(after: fade ? Self.fadeRemovalDelay : 0) { [weak self] in
            guard let self else { return }
            self.engine?.clear()
            self.services.panel.orderOut()
            self.clearTimer = nil
        }
    }

    private func cancelClearTimer() {
        clearTimer?.cancel()
        clearTimer = nil
    }

    private func refreshCardHandles() {
        let allowed = !isStreamingNarration && !isReplayingLesson && !isStale && !isFadedAway && liveDrawing != nil && services.panel.isVisible
        services.surfaces?.reevaluateCardHandles(allowed: allowed)
    }

    // MARK: Stale

    private func startStaleWatch(_ frame: CGRect) {
        staleWatch?.stop()
        staleWatch = services.makeStaleWatch(frame) { [weak self] reason in self?.handleStale(reason) }
    }

    public func handleStale(_ reason: StaleReason) {
        let input = StaleDecision.Input(
            defersUntilFirstLine: defersScreenChangesUntilFirstLine, isStreamingNarration: isStreamingNarration,
            hasLiveDrawing: liveDrawing != nil, isNotesOnly: liveDrawing?.isNotesOnly ?? false, drawsPicture: liveDrawing?.drawsPicture ?? false)
        if StaleDecision.notesUserActed(reason, input) { noteUserActed(reason) }
        switch StaleDecision.step(for: reason, input) {
        case .clear:
            clearStale(reason)
            return
        case .dropPointing:
            guard let result = engine?.dropPointing(), result.left != 0 else {
                clearStale(reason)
                return
            }
            liveDrawing?.isNotesOnly = true
            services.log("the screen changed (\(reason.rawValue)): pointing marks removed, picture kept")
        case .stayAndRearm:
            services.log(StaleDecision.staysText(reason, input))
        }
        if let frame = screenUnderDrawing?.displayFrame ?? liveDrawing?.displayFrame { startStaleWatch(frame) }
    }

    private func clearStale(_ reason: StaleReason) {
        isStale = true
        staleReason = reason
        services.log("the screen moved on beneath the drawing (\(reason.rawValue)): clearing it")
        clear(fade: false, printLesson: true)
    }

    private func noteUserActed(_ reason: StaleReason) {
        guard let onUserActedOnScreen, let capture = screenUnderDrawing, let probe = services.screenChangedSinceCapture else { return }
        Task { @MainActor [log = services.log] in
            let changed = await probe(capture, reason)
            if changed ?? true {
                onUserActedOnScreen(reason)
            } else {
                log("the \(reason.rawValue) did not change the screen, so it is not a step")
            }
        }
    }

    // MARK: Continuation

    public func canContinue(with capture: DrawingCapture) -> Bool {
        guard isDrawingOnScreen, let liveDrawing else { return false }
        return liveDrawing.displayFrame.equalTo(capture.displayFrame)
            && liveDrawing.canvasSize == CGSize(width: capture.screenshotWidthInPixels, height: capture.screenshotHeightInPixels)
    }

    public func continueTurn(capture: DrawingCapture) -> ContinuationResult? {
        guard isDrawingOnScreen, let engine else { return nil }
        services.pen?.stopPen()
        guard let result = engine.continueStream() else {
            services.log("continueStream failed: next drawing begins from scratch")
            return nil
        }
        liveDrawing?.isNotesOnly = false
        latestAnswerPointsAtScreen = false
        services.surfaces?.cleanUpForNewTurn()
        screenUnderDrawing = capture
        services.log("continueStream: building on \(result.marks) marks, first new line \(result.firstLine)")
        return result
    }

    // MARK: Captions

    public func showLiveCaption(_ text: String, reveal: Double, hold: Double) {
        let frame = services.panel.frame
        let backing = services.backingScale(frame) ?? Self.fallbackBacking
        services.caption?.show(text: text, panelSize: frame.size, backing: CGFloat(backing), reveal: reveal, hold: hold)
    }
}
