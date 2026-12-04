import HelpiiSound
import Combine
import CoreGraphics
import Foundation
import QuartzCore

/// Playback position, published apart from the player so only the scrubber and labels redraw at 15 Hz.
@MainActor
public final class HelpiiLessonPlaybackProgress: ObservableObject {
    @Published public var position: Double = 0

    public init() {}
}

/// Replays a lesson into its own layer tree on a seekable clock: the drawing window's player.
///
/// A seek never tries to undo ink. It rebuilds from zero, runs the program paused and releases every line due by the
/// target while the clock walks there, so what's on screen is exactly what a straight play would have drawn.
@MainActor
public final class HelpiiLessonInlinePlayer: ObservableObject {
    public static let backingScale = 2.0
    public static let progressInterval = 1.0 / 15
    public static let overlayColorKey = "overlayCursorColorHex"

    public let stored: StoredHelpiiLesson
    public let contentLayer = CALayer()
    public let progress = HelpiiLessonPlaybackProgress()
    @Published public private(set) var isPlaying = false
    @Published public private(set) var hasEnded = false
    @Published public private(set) var currentBeat: Int?

    public let clock: LessonPlaybackClock
    public private(set) var isLoaded = false

    private let engine: any LessonDrawingEngine
    private let penCursor: any LessonPenCursor
    private let program: String
    private let screenJPEG: Data
    private let audioPlayer: (any LessonAudioPlaying)?
    private let timers: any LessonTimers
    private var progressTimer: (any LessonCancellable)?
    private var capturedSounds: [DrawingSoundItem]?

    private var lesson: HelpiiLesson { stored.lesson }

    /// Fails when `program.js` or `screen.jpg` is missing.
    public init?(
        stored: StoredHelpiiLesson,
        factory: any LessonPlaybackFactory,
        timers: any LessonTimers,
        now: @escaping LessonNow = LessonTime.host,
        defaults: UserDefaults = .standard,
        log: @escaping LessonLog = LessonLogging.system
    ) {
        guard let programData = try? Data(contentsOf: stored.programURL),
              let screenJPEG = try? Data(contentsOf: stored.screenURL)
        else {
            log("drawing playback: \"\(stored.lesson.title)\" is missing its files")
            return nil
        }
        self.stored = stored
        program = String(decoding: programData, as: UTF8.self)
        self.screenJPEG = screenJPEG
        self.timers = timers

        let clock = LessonPlaybackClock(now: now, timers: timers)
        self.clock = clock
        let engine = factory.makeEngine(clock: clock)
        self.engine = engine
        let penCursor = factory.makePenCursor(clock: clock)
        self.penCursor = penCursor
        engine.removesFinishedPenMasks = false
        let photos = LessonPhotoFolder(folderURL: stored.photosURL)
        engine.photoImageProvider = { query, completion in photos.load(query: query, completion: completion) }

        let lesson = stored.lesson
        if lesson.hasNarration, let audio = factory.makeAudioPlayer(url: stored.narrationURL) {
            audio.prepareToPlay()
            audioPlayer = audio
        } else {
            audioPlayer = nil
        }

        let content = contentLayer
        CATransaction.withoutActions {
            content.bounds = CGRect(x: 0, y: 0, width: lesson.displayWidth, height: lesson.displayHeight)
            content.masksToBounds = true
            content.backgroundColor = CGColor(gray: 1, alpha: 1)

            let backdrop = CALayer()
            backdrop.frame = content.bounds
            backdrop.contentsGravity = .resizeAspectFill
            backdrop.contents = LessonJPEG.decode(screenJPEG)
            content.addSublayer(backdrop)
            content.addSublayer(engine.stageLayer)
            content.addSublayer(penCursor.layer)
        }
        penCursor.applyOverlayColor(hex: defaults.string(forKey: Self.overlayColorKey))
        penCursor.configure(displaySize: CGSize(width: lesson.displayWidth, height: lesson.displayHeight))
        clock.follow(penCursor.layer)
        clock.follow(engine.stageLayer)
    }

    /// True when the engine loaded and the lesson stands built at zero.
    @discardableResult
    public func load() -> Bool {
        guard !isLoaded else { return true }
        guard engine.load() else { return false }
        isLoaded = true
        rebuild(at: 0)
        return true
    }

    public func play() {
        guard isLoaded else { return }
        if hasEnded {
            rebuild(at: 0)
        }
        audioPlayer?.currentTime = clock.time
        clock.play()
        audioPlayer?.play()
        isPlaying = true
        startProgressTimer()
    }

    public func pause() {
        guard isPlaying else { return }
        clock.pause()
        engine.stopSounds()
        audioPlayer?.pause()
        isPlaying = false
        stopProgressTimer()
        progress.position = clock.time
    }

    public func togglePlayback() {
        if isPlaying {
            pause()
        } else {
            play()
        }
    }

    /// Clamped to the lesson.
    public func seek(to time: Double) {
        guard isLoaded else { return }
        let wasPlaying = isPlaying
        if wasPlaying {
            clock.pause()
            audioPlayer?.pause()
        }
        rebuild(at: min(max(0, time), lesson.duration))
        if wasPlaying {
            audioPlayer?.currentTime = clock.time
            clock.play()
            audioPlayer?.play()
        }
    }

    public func seek(toBeat index: Int) {
        guard lesson.lines.indices.contains(index) else { return }
        seek(to: lesson.lines[index].start)
    }

    public func stop() {
        pause()
        audioPlayer?.stop()
        engine.clear()
        clock.reset()
    }

    /// Video download: collects what the engine schedules from now on.
    public func beginSoundCapture() {
        capturedSounds = []
        engine.onSoundsScheduled = { [weak self] items in
            self?.capturedSounds?.append(contentsOf: items)
        }
    }

    public func endSoundCapture() -> [DrawingSoundItem] {
        engine.onSoundsScheduled = nil
        let items = capturedSounds ?? []
        capturedSounds = nil
        return items
    }

    private func rebuild(at time: Double) {
        engine.clear()
        penCursor.reset()
        clock.reset()
        hasEnded = false
        currentBeat = nil

        let started = engine.beginStream(
            displayWidth: lesson.displayWidth,
            backingScale: Self.backingScale,
            canvasWidth: lesson.canvasWidth,
            canvasHeight: lesson.canvasHeight,
            screenJPEG: screenJPEG
        )
        if started {
            CATransaction.withoutActions {
                engine.stageLayer.position = CGPoint(x: 0, y: lesson.displayHeight - engine.stageLayer.bounds.height)
            }
            engine.feed(code: program, done: true)
            for (index, line) in lesson.lines.enumerated() {
                clock.schedule(at: line.start) { [weak self] in
                    guard let self else { return }
                    engine.line(index)
                    if let length = line.length {
                        engine.lineLength(index, seconds: length)
                    }
                    currentBeat = index
                }
            }
            clock.schedule(at: lesson.duration) { [weak self] in
                self?.finish()
            }
        }
        clock.seek(to: time)
        progress.position = time
    }

    private func finish() {
        engine.finish()
        hasEnded = true
        clock.pause()
        audioPlayer?.pause()
        isPlaying = false
        stopProgressTimer()
        progress.position = lesson.duration
    }

    private func startProgressTimer() {
        progressTimer?.cancel()
        progressTimer = timers.every(Self.progressInterval) { [weak self] in
            guard let self else { return }
            progress.position = min(clock.time, lesson.duration)
        }
    }

    private func stopProgressTimer() {
        progressTimer?.cancel()
        progressTimer = nil
    }
}
