import AppKit
import HelpiiDesign
import HelpiiSound
import Foundation
import LessonsKit
import AppCore
import SwiftUI

/// Lessons: store and recents now; replay, viewer, finisher and saver the first time something needs them, since their
/// canvases come through late-bound features.
@MainActor
public final class LessonsBridge {
    public let store: HelpiiLessonStore
    public let recents: HelpiiRecentDrawings
    public var flags: LessonFeatureFlags { LessonFeatureFlags(defaults: defaults) }

    private let defaults: UserDefaults
    private let features: FeatureRegistry
    private let late: WorkLateBindings
    private let capture: CaptureRegistry
    private let screens: any LessonScreenProviding
    private let timers: any LessonTimers
    private var player: HelpiiLessonPlayer?
    private var viewer: HelpiiDrawingWindowViewer?
    private var replayMode: LessonCanvasReplayMode?
    private var finisher: LessonAnswerFinisher?
    private var saver: HelpiiDrawingSaver?
    private var offer: HelpiiDrawingSaveOffer?
    public private(set) lazy var printer = HelpiiLessonPrinter(playChime: { chime, volume in ChimePlayer.shared.playThroughB(chime, volume: volume) })

    public init(
        environment: AppContext, late: WorkLateBindings, workspace: any LessonWorkspace = AppKitLessonWorkspace(),
        screens: any LessonScreenProviding = SystemLessonScreens(), timers: any LessonTimers = SystemLessonTimers()
    ) {
        defaults = environment.defaults
        features = environment.features
        self.late = late
        capture = environment.capture
        self.screens = screens
        self.timers = timers
        store = HelpiiLessonStore(root: environment.paths.lessons, workspace: workspace)
        recents = HelpiiRecentDrawings()
    }

    /// The design system's gel and window dots for the lesson views (`HelpiiGelSurface`, `HelpiiGelButton`,
    /// `HelpiiWindowTrafficButton`). The gel button is the after-a-drawing pill's `Save drawing` and `Clear`: secondary
    /// white, compact, corner radius 100, everything else at its default.
    var chrome: LessonChromeComponents {
        LessonChromeComponents(
            gelCircle: { isHovered in AnyView(HelpiiGelSurface(shape: Circle(), appearance: .primaryBlue, isHovered: isHovered)) },
            gelButton: { title, systemImage, help, action in
                AnyView(
                    HelpiiGelButton(title, systemImageName: systemImage, appearance: .secondaryWhite, cornerRadius: HelpiiDrawingSaveOffer.buttonCornerRadius, isCompact: true, action: action)
                        .help(help ?? ""))
            },
            trafficButton: { kind, showsGlyph, help, action in
                AnyView(HelpiiWindowTrafficButton(kind: kind == .close ? .close : .fullScreen, showsGlyph: showsGlyph, help: help, diameter: 12, action: action))
            })
    }


    private func saveOffer() -> HelpiiDrawingSaveOffer? {
        if let offer { return offer }
        guard let notch = features.surfaces?.lessonNotchSurfaces, let canvases = late.lessonCanvases else { return nil }
        let registry = capture
        let host = AppKitSaveOfferPanelHost(components: chrome, applyCapturePolicy: { panel in registry.register(panel, role: .cursorChromeHiddenFromOwnCapture) })
        let made = HelpiiDrawingSaveOffer(host: host, screens: screens, notch: notch, canvas: canvases.offerCanvas, reduceMotion: LessonReduceMotion.system)
        offer = made
        return made
    }

    /// Answer ended with its drawing kept. Runs with the flags off too: it carries the live `Clear`-only offer.
    public func answerEnded(recorder: HelpiiLessonRecorder?, spokenLines: [String]) async {
        if finisher == nil, let canvas = features.companion?.lessonAnswerCanvas, let host = late.lessonCanvases?.answerHost, let offer = saveOffer() {
            finisher = LessonAnswerFinisher(flags: flags, canvas: canvas, host: host, recents: recents, store: store, offer: offer)
        }
        await finisher?.answerEnded(recorder: recorder, spokenLines: spokenLines)
    }

    private func drawingSaver() -> HelpiiDrawingSaver? {
        if let saver { return saver }
        guard let canvas = late.lessonCanvases?.saveCanvas, let offer = saveOffer() else { return nil }
        let made = HelpiiDrawingSaver(recents: recents, store: store, canvas: canvas, offer: offer, printer: printer, screens: screens)
        saver = made
        return made
    }

    public func runSaveDrawing(arguments: Data?) async -> String {
        guard let saver = drawingSaver() else { return SaveDrawingTool.resultJSON(.failed) }
        return await SaveDrawingTool.run(arguments: arguments, saver: saver)
    }

    private func fullScreenPlayer() -> HelpiiLessonPlayer? {
        if let player { return player }
        guard let surface = features.companion?.lessonReplaySurface else { return nil }
        let mode = LessonCanvasReplayMode(surface: surface, timers: timers)
        replayMode = mode
        let made = HelpiiLessonPlayer(canvas: mode, screens: screens)
        player = made
        return made
    }

    public var isPlaying: Bool { player?.isPlaying ?? false }
    /// For the Escape chain. Priority against other owners is the shell's.
    public func stopPlayback() { player?.stop() }

    /// Opens a saved drawing: the window viewer, which falls back to full-screen replay. Returns false when the stack isn't ready or the flags are off.
    @discardableResult
    public func replay(lessonID: String, onWhiteBoard: Bool) -> Bool {
        guard flags.createsRecorder, let id = UUID(uuidString: lessonID), let stored = store.stored(id: id), let screen = screens.mainScreen else { return false }
        if viewer == nil, let factory = features.companion?.lessonPlaybackFactory, let full = fullScreenPlayer() {
            viewer = HelpiiDrawingWindowViewer(factory: factory, timers: timers, fullScreenPlayer: full, screens: screens, components: chrome)
        }
        if let viewer {
            viewer.open(stored, on: screen)
            return true
        }
        fullScreenPlayer()?.play(stored, on: screen, whiteBoard: onWhiteBoard)
        return player != nil
    }

    /// A saved lesson's journey to the edge, on the screen under the pointer. `usesWarp` is the clear's fade: `clear` asks for this only with its print flag set.
    public func printHeld(_ job: HelpiiLessonPrintJob) {
        guard let screen = screens.screenContainingMouseOrMain else { return }
        printer.print(job, on: screen, usesWarp: true)
    }

    // MARK: Recording an answer. Dormant unless the flags are on: `recorder` stays nil.

    /// The running answer's recorder.
    public private(set) var recorder: HelpiiLessonRecorder?

    /// An answer began. Nil unless `createsRecorder`.
    @discardableResult
    public func beginRecording(question: String, screenJPEG: Data, canvasWidth: Int, canvasHeight: Int, displayFrame: CGRect, model: String = "") -> HelpiiLessonRecorder? {
        guard flags.createsRecorder else {
            recorder = nil
            return nil
        }
        let made = HelpiiLessonRecorder(question: question, screenJPEG: screenJPEG, canvasWidth: canvasWidth, canvasHeight: canvasHeight, displayFrame: displayFrame)
        made.model = model
        recorder = made
        return made
    }

    /// The answer ended. Runs with the flags off too, for the `Clear`-only offer. Clears the recorder.
    public func finishAnswer(spokenLines: [String]) async {
        let finished = recorder
        recorder = nil
        await answerEnded(recorder: finished, spokenLines: spokenLines)
    }

    // MARK: The chat row's poster and length

    /// Cached poster at once, and a load behind it. `onLoaded` fires once the file has been read.
    public func poster(lessonID: String, onLoaded: (@MainActor () -> Void)? = nil) -> NSImage? {
        guard let id = UUID(uuidString: lessonID), let stored = store.stored(id: id) else { return nil }
        let url = stored.posterURL
        if let cached = DrawingPosterCache.shared.cached(url) { return cached }
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        Task {
            _ = await DrawingPosterCache.shared.load(url, maximumPixelSize: HelpiiDrawingLaptopScreen.posterPixelSize)
            onLoaded?()
        }
        return nil
    }

    public func durationText(lessonID: String) -> String? {
        guard let id = UUID(uuidString: lessonID), let lesson = store.stored(id: id)?.lesson, lesson.duration > 0 else { return nil }
        return LessonTimeFormat.duration(lesson.duration)
    }

    /// Nil once the lesson left the store.
    public func notchDrawingScreen(lessonID: String, play: @escaping (Bool) -> Void, remove: @escaping () -> Void) -> AnyView? {
        guard let id = UUID(uuidString: lessonID), let stored = store.stored(id: id) else { return nil }
        let screen = HelpiiDrawingLaptopScreen(
            stored: stored, play: play, showInFinder: { [store] in store.reveal(stored) }, remove: remove, showsTrafficLights: false,
            outerCornerRadius: HelpiiDrawingLaptopScreen.notchOuterCornerRadius, components: chrome)
        return AnyView(
            screen
                .scaleEffect(HelpiiDrawingLaptopScreen.notchScale, anchor: .center)
                .frame(width: HelpiiDrawingLaptopScreen.notchWidth, height: HelpiiDrawingLaptopScreen.notchHeight))
    }

    public func drawingFileURL(lessonID: String) -> URL? {
        UUID(uuidString: lessonID).flatMap { store.stored(id: $0)?.folderURL }
    }
}
