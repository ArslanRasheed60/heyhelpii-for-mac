import CoreGraphics
import Foundation
import QuartzCore

/// The parts of `ScreenDrawingCanvas` a replay borrows: its one engine, panel and layers. Another package owns them.
@MainActor
public protocol LessonReplaySurface: AnyObject {
    /// `nativeRootLayer`, once the panel exists at the screen's frame.
    var rootLayer: CALayer? { get }
    var stageLayer: CALayer? { get }
    var activeStreamTask: Task<Void, Never>? { get set }

    /// Cancels and drops `activeStreamTask`, clears the narration flags, leaves the ink.
    func cancelStream()
    /// Step 1: cancel any stream, clear immediately, cancel `nativeClearWorkItem`, reset the pen cursor, `isStale =
    /// false`, `staleReason = nil`, clear the on-screen handle and `lessonAwaitingPrint`, and store
    /// `replayPhotosFolderURL`.
    func prepareForReplay(photosFolderURL: URL)
    /// Ensures the panel at this frame and calls `engine.beginStream` with the screen's width and scale. False when
    /// the engine, panel or root layer can't be had.
    func beginReplayStream(screen: LessonScreen, canvasWidth: Int, canvasHeight: Int, screenJPEG: Data) -> Bool
    /// Pen cursor sized to the screen, caption reset, panel takes mouse events and comes to the front.
    func presentForReplay(screen: LessonScreen)
    func feedWholeProgram(_ program: String)
    /// The canvas's own line path, with its stale gate and logs.
    func releaseLine(_ index: Int)
    func setLineDuration(_ index: Int, seconds: Double)
    func finishProgram()
    func clear(fade: Bool)
    func setIgnoresMouseEvents(_ ignores: Bool)
    /// A local monitor for left and right mouse down: returns the event untouched unless it landed on the panel, in
    /// which case it calls the handler and consumes it.
    func addClickMonitor(_ handler: @escaping () -> Void) -> AnyObject?
    func removeClickMonitor(_ monitor: AnyObject)
}

/// Runs one saved lesson on the live canvas: backdrop, click-to-end and teardown.
@MainActor
public final class LessonCanvasReplayMode: LessonReplayCanvas {
    public static let revealDuration = 0.28
    public static let fadeDuration = 0.45
    public static let teardownDelay = 0.5
    public static let revealKey = "reveal"
    public static let fadeKey = "fade"

    public private(set) var isReplayingLesson = false
    public var onReplayClick: (() -> Void)?
    public private(set) var replayBackdropLayer: CALayer?

    private var clickMonitor: AnyObject?
    private var teardown: (any LessonCancellable)?

    private let surface: any LessonReplaySurface
    private let timers: any LessonTimers
    private let log: LessonLog

    public init(surface: any LessonReplaySurface, timers: any LessonTimers, log: @escaping LessonLog = LessonLogging.system) {
        self.surface = surface
        self.timers = timers
        self.log = log
    }

    public var activeStreamTask: Task<Void, Never>? {
        get { surface.activeStreamTask }
        set { surface.activeStreamTask = newValue }
    }

    public func openReplay(_ request: LessonReplayRequest) -> Bool {
        // That only loses a drawing, so here the old teardown runs now instead.
        if let pending = teardown {
            pending.cancel()
            teardown = nil
            finishTeardown()
        }

        surface.prepareForReplay(photosFolderURL: request.photosFolderURL)
        guard surface.beginReplayStream(
            screen: request.screen,
            canvasWidth: request.canvasWidth,
            canvasHeight: request.canvasHeight,
            screenJPEG: request.screenJPEG
        ), let root = surface.rootLayer else { return false }

        let backdrop = replayBackdropLayer ?? CALayer()
        replayBackdropLayer = backdrop
        let size = request.screen.frame.size
        CATransaction.withoutActions {
            if let stage = surface.stageLayer {
                stage.position = CGPoint(x: 0, y: size.height - stage.bounds.height)
            }
            backdrop.frame = CGRect(origin: .zero, size: size)
            backdrop.contents = request.backdrop
            backdrop.contentsGravity = .resizeAspectFill
            backdrop.backgroundColor = CGColor(gray: 1, alpha: 1)
            backdrop.opacity = 1
            if backdrop.superlayer == nil {
                root.insertSublayer(backdrop, at: 0)
            }
        }
        let reveal = CABasicAnimation(keyPath: "opacity")
        reveal.fromValue = 0
        reveal.toValue = 1
        reveal.duration = Self.revealDuration
        backdrop.add(reveal, forKey: Self.revealKey)

        surface.presentForReplay(screen: request.screen)
        isReplayingLesson = true
        if let clickMonitor {
            surface.removeClickMonitor(clickMonitor)
        }
        clickMonitor = surface.addClickMonitor { [weak self] in
            guard let self, isReplayingLesson else { return }
            onReplayClick?()
        }
        surface.feedWholeProgram(request.program)
        log("lesson replay opened: \(request.canvasWidth)x\(request.canvasHeight) on \(request.screen.frame)")
        return true
    }

    public func releaseLine(_ index: Int) {
        surface.releaseLine(index)
    }

    public func setLineDuration(_ index: Int, seconds: Double) {
        surface.setLineDuration(index, seconds: seconds)
    }

    public func finishProgram() {
        surface.finishProgram()
    }

    public func cancelStream() {
        surface.cancelStream()
    }

    /// Backdrop fades from wherever it is now, ink fades through the normal clear, and the mode ends shortly after.
    public func endReplay() {
        guard isReplayingLesson else { return }
        if let backdrop = replayBackdropLayer {
            let current = backdrop.presentation()?.opacity ?? backdrop.opacity
            CATransaction.withoutActions {
                backdrop.opacity = 0
            }
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = current
            fade.toValue = 0
            fade.duration = Self.fadeDuration
            backdrop.add(fade, forKey: Self.fadeKey)
        }
        surface.clear(fade: true)
        teardown?.cancel()
        teardown = timers.after(Self.teardownDelay) { [weak self] in
            self?.teardown = nil
            self?.finishTeardown()
        }
    }

    private func finishTeardown() {
        if let clickMonitor {
            surface.removeClickMonitor(clickMonitor)
        }
        clickMonitor = nil
        onReplayClick = nil
        let wasReplaying = isReplayingLesson
        isReplayingLesson = false
        if wasReplaying {
            surface.setIgnoresMouseEvents(true)
        }
        CATransaction.withoutActions {
            replayBackdropLayer?.removeAllAnimations()
            replayBackdropLayer?.removeFromSuperlayer()
            replayBackdropLayer?.contents = nil
        }
    }
}
