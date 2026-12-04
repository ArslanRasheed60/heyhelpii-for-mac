import HelpiiSound
import Combine
import CoreGraphics
import Foundation

public enum DrawingDownloadState: Sendable, Equatable {
    case saved(URL)
    case idle
    case recording
    case saving
    case failed

    public var button: DrawingDownloadButton {
        switch self {
        case .idle:
            DrawingDownloadButton(systemImage: "arrow.down.to.line", imageSize: 11, label: "Download", help: Self.idleHelp, showsProgress: false, isEnabled: true)
        case .recording:
            DrawingDownloadButton(systemImage: nil, imageSize: 0, label: nil, help: "Recording it as it plays…", showsProgress: true, isEnabled: false)
        case .saving:
            DrawingDownloadButton(systemImage: nil, imageSize: 0, label: "Saving…", help: "Saving the video…", showsProgress: true, isEnabled: false)
        case .saved:
            DrawingDownloadButton(systemImage: "checkmark", imageSize: 11, label: "In Downloads", help: "Show the video in Finder", showsProgress: false, isEnabled: true)
        case .failed:
            DrawingDownloadButton(systemImage: "exclamationmark.triangle.fill", imageSize: 10.5, label: "Try again", help: Self.idleHelp, showsProgress: false, isEnabled: true)
        }
    }

    static let idleHelp = "Save as a video to Downloads"
}

public struct DrawingDownloadButton: Sendable, Equatable {
    public var systemImage: String?
    public var imageSize: Double
    /// nil while recording: that label is `Recording <pos> / <dur>` and follows the playback position.
    public var label: String?
    public var help: String
    public var showsProgress: Bool
    public var isEnabled: Bool
}

/// The player as the download flow drives it. `HelpiiLessonInlinePlayer` conforms.
@MainActor
public protocol DrawingDownloadPlayer: AnyObject {
    var hasEnded: Bool { get }
    func pause()
    func seek(to time: Double)
    func play()
    func beginSoundCapture()
    func endSoundCapture() -> [DrawingSoundItem]
}

extension HelpiiLessonInlinePlayer: DrawingDownloadPlayer {}

/// The window under the stage at the moment Download is clicked.
public struct DrawingCaptureWindow: Sendable, Equatable {
    public var windowNumber: Int
    public var backingScale: CGFloat

    public init(windowNumber: Int, backingScale: CGFloat) {
        self.windowNumber = windowNumber
        self.backingScale = backingScale
    }
}

/// Plays the lesson through once while recording it, then saves it to Downloads.
@MainActor
public final class DrawingDownloadController: ObservableObject {
    public static let startWait = 0.25
    public static let endPoll = 0.1
    public static let tail = 0.6

    @Published public private(set) var state = DrawingDownloadState.idle
    public private(set) var downloadTask: Task<Void, Never>?

    private let stored: StoredHelpiiLesson
    private let player: any DrawingDownloadPlayer
    private let setRecording: (Bool) -> Void
    private let makeRecorder: () -> any DrawingVideoRecording
    private let soundtrack: DrawingSoundtrackBuilder
    private let saver: DrawingVideoSaver
    private let reveal: (URL) -> Void
    private let analytics: LessonAnalytics
    private let now: LessonNow
    private let sleep: LessonSleep
    private let log: LessonLog
    private var recorder: (any DrawingVideoRecording)?

    public init(
        stored: StoredHelpiiLesson,
        player: any DrawingDownloadPlayer,
        setRecording: @escaping (Bool) -> Void,
        makeRecorder: @escaping () -> any DrawingVideoRecording = { HelpiiDrawingVideoRecorder() },
        soundtrack: DrawingSoundtrackBuilder = DrawingSoundtrackBuilder(renderSounds: DrawingSoundtrackBuilder.clipRenderer()),
        saver: DrawingVideoSaver = DrawingVideoSaver(),
        reveal: @escaping (URL) -> Void,
        analytics: @escaping LessonAnalytics = { _ in },
        now: @escaping LessonNow = LessonTime.host,
        sleep: @escaping LessonSleep = LessonSleeping.real,
        log: @escaping LessonLog = LessonLogging.system
    ) {
        self.stored = stored
        self.player = player
        self.setRecording = setRecording
        self.makeRecorder = makeRecorder
        self.soundtrack = soundtrack
        self.saver = saver
        self.reveal = reveal
        self.analytics = analytics
        self.now = now
        self.sleep = sleep
        self.log = log
    }

    /// A saved video is shown in Finder, anything else starts over.
    public func buttonTapped(window: DrawingCaptureWindow?, stageFrame: CGRect) {
        if case let .saved(url) = state {
            reveal(url)
        } else {
            start(window: window, stageFrame: stageFrame)
        }
    }

    public func start(window: DrawingCaptureWindow?, stageFrame: CGRect) {
        guard let window, stageFrame.width > 0, let windowID = UInt32(exactly: window.windowNumber) else {
            state = .failed
            return
        }
        state = .recording
        setRecording(true)
        analytics(.drawingDownloadStarted)
        downloadTask = Task { [weak self] in
            await self?.record(windowID: windowID, rect: stageFrame, scale: window.backingScale)
        }
    }

    /// From the view's `onDisappear`.
    public func cancel() {
        downloadTask?.cancel()
        recorder?.cancel()
        recorder = nil
    }

    private func record(windowID: UInt32, rect: CGRect, scale: CGFloat) async {
        defer { setRecording(false) }
        let recorder = makeRecorder()
        do {
            try await recorder.start(windowID: windowID, rect: rect, scale: scale)
        } catch {
            log("drawing video: recording did not start: \(error)")
            state = .failed
            return
        }
        self.recorder = recorder

        player.pause()
        player.seek(to: 0)
        guard (try? await sleep(Self.startWait)) != nil, !Task.isCancelled else { return }

        player.beginSoundCapture()
        let startTime = now()
        recorder.markPlaybackStart()
        player.play()

        while !player.hasEnded {
            guard (try? await sleep(Self.endPoll)) != nil, !Task.isCancelled else { return }
        }

        guard (try? await sleep(Self.tail)) != nil, !Task.isCancelled else { return }
        state = .saving
        let sounds = player.endSoundCapture()

        let total = stored.lesson.duration + Self.tail
        let video = await recorder.finish(duration: total)
        self.recorder = nil
        guard let video else {
            state = .failed
            return
        }

        let narration = stored.lesson.hasNarration ? stored.narrationURL : nil
        let soundtrack = soundtrack
        let audio = await Task.detached(priority: .userInitiated) {
            soundtrack.build(sounds: sounds, startTime: startTime, duration: total, narrationURL: narration)
        }.value

        if let saved = await saver.save(video: video, soundtrack: audio, title: stored.lesson.title) {
            state = .saved(saved)
            analytics(.drawingDownloaded)
        } else {
            state = .failed
        }
    }
}
