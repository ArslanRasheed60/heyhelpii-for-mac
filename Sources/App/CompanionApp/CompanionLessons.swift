import AVFoundation
import AppKit
import HelpiiSound
import CursorMotionKit
import DrawingHost
import DrawingPen
import DrawingRender
import Foundation
import LessonsKit
import AppCore

/// LessonsKit's three protocols over the Companion's drawing stack. The replay engine is a second `ProgramCanvasEngine` whose
/// `HostClock` reads the lesson clock, since DrawingHost's clock is live only and takes its time from a closure (Not implemented,
/// "Virtual clock"). None of this has replayed a lesson: LessonsKit tests use fakes.
@MainActor final class CompanionLessonBridge: LessonPlaybackFactory, LessonReplaySurface, LessonAnswerCanvas {
    private let owner: CompanionFeature  // Strong: a replay timer can outlive a torn-down composition; the app's lives for the process.
    private var replayPhotosFolder: URL?
    var activeStreamTask: Task<Void, Never>? {
        get { owner.canvas.activeStreamTask }
        set { owner.canvas.activeStreamTask = newValue }
    }
    var onScreenDrawingHandle: String?
    var isDrawingFadedAway = false

    init(owner: CompanionFeature) { self.owner = owner }

    // MARK: LessonPlaybackFactory

    func makeEngine(clock: LessonPlaybackClock) -> any LessonDrawingEngine {
        ReplayEngine(clock: clock, system: owner.system, shaper: owner.shaper, defaults: owner.environment.defaults)
    }

    func makePenCursor(clock: LessonPlaybackClock) -> any LessonPenCursor {
        ReplayPen(clock: clock, scheduler: owner.system.cursorScheduler)
    }

    func makeAudioPlayer(url: URL) -> (any LessonAudioPlaying)? {
        try? AVAudioPlayer(contentsOf: url)
    }

    // MARK: LessonReplaySurface

    var rootLayer: CALayer? { owner.panel.nsWindow?.contentView?.layer }
    var stageLayer: CALayer? { owner.engine?.stageLayer }
    func cancelStream() { owner.canvas.cancelStream() }

    func prepareForReplay(photosFolderURL: URL) {
        owner.canvas.cancelStream()
        owner.canvas.clear(fade: false)
        owner.canvas.resetStaleState()
        owner.pen?.requestHandBack()
        onScreenDrawingHandle = nil
        replayPhotosFolder = photosFolderURL
    }

    func beginReplayStream(screen: LessonScreen, canvasWidth: Int, canvasHeight: Int, screenJPEG: Data) -> Bool {
        owner.canvas.beginStream(
            DrawingCapture(displayFrame: screen.frame, screenshotWidthInPixels: canvasWidth, screenshotHeightInPixels: canvasHeight, imageData: screenJPEG))
    }

    func presentForReplay(screen: LessonScreen) {
        owner.pen?.setDisplayFrame(screen.frame)
        owner.caption.hide()
        setIgnoresMouseEvents(false)
        owner.panel.orderFrontRegardless()
    }

    func feedWholeProgram(_ program: String) { _ = owner.canvas.feed(code: program, done: true) }
    func releaseLine(_ index: Int) { owner.canvas.line(index) }
    func setLineDuration(_ index: Int, seconds: Double) { owner.canvas.lineLength(index, seconds: seconds) }
    func finishProgram() { owner.canvas.finish() }
    func clear(fade: Bool) { owner.canvas.clear(fade: fade) }
    func setIgnoresMouseEvents(_ ignores: Bool) { owner.panel.nsWindow?.ignoresMouseEvents = ignores }

    func addClickMonitor(_ handler: @escaping () -> Void) -> AnyObject? {
        let panel = owner.panel
        return NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { event in
            guard event.window === panel.nsWindow else { return event }
            handler()
            return nil
        } as AnyObject?
    }

    func removeClickMonitor(_ monitor: AnyObject) { NSEvent.removeMonitor(monitor) }

    // MARK: LessonAnswerCanvas

    var isStale: Bool { owner.canvas.isStale }
    var answerScreenChangeReason: String? { nil }
    var liveDrawingDrawsPicture: Bool { owner.canvas.liveDrawing?.drawsPicture ?? false }
    var liveDrawingFrame: CGRect? { owner.canvas.liveDrawing?.displayFrame }
    var isDrawingOnScreen: Bool { owner.canvas.isDrawingOnScreen }

    func setStreamingNarration(_ isStreaming: Bool) {
        if isStreaming {
            streamingRaiseID = owner.canvas.beginNarration()
        } else if let id = streamingRaiseID {
            owner.canvas.endNarration(id: id)
            streamingRaiseID = nil
        }
    }
    private var streamingRaiseID: Int?

    /// The canvas layers over the screenshot.
    func captureFinalPicture(screenJPEG: Data) async -> CGImage? {
        guard let live = owner.canvas.liveDrawing else { return nil }
        return owner.renderCanvas(cropping: nil, mapping: CanvasScreenMapping(displayFrame: live.displayFrame, canvasSize: live.canvasSize))
    }

    /// Linger timer is a dead path in DrawingHost ("Not implemented").
    func cancelLingerClear() {}
}

/// `LessonDrawingEngine` over a private engine on the lesson's clock.
@MainActor final class ReplayEngine: LessonDrawingEngine {
    private let clock: HostClock
    private let painter: CanvasPainter
    private let sound: DrawingSoundDirector
    private let engine: ProgramCanvasEngine

    init(clock lessonClock: LessonPlaybackClock, system: CompanionSystem, shaper: CoreTextShaper, defaults: UserDefaults) {
        nonisolated(unsafe) let unsafeClock = lessonClock
        let hostClock = HostClock(time: { MainActor.assumeIsolated { unsafeClock.time } }, scheduler: LessonWakes(clock: lessonClock))
        clock = hostClock
        painter = CanvasPainter(textShaper: shaper, scheduler: system.renderScheduler, now: { hostClock.now() }, reduceMotion: system.reduceMotion)
        sound = DrawingSoundDirector(player: system.soundPlayer, drawingClock: { .init(now: hostClock.now(), isPaused: unsafeClock.isPausedValue) })
        engine = ProgramCanvasEngine(
            environment: .init(clock: hostClock, painter: painter, sound: sound, preferences: HostPreferences(defaults: defaults), textMeasure: shaper))
    }

    var stageLayer: CALayer { engine.stageLayer }
    var removesFinishedPenMasks: Bool {
        get { painter.removesFinishedPenMasks }
        set { painter.removesFinishedPenMasks = newValue }
    }
    var photoImageProvider: ((String, @escaping (CGImage?) -> Void) -> Void)? {
        get { painter.photoImageProvider.map { provider in { query, done in provider(query, done) } } }
        set { painter.photoImageProvider = newValue.map { provider in { query, done in provider(query, done) } } }
    }
    var onSoundsScheduled: (([DrawingSoundItem]) -> Void)? {
        get { sound.onSoundsScheduled }
        set { sound.onSoundsScheduled = newValue }
    }
    func load() -> Bool { true }
    func clear() { engine.clear() }
    func beginStream(displayWidth: Double, backingScale: Double, canvasWidth: Int, canvasHeight: Int, screenJPEG: Data) -> Bool {
        engine.beginStream(width: displayWidth, scale: backingScale, w: canvasWidth, h: canvasHeight, imageData: screenJPEG, hidesLoneSources: false)
    }
    func feed(code: String, done: Bool) { _ = engine.feed(code: code, done: done) }
    @discardableResult func line(_ index: Int) -> Bool { engine.line(index) }
    func lineLength(_ index: Int, seconds: Double) { engine.lineLength(index, seconds: seconds) }
    func finish() { engine.finish() }
    func stopSounds() { sound.clear() }
}

extension LessonPlaybackClock {
    nonisolated var isPausedValue: Bool { MainActor.assumeIsolated { isPaused } }
}

@MainActor final class LessonWakes: ClockWakeScheduling {
    private let clock: LessonPlaybackClock
    init(clock: LessonPlaybackClock) { self.clock = clock }

    final class Token: ClockWakeToken {
        let clock: LessonPlaybackClock
        let id: Int
        init(clock: LessonPlaybackClock, id: Int) { self.clock = clock; self.id = id }
        func cancel() { MainActor.assumeIsolated { clock.cancel(id) } }
    }

    func wake(after delay: Double, _ fire: @escaping @MainActor () -> Void) -> any ClockWakeToken {
        Token(clock: clock, id: clock.schedule(at: clock.time + max(0, delay), fire))
    }
}

/// `LessonPenCursor` over the lesson pen.
@MainActor final class ReplayPen: LessonPenCursor {
    private let clock: LessonPlaybackClock
    private let scheduler: any CursorScheduling
    private var pen: PenCursorController

    init(clock: LessonPlaybackClock, scheduler: any CursorScheduling) {
        self.clock = clock
        self.scheduler = scheduler
        pen = Self.make(size: .zero, tint: .fallback, clock: clock, scheduler: scheduler)
    }

    private static func make(size: CGSize, tint: OverlayCursorColorChoice, clock: LessonPlaybackClock, scheduler: any CursorScheduling) -> PenCursorController {
        nonisolated(unsafe) let unsafeClock = clock
        return .lesson(size: size, tint: tint, scheduler: scheduler, clock: { MainActor.assumeIsolated { unsafeClock.time } })
    }

    var layer: CALayer { pen.layers.container }
    func applyOverlayColor(hex: String?) {
        let tint = OverlayCursorColorChoice.allCases.first { $0.hex.lowercased() == hex?.lowercased() } ?? .blue
        pen.layers.applyLook(tint: tint)
    }
    func configure(displaySize: CGSize) { pen.setDisplayFrame(CGRect(origin: .zero, size: displaySize)) }
    func reset() { pen.reset() }
}

extension AVAudioPlayer: LessonAudioPlaying {}
