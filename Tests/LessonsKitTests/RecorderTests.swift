import CoreGraphics
import Foundation
import Testing
@testable import LessonsKit

/// Records stretch requests. Doubling the rate halves the samples, which is all the recorder needs to see.
final class FakeStretcher: LessonTimeStretching, @unchecked Sendable {
    var requests: [(count: Int, rate: Double)] = []
    var result: [Int16]?

    func stretch(samples: [Int16], rate: Double) -> [Int16]? {
        requests.append((samples.count, rate))
        return result
    }
}

private func littleEndianBytes(_ samples: [Int16]) -> Data {
    var data = Data()
    for sample in samples {
        withUnsafeBytes(of: sample.littleEndian) { data.append(contentsOf: $0) }
    }
    return data
}

@Suite("Recorder")
struct HelpiiLessonRecorderTests {
    private func makeRecorder(
        time: ManualTime = ManualTime(100),
        stretcher: FakeStretcher = FakeStretcher(),
        photos: (any LessonPhotoCollecting)? = nil
    ) -> HelpiiLessonRecorder {
        HelpiiLessonRecorder(
            question: "Why are there tides?",
            screenJPEG: Data([1, 2, 3]),
            canvasWidth: 1280,
            canvasHeight: 800,
            displayFrame: CGRect(x: 0, y: 0, width: 1440, height: 900),
            now: time.closure,
            stretcher: stretcher,
            photos: photos
        )
    }

    @Test func startsFromItsCaptureAndTheClock() {
        let recorder = makeRecorder()
        #expect(recorder.startedAt == 100)
        #expect(recorder.program.isEmpty)
        #expect(recorder.model.isEmpty)
        #expect(recorder.canvasSize == CGSize(width: 1280, height: 800))
        #expect(recorder.displayFrame == CGRect(x: 0, y: 0, width: 1440, height: 900))
    }

    @Test func lineStartsAreRelativeToTheStart() {
        let time = ManualTime(100)
        let recorder = makeRecorder(time: time)
        time.set(102.5)
        recorder.lineStarted(0)
        #expect(recorder.lineStarts[0] == 2.5)
    }

    @Test func audioKeepsAppendingAndRemembersTheRateEvenWhenEmpty() {
        let recorder = makeRecorder()
        recorder.lineAudio(0, data: littleEndianBytes([1, -2]), playbackRate: 1)
        recorder.lineAudio(0, data: littleEndianBytes([3]), playbackRate: 1.5)
        recorder.lineAudio(1, data: Data([7]), playbackRate: 2)
        #expect(recorder.lineAudio[0] == [1, -2, 3])
        #expect(recorder.lineAudio[1] == nil, "fewer bytes than one sample appends nothing")
        #expect(recorder.linePlaybackRate == [0: 1.5, 1: 2])
    }

    @Test func finishNeedsEnoughLinesAProgramAndEveryStart() {
        let recorder = makeRecorder()
        recorder.lineStarted(0)
        #expect(recorder.finish(spokenLines: ["a"], poster: nil, minimumLines: 1) == nil, "no program yet")
        recorder.program = "say('a')"
        #expect(recorder.finish(spokenLines: ["a"], poster: nil, minimumLines: 3) == nil, "too few lines")
        #expect(recorder.finish(spokenLines: ["a", "b"], poster: nil, minimumLines: 1) == nil, "line 1 has no start")
        #expect(recorder.finish(spokenLines: ["a"], poster: nil, minimumLines: 1) != nil)
    }

    /// Untimed lines count as 3 s and the lesson gets 0.8 s more: line at 1.5 ends at 4.5, so 5.3.
    @Test func withoutAudioLinesHaveNoLengthAndNoNarration() throws {
        let time = ManualTime(0)
        let recorder = makeRecorder(time: time)
        recorder.program = "say('a')"
        recorder.lineStarted(0)
        time.set(1.5)
        recorder.lineStarted(1)
        recorder.lineAudio(0, data: littleEndianBytes([1, 2]), playbackRate: 1)

        let draft = try #require(recorder.finish(spokenLines: ["a", "b"], poster: nil, minimumLines: 1))
        #expect(draft.lines == [.init(text: "a", start: 0, length: nil), .init(text: "b", start: 1.5, length: nil)])
        #expect(isClose(draft.duration, 5.3))
        #expect(draft.narrationSamples.isEmpty)
    }

    /// 24000 samples is 1 s, so a line at 2 s ends at 3 s and the lesson lasts 3.8 s.
    @Test func withAudioLengthsComeFromTheSamplesAndNarrationIsMixed() throws {
        let time = ManualTime(0)
        let recorder = makeRecorder(time: time)
        recorder.program = "say('a')"
        recorder.lineStarted(0)
        time.set(2)
        recorder.lineStarted(1)
        recorder.lineAudio(0, data: littleEndianBytes([Int16](repeating: 100, count: 12_000)), playbackRate: 1)
        recorder.lineAudio(1, data: littleEndianBytes([Int16](repeating: 200, count: 24_000)), playbackRate: 1)

        let draft = try #require(recorder.finish(spokenLines: ["a", "b"], poster: nil, minimumLines: 2))
        #expect(draft.lines[0].length == 0.5)
        #expect(draft.lines[1].length == 1)
        #expect(isClose(draft.duration, 3.8))
        #expect(draft.narrationSampleRate == 24_000)
        #expect(draft.narrationSamples.count == Int(3.8 * 24_000))
        #expect(draft.narrationSamples[0] == 100)
        #expect(draft.narrationSamples[12_000] == 0)
        #expect(draft.narrationSamples[48_000] == 200)
        #expect(draft.narrationSamples[72_000] == 0)
    }

    @Test func overlappingLinesSaturateRatherThanWrap() throws {
        let recorder = makeRecorder()
        recorder.program = "say('a')"
        recorder.lineStarted(0)
        recorder.lineStarted(1)
        recorder.lineAudio(0, data: littleEndianBytes([30_000, -30_000]), playbackRate: 1)
        recorder.lineAudio(1, data: littleEndianBytes([30_000, -30_000]), playbackRate: 1)
        let draft = try #require(recorder.finish(spokenLines: ["a", "b"], poster: nil, minimumLines: 1))
        #expect(draft.narrationSamples[0] == 32_767)
        #expect(draft.narrationSamples[1] == -32_768)
    }

    @Test func noLinesGiveOnlyTheTail() {
        #expect(HelpiiLessonRecorder.duration(of: []) == 0.8)
    }

    @Test func onlyLinesOffSpeedByMoreThanTheToleranceAreStretched() throws {
        let stretcher = FakeStretcher()
        stretcher.result = [9, 9]
        let recorder = makeRecorder(stretcher: stretcher)
        recorder.program = "say('a')"
        for index in 0..<3 { recorder.lineStarted(index) }
        recorder.lineAudio(0, data: littleEndianBytes([1, 1, 1, 1]), playbackRate: 1.5)
        recorder.lineAudio(1, data: littleEndianBytes([2, 2, 2, 2]), playbackRate: 1.005)
        recorder.lineAudio(2, data: littleEndianBytes([3, 3, 3, 3]), playbackRate: 0.5)

        let draft = try #require(recorder.finish(spokenLines: ["a", "b", "c"], poster: nil, minimumLines: 1))
        #expect(stretcher.requests.count == 2)
        #expect(stretcher.requests.map(\.rate).sorted() == [0.5, 1.5])
        #expect(recorder.lineAudio[0] == [9, 9])
        #expect(recorder.lineAudio[1] == [2, 2, 2, 2], "within 0.01 stays as it is")
        #expect(recorder.linePlaybackRate.isEmpty, "rates are cleared")
        #expect(draft.lines[0].length == 2.0 / 24_000)
    }

    @Test func aFailedStretchKeepsTheOriginal() throws {
        let recorder = makeRecorder()
        recorder.program = "say('a')"
        recorder.lineStarted(0)
        recorder.lineAudio(0, data: littleEndianBytes([1, 2, 3]), playbackRate: 2)
        _ = try #require(recorder.finish(spokenLines: ["a"], poster: nil, minimumLines: 1))
        #expect(recorder.lineAudio[0] == [1, 2, 3])
    }

    @Test func theDraftCarriesEverythingElse() throws {
        struct Photos: LessonPhotoCollecting {
            func photos(usedBy program: String) -> [String: CGImage] {
                program.contains("eiffel") ? ["eiffel": Fixtures.image()] : [:]
            }
        }
        let recorder = makeRecorder(photos: Photos())
        recorder.program = "lessonTitle('Tides'); photo(1,2,3,4,'eiffel')"
        recorder.model = "claude-test"
        recorder.lineStarted(0)
        let poster = Fixtures.image()
        let draft = try #require(recorder.finish(spokenLines: ["a"], poster: poster, minimumLines: 1))
        #expect(draft.title == "Tides")
        #expect(draft.question == "Why are there tides?")
        #expect(draft.model == "claude-test")
        #expect(draft.program == recorder.program)
        #expect(draft.screenJPEG == Data([1, 2, 3]))
        #expect(draft.canvasSize == CGSize(width: 1280, height: 800))
        #expect(draft.displaySize == CGSize(width: 1440, height: 900))
        #expect(draft.poster === poster)
        #expect(draft.photos.keys.sorted() == ["eiffel"])
    }
}

@Suite("Lesson title")
struct LessonTitleTests {
    @Test func doubleOrSingleQuotes() {
        #expect(LessonTitle.named(in: #"lessonTitle("How tides work")"#) == "How tides work")
        #expect(LessonTitle.named(in: "lessonTitle('How tides work')") == "How tides work")
        #expect(LessonTitle.named(in: "lessonTitle(  'spaced'  );") == "spaced")
    }

    @Test func capturesAreTrimmed() {
        #expect(LessonTitle.named(in: "lessonTitle('  padded  ')") == "padded")
    }

    @Test func eightyCharactersIsTheLimit() {
        let fits = String(repeating: "a", count: 80)
        let tooLong = String(repeating: "a", count: 81)
        #expect(LessonTitle.named(in: "lessonTitle('\(fits)')") == fits)
        #expect(LessonTitle.named(in: "lessonTitle('\(tooLong)')") == nil)
    }

    @Test func newlinesAndEmptiesDoNotCount() {
        #expect(LessonTitle.named(in: "lessonTitle('two\nlines')") == nil)
        #expect(LessonTitle.named(in: "lessonTitle('')") == nil)
        #expect(LessonTitle.named(in: "lessonTitle('   ')") == nil)
        #expect(LessonTitle.named(in: "lessonTitle(title)") == nil)
    }

    @Test func thePredicateIsTrueForAnyCallEvenAnEmptyLookingOne() {
        #expect(LessonTitle.programNamesItself("x; lessonTitle(\"a\"); y"))
        #expect(LessonTitle.programNamesItself("lessonTitle('   ')"))
        #expect(!LessonTitle.programNamesItself("say('lessonTitle')"))
    }

    @Test func fallbackKeepsSevenWordsAndAddsAnEllipsis() {
        #expect(LessonTitle.fallback(from: "One two three four five six seven") == "One two three four five six seven")
        #expect(LessonTitle.fallback(from: "One two three four five six seven eight") == "One two three four five six seven…")
    }

    @Test func fallbackTrimsPunctuationAndCollapsesSpaces() {
        #expect(LessonTitle.fallback(from: "  \"Well,  here we go!\"\n") == "Well, here we go")
    }

    @Test func resolveOrder() {
        #expect(LessonTitle.resolve(program: "lessonTitle('Named')", spokenLines: ["Line"], question: "Q") == "Named")
        #expect(LessonTitle.resolve(program: "x", spokenLines: ["First line."], question: "Q") == "First line")
        #expect(LessonTitle.resolve(program: "x", spokenLines: [], question: "The question?") == "The question")
    }
}

@Suite("Time stretch")
struct TimeStretchTests {
    /// Offline AVAudioEngine with no devices: at rate 2 a line lasts half as long and still has signal.
    @Test func doubleSpeedHalvesTheLength() throws {
        let sampleRate = 24_000.0
        let samples: [Int16] = (0..<24_000).map { Int16(10_000 * sin(2 * .pi * 440 * Double($0) / sampleRate)) }
        let stretched = try #require(AVAudioEngineTimeStretcher().stretch(samples: samples, rate: 2))
        #expect(stretched.count == 12_000)
        let peak = stretched.map { abs(Int($0)) }.max() ?? 0
        #expect(peak > 1_000, "the voice survives")
    }

    @Test func nothingToStretchGivesNil() {
        #expect(AVAudioEngineTimeStretcher().stretch(samples: [], rate: 2) == nil)
        #expect(AVAudioEngineTimeStretcher().stretch(samples: [1], rate: 0) == nil)
    }
}

@Suite("End-of-answer gate")
struct LessonEndOfAnswerGateTests {
    private func decide(
        flags: LessonFeatureFlags = LessonFeatureFlags(keepsDrawingsInChat: true),
        recorder: Bool = true,
        changed: Bool = false,
        stale: Bool = false,
        lines: Int = 3,
        picture: Bool = true,
        named: Bool = true
    ) -> LessonEndOfAnswerDecision {
        LessonEndOfAnswerDecision.decide(
            flags: flags,
            hasRecorder: recorder,
            screenChanged: changed,
            canvasIsStale: stale,
            spokenLineCount: lines,
            drawsPicture: picture,
            programNamesItself: named
        )
    }

    private let saves = LessonFeatureFlags(savesLessons: true)

    @Test func bothFlagsOffDoesNothingWhateverTheAnswer() {
        #expect(decide(flags: LessonFeatureFlags()) == .nothing)
    }

    @Test func noRecorderChangedScreenOrStaleCanvasDoNothing() {
        #expect(decide(recorder: false) == .nothing)
        #expect(decide(changed: true) == .nothing)
        #expect(decide(stale: true) == .nothing)
    }

    @Test func chatFlagNeedsALineAndAPicture() {
        #expect(decide(lines: 1) == .keepInChat)
        #expect(decide(lines: 0) == .nothing)
        #expect(decide(picture: false) == .nothing)
        #expect(decide(named: false) == .keepInChat, "no title needed")
    }

    @Test func saveFlagNeedsThreeLinesAndATitleCall() {
        #expect(decide(flags: saves, lines: 3) == .offerSave)
        #expect(decide(flags: saves, lines: 2) == .nothing)
        #expect(decide(flags: saves, named: false) == .nothing)
        #expect(decide(flags: saves, picture: false) == .offerSave, "no picture needed")
    }

    @Test func chatFlagWinsAndForcesTheSaveFlagOff() {
        let both = LessonFeatureFlags(keepsDrawingsInChat: true, savesLessons: true)
        #expect(decide(flags: both) == .keepInChat)
        #expect(decide(flags: both, picture: false) == .nothing, "the save branch is off, not a fallback")
    }

    @Test func minimumLines() {
        #expect(LessonEndOfAnswerDecision.keepInChat.minimumLines == 1)
        #expect(LessonEndOfAnswerDecision.offerSave.minimumLines == 3)
        #expect(LessonEndOfAnswerDecision.nothing.minimumLines == nil)
    }
}

@MainActor
final class FakeAnswerCanvas: LessonAnswerCanvas {
    var isStale = false
    var answerScreenChangeReason: String?
    var liveDrawingDrawsPicture = true
    var liveDrawingFrame: CGRect? = Fixtures.screen.frame
    var isDrawingOnScreen = true
    var isDrawingFadedAway = false
    var onScreenDrawingHandle: String?
    var streamingCalls: [Bool] = []
    var capturedWith: [Data] = []
    var picture: CGImage? = Fixtures.image()
    var lingerCancels = 0
    var goesStaleDuringCapture = false

    func setStreamingNarration(_ isStreaming: Bool) {
        streamingCalls.append(isStreaming)
    }

    func captureFinalPicture(screenJPEG: Data) async -> CGImage? {
        capturedWith.append(screenJPEG)
        if goesStaleDuringCapture { isStale = true }
        return picture
    }

    func cancelLingerClear() {
        lingerCancels += 1
    }
}

@MainActor
final class FakeAnswerHost: LessonAnswerHost {
    var injected: [String] = []
    var chatDrawings: [(UUID, String)] = []
    var isDrawnTourRunning = false

    func injectIntoModelContext(_ line: String) {
        injected.append(line)
    }

    func insertChatDrawing(lessonID: UUID, title: String) {
        chatDrawings.append((lessonID, title))
    }
}

@MainActor
final class FakeOffer: LessonSaveOfferShowing {
    var shown: [(frame: CGRect, handle: String?, title: String?)] = []
    var dismissed: [String?] = []

    func show(displayFrame: CGRect, entry: HelpiiRecentDrawings.Entry?) {
        shown.append((displayFrame, entry?.handle, entry?.draft.title))
    }

    func dismiss(handle: String?) {
        dismissed.append(handle)
    }
}

@MainActor
@Suite("End of an answer")
struct LessonAnswerFinisherTests {
    @MainActor private final class Rig {
        let folder = TemporaryFolder()
        let canvas = FakeAnswerCanvas()
        let host = FakeAnswerHost()
        let offer = FakeOffer()
        let recents = HelpiiRecentDrawings(randomValue: { 0x00AB })
        let store: HelpiiLessonStore
        let finisher: LessonAnswerFinisher

        init(flags: LessonFeatureFlags) {
            store = HelpiiLessonStore(root: folder.url, workspace: FakeWorkspace())
            finisher = LessonAnswerFinisher(flags: flags, canvas: canvas, host: host, recents: recents, store: store, offer: offer)
        }
    }

    private func recorder(lines: Int = 3, program: String = "lessonTitle('Tides')") -> HelpiiLessonRecorder {
        let recorder = HelpiiLessonRecorder(
            question: "Q",
            screenJPEG: Data([9]),
            canvasWidth: 10,
            canvasHeight: 10,
            displayFrame: CGRect(x: 0, y: 0, width: 800, height: 600),
            now: ManualTime().closure,
            stretcher: FakeStretcher()
        )
        recorder.program = program
        for index in 0..<lines { recorder.lineStarted(index) }
        return recorder
    }

    private let spoken = ["one", "two", "three"]

    // The reachable behavior: with both flags off every finished drawing still gets the Clear-only panel.

    @Test func flagsOffShowsTheClearOnlyPanelAndRecordsNothing() async {
        let rig = Rig(flags: LessonFeatureFlags())
        await rig.finisher.answerEnded(recorder: nil, spokenLines: spoken)
        #expect(rig.offer.shown.count == 1)
        #expect(rig.offer.shown[0].frame == Fixtures.screen.frame)
        #expect(rig.offer.shown[0].handle == nil)
        #expect(rig.offer.shown[0].title == nil)
        #expect(rig.recents.entries.isEmpty)
        #expect(rig.host.injected.isEmpty)
        #expect(rig.canvas.capturedWith.isEmpty, "no picture is taken")
        #expect(rig.canvas.lingerCancels == 1)
    }

    @Test func theClearOnlyPanelNeedsADrawingStillUp() async {
        for mutate in [
            { (canvas: FakeAnswerCanvas) in canvas.isDrawingOnScreen = false },
            { canvas in canvas.isDrawingFadedAway = true },
            { canvas in canvas.liveDrawingFrame = nil },
            { canvas in canvas.onScreenDrawingHandle = "abcd" },
        ] {
            let rig = Rig(flags: LessonFeatureFlags())
            mutate(rig.canvas)
            await rig.finisher.answerEnded(recorder: nil, spokenLines: spoken)
            #expect(rig.offer.shown.isEmpty)
        }
    }

    @Test func theDrawnTourGetsNoPanel() async {
        let rig = Rig(flags: LessonFeatureFlags())
        rig.host.isDrawnTourRunning = true
        await rig.finisher.answerEnded(recorder: nil, spokenLines: spoken)
        #expect(rig.offer.shown.isEmpty)
    }

    // The dormant paths, behind the flags.

    @Test func saveFlagRemembersOffersAndTellsTheModel() async {
        let rig = Rig(flags: LessonFeatureFlags(savesLessons: true))
        let answer = recorder()
        await rig.finisher.answerEnded(recorder: answer, spokenLines: spoken)

        #expect(rig.canvas.streamingCalls == [true, false])
        #expect(rig.canvas.capturedWith == [Data([9])], "the picture composes over the recorder's screenshot")
        #expect(rig.recents.entries.count == 1)
        #expect(rig.recents.entries[0].handle == "00ab")
        #expect(rig.canvas.onScreenDrawingHandle == "00ab")
        #expect(rig.offer.shown.count == 1, "the Save offer, and no Clear-only panel on top of it")
        #expect(rig.offer.shown[0].handle == "00ab")
        #expect(rig.offer.shown[0].title == "Tides")
        #expect(rig.offer.shown[0].frame == CGRect(x: 0, y: 0, width: 800, height: 600))
        #expect(rig.host.injected == ["[helpii drawing] \"Tides\" may be saved to the user's Drawings on request (drawing id: 00ab)."])
        #expect(rig.store.lessons.isEmpty, "nothing is saved until asked")
    }

    @Test func tooFewLinesForTheSaveFlagFallsBackToClearOnly() async {
        let rig = Rig(flags: LessonFeatureFlags(savesLessons: true))
        await rig.finisher.answerEnded(recorder: recorder(lines: 2), spokenLines: ["one", "two"])
        #expect(rig.recents.entries.isEmpty)
        #expect(rig.offer.shown.count == 1)
        #expect(rig.offer.shown[0].handle == nil)
    }

    @Test func aNamelessProgramFallsBackToClearOnly() async {
        let rig = Rig(flags: LessonFeatureFlags(savesLessons: true))
        await rig.finisher.answerEnded(recorder: recorder(program: "say('x')"), spokenLines: spoken)
        #expect(rig.recents.entries.isEmpty)
        #expect(rig.offer.shown[0].handle == nil)
    }

    @Test func goingStaleDuringThePictureDropsTheDraft() async {
        let rig = Rig(flags: LessonFeatureFlags(savesLessons: true))
        rig.canvas.goesStaleDuringCapture = true
        await rig.finisher.answerEnded(recorder: recorder(), spokenLines: spoken)
        #expect(rig.recents.entries.isEmpty)
        #expect(rig.host.injected.isEmpty)
    }

    @Test func aFinishThatFailsIsNotRemembered() async {
        let rig = Rig(flags: LessonFeatureFlags(savesLessons: true))
        await rig.finisher.answerEnded(recorder: recorder(lines: 2), spokenLines: spoken)
        #expect(rig.recents.entries.isEmpty, "line 2 never started")
        #expect(rig.canvas.streamingCalls == [true, false])
    }

    @Test func chatFlagSavesMarksAndFilesARow() async {
        let rig = Rig(flags: LessonFeatureFlags(keepsDrawingsInChat: true))
        await rig.finisher.answerEnded(recorder: recorder(lines: 1, program: "say('x')"), spokenLines: ["The moon pulls."])
        await rig.finisher.savingTask?.value

        #expect(rig.store.lessons.count == 1)
        let stored = rig.store.lessons[0]
        #expect(rig.recents.entries[0].saved == stored)
        #expect(rig.host.chatDrawings.count == 1)
        #expect(rig.host.chatDrawings[0].0 == stored.id)
        #expect(rig.host.chatDrawings[0].1 == "The moon pulls")
        #expect(rig.host.injected.isEmpty)
        #expect(rig.canvas.onScreenDrawingHandle == nil)
        #expect(rig.offer.shown.count == 1, "the chat path leaves no handle, so the Clear-only panel still shows")
        #expect(rig.offer.shown[0].handle == nil)
    }

    @Test func aStaleCanvasRecordsNothing() async {
        let rig = Rig(flags: LessonFeatureFlags(savesLessons: true))
        rig.canvas.isStale = true
        await rig.finisher.answerEnded(recorder: recorder(), spokenLines: spoken)
        #expect(rig.canvas.capturedWith.isEmpty)
        #expect(rig.recents.entries.isEmpty)
    }

    @Test func contextLineIsExact() {
        #expect(LessonAnswerFinisher.contextLine(title: "T", handle: "beef") ==
            "[helpii drawing] \"T\" may be saved to the user's Drawings on request (drawing id: beef).")
    }
}
