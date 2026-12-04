import HelpiiSound
import CoreGraphics
import Foundation
import QuartzCore
import Testing
@testable import LessonsKit

@MainActor
@Suite("Replay clock")
struct LessonPlaybackClockTests {
    private func make() -> (LessonPlaybackClock, ManualTime, ManualTimers) {
        let time = ManualTime(1000)
        let timers = ManualTimers(time: time)
        return (LessonPlaybackClock(now: time.closure, timers: timers), time, timers)
    }

    @Test func startsPausedAtZero() {
        let (clock, _, _) = make()
        #expect(clock.isPaused)
        #expect(clock.time == 0)
    }

    @Test func runningTimeIsHostTimeLessOrigin() {
        let (clock, time, _) = make()
        clock.play()
        #expect(!clock.isPaused)
        time.advance(2.5)
        #expect(clock.time == 2.5)
    }

    @Test func pauseHoldsAndPlayCarriesOn() {
        let (clock, time, _) = make()
        clock.play()
        time.advance(2)
        clock.pause()
        time.advance(100)
        #expect(clock.time == 2)
        clock.play()
        time.advance(1)
        #expect(clock.time == 3)
    }

    @Test func eventsFireWhenTheirTimeComesInOrder() {
        let (clock, _, timers) = make()
        var fired: [String] = []
        clock.schedule(at: 2) { fired.append("two") }
        clock.schedule(at: 1) { fired.append("one") }
        clock.play()
        timers.advance(by: 0.5)
        #expect(fired.isEmpty)
        timers.advance(by: 0.6)
        #expect(fired == ["one"])
        timers.advance(by: 1)
        #expect(fired == ["one", "two"])
    }

    @Test func nothingFiresWhilePaused() {
        let (clock, _, timers) = make()
        var fired = false
        clock.schedule(at: 1) { fired = true }
        timers.advance(by: 5)
        #expect(!fired)
        #expect(timers.pending.isEmpty, "no wake timer while paused")
    }

    @Test func pausingDropsTheWakeAndPlayingReArmsIt() {
        let (clock, _, timers) = make()
        var fired = false
        clock.schedule(at: 1) { fired = true }
        clock.play()
        #expect(timers.pending.count == 1)
        timers.advance(by: 0.5)
        clock.pause()
        #expect(timers.pending.isEmpty)
        timers.advance(by: 10)
        #expect(!fired)
        clock.play()
        timers.advance(by: 0.5)
        #expect(fired)
    }

    @Test func aWakeSlightlyEarlyStillRunsAnEventWithinTheSlack() {
        let (clock, time, timers) = make()
        var fired = false
        clock.schedule(at: 1) { fired = true }
        clock.play()
        // A timer firing 0.4 ms ahead of the event is accepted by the drain.
        let wake = timers.pending[0]
        time.set(1000 + 1 - 0.0004)
        wake.action()
        #expect(fired)
    }

    @Test func aWakeTooEarlyDoesNotRunTheEventButReArms() {
        let (clock, time, timers) = make()
        var fired = false
        clock.schedule(at: 1) { fired = true }
        clock.play()
        let wake = timers.pending[0]
        time.set(1000 + 0.5)
        wake.action()
        #expect(!fired)
        timers.advance(by: 0.6)
        #expect(fired)
    }

    @Test func seekRunsDueEventsInOrderWithTheHeldTimeWalkingForward() {
        let (clock, _, _) = make()
        var seen: [Double] = []
        clock.schedule(at: 3) { seen.append(clock.time) }
        clock.schedule(at: 1) { seen.append(clock.time) }
        clock.schedule(at: 9) { seen.append(clock.time) }
        clock.seek(to: 4)
        #expect(seen == [1, 3])
        #expect(clock.time == 4)
        #expect(clock.isPaused)
    }

    @Test func seekWhileRunningResumesAtTheTarget() {
        let (clock, time, _) = make()
        clock.play()
        time.advance(1)
        var fired = false
        clock.schedule(at: 2) { fired = true }
        clock.seek(to: 5)
        #expect(fired)
        #expect(!clock.isPaused)
        #expect(clock.time == 5)
        time.advance(1)
        #expect(clock.time == 6)
    }

    @Test func eventsAddedByAnEventDuringASeekAlsoRun() {
        let (clock, _, _) = make()
        var order: [Int] = []
        clock.schedule(at: 1) {
            order.append(1)
            clock.schedule(at: 2) { order.append(2) }
        }
        clock.seek(to: 3)
        #expect(order == [1, 2])
    }

    @Test func aPauseInsideASeekEventDoesNotStopTheSeek() {
        let (clock, time, _) = make()
        clock.play()
        var second = false
        clock.schedule(at: 1) { clock.pause() }
        clock.schedule(at: 2) { second = true }
        clock.seek(to: 3)
        #expect(second)
        #expect(!clock.isPaused, "the seek restores the running state it found")
        time.advance(1)
        #expect(clock.time == 4)
    }

    @Test func resetDropsEventsAndPausesAtZero() {
        let (clock, time, timers) = make()
        var fired = false
        clock.schedule(at: 1) { fired = true }
        clock.play()
        time.advance(0.5)
        clock.reset()
        #expect(clock.isPaused)
        #expect(clock.time == 0)
        clock.play()
        timers.advance(by: 5)
        #expect(!fired)
    }

    @Test func cancelRemovesOneEvent() {
        let (clock, _, _) = make()
        var fired: [Int] = []
        let token = clock.schedule(at: 1) { fired.append(1) }
        clock.schedule(at: 2) { fired.append(2) }
        clock.cancel(token)
        clock.seek(to: 3)
        #expect(fired == [2])
    }

    @Test func tokensCountUp() {
        let (clock, _, _) = make()
        let first = clock.schedule(at: 1) {}
        let second = clock.schedule(at: 1) {}
        #expect(first == 1)
        #expect(second == 2)
    }

    @Test func followingLayersArePinnedToTheClock() {
        let (clock, time, _) = make()
        let layer = CALayer()
        clock.follow(layer)
        #expect(layer.speed == 0)
        #expect(layer.timeOffset == 0)

        clock.seek(to: 2)
        #expect(layer.speed == 0)
        #expect(layer.beginTime == 0)
        #expect(layer.timeOffset == 2)

        time.set(1000)
        clock.play()
        #expect(layer.speed == 1)
        #expect(layer.timeOffset == 0)
        #expect(layer.beginTime == 1000 - 2, "local layer time equals clock time")

        time.advance(1)
        clock.pause()
        #expect(layer.speed == 0)
        #expect(layer.timeOffset == 3)
    }
}

@MainActor
@Suite("Inline player")
struct InlinePlayerTests {
    @MainActor private final class Rig {
        let folder = TemporaryFolder()
        let time = ManualTime(1000)
        let timers: ManualTimers
        let factory = FakeFactory()
        let log = LogRecorder()
        let defaults: UserDefaults
        let suite = "lessonskit-tests-\(UUID().uuidString)"

        init() {
            timers = ManualTimers(time: time)
            defaults = UserDefaults(suiteName: suite)!
        }

        deinit {
            defaults.removePersistentDomain(forName: suite)
        }

        func player(_ lesson: HelpiiLesson = Fixtures.lesson(), withFiles: Bool = true) -> HelpiiLessonInlinePlayer? {
            let stored = Fixtures.storedLesson(lesson, in: folder, withFiles: withFiles)
            return HelpiiLessonInlinePlayer(stored: stored, factory: factory, timers: timers, now: time.closure, defaults: defaults, log: log.closure)
        }

        var engine: FakeEngine { factory.engine }
        var audio: FakeAudio { factory.audio }
    }

    private func audioPlays(_ audio: FakeAudio) -> [TimeInterval] {
        audio.calls.compactMap { if case let .play(at) = $0 { at } else { nil } }
    }

    @Test func missingFilesFailInitAndLog() {
        let rig = Rig()
        #expect(rig.player(withFiles: false) == nil)
        #expect(rig.log.messages.last == "drawing playback: \"How tides work\" is missing its files")
    }

    @Test func initSetsUpLayersAndKeepsPenMasks() throws {
        let rig = Rig()
        rig.defaults.set("#FF0000", forKey: "overlayCursorColorHex")
        let player = try #require(rig.player())

        #expect(!rig.engine.removesFinishedPenMasks)
        #expect(player.contentLayer.bounds == CGRect(x: 0, y: 0, width: 1440, height: 900))
        #expect(player.contentLayer.masksToBounds)
        #expect(player.contentLayer.backgroundColor == CGColor(gray: 1, alpha: 1))
        let layers = try #require(player.contentLayer.sublayers)
        #expect(layers.count == 3)
        #expect(layers[0].contentsGravity == .resizeAspectFill)
        #expect(layers[0].contents != nil, "the screenshot is the backdrop")
        #expect(layers[1] === rig.engine.stageLayer)
        #expect(layers[2] === rig.factory.penCursor.layer)
        #expect(rig.factory.penCursor.colorHex == "#FF0000")
        #expect(rig.factory.penCursor.displaySize == CGSize(width: 1440, height: 900))
        #expect(rig.engine.stageLayer.speed == 0, "the stage follows the paused clock")
        #expect(rig.factory.penCursor.layer.speed == 0)
        #expect(rig.factory.audioURL == nil, "no narration, no player")
    }

    @Test func narrationIsLoadedAndPrepared() throws {
        let rig = Rig()
        let player = try #require(rig.player(Fixtures.lesson(hasNarration: true)))
        #expect(rig.factory.audioURL == player.stored.narrationURL)
        #expect(rig.audio.calls == [.prepare])
    }

    @Test func aFailedEngineLoadLeavesThePlayerUnloaded() throws {
        let rig = Rig()
        rig.engine.loads = false
        let player = try #require(rig.player())
        #expect(!player.load())
        #expect(!player.isLoaded)
        player.play()
        #expect(!player.isPlaying, "play needs a loaded engine")
    }

    @Test func loadBuildsAtZeroFeedingTheWholeProgram() throws {
        let rig = Rig()
        let player = try #require(rig.player())
        #expect(player.load())
        #expect(player.isLoaded)
        #expect(player.load(), "loading again is harmless")
        #expect(rig.engine.calls == [
            .load,
            .clear,
            .beginStream(width: 1440, scale: 2, canvasWidth: 1280, canvasHeight: 800),
            .feed("say('hi')\n", done: true),
        ])
        #expect(rig.factory.penCursor.resets == 1)
        #expect(rig.engine.stageLayer.position == CGPoint(x: 0, y: 0), "display height less stage height")
        #expect(!player.isPlaying)
        #expect(player.progress.position == 0)
    }

    @Test func aBackingScaleOfTwoEvenOnOtherScreens() {
        #expect(HelpiiLessonInlinePlayer.backingScale == 2)
    }

    @Test func playReleasesLinesOnTimeAndFinishesAtDuration() throws {
        let rig = Rig()
        let player = try #require(rig.player(Fixtures.lesson(lines: [
            .init(text: "a", start: 0.5, length: 2),
            .init(text: "b", start: 3),
        ], duration: 5, hasNarration: true)))
        player.load()
        player.play()
        #expect(player.isPlaying)
        #expect(rig.audio.currentTime == 0)
        #expect(audioPlays(rig.audio) == [0])

        rig.timers.advance(by: 0.6)
        #expect(player.currentBeat == 0)
        #expect(rig.engine.calls.suffix(2) == [.line(0), .lineLength(0, 2)])

        rig.timers.advance(by: 2.5)
        #expect(player.currentBeat == 1)
        #expect(rig.engine.calls.last == .line(1), "no length, no duration call")

        rig.timers.advance(by: 2)
        #expect(player.hasEnded)
        #expect(!player.isPlaying)
        #expect(rig.engine.calls.last == .finish)
        #expect(player.clock.isPaused)
        #expect(player.progress.position == 5)
        #expect(rig.audio.calls.last == .pause)
    }

    @Test func progressTicksFifteenTimesASecond() throws {
        let rig = Rig()
        let player = try #require(rig.player())
        player.load()
        player.play()
        #expect(isClose(HelpiiLessonInlinePlayer.progressInterval, 1.0 / 15))
        rig.timers.advance(by: 1.01 / 15)
        #expect(isClose(player.progress.position, 1.0 / 15, accuracy: 1e-6))
        rig.timers.advance(by: 1)
        #expect(isClose(player.progress.position, 16.0 / 15, accuracy: 1e-6))
    }

    @Test func progressStopsOnceTheLessonEnds() throws {
        let rig = Rig()
        let player = try #require(rig.player())
        player.load()
        player.play()
        rig.timers.advance(by: 100)
        #expect(player.progress.position == 5.8)
        #expect(rig.timers.pending.isEmpty, "no timers left running")
    }

    @Test func pauseHoldsEverythingAndStopsSounds() throws {
        let rig = Rig()
        let player = try #require(rig.player(Fixtures.lesson(hasNarration: true)))
        player.load()
        player.play()
        rig.timers.advance(by: 1)
        player.pause()
        #expect(!player.isPlaying)
        #expect(rig.engine.calls.last == .stopSounds)
        #expect(rig.audio.calls.last == .pause)
        #expect(isClose(player.progress.position, 1, accuracy: 1e-6))
        let beat = player.currentBeat
        rig.timers.advance(by: 10)
        #expect(player.currentBeat == beat, "nothing moves while paused")
        #expect(isClose(player.progress.position, 1, accuracy: 1e-6))
    }

    @Test func pausingWhenNotPlayingDoesNothing() throws {
        let rig = Rig()
        let player = try #require(rig.player())
        player.load()
        let before = rig.engine.calls
        player.pause()
        #expect(rig.engine.calls == before)
    }

    @Test func toggleFlips() throws {
        let rig = Rig()
        let player = try #require(rig.player())
        player.load()
        player.togglePlayback()
        #expect(player.isPlaying)
        player.togglePlayback()
        #expect(!player.isPlaying)
    }

    @Test func playAfterTheEndRebuildsFromZero() throws {
        let rig = Rig()
        let player = try #require(rig.player())
        player.load()
        player.play()
        rig.timers.advance(by: 6)
        #expect(player.hasEnded)
        player.play()
        #expect(!player.hasEnded)
        #expect(player.currentBeat == nil)
        #expect(isClose(player.clock.time, 0, accuracy: 1e-6))
        #expect(player.isPlaying)
        rig.timers.advance(by: 0.6)
        #expect(player.currentBeat == 0)
    }

    @Test func seekWhilePausedRebuildsAndReleasesDueLines() throws {
        let rig = Rig()
        let player = try #require(rig.player())
        player.load()
        rig.engine.calls = []
        player.seek(to: 3.5)
        #expect(rig.engine.calls == [
            .clear,
            .beginStream(width: 1440, scale: 2, canvasWidth: 1280, canvasHeight: 800),
            .feed("say('hi')\n", done: true),
            .line(0),
            .lineLength(0, 2),
            .line(1),
            .lineLength(1, 2),
        ])
        #expect(player.currentBeat == 1)
        #expect(player.progress.position == 3.5)
        #expect(player.clock.time == 3.5)
        #expect(!player.isPlaying)
    }

    @Test func seekWhilePlayingKeepsPlayingFromThere() throws {
        let rig = Rig()
        let player = try #require(rig.player(Fixtures.lesson(hasNarration: true)))
        player.load()
        player.play()
        rig.timers.advance(by: 1)
        player.seek(to: 2)
        #expect(player.isPlaying)
        #expect(isClose(player.clock.time, 2, accuracy: 1e-6))
        #expect(rig.audio.currentTime == 2)
        #expect(audioPlays(rig.audio) == [0, 2])
        rig.timers.advance(by: 1.1)
        #expect(player.currentBeat == 1, "line 1 starts at 3")
    }

    @Test func seekClampsToTheLesson() throws {
        let rig = Rig()
        let player = try #require(rig.player())
        player.load()
        player.seek(to: -5)
        #expect(player.progress.position == 0)
        player.seek(to: 100)
        #expect(player.progress.position == 5.8)
        #expect(player.hasEnded, "the end event is due by then")
    }

    @Test func seekBeforeLoadDoesNothing() throws {
        let rig = Rig()
        let player = try #require(rig.player())
        player.seek(to: 2)
        #expect(rig.engine.calls.isEmpty)
    }

    @Test func seekToBeatGoesToTheLineStartAndIgnoresBadIndices() throws {
        let rig = Rig()
        let player = try #require(rig.player())
        player.load()
        player.seek(toBeat: 1)
        #expect(player.progress.position == 3)
        player.seek(toBeat: 9)
        #expect(player.progress.position == 3)
        player.seek(toBeat: -1)
        #expect(player.progress.position == 3)
    }

    @Test func stopTearsDown() throws {
        let rig = Rig()
        let player = try #require(rig.player(Fixtures.lesson(hasNarration: true)))
        player.load()
        player.play()
        rig.timers.advance(by: 1)
        player.stop()
        #expect(!player.isPlaying)
        #expect(rig.audio.calls.last == .stop)
        #expect(rig.engine.calls.last == .clear)
        #expect(player.clock.time == 0)
        #expect(player.clock.isPaused)
    }

    @Test func soundCaptureHooksTheEngineAndHandsBackItems() throws {
        let rig = Rig()
        let player = try #require(rig.player())
        let item = DrawingSoundItem.event(DrawingSoundEventItem(soundID: "tada", beginTime: 1, gain: 1))
        rig.engine.onSoundsScheduled?([item])
        #expect(player.endSoundCapture().isEmpty, "nothing before capture begins")
        player.beginSoundCapture()
        rig.engine.onSoundsScheduled?([item, item])
        #expect(player.endSoundCapture() == [item, item])
        #expect(rig.engine.onSoundsScheduled == nil, "unhooked")
        #expect(player.endSoundCapture().isEmpty, "the store is gone")
    }

    @Test func photosResolveAgainstTheLessonsOwnFolder() async throws {
        let rig = Rig()
        let player = try #require(rig.player())
        try FileManager.default.createDirectory(at: player.stored.photosURL, withIntermediateDirectories: true)
        try LessonJPEG.encode(Fixtures.image(), maximumWidth: 100)!.write(to: player.stored.photosURL.appendingPathComponent("eiffel-tower.jpg"))

        let provider = try #require(rig.engine.photoImageProvider)
        let found: CGImage? = await withCheckedContinuation { continuation in
            provider("Eiffel Tower") { continuation.resume(returning: $0) }
        }
        #expect(found != nil)
        let missing: CGImage? = await withCheckedContinuation { continuation in
            provider("no such photo") { continuation.resume(returning: $0) }
        }
        #expect(missing == nil)
    }
}

/// The canvas a full-screen player drives.
@MainActor
final class FakeReplayCanvas: LessonReplayCanvas {
    enum Call: Equatable {
        case open
        case release(Int, at: TimeInterval)
        case duration(Int, Double)
        case finish(at: TimeInterval)
        case cancel
        case end
    }

    var isReplayingLesson = false
    var onReplayClick: (() -> Void)?
    var activeStreamTask: Task<Void, Never>?
    var opens = true
    var request: LessonReplayRequest?
    var calls: [Call] = []
    var time: ManualTime?

    func openReplay(_ request: LessonReplayRequest) -> Bool {
        guard opens else { return false }
        self.request = request
        isReplayingLesson = true
        calls.append(.open)
        return true
    }

    func releaseLine(_ index: Int) {
        calls.append(.release(index, at: time?.now ?? 0))
    }

    func setLineDuration(_ index: Int, seconds: Double) {
        calls.append(.duration(index, seconds))
    }

    func finishProgram() {
        calls.append(.finish(at: time?.now ?? 0))
    }

    func cancelStream() {
        calls.append(.cancel)
        activeStreamTask?.cancel()
        activeStreamTask = nil
    }

    func endReplay() {
        calls.append(.end)
        isReplayingLesson = false
    }
}

@MainActor
@Suite("Full-screen replay")
struct FullScreenPlayerTests {
    @MainActor private final class Rig {
        let folder = TemporaryFolder()
        let time = ManualTime(1000)
        let canvas = FakeReplayCanvas()
        let screens = FakeScreens()
        let audio = FakeAudio()
        let log = LogRecorder()
        let sleep: ManualSleep
        let player: HelpiiLessonPlayer

        init() {
            sleep = ManualSleep(time: time)
            canvas.time = time
            let audio = audio
            player = HelpiiLessonPlayer(
                canvas: canvas,
                screens: screens,
                makeAudioPlayer: { _ in audio },
                now: time.closure,
                sleep: sleep.closure,
                log: log.closure
            )
        }
    }

    private let lesson = Fixtures.lesson(
        lines: [.init(text: "a", start: 0.5, length: 2), .init(text: "b", start: 3), .init(text: "c", start: 4, length: 0)],
        duration: 6,
        hasNarration: true
    )

    @Test func theTimelineFollowsTheTable() async throws {
        let rig = Rig()
        let stored = Fixtures.storedLesson(lesson, in: rig.folder)
        rig.player.play(stored)
        #expect(rig.player.playingLessonID == lesson.id)
        #expect(rig.player.isPlaying)
        await rig.canvas.activeStreamTask?.value

        let t0 = 1000 + 0.3
        #expect(rig.canvas.calls == [
            .open,
            .release(0, at: t0 + 0.5),
            .duration(0, 2),
            .release(1, at: t0 + 3),
            .release(2, at: t0 + 4),  // a length of 0 sets no duration
            .finish(at: t0 + 6),
            .cancel,
            .end,
        ])
        #expect(rig.sleep.recorded.first == 0.3)
        #expect(rig.sleep.recorded.last == 3.5)
        #expect(rig.audio.calls == [.prepare, .play(at: 0), .stop])
        #expect(rig.player.playingLessonID == nil)
    }

    @Test func missingFilesLogAndOpenNothing() {
        let rig = Rig()
        let stored = Fixtures.storedLesson(lesson, in: rig.folder, withFiles: false)
        rig.player.play(stored)
        #expect(rig.canvas.calls.isEmpty)
        #expect(rig.log.messages.last == "lesson replay: \"How tides work\" is missing its files")
    }

    @Test func noScreenStopsSilently() {
        let rig = Rig()
        rig.screens.screens = []
        rig.screens.mainScreen = nil
        rig.player.play(Fixtures.storedLesson(lesson, in: rig.folder))
        #expect(rig.canvas.calls.isEmpty)
        #expect(rig.log.messages.isEmpty)
    }

    @Test func aCanvasThatWontOpenLogs() {
        let rig = Rig()
        rig.canvas.opens = false
        rig.player.play(Fixtures.storedLesson(lesson, in: rig.folder))
        #expect(rig.player.playingLessonID == nil)
        #expect(rig.log.messages.last == "lesson replay: canvas failed to open")
    }

    @Test func theScreenIsGivenElseUnderTheMouseElseMain() {
        let rig = Rig()
        let given = LessonScreen(frame: CGRect(x: 2000, y: 0, width: 800, height: 600), visibleFrame: .zero)
        let other = LessonScreen(frame: CGRect(x: -1000, y: 0, width: 1000, height: 800), visibleFrame: .zero)
        rig.screens.screens = [Fixtures.screen, other]
        let stored = Fixtures.storedLesson(lesson, in: rig.folder)

        rig.player.play(stored, on: given)
        #expect(rig.canvas.request?.screen == given)

        rig.screens.mouseLocation = CGPoint(x: -500, y: 100)
        rig.player.play(stored)
        #expect(rig.canvas.request?.screen == other)

        rig.screens.mouseLocation = CGPoint(x: 50_000, y: 0)
        rig.player.play(stored)
        #expect(rig.canvas.request?.screen == Fixtures.screen, "main")
    }

    @Test func aNormalReplayUsesTheScreenshotForBothEngineAndBackdrop() throws {
        let rig = Rig()
        let stored = Fixtures.storedLesson(lesson, in: rig.folder, program: "say('x')")
        rig.player.play(stored)
        let request = try #require(rig.canvas.request)
        #expect(request.program == "say('x')")
        #expect(request.screenJPEG == (try Data(contentsOf: stored.screenURL)))
        #expect(request.backdrop != nil)
        #expect(request.canvasWidth == 1280)
        #expect(request.canvasHeight == 800)
        #expect(request.photosFolderURL == stored.photosURL)
        #expect(rig.log.messages.last == "lesson replay: \"How tides work\" (3 lines, 6.0 s)")
    }

    @Test func theWhiteBoardFeedsAWhitePageAndNoBackdrop() throws {
        let rig = Rig()
        let stored = Fixtures.storedLesson(lesson, in: rig.folder)
        rig.player.play(stored, whiteBoard: true)
        let request = try #require(rig.canvas.request)
        #expect(request.backdrop == nil, "the layer's white background shows")
        let page = try #require(LessonJPEG.decode(request.screenJPEG))
        #expect(page.width == 1280)
        #expect(page.height == 800)
        #expect(pixel(rgba(of: page), x: 100, yFromBottom: 100).r >= 254)
        #expect(rig.log.messages.last == "lesson replay: \"How tides work\" (3 lines, 6.0 s) on the white board")
    }

    @Test func aClickStopsTheReplay() throws {
        let rig = Rig()
        rig.player.play(Fixtures.storedLesson(lesson, in: rig.folder))
        let click = try #require(rig.canvas.onReplayClick)
        click()
        #expect(rig.player.playingLessonID == nil)
        #expect(rig.canvas.calls.suffix(2) == [.cancel, .end])
        #expect(rig.audio.calls.last == .stop)
    }

    @Test func stopWithNothingPlayingStillEndsAReplayLeftOnTheCanvas() {
        let rig = Rig()
        rig.player.stop()
        #expect(rig.canvas.calls.isEmpty)
        rig.canvas.isReplayingLesson = true
        rig.player.stop()
        #expect(rig.canvas.calls == [.cancel, .end])
    }

    @Test func playingAgainStopsWhatWasPlaying() {
        let rig = Rig()
        let stored = Fixtures.storedLesson(lesson, in: rig.folder)
        rig.player.play(stored)
        rig.player.play(stored)
        #expect(rig.canvas.calls == [.open, .cancel, .end, .open])
    }

    @Test func noNarrationPlaysSilently() async {
        let rig = Rig()
        rig.player.play(Fixtures.storedLesson(Fixtures.lesson(hasNarration: false), in: rig.folder))
        await rig.canvas.activeStreamTask?.value
        #expect(rig.audio.calls.isEmpty)
    }

    /// Cancelling the stream from outside lets go of the id and audio and leaves the canvas to whoever cancelled it.
    @Test func cancellationFromOutsideReleasesTheIDAndAudioOnly() async {
        let rig = Rig()
        rig.player.play(Fixtures.storedLesson(lesson, in: rig.folder))
        rig.sleep.onSleep = { index in
            if index == 1 {
                withUnsafeCurrentTask { $0?.cancel() }
                throw CancellationError()
            }
        }
        await rig.canvas.activeStreamTask?.value
        #expect(rig.player.playingLessonID == nil)
        #expect(rig.audio.calls.last == .stop)
        #expect(rig.canvas.calls == [.open], "no line released, no end replay")
    }
}

@MainActor
final class FakeReplaySurface: LessonReplaySurface {
    enum Call: Equatable {
        case cancelStream
        case prepare(URL)
        case begin(CGRect, Int, Int)
        case present(CGRect)
        case feed(String)
        case release(Int)
        case duration(Int, Double)
        case finish
        case clear(fade: Bool)
        case ignoresMouse(Bool)
        case addMonitor
        case removeMonitor
    }

    var rootLayer: CALayer? = CALayer()
    var stageLayer: CALayer? = CALayer()
    var activeStreamTask: Task<Void, Never>?
    var begins = true
    var calls: [Call] = []
    var clickHandler: (() -> Void)?
    let monitor = NSObject()

    func cancelStream() {
        calls.append(.cancelStream)
    }

    func prepareForReplay(photosFolderURL: URL) {
        calls.append(.prepare(photosFolderURL))
    }

    func beginReplayStream(screen: LessonScreen, canvasWidth: Int, canvasHeight: Int, screenJPEG: Data) -> Bool {
        calls.append(.begin(screen.frame, canvasWidth, canvasHeight))
        return begins
    }

    func presentForReplay(screen: LessonScreen) {
        calls.append(.present(screen.frame))
    }

    func feedWholeProgram(_ program: String) {
        calls.append(.feed(program))
    }

    func releaseLine(_ index: Int) {
        calls.append(.release(index))
    }

    func setLineDuration(_ index: Int, seconds: Double) {
        calls.append(.duration(index, seconds))
    }

    func finishProgram() {
        calls.append(.finish)
    }

    func clear(fade: Bool) {
        calls.append(.clear(fade: fade))
    }

    func setIgnoresMouseEvents(_ ignores: Bool) {
        calls.append(.ignoresMouse(ignores))
    }

    func addClickMonitor(_ handler: @escaping () -> Void) -> AnyObject? {
        calls.append(.addMonitor)
        clickHandler = handler
        return monitor
    }

    func removeClickMonitor(_ monitor: AnyObject) {
        calls.append(.removeMonitor)
        clickHandler = nil
    }
}

@MainActor
@Suite("Canvas replay mode")
struct CanvasReplayModeTests {
    @MainActor private final class Rig {
        let time = ManualTime(1000)
        let timers: ManualTimers
        let surface = FakeReplaySurface()
        let log = LogRecorder()
        let mode: LessonCanvasReplayMode

        init() {
            timers = ManualTimers(time: time)
            surface.stageLayer?.bounds = CGRect(x: 0, y: 0, width: 1440, height: 600)
            mode = LessonCanvasReplayMode(surface: surface, timers: timers, log: log.closure)
        }

        func request(backdrop: CGImage? = Fixtures.image()) -> LessonReplayRequest {
            LessonReplayRequest(
                program: "say('x')",
                screenJPEG: Fixtures.jpeg(),
                backdrop: backdrop,
                canvasWidth: 1280,
                canvasHeight: 800,
                screen: Fixtures.screen,
                photosFolderURL: URL(fileURLWithPath: "/lesson/photos")
            )
        }
    }

    @Test func openRunsItsStepsInOrder() {
        let rig = Rig()
        #expect(rig.mode.openReplay(rig.request()))
        #expect(rig.mode.isReplayingLesson)
        #expect(rig.surface.calls == [
            .prepare(URL(fileURLWithPath: "/lesson/photos")),
            .begin(Fixtures.screen.frame, 1280, 800),
            .present(Fixtures.screen.frame),
            .addMonitor,
            .feed("say('x')"),
        ])
        #expect(rig.log.messages.last?.hasPrefix("lesson replay opened: 1280x800 on ") == true)
    }

    @Test func aFailedStreamOpensNothing() {
        let rig = Rig()
        rig.surface.begins = false
        #expect(!rig.mode.openReplay(rig.request()))
        #expect(!rig.mode.isReplayingLesson)
        #expect(rig.mode.replayBackdropLayer == nil)
    }

    @Test func theBackdropGoesUnderEverythingAndRevealsOverPoint28() throws {
        let rig = Rig()
        let root = try #require(rig.surface.rootLayer)
        let existing = CALayer()
        root.addSublayer(existing)
        let picture = Fixtures.image()
        #expect(rig.mode.openReplay(rig.request(backdrop: picture)))

        let backdrop = try #require(rig.mode.replayBackdropLayer)
        #expect(root.sublayers?.first === backdrop)
        #expect(backdrop.frame == CGRect(x: 0, y: 0, width: 1440, height: 900))
        #expect(backdrop.contents != nil)
        #expect(backdrop.contentsGravity == .resizeAspectFill)
        #expect(backdrop.backgroundColor == CGColor(gray: 1, alpha: 1))
        #expect(backdrop.opacity == 1)

        let reveal = try #require(backdrop.animation(forKey: "reveal") as? CABasicAnimation)
        #expect(reveal.keyPath == "opacity")
        #expect(reveal.fromValue as? Int == 0)
        #expect(reveal.toValue as? Int == 1)
        #expect(reveal.duration == 0.28)

        // Screen height 900 less stage height 600.
        #expect(rig.surface.stageLayer?.position == CGPoint(x: 0, y: 300))
    }

    @Test func aWhiteBoardBackdropHasNoPicture() throws {
        let rig = Rig()
        #expect(rig.mode.openReplay(rig.request(backdrop: nil)))
        let backdrop = try #require(rig.mode.replayBackdropLayer)
        #expect(backdrop.contents == nil)
        #expect(backdrop.backgroundColor == CGColor(gray: 1, alpha: 1))
    }

    @Test func clicksReachTheHandlerOnlyDuringAReplay() throws {
        let rig = Rig()
        var clicks = 0
        rig.mode.onReplayClick = { clicks += 1 }
        #expect(rig.mode.openReplay(rig.request()))
        let handler = try #require(rig.surface.clickHandler)
        handler()
        #expect(clicks == 1)
        rig.mode.endReplay()
        rig.timers.advance(by: 0.5)
        handler()
        #expect(clicks == 1)
    }

    @Test func endFadesTheBackdropClearsAnimatedAndTearsDownAfterPointFive() throws {
        let rig = Rig()
        #expect(rig.mode.openReplay(rig.request()))
        rig.mode.onReplayClick = {}
        let root = try #require(rig.surface.rootLayer)
        let backdrop = try #require(rig.mode.replayBackdropLayer)
        rig.surface.calls = []

        rig.mode.endReplay()
        #expect(backdrop.opacity == 0)
        let fade = try #require(backdrop.animation(forKey: "fade") as? CABasicAnimation)
        #expect(fade.toValue as? Int == 0)
        #expect(fade.duration == 0.45)
        #expect(rig.surface.calls == [.clear(fade: true)])
        #expect(rig.mode.isReplayingLesson, "the mode lasts through the fade")

        rig.timers.advance(by: 0.49)
        #expect(rig.mode.isReplayingLesson)
        rig.timers.advance(by: 0.02)
        #expect(!rig.mode.isReplayingLesson)
        #expect(rig.mode.onReplayClick == nil)
        #expect(rig.surface.calls == [.clear(fade: true), .removeMonitor, .ignoresMouse(true)])
        #expect(backdrop.superlayer == nil)
        #expect(backdrop.contents == nil)
        #expect(backdrop.animationKeys() == nil)
        #expect(root.sublayers?.contains(backdrop) != true)
    }

    @Test func endWhenNotReplayingDoesNothing() {
        let rig = Rig()
        rig.mode.endReplay()
        #expect(rig.surface.calls.isEmpty)
        #expect(rig.timers.pending.isEmpty)
    }

    @Test func aNewReplayDuringTheFadeKeepsItsBackdrop() throws {
        let rig = Rig()
        #expect(rig.mode.openReplay(rig.request()))
        rig.mode.endReplay()
        #expect(rig.mode.openReplay(rig.request()))
        rig.timers.advance(by: 1)
        #expect(rig.mode.isReplayingLesson)
        let backdrop = try #require(rig.mode.replayBackdropLayer)
        #expect(backdrop.superlayer != nil)
        #expect(backdrop.contents != nil)
    }

    @Test func linesAndFinishPassThrough() {
        let rig = Rig()
        rig.mode.releaseLine(2)
        rig.mode.setLineDuration(2, seconds: 1.5)
        rig.mode.finishProgram()
        rig.mode.cancelStream()
        #expect(rig.surface.calls == [.release(2), .duration(2, 1.5), .finish, .cancelStream])
    }
}
