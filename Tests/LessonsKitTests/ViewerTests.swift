import AppKit
import CoreGraphics
import Foundation
import SwiftUI
import Testing
@testable import LessonsKit

@Suite("Stage size")
struct StageSizeTests {
    /// S 1440×900, display 16:10: maxW 1240, availH 574, width 918.4.
    @Test func constrainedByHeight() {
        let size = DrawingWindowLayout.stageSize(screen: CGSize(width: 1440, height: 900), displayWidth: 1440, displayHeight: 900)
        #expect(size == CGSize(width: 918, height: 574))
    }

    /// S 3840×2160, display 16:9: capped at 1500 wide, 843.75 rounds to 844.
    @Test func cappedAt1500() {
        let size = DrawingWindowLayout.stageSize(screen: CGSize(width: 3840, height: 2160), displayWidth: 2560, displayHeight: 1440)
        #expect(size == CGSize(width: 1500, height: 844))
    }

    /// Narrow screen: S.w − 200 wins over the height limit.
    @Test func constrainedByScreenWidth() {
        let size = DrawingWindowLayout.stageSize(screen: CGSize(width: 1000, height: 900), displayWidth: 1000, displayHeight: 700)
        #expect(size == CGSize(width: 800, height: 560))
    }

    /// The height divides the unrounded width (100.4 / 0.4 = 251). Dividing the rounded 100 would give 250.
    @Test func heightUsesTheUnroundedWidth() {
        let size = DrawingWindowLayout.stageSize(screen: CGSize(width: 1000, height: 577), displayWidth: 400, displayHeight: 1000)
        #expect(size == CGSize(width: 100, height: 251))
    }

    @Test func zeroHeightFallsBackTo16By10() {
        let size = DrawingWindowLayout.stageSize(screen: CGSize(width: 1440, height: 900), displayWidth: 0, displayHeight: 0)
        #expect(size == CGSize(width: 918, height: 574))
    }

    @Test func viewerConstants() {
        #expect(DrawingWindowLayout.backdropOpacity == 0.82)
        #expect(DrawingWindowLayout.hiddenCardScale == 0.94)
        #expect(DrawingWindowLayout.appearSpringResponse == 0.38)
        #expect(DrawingWindowLayout.appearSpringDamping == 0.86)
        #expect(DrawingWindowLayout.exitDuration == 0.18)
        #expect(DrawingWindowLayout.exitOrderOutDelay == 0.22)
    }

    @Test func contentFitsCentred() {
        let fit = DrawingWindowLayout.contentFit(bounds: CGSize(width: 800, height: 600), content: CGSize(width: 1600, height: 1000))
        #expect(fit.scale == 0.5)
        #expect(fit.position == CGPoint(x: 0, y: 50))
    }
}

@Suite("Keys")
struct DrawingWindowKeyTests {
    @Test func escapeCloses() {
        #expect(DrawingWindowKey.action(keyCode: 0x35, isRecording: false) == .close)
        #expect(DrawingWindowKey.action(keyCode: 0x35, isRecording: true) == .close)
    }

    @Test func spaceTogglesUnlessRecordingAndIsConsumedEitherWay() {
        #expect(DrawingWindowKey.action(keyCode: 0x31, isRecording: false) == .togglePlayback)
        #expect(DrawingWindowKey.action(keyCode: 0x31, isRecording: true) == .ignore)
    }

    @Test func otherKeysPassThrough() {
        #expect(DrawingWindowKey.action(keyCode: 0x00, isRecording: false) == .passThrough)
    }
}

@Suite("Time labels")
struct LessonTimeFormatTests {
    @Test func positionFloorsAndNeverGoesNegative() {
        #expect(LessonTimeFormat.position(65.9) == "1:05")
        #expect(LessonTimeFormat.position(-3) == "0:00")
        #expect(LessonTimeFormat.position(0) == "0:00")
        #expect(LessonTimeFormat.position(600) == "10:00")
    }

    @Test func durationRounds() {
        #expect(LessonTimeFormat.duration(65.5) == "1:06")
        #expect(LessonTimeFormat.duration(65.4) == "1:05")
    }

    @Test func labelJoinsWithASlash() {
        #expect(LessonTimeFormat.label(position: 12, duration: 64) == "0:12 / 1:04")
    }
}

@Suite("Beat scrubber")
struct LessonScrubberTests {
    private let lines: [HelpiiLesson.Line] = [
        .init(text: "a", start: 0.5),
        .init(text: "b", start: 2),
        .init(text: "c", start: 5),
    ]

    @Test func spansAreProportionalAfterTheGaps() {
        let segments = LessonScrubberSegment.segments(lines: lines, duration: 8, totalWidth: 206)
        #expect(segments.map(\.start) == [0, 2, 5], "the first line's segment reaches back to zero")
        #expect(segments.map(\.end) == [2, 5, 8])
        #expect(segments.map(\.width) == [50, 75, 75])
        #expect(segments.map(\.text) == ["a", "b", "c"])
    }

    @Test func aVeryShortLineStaysVisible() {
        let segments = LessonScrubberSegment.segments(
            lines: [.init(text: "a", start: 0), .init(text: "b", start: 0.001), .init(text: "c", start: 50)],
            duration: 100,
            totalWidth: 106
        )
        #expect(segments[0].width == 4)
    }

    @Test func zeroDurationUsesTheFloor() {
        let segments = LessonScrubberSegment.segments(lines: [.init(text: "a", start: 0)], duration: 0, totalWidth: 100)
        #expect(segments[0].end == 0.1)
        #expect(segments[0].width == 100)
    }

    @Test func noRoomLeavesMinimumWidths() {
        let segments = LessonScrubberSegment.segments(lines: lines, duration: 8, totalWidth: 2)
        #expect(segments.allSatisfy { $0.width == 4 })
    }

    @Test func fillIsClampedAndGuardedAgainstAnEmptySpan() {
        let segment = LessonScrubberSegment(index: 0, start: 2, end: 4, width: 10, text: "")
        #expect(segment.fill(position: 1) == 0)
        #expect(segment.fill(position: 3) == 0.5)
        #expect(segment.fill(position: 9) == 1)
        let empty = LessonScrubberSegment(index: 0, start: 2, end: 2, width: 10, text: "")
        #expect(isClose(empty.fill(position: 2.005), 0.5, accuracy: 1e-9), "divides by the 0.01 floor")
    }
}

@Suite("Spoken caption")
struct SpokenCaptionTests {
    @Test func beforeTheFirstLineTheQuestionShowsInCurlyQuotes() {
        let lesson = Fixtures.lesson(question: "Why?")
        #expect(SpokenCaptionContent.make(lesson: lesson, beat: nil, position: 0) == .question("“Why?”"))
        #expect(SpokenCaptionContent.make(lesson: lesson, beat: 9, position: 0) == .question("“Why?”"), "an invalid beat too")
    }

    @Test func noQuestionMeansNothing() {
        let lesson = Fixtures.lesson(question: "")
        #expect(SpokenCaptionContent.make(lesson: lesson, beat: nil, position: 0) == .empty)
    }

    /// Length 4 s, 1 s in: fill 0.25. "one" spans 0 to 3/8, so 0.25 / 0.375. "three" hasn't begun.
    @Test func wordsFillByCharacterWeight() throws {
        let lesson = Fixtures.lesson(lines: [.init(text: "one three", start: 2, length: 4)])
        guard case let .words(words) = SpokenCaptionContent.make(lesson: lesson, beat: 0, position: 3) else {
            Issue.record("expected words")
            return
        }
        #expect(words.map(\.text) == ["one", "three"])
        #expect(isClose(words[0].progress, 0.25 / 0.375))
        #expect(words[1].progress == 0)
    }

    @Test func wordColoursRunFromGreyToWhite() {
        let start = SpokenCaptionContent.Word(text: "a", progress: 0)
        #expect(start.white == 0.56)
        #expect(start.opacity == 0.9)
        let end = SpokenCaptionContent.Word(text: "a", progress: 1)
        #expect(isClose(end.white, 1))
        #expect(isClose(end.opacity, 0.96))
    }

    @Test func withoutALengthTheNextLineSetsTheDuration() {
        let lesson = Fixtures.lesson(lines: [.init(text: "word", start: 1), .init(text: "next", start: 3)])
        guard case let .words(words) = SpokenCaptionContent.make(lesson: lesson, beat: 0, position: 2) else {
            Issue.record("expected words")
            return
        }
        #expect(words[0].progress == 0.5)
    }

    /// The last line with no length: 4 characters × 0.065 s.
    @Test func withoutEitherCharacterCountSetsTheDuration() {
        let lesson = Fixtures.lesson(lines: [.init(text: "word", start: 1)])
        guard case let .words(words) = SpokenCaptionContent.make(lesson: lesson, beat: 0, position: 1 + 0.13) else {
            Issue.record("expected words")
            return
        }
        #expect(isClose(words[0].progress, 0.5, accuracy: 1e-6))
    }

    @Test func aZeroLengthLineCountsAsFullySaid() {
        let lesson = Fixtures.lesson(lines: [.init(text: "word", start: 1, length: 0)])
        guard case let .words(words) = SpokenCaptionContent.make(lesson: lesson, beat: 0, position: 0) else {
            Issue.record("expected words")
            return
        }
        #expect(words[0].progress == 1)
    }
}

@Suite("Header tint")
struct LessonHeaderTintTests {
    private func grid(_ pixels: [(count: Int, rgb: (UInt8, UInt8, UInt8))]) -> [UInt8] {
        var bytes: [UInt8] = []
        var used = 0
        for pixel in pixels {
            for _ in 0..<pixel.count {
                bytes += [pixel.rgb.0, pixel.rgb.1, pixel.rgb.2, 255]
            }
            used += pixel.count
        }
        bytes += [UInt8](repeating: 0, count: max(0, 1024 - used) * 4)
        return bytes
    }

    @Test func aWhollyRedPictureGivesRedAtTheSaturationCap() throws {
        let tint = try #require(LessonHeaderTint.dominant(rgba: grid([(1024, (255, 0, 0))])))
        #expect(isClose(tint.hue, 0, accuracy: 1e-9))
        #expect(tint.saturation == 0.42)
        #expect(tint.brightness == 0.97)
    }

    @Test func blueGivesTwoThirds() throws {
        let tint = try #require(LessonHeaderTint.dominant(rgba: grid([(100, (0, 0, 255))])))
        #expect(isClose(tint.hue, 2.0 / 3, accuracy: 1e-9))
    }

    /// Weight per fully vivid pixel is 1, so 12 pixels stay under 12.288 and 13 pass.
    @Test func thePictureMustHaveEnoughColour() {
        #expect(LessonHeaderTint.dominant(rgba: grid([(12, (255, 0, 0))])) == nil)
        #expect(LessonHeaderTint.dominant(rgba: grid([(13, (255, 0, 0))])) != nil)
    }

    @Test func neutralsAndDarksDoNotVote() {
        #expect(LessonHeaderTint.dominant(rgba: grid([(1024, (128, 128, 128))])) == nil, "no chroma")
        #expect(LessonHeaderTint.dominant(rgba: grid([(1024, (28, 0, 0))])) == nil, "max 0.11 is under 0.12")
        #expect(LessonHeaderTint.dominant(rgba: grid([(1024, (200, 185, 185))])) == nil, "chroma 0.059 is under 0.08")
    }

    @Test func weightIsSaturationSquaredTimesBrightness() {
        // Saturation 0.502 at full brightness weighs 0.252 a pixel: 48 pixels give 12.09, 49 give 12.35.
        #expect(LessonHeaderTint.dominant(rgba: grid([(48, (255, 127, 127))])) == nil)
        #expect(LessonHeaderTint.dominant(rgba: grid([(49, (255, 127, 127))])) != nil)
    }

    /// Neighbouring buckets help a hue win: 7 + half of 12 = 13 passes though neither alone would decide it,
    /// and only the winner's own pixels set the result.
    @Test func neighboursSupportTheWinnerAtHalfWeightButDoNotMoveItsHue() throws {
        let cyan = (count: 12, rgb: (UInt8(0), UInt8(255), UInt8(255)))  // hue 0.5, bucket 12
        let next = (count: 7, rgb: (UInt8(0), UInt8(159), UInt8(255)))  // hue about 0.5625, bucket 13
        let tint = try #require(LessonHeaderTint.dominant(rgba: grid([cyan, next])))
        // Bucket 12 scores 12 + 3.5 = 15.5, bucket 13 scores 7 + 6 = 13.
        #expect(isClose(tint.hue, 0.5, accuracy: 1e-6))
    }

    @Test func saturationIsScaledAndClamped() {
        #expect(LessonHeaderTint.tint(hue: 0.3, saturation: 0.5).saturation == 0.5 * 0.55)
        #expect(LessonHeaderTint.tint(hue: 0.3, saturation: 0.1).saturation == 0.18)
        #expect(LessonHeaderTint.tint(hue: 0.3, saturation: 1).saturation == 0.42)
        #expect(LessonHeaderTint.tint(hue: 0.3, saturation: 0.5).hue == 0.3)
    }

    @Test func readsAPosterFile() throws {
        let folder = TemporaryFolder()
        let url = folder.file("poster.jpg")
        let image = Fixtures.image(width: 400, height: 300, red: 1, green: 0, blue: 0)
        try LessonJPEG.encode(image, maximumWidth: 1800)!.write(to: url)
        let tint = try #require(LessonHeaderTint.fromPoster(url: url))
        #expect(isClose(tint.hue, 0, accuracy: 0.02) || isClose(tint.hue, 1, accuracy: 0.02))
        #expect(LessonHeaderTint.fromPoster(url: folder.file("missing.jpg")) == nil)
    }
}

@Suite("Panel styles")
struct LessonPanelStyleTests {
    @Test func borderlessNonactivating() {
        #expect(LessonPanelStyle.styleMaskRawValue == 0x80)
        #expect(NSWindow.StyleMask.nonactivatingPanel.rawValue == 0x80)
    }

    @Test func viewerIsLevel4OnAllSpaces() {
        #expect(LessonPanelStyle.viewer.level == 4)
        #expect(LessonPanelStyle.viewer.collectionBehaviorRawValue == 0x111)
        #expect(!LessonPanelStyle.viewer.ignoresMouseEvents)
        #expect(LessonPanelStyle.viewer.animationBehaviorRawValue == 2)
    }

    @Test func saveOfferIsLevel1000AndIgnoresCycle() {
        #expect(LessonPanelStyle.saveOffer.level == 1000)
        #expect(LessonPanelStyle.saveOffer.collectionBehaviorRawValue == 0x151)
        #expect(LessonPanelStyle.saveOffer.becomesKeyOnlyIfNeeded)
        #expect(!LessonPanelStyle.saveOffer.ignoresMouseEvents)
    }

    @Test func printIsLevel999ClickThroughAndReadOnlySharing() {
        #expect(LessonPanelStyle.print.level == 999)
        #expect(LessonPanelStyle.print.collectionBehaviorRawValue == 0x111)
        #expect(LessonPanelStyle.print.ignoresMouseEvents)
        #expect(LessonPanelStyle.print.sharingTypeRawValue == 1)
    }

    @Test func rawValuesMatchAppKitNames() {
        let names: NSWindow.CollectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary]
        #expect(names.rawValue == 0x111)
        #expect(names.union(.ignoresCycle).rawValue == 0x151)
        #expect(NSWindow.AnimationBehavior.none.rawValue == 2)
        #expect(NSWindow.SharingType.readOnly.rawValue == 1)
    }
}

@MainActor
final class FakeViewerHost: DrawingViewerPanelHosting {
    var hasPanel = false
    var presentedFrames: [CGRect] = []
    var keyHandler: ((UInt16) -> Bool)?
    var releases: [TimeInterval] = []
    var monitorRemovals = 0

    func present(frame: CGRect, content: AnyView) {
        presentedFrames.append(frame)
        hasPanel = true
    }

    func installKeyMonitor(_ handler: @escaping (UInt16) -> Bool) {
        keyHandler = handler
    }

    func removeKeyMonitor() {
        monitorRemovals += 1
        keyHandler = nil
    }

    func releasePanel(orderOutAfter delay: TimeInterval) {
        releases.append(delay)
        hasPanel = false
    }
}

@MainActor
@Suite("Drawing window viewer")
struct DrawingWindowViewerTests {
    @MainActor private final class Rig {
        let folder = TemporaryFolder()
        let time = ManualTime(1000)
        let timers: ManualTimers
        let factory = FakeFactory()
        let canvas = FakeReplayCanvas()
        let screens = FakeScreens()
        let host = FakeViewerHost()
        let analytics = AnalyticsRecorder()
        let notifications = NotificationCenter()
        let viewer: HelpiiDrawingWindowViewer

        init() {
            timers = ManualTimers(time: time)
            let fullScreen = HelpiiLessonPlayer(canvas: canvas, screens: screens, sleep: { _ in })
            viewer = HelpiiDrawingWindowViewer(
                factory: factory,
                timers: timers,
                fullScreenPlayer: fullScreen,
                screens: screens,
                host: host,
                components: .approximate,
                notifications: notifications,
                analytics: analytics.closure
            )
        }

        func stored(withFiles: Bool = true) -> StoredHelpiiLesson {
            Fixtures.storedLesson(Fixtures.lesson(), in: folder, withFiles: withFiles)
        }
    }

    @Test func opensOnTheMouseScreenAndStartsPlaying() throws {
        let rig = Rig()
        rig.viewer.open(rig.stored())
        #expect(rig.host.presentedFrames == [Fixtures.screen.frame])
        let player = try #require(rig.viewer.player)
        #expect(player.isPlaying)
        #expect(rig.analytics.actions == [.drawingWindowOpened])
        #expect(rig.host.keyHandler != nil)
    }

    @Test func noScreenDoesNothing() {
        let rig = Rig()
        rig.screens.screens = []
        rig.screens.mainScreen = nil
        rig.viewer.open(rig.stored())
        #expect(rig.host.presentedFrames.isEmpty)
    }

    @Test func aGivenScreenWins() {
        let rig = Rig()
        let given = LessonScreen(frame: CGRect(x: 2000, y: 0, width: 800, height: 600), visibleFrame: .zero)
        rig.viewer.open(rig.stored(), on: given)
        #expect(rig.host.presentedFrames == [given.frame])
    }

    @Test func aLessonThatWontOpenFallsBackToFullScreen() {
        let rig = Rig()
        rig.factory.engine.loads = false
        rig.viewer.open(rig.stored())
        #expect(rig.host.presentedFrames.isEmpty)
        #expect(rig.viewer.player == nil)
        #expect(rig.canvas.calls == [.open])
        #expect(rig.canvas.request?.backdrop != nil, "not the white board")
        #expect(rig.analytics.actions.isEmpty)
    }

    @Test func missingFilesAlsoFallBackAndTheFullScreenPlayerReportsThem() {
        let rig = Rig()
        rig.viewer.open(rig.stored(withFiles: false))
        #expect(rig.host.presentedFrames.isEmpty)
        #expect(rig.canvas.calls.isEmpty, "the full-screen player has nothing to play either")
    }

    @Test func openingAgainClosesTheOldViewerWithoutAnimation() {
        let rig = Rig()
        rig.viewer.open(rig.stored())
        rig.viewer.open(rig.stored())
        #expect(rig.host.releases == [0])
        #expect(rig.host.presentedFrames.count == 2)
    }

    @Test func animatedCloseAnnouncesAndOrdersOutAfterPoint22() {
        let rig = Rig()
        var announced = 0
        let token = rig.notifications.addObserver(forName: .helpiiDrawingWindowClosing, object: nil, queue: nil) { _ in announced += 1 }
        defer { rig.notifications.removeObserver(token) }

        rig.viewer.open(rig.stored())
        let player = rig.viewer.player
        rig.viewer.state.isRecording = true
        rig.viewer.close(animated: true)

        #expect(announced == 1)
        #expect(rig.host.releases == [0.22])
        #expect(rig.host.monitorRemovals == 1)
        #expect(rig.viewer.player == nil)
        #expect(!rig.viewer.state.isRecording)
        #expect(player?.isPlaying == false)
        #expect(rig.factory.engine.calls.last == .clear, "the player stopped")
    }

    @Test func closeWithoutAPanelDoesNothing() {
        let rig = Rig()
        rig.viewer.close(animated: true)
        #expect(rig.host.releases.isEmpty)
        #expect(rig.host.monitorRemovals == 0)
    }

    @Test func keysDoWhatTheContractSays() throws {
        let rig = Rig()
        rig.viewer.open(rig.stored())
        let handler = try #require(rig.host.keyHandler)
        let player = try #require(rig.viewer.player)

        #expect(handler(0x31), "space is consumed")
        #expect(!player.isPlaying, "and toggles")
        #expect(handler(0x31))
        #expect(player.isPlaying)

        rig.viewer.state.isRecording = true
        #expect(handler(0x31), "consumed while recording")
        #expect(player.isPlaying, "but changes nothing")
        rig.viewer.state.isRecording = false

        #expect(!handler(0x00), "other keys pass through")
        #expect(handler(0x35), "escape is consumed")
        #expect(!rig.host.hasPanel)
        #expect(rig.host.releases == [0.22])
    }

    @Test func fullScreenClosesThenPlaysOverTheScreen() {
        let rig = Rig()
        let stored = rig.stored()
        rig.viewer.open(stored)
        rig.viewer.playFullScreen(stored, on: Fixtures.screen)
        #expect(rig.host.releases == [0])
        #expect(rig.canvas.calls == [.open])
        #expect(rig.canvas.request?.screen == Fixtures.screen)
    }
}

/// Bodies evaluate without windows or panels.
@MainActor
@Suite("View bodies")
struct LessonViewBodyTests {
    private func renders(_ view: some View, size: CGSize = CGSize(width: 400, height: 200)) -> Bool {
        let renderer = ImageRenderer(content: view.frame(width: size.width, height: size.height))
        return renderer.cgImage != nil
    }

    @Test func scrubberLabelAndCaption() {
        let progress = HelpiiLessonPlaybackProgress()
        progress.position = 1
        let lesson = Fixtures.lesson()
        #expect(renders(LessonBeatScrubber(lines: lesson.lines, duration: lesson.duration, progress: progress) { _ in }))
        #expect(renders(LessonTimeLabel(progress: progress, duration: lesson.duration)))
        #expect(renders(HelpiiDrawingSpokenCaption(lesson: lesson, beat: 0, progress: progress)))
        #expect(renders(HelpiiDrawingSpokenCaption(lesson: lesson, beat: nil, progress: progress)))
    }

    @Test func saveOfferBothForms() {
        #expect(renders(HelpiiDrawingSaveOfferView(saveTitle: "Tides", components: .approximate, onSave: {}, onClear: {})))
        #expect(renders(HelpiiDrawingSaveOfferView(saveTitle: nil, components: .approximate, onSave: {}, onClear: {})))
    }

    @Test func chatScreen() {
        let folder = TemporaryFolder()
        let stored = Fixtures.storedLesson(Fixtures.lesson(hasNarration: true), in: folder)
        let view = HelpiiDrawingLaptopScreen(stored: stored, play: { _ in }, showInFinder: {}, remove: {}, components: .approximate)
        #expect(renders(view, size: HelpiiDrawingLaptopScreen.outerSize))
    }
}
