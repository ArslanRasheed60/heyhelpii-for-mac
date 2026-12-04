import CoreGraphics
import Foundation

/// What a full-screen replay needs from the canvas. `LessonCanvasReplayMode` implements it over a surface.
@MainActor
public protocol LessonReplayCanvas: AnyObject {
    var isReplayingLesson: Bool { get }
    var onReplayClick: (() -> Void)? { get set }
    /// `activeStreamTask`, so the canvas's own stream cancel also cancels a replay's task.
    var activeStreamTask: Task<Void, Never>? { get set }

    /// False when the panel or layer could not be set up.
    func openReplay(_ request: LessonReplayRequest) -> Bool
    func releaseLine(_ index: Int)
    func setLineDuration(_ index: Int, seconds: Double)
    func finishProgram()
    /// Cancels the stream task and leaves the ink.
    func cancelStream()
    func endReplay()
}

public struct LessonReplayRequest: @unchecked Sendable {
    public var program: String
    /// The picture the engine reads pixels from: the screenshot, or a white page on the white board.
    public var screenJPEG: Data
    /// What the backdrop shows. nil on the white board, leaving the layer's white background.
    public var backdrop: CGImage?
    public var canvasWidth: Int
    public var canvasHeight: Int
    public var screen: LessonScreen
    public var photosFolderURL: URL

    public init(
        program: String,
        screenJPEG: Data,
        backdrop: CGImage?,
        canvasWidth: Int,
        canvasHeight: Int,
        screen: LessonScreen,
        photosFolderURL: URL
    ) {
        self.program = program
        self.screenJPEG = screenJPEG
        self.backdrop = backdrop
        self.canvasWidth = canvasWidth
        self.canvasHeight = canvasHeight
        self.screen = screen
        self.photosFolderURL = photosFolderURL
    }
}

/// The lines come from a plain task against host time, not a seekable clock, so this mode can't pause or seek.
/// A click, Escape or the end of the hold stops it.
@MainActor
public final class HelpiiLessonPlayer {
    public static let startDelay = 0.3
    public static let holdAfterEnd = 3.5

    public private(set) var playingLessonID: UUID?
    private var audioPlayer: (any LessonAudioPlaying)?

    private let canvas: any LessonReplayCanvas
    private let screens: any LessonScreenProviding
    private let makeAudioPlayer: (URL) -> (any LessonAudioPlaying)?
    private let now: LessonNow
    private let sleep: LessonSleep
    private let log: LessonLog

    public init(
        canvas: any LessonReplayCanvas,
        screens: any LessonScreenProviding,
        makeAudioPlayer: @escaping (URL) -> (any LessonAudioPlaying)? = { AVLessonAudioPlayer(url: $0) },
        now: @escaping LessonNow = LessonTime.host,
        sleep: @escaping LessonSleep = LessonSleeping.real,
        log: @escaping LessonLog = LessonLogging.system
    ) {
        self.canvas = canvas
        self.screens = screens
        self.makeAudioPlayer = makeAudioPlayer
        self.now = now
        self.sleep = sleep
        self.log = log
    }

    /// What the Escape chain asks.
    public var isPlaying: Bool { playingLessonID != nil }

    public func play(_ stored: StoredHelpiiLesson, on screen: LessonScreen? = nil, whiteBoard: Bool = false) {
        stop()
        let lesson = stored.lesson
        guard let programData = try? Data(contentsOf: stored.programURL),
              let screenJPEG = try? Data(contentsOf: stored.screenURL)
        else {
            log("lesson replay: \"\(lesson.title)\" is missing its files")
            return
        }
        guard let target = screen ?? screens.screenContainingMouseOrMain else { return }

        let pageJPEG = whiteBoard ? LessonJPEG.whiteBoard(canvasWidth: lesson.canvasWidth, canvasHeight: lesson.canvasHeight) : screenJPEG
        let opened = canvas.openReplay(LessonReplayRequest(
            program: String(decoding: programData, as: UTF8.self),
            screenJPEG: pageJPEG ?? Data(),
            backdrop: whiteBoard ? nil : LessonJPEG.decode(screenJPEG),
            canvasWidth: lesson.canvasWidth,
            canvasHeight: lesson.canvasHeight,
            screen: target,
            photosFolderURL: stored.photosURL
        ))
        guard opened else {
            log("lesson replay: canvas failed to open")
            return
        }

        playingLessonID = lesson.id
        canvas.onReplayClick = { [weak self] in self?.stop() }
        if lesson.hasNarration, let audio = makeAudioPlayer(stored.narrationURL) {
            audio.prepareToPlay()
            audioPlayer = audio
        }
        canvas.activeStreamTask = Task { [weak self] in
            await self?.runTimeline(lesson)
        }
        let suffix = whiteBoard ? " on the white board" : ""
        log(String(format: "lesson replay: \"%@\" (%ld lines, %.1f s)", lesson.title, lesson.lines.count, lesson.duration) + suffix)
    }

    public func stop() {
        if playingLessonID != nil {
            playingLessonID = nil
            audioPlayer?.stop()
            audioPlayer = nil
        }
        guard canvas.isReplayingLesson else { return }
        canvas.cancelStream()
        canvas.endReplay()
    }

    private func runTimeline(_ lesson: HelpiiLesson) async {
        await sleepIgnoringCancellation(Self.startDelay)
        guard isCurrent(lesson.id) else { return }
        audioPlayer?.play()
        let start = now()

        for (index, line) in lesson.lines.enumerated() {
            await sleepUntil(start + line.start)
            guard isCurrent(lesson.id) else { return }
            canvas.releaseLine(index)
            if let length = line.length, length > 0 {
                canvas.setLineDuration(index, seconds: length)
            }
        }

        await sleepUntil(start + lesson.duration)
        guard isCurrent(lesson.id) else { return }
        canvas.finishProgram()

        await sleepIgnoringCancellation(Self.holdAfterEnd)
        guard isCurrent(lesson.id) else { return }
        stop()
    }

    /// True while this lesson is still the one playing. A cancelled task with a matching id also lets go of the id and
    /// the audio, without touching the canvas: whoever cancelled the stream owns it.
    private func isCurrent(_ id: UUID) -> Bool {
        guard playingLessonID == id else { return false }
        guard Task.isCancelled else { return true }
        playingLessonID = nil
        audioPlayer?.stop()
        audioPlayer = nil
        return false
    }

    private func sleepUntil(_ time: TimeInterval) async {
        await sleepIgnoringCancellation(max(0, time - now()))
    }

    /// Cancellation is noticed by `isCurrent` right after, so a throw here carries no extra meaning.
    private func sleepIgnoringCancellation(_ seconds: TimeInterval) async {
        try? await sleep(seconds)
    }
}
