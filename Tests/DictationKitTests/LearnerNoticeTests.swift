import Foundation
import Testing
@testable import DictationKit

/// "Detection" and "Qualifier".
@Suite struct CorrectionDetectorTests {
    private func detect(_ before: String, _ after: String, inserted: String? = nil) -> DictationLearnedCorrection? {
        DictationCorrectionDetector.detect(before: before, after: after, insertedText: inserted ?? before)
    }

    @Test func aOneWordFixIsFound() {
        #expect(detect("call klode today", "call Claude today") == DictationLearnedCorrection(original: "klode", corrected: "Claude"))
    }

    @Test func edgePunctuationAndEllipsisAreTrimmed() {
        #expect(detect("ask klode, now", "ask (Claude), now")?.corrected == "Claude")
        #expect(detect("ask klode…", "ask Claude…")?.corrected == "Claude")
    }

    @Test func twoChangedTokensAreNotACorrection() {
        #expect(detect("call klode today", "call Claude Today") == nil)
    }

    @Test func aDifferentTokenCountIsNotACorrection() {
        #expect(detect("call klode", "call Claude today") == nil)
    }

    @Test func aCaseOnlyChangeIsNotACorrection() {
        #expect(detect("call claude", "call Claude") == nil)
    }

    @Test func aPunctuationOnlyChangeIsNotACorrection() {
        #expect(detect("call Claude", "call Claude.") == nil)
    }

    @Test func theOriginalMustHaveBeenDictated() {
        #expect(detect("call klode", "call Claude", inserted: "something else") == nil)
    }

    @Test func theOriginalMatchesTheInsertedTextIgnoringCaseAndPunctuation() {
        #expect(detect("call klode", "call Claude", inserted: "KLODE, hi") != nil)
    }

    @Test func aDissimilarWordIsNotACorrection() {
        #expect(detect("feed the cat", "feed the Zebra") == nil)
    }

    @Test func anOrdinaryLowercaseFixIsNotLearned() {
        #expect(detect("feed the cat", "feed the cot") == nil)
    }

    @Test func similarityIsOneMinusNormalizedDistance() {
        #expect(abs(DictationCorrectionDetector.similarity("kitten", "sitting") - (1 - 3.0 / 7.0)) < 1e-9)
        #expect(DictationCorrectionDetector.similarity("abc", "abc") == 1)
        #expect(DictationCorrectionDetector.similarity("abc", "xyz") == 0)
        #expect(DictationCorrectionDetector.minimumSimilarity == 0.3)
    }

    @Test(arguments: [
        ("Ab", true), ("A", false), ("a_b", true), ("AB12", true), ("12A", true), ("iOS", true),
        ("word", false), ("1234", false), ("1ABCDEF1", false), ("__", false),
        (String(repeating: "A", count: 40), true), (String(repeating: "A", count: 41), false),
    ])
    func qualifier(word: String, expected: Bool) {
        #expect(DictationCorrectionDetector.qualifies(word) == expected)
    }
}

/// Timing: 0.7 s, then every 2.5 s until 20 s after the first read.
@Suite @MainActor struct CorrectionLearnerTests {
    private final class ScriptedReader: DictationFieldReading {
        var values: [String?] = []
        var last: String? = "call klode today"
        private(set) var reads = 0
        private(set) var readTimes: [TimeInterval] = []
        var clock: ManualClock?

        func readValue(of element: any DictationAXElement, limit: Int?, completion: @escaping @MainActor (String?) -> Void) {
            reads += 1
            if let clock { readTimes.append(clock.elapsed) }
            if !values.isEmpty { last = values.removeFirst() }
            completion(last)
        }
    }

    private let clock = ManualClock()
    private let reader = ScriptedReader()
    private let inserted = "call klode today"
    /// The learner holds itself weakly in its timers, as its owner keeps it alive in the app.
    private let keep = Keep()

    private final class Keep { var learner: DictationCorrectionLearner? }

    private func start() -> (DictationCorrectionLearner, Box) {
        reader.clock = clock
        let learner = DictationCorrectionLearner(clock: clock, fieldReader: reader)
        keep.learner = learner
        let box = Box()
        learner.start(element: FakeElement(), insertedText: inserted) { box.found.append($0) }
        return (learner, box)
    }

    private final class Box {
        var found: [DictationLearnedCorrection] = []
    }

    @Test func theFirstReadWaits700Milliseconds() {
        let (_, _) = start()
        clock.advance(by: 0.69)
        #expect(reader.reads == 0)
        clock.advance(by: 0.02)
        #expect(reader.reads == 1)
    }

    @Test func pollsRunEvery2Point5SecondsUntilTheDeadline() {
        let (learner, box) = start()
        clock.advance(by: 60)
        let expected = (0...8).map { 0.7 + Double($0) * 2.5 }
        #expect(reader.readTimes.count == expected.count)
        for (time, want) in zip(reader.readTimes, expected) {
            #expect(abs(time - want) < 1e-6)
        }
        #expect(box.found.isEmpty)
        #expect(!learner.isWatching)
    }

    @Test func aCorrectionCallsBackAndStops() {
        reader.values = [inserted, "call Claude today"]
        let (learner, box) = start()
        clock.advance(by: 60)
        #expect(box.found == [DictationLearnedCorrection(original: "klode", corrected: "Claude")])
        #expect(reader.reads == 2)
        #expect(!learner.isWatching)
    }

    @Test func aNilFirstReadStops() {
        reader.last = nil
        let (_, box) = start()
        clock.advance(by: 60)
        #expect(reader.reads == 1)
        #expect(box.found.isEmpty)
    }

    @Test func textOver20000CharactersStops() {
        reader.last = String(repeating: "a", count: 20_001)
        let (_, _) = start()
        clock.advance(by: 60)
        #expect(reader.reads == 1)
    }

    @Test func exactly20000CharactersIsWatched() {
        reader.last = String(repeating: "a", count: 20_000)
        let (_, _) = start()
        clock.advance(by: 4)
        #expect(reader.reads == 2)
    }

    @Test func aNilLaterReadStops() {
        reader.values = [inserted, nil]
        let (_, _) = start()
        clock.advance(by: 60)
        #expect(reader.reads == 2)
    }

    @Test func aChangeThatIsNotACorrectionBecomesTheBaseline() {
        // Against the first baseline the last read differs in two tokens; only the moved baseline makes it one.
        reader.values = [inserted, "call klode tomorrow", "call Claude tomorrow"]
        let (_, box) = start()
        clock.advance(by: 60)
        #expect(box.found.map(\.corrected) == ["Claude"])
    }

    @Test func cancelStopsTheWatch() {
        reader.values = [inserted, "call Claude today"]
        let (learner, box) = start()
        clock.advance(by: 1)
        learner.cancel()
        clock.advance(by: 60)
        #expect(reader.reads == 1)
        #expect(box.found.isEmpty)
    }

    @Test func startingAgainCancelsTheEarlierWatch() {
        let (learner, box) = start()
        clock.advance(by: 0.3)
        let second = Box()
        learner.start(element: FakeElement(), insertedText: inserted) { second.found.append($0) }
        clock.advance(by: 0.5)
        #expect(reader.reads == 0)
        clock.advance(by: 0.2)
        #expect(reader.reads == 1)
        #expect(box.found.isEmpty)
    }
}

@Suite @MainActor struct NoticeCenterTests {
    private let clock = ManualClock()
    private let chimes = FakeChimes()
    private let store = InMemoryStore()

    private func make() -> DictationNoticeCenter {
        DictationNoticeCenter(clock: clock, chimes: chimes, vocabulary: DictationVocabulary(store: store))
    }

    @Test func aLearnedWordChimesShowsAndHidesAfter6Seconds() {
        let center = make()
        center.showLearnedWord(" Claude ")
        #expect(chimes.played == [.learnedWord])
        #expect(center.activeLearnedWord == "Claude")
        clock.advance(by: 5.9)
        #expect(center.activeLearnedWord == "Claude")
        clock.advance(by: 0.2)
        #expect(center.activeLearnedWord == nil)
    }

    @Test func aBlankLearnedWordIsIgnored() {
        let center = make()
        center.showLearnedWord("  ")
        #expect(center.activeLearnedWord == nil)
        #expect(chimes.played.isEmpty)
    }

    @Test func aSecondWordRestartsTheTimer() {
        let center = make()
        center.showLearnedWord("One")
        clock.advance(by: 4)
        center.showLearnedWord("Two")
        clock.advance(by: 4)
        #expect(center.activeLearnedWord == "Two")
        clock.advance(by: 2.1)
        #expect(center.activeLearnedWord == nil)
    }

    @Test func undoRemovesTheWordAndHidesTheNotice() {
        let vocabulary = DictationVocabulary(store: store)
        vocabulary.rawWords = "Keep\nClaude"
        let center = make()
        center.showLearnedWord("Claude")
        center.undoLearnedWord()
        #expect(vocabulary.words == ["Keep"])
        #expect(center.activeLearnedWord == nil)
        #expect(clock.pendingDelays.isEmpty)
    }

    @Test func theClipboardTimerStartsOnDisplay() {
        let center = make()
        center.showClipboardNotice()
        #expect(center.activeClipboardNotice == .copied)
        clock.advance(by: 30)
        #expect(center.activeClipboardNotice == .copied)
        center.clipboardNoticeDidDisplay()
        center.clipboardNoticeDidDisplay()
        #expect(clock.pendingDelays == [6])
        clock.advance(by: 6)
        #expect(center.activeClipboardNotice == nil)
    }

    @Test func theClipboardNoticeCopyIsVerbatim() {
        #expect(DictationClipboardNotice.copied.title == "Copied to your clipboard")
    }

    @Test func aRecordingLabelHidesTheClipboardNotice() {
        let center = make()
        center.showClipboardNotice()
        center.handleLabelChange("Dictating", isRecording: true)
        #expect(center.activeClipboardNotice == nil)
        #expect(center.dictationLabel == "Dictating")
        #expect(center.isDictationRecording)
        #expect(center.isDictationSessionActive)
    }

    @Test func aNonRecordingLabelKeepsTheClipboardNotice() {
        let center = make()
        center.showClipboardNotice()
        center.handleLabelChange("Transcribing", isRecording: false)
        #expect(center.activeClipboardNotice != nil)
        #expect(center.isDictationSessionActive)
    }

    @Test func anEmptyLabelCountsAsNil() {
        let center = make()
        center.handleLabelChange("Dictating", isRecording: true)
        center.handleLabelChange("", isRecording: false)
        #expect(center.dictationLabel == nil)
        #expect(!center.isDictationSessionActive)
    }

    @Test func bindingRoutesARealSessionsLabel() {
        let rig = Rig()
        let center = DictationNoticeCenter(clock: rig.clock, chimes: rig.chimes, vocabulary: DictationVocabulary(store: rig.store))
        center.bind(to: rig.controller)
        rig.press()
        #expect(center.dictationLabel == "Dictating")
        #expect(center.isDictationRecording)
    }
}
