@preconcurrency import AVFoundation
import HelpiiSound
import CoreMedia
import CoreVideo
import Foundation
import Testing
@testable import LessonsKit

@Suite("Video geometry")
struct DrawingVideoGeometryTests {
    @Test func scaledAndEven() {
        let geometry = DrawingVideoGeometry(rect: CGRect(x: 0, y: 0, width: 918, height: 575), scale: 2)
        #expect(geometry.width == 1836)
        #expect(geometry.height == 1150)
    }

    @Test func oddPixelsFloorToEven() {
        let geometry = DrawingVideoGeometry(rect: CGRect(x: 0, y: 0, width: 101, height: 51), scale: 1)
        #expect(geometry.width == 100)
        #expect(geometry.height == 50)
    }

    /// 4500×2532 pixels. Height is the tighter fit, 2160 / 2532, so width is 3838.9, floored to even 3838.
    @Test func boundedTo4KPreservingShape() {
        let geometry = DrawingVideoGeometry(rect: CGRect(x: 0, y: 0, width: 1500, height: 844), scale: 3)
        #expect(geometry.width == 3838)
        #expect(geometry.height == 2160)
    }

    @Test func wideContentHitsTheWidthBound() {
        let geometry = DrawingVideoGeometry(rect: CGRect(x: 0, y: 0, width: 4000, height: 1000), scale: 1)
        #expect(geometry.width == 3840)
        #expect(geometry.height == 960)
    }

    @Test func tallContentHitsTheHeightBound() {
        let geometry = DrawingVideoGeometry(rect: CGRect(x: 0, y: 0, width: 1000, height: 3000), scale: 1)
        #expect(geometry.height == 2160)
        #expect(geometry.width == 720)
    }

    @Test func smallContentIsNotGrown() {
        let geometry = DrawingVideoGeometry(rect: CGRect(x: 0, y: 0, width: 100, height: 60), scale: 2)
        #expect(geometry.width == 200)
        #expect(geometry.height == 120)
    }

    @Test func bitRateIsSixBitsPerPixel() {
        #expect(DrawingVideoGeometry(width: 100, height: 50).averageBitRate == 30_000)
    }

    @Test func captureConstants() {
        #expect(DrawingVideoGeometry.framesPerSecond == 30)
        #expect(DrawingVideoGeometry.queueDepth == 6)
        #expect(DrawingVideoWriter.endTimescale == 600)
    }
}

@Suite("Video names")
struct DrawingVideoFileNameTests {
    @Test func forbiddenCharactersBecomeSpacesThenTrim() {
        #expect(DrawingVideoFileName.baseName(title: "a/b:c") == "a b c")
        #expect(DrawingVideoFileName.baseName(title: " /a/ ") == "a")
    }

    @Test func emptyUsesTheDefaultName() {
        #expect(DrawingVideoFileName.baseName(title: "") == "HeyHelpii drawing")
        #expect(DrawingVideoFileName.baseName(title: "///") == "HeyHelpii drawing")
    }

    @Test func cutToEighty() {
        #expect(DrawingVideoFileName.baseName(title: String(repeating: "x", count: 90)).count == 80)
    }

    @Test func collisionsCountFromTwo() {
        #expect(DrawingVideoFileName.unique(baseName: "n") { _ in false } == "n.mp4")
        #expect(DrawingVideoFileName.unique(baseName: "n") { $0 == "n.mp4" } == "n 2.mp4")
        #expect(DrawingVideoFileName.unique(baseName: "n") { $0 == "n.mp4" || $0 == "n 2.mp4" } == "n 3.mp4")
    }
}

private func makeFrame(width: Int, height: Int, shade: UInt8 = 200) -> CVPixelBuffer {
    var buffer: CVPixelBuffer?
    let attributes: [CFString: Any] = [kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary]
    CVPixelBufferCreate(kCFAllocatorDefault, width, height, kCVPixelFormatType_32BGRA, attributes as CFDictionary, &buffer)
    let frame = buffer!
    CVPixelBufferLockBaseAddress(frame, [])
    memset(CVPixelBufferGetBaseAddress(frame), Int32(shade), CVPixelBufferGetDataSize(frame))
    CVPixelBufferUnlockBaseAddress(frame, [])
    return frame
}

private func seconds(_ value: Double) -> CMTime {
    CMTime(seconds: value, preferredTimescale: 600)
}

/// A real short H.264 file written with no capture involved.
private func writeVideo(to url: URL, duration: Double = 1) async throws -> URL {
    let writer = try DrawingVideoWriter(outputURL: url, geometry: DrawingVideoGeometry(width: 64, height: 48))
    writer.markPlaybackStart(seconds(100))
    let frame = makeFrame(width: 64, height: 48)
    for index in 0..<5 {
        try await Task.sleep(nanoseconds: 5_000_000)
        // The encoder takes a frame only when it is ready for one, and on a busy Mac that can be a little later. The
        // frame is offered again until it is taken, so the file always holds all five.
        let time = seconds(100 + Double(index) * 0.1)
        var taken = writer.appendFrame(frame, presentationTime: time, isComplete: true)
        for _ in 0..<400 where !taken {
            try await Task.sleep(nanoseconds: 5_000_000)
            taken = writer.appendFrame(frame, presentationTime: time, isComplete: true)
        }
    }
    return try #require(await writer.finish(duration: duration))
}

@Suite("Video writer")
struct DrawingVideoWriterTests {
    @Test func framesBeforeThePlaybackStartAreDropped() throws {
        let folder = TemporaryFolder()
        let writer = try DrawingVideoWriter(outputURL: folder.file("v.mp4"), geometry: DrawingVideoGeometry(width: 64, height: 48))
        defer { writer.cancel() }
        let frame = makeFrame(width: 64, height: 48)

        #expect(!writer.appendFrame(frame, presentationTime: seconds(5), isComplete: true), "no start mark yet")
        #expect(!writer.hasStartedSession)

        writer.markPlaybackStart(seconds(10))
        #expect(!writer.appendFrame(frame, presentationTime: seconds(9), isComplete: true), "negative time")
        #expect(!writer.hasStartedSession)
        #expect(!writer.appendFrame(frame, presentationTime: seconds(11), isComplete: false), "an incomplete frame")
        #expect(!writer.hasStartedSession)
    }

    @Test func timesAreRelativeToTheStartAndNeverGoBackward() throws {
        let folder = TemporaryFolder()
        let writer = try DrawingVideoWriter(outputURL: folder.file("v.mp4"), geometry: DrawingVideoGeometry(width: 64, height: 48))
        defer { writer.cancel() }
        let frame = makeFrame(width: 64, height: 48)
        writer.markPlaybackStart(seconds(10))

        #expect(writer.appendFrame(frame, presentationTime: seconds(10), isComplete: true), "time zero is allowed")
        #expect(writer.hasStartedSession)
        #expect(writer.lastFrameTime == .zero)
        #expect(writer.appendFrame(frame, presentationTime: seconds(10.5), isComplete: true))
        #expect(writer.lastFrameTime == seconds(0.5))
        #expect(!writer.appendFrame(frame, presentationTime: seconds(10.5), isComplete: true), "same time again")
        #expect(!writer.appendFrame(frame, presentationTime: seconds(10.2), isComplete: true), "earlier")
        #expect(writer.lastFrameTime == seconds(0.5))
    }

    @Test func finishingWithNoFramesCancelsAndGivesNothing() async throws {
        let folder = TemporaryFolder()
        let writer = try DrawingVideoWriter(outputURL: folder.file("v.mp4"), geometry: DrawingVideoGeometry(width: 64, height: 48))
        #expect(await writer.finish(duration: 1) == nil)
    }

    @Test func writesH264AndHoldsTheLastFrameToTheEnd() async throws {
        let folder = TemporaryFolder()
        let url = try await writeVideo(to: folder.file("v.mp4"), duration: 2)
        let asset = AVURLAsset(url: url)
        let track = try #require(try await asset.loadTracks(withMediaType: .video).first)
        let size = try await track.load(.naturalSize)
        #expect(size == CGSize(width: 64, height: 48))
        let duration = try await asset.load(.duration).seconds
        #expect(abs(duration - 2) < 0.1, "the last frame is held to the asked length, got \(duration)")
        let descriptions = try await track.load(.formatDescriptions)
        #expect(CMFormatDescriptionGetMediaSubType(try #require(descriptions.first)) == kCMVideoCodecType_H264)
    }

    @Test func aDurationShorterThanTheFramesKeepsThem() async throws {
        let folder = TemporaryFolder()
        let url = try await writeVideo(to: folder.file("v.mp4"), duration: 0.1)
        let duration = try await AVURLAsset(url: url).load(.duration).seconds
        #expect(duration >= 0.39, "ends at the last frame, 0.4 s, got \(duration)")
    }

    @Test func cancelRemovesTheFile() throws {
        let folder = TemporaryFolder()
        let url = folder.file("v.mp4")
        let writer = try DrawingVideoWriter(outputURL: url, geometry: DrawingVideoGeometry(width: 64, height: 48))
        writer.cancel()
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }

    @Test func temporaryNames() {
        let id = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
        let directory = URL(fileURLWithPath: "/t")
        #expect(HelpiiDrawingVideoRecorder.temporaryVideoURL(in: directory, id: id).lastPathComponent == "helpii-drawing-00000000-0000-0000-0000-000000000001.mp4")
        #expect(DrawingSoundtrackBuilder.temporaryURL(in: directory, id: id).lastPathComponent == "helpii-drawing-sound-00000000-0000-0000-0000-000000000001.caf")
    }
}

@Suite("Soundtrack")
struct DrawingSoundtrackTests {
    private func readSamples(_ url: URL) throws -> (samples: [Float], rate: Double, channels: AVAudioChannelCount) {
        let file = try AVAudioFile(forReading: url)
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)))
        var samples: [Float] = []
        while file.framePosition < file.length {
            try file.read(into: buffer)
            samples += UnsafeBufferPointer(start: buffer.floatChannelData![0], count: Int(buffer.frameLength))
        }
        return (samples, file.fileFormat.sampleRate, file.fileFormat.channelCount)
    }

    private func builder(in folder: TemporaryFolder, render: @escaping DrawingSoundtrackBuilder.SoundRenderer = { _, _, _ in [] }, log: LogRecorder = LogRecorder()) -> DrawingSoundtrackBuilder {
        DrawingSoundtrackBuilder(renderSounds: render, temporaryDirectory: folder.url, log: log.closure)
    }

    private let sound = DrawingSoundItem.event(DrawingSoundEventItem(soundID: "tada", beginTime: 10, gain: 1))

    @Test func nothingToAddGivesNoFile() {
        let folder = TemporaryFolder()
        #expect(builder(in: folder).build(sounds: [], startTime: 0, duration: 1, narrationURL: nil) == nil)
    }

    @Test func aMissingNarrationFileCountsAsNothing() {
        let folder = TemporaryFolder()
        #expect(builder(in: folder).build(sounds: [], startTime: 0, duration: 1, narrationURL: folder.file("nope.caf")) == nil)
    }

    @Test func narrationIsConvertedTo48kMonoAtTheFullLength() throws {
        let folder = TemporaryFolder()
        let narration = folder.file("narration.caf")
        let voice = (0..<12_000).map { Int16(16_000 * sin(2 * .pi * 220 * Double($0) / 24_000)) }
        try LessonNarrationFile.write(samples: voice, sampleRate: 24_000, to: narration)

        let url = try #require(builder(in: folder).build(sounds: [], startTime: 0, duration: 1, narrationURL: narration))
        let track = try readSamples(url)
        #expect(track.rate == 48_000)
        #expect(track.channels == 1)
        #expect(track.samples.count == 48_000, "the mix is the whole duration, not the voice's length")
        let early = track.samples[0..<24_000].map(abs).max() ?? 0
        let late = track.samples[30_000...].map(abs).max() ?? 0
        #expect(early > 0.2, "voice in the first half second")
        #expect(late == 0, "silence after it")
    }

    @Test func soundsAreRenderedOnTheirOwnClockAndClamped() throws {
        let folder = TemporaryFolder()
        let args = ArgsBox()
        let url = try #require(builder(in: folder, render: { items, start, duration in
            args.set(items.count, start, duration)
            return [Float](repeating: 2.5, count: 10) + [Float](repeating: -3, count: 10)
        }).build(sounds: [sound], startTime: 123, duration: 0.5, narrationURL: nil))
        #expect(args.value == (1, 123, 0.5))
        let track = try readSamples(url)
        #expect(track.samples.count == 24_000)
        #expect(track.samples[0] == 1)
        #expect(track.samples[10] == -1)
        #expect(track.samples[20] == 0)
    }

    /// A single `AVAudioFile.read` stops short of the end of a long file; the last samples must still arrive.
    @Test func narrationIsReadToTheVeryEnd() throws {
        let folder = TemporaryFolder()
        let narration = folder.file("narration.caf")
        try LessonNarrationFile.write(samples: [Int16](repeating: 8192, count: 48_000), sampleRate: 48_000, to: narration)
        let samples = try #require(DrawingSoundtrackBuilder.readMono(url: narration))
        #expect(samples.count == 48_000)
        #expect(samples.allSatisfy { abs($0 - 0.25) < 0.001 })
    }

    @Test func voiceAndSoundsAdd() throws {
        let folder = TemporaryFolder()
        let narration = folder.file("narration.caf")
        try LessonNarrationFile.write(samples: [Int16](repeating: 8192, count: 48_000), sampleRate: 48_000, to: narration)
        let url = try #require(builder(in: folder, render: { _, _, _ in [Float](repeating: 0.25, count: 48_000) })
            .build(sounds: [sound], startTime: 0, duration: 1, narrationURL: narration))
        let track = try readSamples(url)
        #expect(abs(track.samples[1000] - 0.5) < 0.001)
    }

    @Test func aFileThatCantBeWrittenLogsAndGivesNothing() throws {
        let log = LogRecorder()
        let builder = DrawingSoundtrackBuilder(
            renderSounds: { _, _, _ in [0] },
            temporaryDirectory: URL(fileURLWithPath: "/nonexistent-lessonskit-dir"),
            log: log.closure
        )
        #expect(builder.build(sounds: [sound], startTime: 0, duration: 0.1, narrationURL: nil) == nil)
        #expect(log.messages.last?.hasPrefix("drawing video: soundtrack not written: ") == true)
    }

    @Test func theClipRendererMixesFromAClipSource() {
        struct Clips: DrawingClipSource {
            func clipFileNames() -> [String] { ["tada.wav"] }
            func samples(forFileName fileName: String) -> [Float]? { [Float](repeating: 0.5, count: 100) }
        }
        let render = DrawingSoundtrackBuilder.clipRenderer(clipSource: Clips())
        let mix = render([sound], 10, 0.01)
        #expect(mix.count == 480)
        #expect((mix.map(abs).max() ?? 0) > 0)
    }
}

private final class ArgsBox: @unchecked Sendable {
    var value: (Int, TimeInterval, TimeInterval) = (0, 0, 0)

    func set(_ count: Int, _ start: TimeInterval, _ duration: TimeInterval) {
        value = (count, start, duration)
    }
}

@Suite("Saving to Downloads")
struct DrawingVideoSaverTests {
    @Test func withoutASoundtrackTheFileIsCopiedAndTheTemporaryRemoved() async throws {
        let folder = TemporaryFolder()
        let video = folder.file("temporary.mp4")
        try Data("video".utf8).write(to: video)
        let downloads = folder.url.appendingPathComponent("Downloads", isDirectory: true)
        try FileManager.default.createDirectory(at: downloads, withIntermediateDirectories: true)
        let saver = DrawingVideoSaver(downloadsDirectory: { downloads })

        let saved = try #require(await saver.save(video: video, soundtrack: nil, title: "How/tides"))
        #expect(saved.lastPathComponent == "How tides.mp4")
        #expect(try Data(contentsOf: saved) == Data("video".utf8))
        #expect(!FileManager.default.fileExists(atPath: video.path))
    }

    @Test func aTakenNameGetsANumber() async throws {
        let folder = TemporaryFolder()
        let downloads = folder.url.appendingPathComponent("Downloads", isDirectory: true)
        try FileManager.default.createDirectory(at: downloads, withIntermediateDirectories: true)
        try Data().write(to: downloads.appendingPathComponent("T.mp4"))
        let video = folder.file("temporary.mp4")
        try Data("v".utf8).write(to: video)
        let saved = try #require(await DrawingVideoSaver(downloadsDirectory: { downloads }).save(video: video, soundtrack: nil, title: "T"))
        #expect(saved.lastPathComponent == "T 2.mp4")
    }

    @Test func noDownloadsFolderGivesNothingAndStillCleansUp() async throws {
        let folder = TemporaryFolder()
        let video = folder.file("temporary.mp4")
        try Data("v".utf8).write(to: video)
        #expect(await DrawingVideoSaver(downloadsDirectory: { nil }).save(video: video, soundtrack: nil, title: "T") == nil)
        #expect(!FileManager.default.fileExists(atPath: video.path))
    }

    @Test func aSoundtrackIsLaidUnderTheVideoAndBothTemporariesRemoved() async throws {
        let folder = TemporaryFolder()
        let video = try await writeVideo(to: folder.file("temporary.mp4"), duration: 1)

        let soundtrack = folder.file("sound.caf")
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1))
        let file = try AVAudioFile(forWriting: soundtrack, settings: format.settings)
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 96_000))
        buffer.frameLength = 96_000
        try file.write(from: buffer)

        let downloads = folder.url.appendingPathComponent("Downloads", isDirectory: true)
        try FileManager.default.createDirectory(at: downloads, withIntermediateDirectories: true)
        let saved = try #require(await DrawingVideoSaver(downloadsDirectory: { downloads }).save(video: video, soundtrack: soundtrack, title: "With voice"))

        #expect(saved.lastPathComponent == "With voice.mp4")
        let asset = AVURLAsset(url: saved)
        #expect(try await !asset.loadTracks(withMediaType: .video).isEmpty)
        #expect(try await !asset.loadTracks(withMediaType: .audio).isEmpty)
        let duration = try await asset.load(.duration).seconds
        #expect(duration < 1.5, "audio stops where the video does, got \(duration)")
        #expect(!FileManager.default.fileExists(atPath: video.path))
        #expect(!FileManager.default.fileExists(atPath: soundtrack.path))
    }
}

@Suite("Download button")
struct DrawingDownloadButtonTests {
    @Test func idle() {
        let button = DrawingDownloadState.idle.button
        #expect(button.systemImage == "arrow.down.to.line")
        #expect(button.imageSize == 11)
        #expect(button.label == "Download")
        #expect(button.help == "Save as a video to Downloads")
        #expect(button.isEnabled)
        #expect(!button.showsProgress)
    }

    @Test func recording() {
        let button = DrawingDownloadState.recording.button
        #expect(button.showsProgress)
        #expect(button.label == nil, "the label follows the position")
        #expect(button.help == "Recording it as it plays…")
        #expect(!button.isEnabled)
    }

    @Test func saving() {
        let button = DrawingDownloadState.saving.button
        #expect(button.showsProgress)
        #expect(button.label == "Saving…")
        #expect(button.help == "Saving the video…")
        #expect(!button.isEnabled)
    }

    @Test func saved() {
        let button = DrawingDownloadState.saved(URL(fileURLWithPath: "/x")).button
        #expect(button.systemImage == "checkmark")
        #expect(button.label == "In Downloads")
        #expect(button.help == "Show the video in Finder")
        #expect(button.isEnabled)
    }

    @Test func failed() {
        let button = DrawingDownloadState.failed.button
        #expect(button.systemImage == "exclamationmark.triangle.fill")
        #expect(button.imageSize == 10.5)
        #expect(button.label == "Try again")
        #expect(button.isEnabled)
    }
}

final class FakeRecorder: DrawingVideoRecording, @unchecked Sendable {
    enum Call: Equatable {
        case start(UInt32, CGRect, CGFloat)
        case mark
        case finish(Double)
        case cancel
    }

    var calls: [Call] = []
    var startError: Error?
    var output: URL?

    func start(windowID: UInt32, rect: CGRect, scale: CGFloat) async throws {
        calls.append(.start(windowID, rect, scale))
        if let startError { throw startError }
    }

    func markPlaybackStart() {
        calls.append(.mark)
    }

    func finish(duration: Double) async -> URL? {
        calls.append(.finish(duration))
        return output
    }

    func cancel() {
        calls.append(.cancel)
    }
}

@MainActor
final class FakeDownloadPlayer: DrawingDownloadPlayer {
    enum Call: Equatable {
        case pause
        case seek(Double)
        case play
        case begin
        case end
    }

    var hasEnded = false
    var calls: [Call] = []
    var sounds: [DrawingSoundItem] = []

    func pause() {
        calls.append(.pause)
    }

    func seek(to time: Double) {
        calls.append(.seek(time))
    }

    func play() {
        calls.append(.play)
    }

    func beginSoundCapture() {
        calls.append(.begin)
    }

    func endSoundCapture() -> [DrawingSoundItem] {
        calls.append(.end)
        return sounds
    }
}

@MainActor
@Suite("Download flow")
struct DrawingDownloadFlowTests {
    @MainActor private final class Rig {
        let folder = TemporaryFolder()
        let time = ManualTime(500)
        let player = FakeDownloadPlayer()
        let recorder = FakeRecorder()
        let analytics = AnalyticsRecorder()
        let log = LogRecorder()
        let sleep: ManualSleep
        var recording: [Bool] = []
        var revealed: [URL] = []
        let stored: StoredHelpiiLesson
        lazy var controller = DrawingDownloadController(
            stored: stored,
            player: player,
            setRecording: { [unowned self] in recording.append($0) },
            makeRecorder: { [recorder] in recorder },
            soundtrack: DrawingSoundtrackBuilder(renderSounds: { _, _, _ in [] }, temporaryDirectory: folder.url),
            saver: DrawingVideoSaver(downloadsDirectory: { [folder] in folder.url }),
            reveal: { [unowned self] in revealed.append($0) },
            analytics: analytics.closure,
            now: time.closure,
            sleep: sleep.closure,
            log: log.closure
        )

        init() {
            sleep = ManualSleep(time: time)
            stored = Fixtures.storedLesson(Fixtures.lesson(duration: 6), in: folder)
            let player = player
            let video = folder.file("recorded.mp4")
            try? Data("video".utf8).write(to: video)
            recorder.output = video
            // The lesson ends after the third poll.
            sleep.onSleep = { index in
                if index >= 3 {
                    await MainActor.run { player.hasEnded = true }
                }
            }
        }
    }

    private let window = DrawingCaptureWindow(windowNumber: 77, backingScale: 2)
    private let stage = CGRect(x: 100, y: 120, width: 918, height: 574)

    @Test func theWholeFlowInOrder() async throws {
        let rig = Rig()
        rig.controller.start(window: window, stageFrame: stage)
        #expect(rig.controller.state == .recording)
        #expect(rig.recording == [true])
        #expect(rig.analytics.actions == [.drawingDownloadStarted])
        await rig.controller.downloadTask?.value

        #expect(rig.player.calls == [.pause, .seek(0), .begin, .play, .end])
        #expect(rig.recorder.calls == [.start(77, stage, 2), .mark, .finish(6.6)])
        #expect(rig.sleep.recorded.first == 0.25)
        #expect(rig.sleep.recorded.last == 0.6)
        #expect(rig.sleep.recorded.dropFirst().dropLast().allSatisfy { $0 == 0.1 })

        let saved = rig.folder.file("How tides work.mp4")
        #expect(rig.controller.state == .saved(saved))
        #expect(FileManager.default.fileExists(atPath: saved.path))
        #expect(rig.analytics.actions == [.drawingDownloadStarted, .drawingDownloaded])
        #expect(rig.recording == [true, false])
    }

    @Test func noWindowOrNoStageFailsAtOnce() {
        let rig = Rig()
        rig.controller.start(window: nil, stageFrame: stage)
        #expect(rig.controller.state == .failed)
        rig.controller.start(window: window, stageFrame: .zero)
        #expect(rig.controller.state == .failed)
        #expect(rig.recording.isEmpty)
        #expect(rig.recorder.calls.isEmpty)
    }

    @Test func aWindowNumberThatDoesntFitFails() {
        let rig = Rig()
        rig.controller.start(window: DrawingCaptureWindow(windowNumber: Int(UInt32.max) + 1, backingScale: 2), stageFrame: stage)
        #expect(rig.controller.state == .failed)
        rig.controller.start(window: DrawingCaptureWindow(windowNumber: -1, backingScale: 2), stageFrame: stage)
        #expect(rig.controller.state == .failed)
    }

    @Test func aRecorderThatWontStartFailsAndLogs() async {
        let rig = Rig()
        rig.recorder.startError = DrawingVideoError.windowNotCapturable
        rig.controller.start(window: window, stageFrame: stage)
        await rig.controller.downloadTask?.value
        #expect(rig.controller.state == .failed)
        #expect(rig.recording == [true, false])
        #expect(rig.log.messages.last == "drawing video: recording did not start: windowNotCapturable")
        #expect(rig.player.calls.isEmpty)
    }

    @Test func aRecorderThatProducesNothingFails() async {
        let rig = Rig()
        rig.recorder.output = nil
        rig.controller.start(window: window, stageFrame: stage)
        await rig.controller.downloadTask?.value
        #expect(rig.controller.state == .failed)
        #expect(rig.recording == [true, false])
        #expect(!rig.analytics.actions.contains(.drawingDownloaded))
    }

    @Test func cancellingDuringTheWaitStopsCleanly() async {
        let rig = Rig()
        rig.sleep.onSleep = { _ in
            withUnsafeCurrentTask { $0?.cancel() }
            throw CancellationError()
        }
        rig.controller.start(window: window, stageFrame: stage)
        await rig.controller.downloadTask?.value
        #expect(rig.recording == [true, false])
        #expect(rig.player.calls == [.pause, .seek(0)])
        #expect(rig.controller.state == .recording, "no save, no failure: the view is going away")
    }

    @Test func cancelStopsTheRecorder() async {
        let rig = Rig()
        rig.sleep.onSleep = { _ in
            await MainActor.run { rig.controller.cancel() }
            throw CancellationError()
        }
        rig.controller.start(window: window, stageFrame: stage)
        await rig.controller.downloadTask?.value
        #expect(rig.recorder.calls.contains(.cancel))
    }

    @Test func aSavedVideoIsShownInFinderInsteadOfRecordingAgain() async {
        let rig = Rig()
        rig.controller.buttonTapped(window: window, stageFrame: stage)
        await rig.controller.downloadTask?.value
        let calls = rig.recorder.calls.count
        rig.controller.buttonTapped(window: window, stageFrame: stage)
        #expect(rig.revealed == [rig.folder.file("How tides work.mp4")])
        #expect(rig.recorder.calls.count == calls)
    }

    @Test func aFailedAttemptCanBeRetried() async {
        let rig = Rig()
        rig.controller.buttonTapped(window: nil, stageFrame: stage)
        #expect(rig.controller.state == .failed)
        rig.controller.buttonTapped(window: window, stageFrame: stage)
        #expect(rig.controller.state == .recording)
        await rig.controller.downloadTask?.value
    }
}
