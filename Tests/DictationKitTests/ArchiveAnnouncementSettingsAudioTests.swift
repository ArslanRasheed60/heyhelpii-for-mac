import Foundation
import Testing
@testable import DictationKit

@Suite struct TranscriptArchiveTests {
    private let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("DictationKitTests-\(UUID().uuidString)", isDirectory: true)

    private let noon: Date = Calendar.current.date(from: DateComponents(year: 2026, month: 10, day: 31, hour: 12))!

    private func withArchive(_ body: (DictationTranscriptArchive) throws -> Void) rethrows {
        defer { try? FileManager.default.removeItem(at: directory) }
        try body(DictationTranscriptArchive(directory: directory))
    }

    private func file(_ name: String) -> URL {
        directory.appendingPathComponent(name)
    }

    private func dayName(offset: Int) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: noon.addingTimeInterval(Double(offset) * 86_400)) + ".jsonl"
    }

    @Test func theRetentionIs14Days() {
        #expect(DictationTranscriptArchive.retention == 1_209_600)
    }

    @Test func theDefaultFolderIsTheAppsOwn() {
        let url = DictationTranscriptArchive.defaultDirectory(applicationSupport: URL(fileURLWithPath: "/AS"))
        #expect(url.path == "/AS/HeyHelpii/DictationTranscripts")
    }

    @Test func eachDeliveryAppendsOneJSONLineToTheDaysFile() throws {
        try withArchive { archive in
            archive.append(text: " first ", app: "Notes", at: noon)
            archive.append(text: "second", app: "Mail", at: noon)
            archive.waitUntilIdle()
            let text = try String(contentsOf: file("2026-10-31.jsonl"), encoding: .utf8)
            let lines = text.split(separator: "\n").map(String.init)
            #expect(lines.count == 2)
            let first = try #require(JSONSerialization.jsonObject(with: Data(lines[0].utf8)) as? [String: String])
            #expect(Set(first.keys) == ["at", "text", "app"])
            #expect(first["text"] == "first")
            #expect(first["app"] == "Notes")
            #expect(ISO8601DateFormatter().date(from: first["at"] ?? "") == noon)
        }
    }

    @Test func emptyTextIsNotArchived() {
        withArchive { archive in
            archive.append(text: "  \n", app: "Notes", at: noon)
            archive.waitUntilIdle()
            #expect(!FileManager.default.fileExists(atPath: directory.path))
        }
    }

    @Test func filesOlderThan14DaysArePrunedAndOthersStay() throws {
        try withArchive { archive in
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            for name in [dayName(offset: -15), dayName(offset: -13), "notes.jsonl", "keep.txt"] {
                try Data().write(to: file(name))
            }
            archive.append(text: "now", app: nil, at: noon)
            archive.waitUntilIdle()
            let names = Set(try FileManager.default.contentsOfDirectory(atPath: directory.path))
            #expect(names == [dayName(offset: -13), "notes.jsonl", "keep.txt", dayName(offset: 0)])
        }
    }

    @Test func deleteAllRemovesTheFolder() {
        withArchive { archive in
            archive.append(text: "x", app: nil, at: noon)
            archive.deleteAll()
            archive.waitUntilIdle()
            #expect(!FileManager.default.fileExists(atPath: directory.path))
        }
    }

    @Test func turningItOffStopsWrites() {
        withArchive { archive in
            archive.isEnabled = false
            archive.append(text: "x", app: nil, at: noon)
            archive.waitUntilIdle()
            #expect(!FileManager.default.fileExists(atPath: directory.path))
        }
    }
}

@Suite @MainActor struct AnnouncementGateTests {
    private let store = InMemoryStore()
    private let clock = ManualClock()
    private var onboarded = true
    private var ready = true
    private var compatibility = false
    private var panel = false

    /// Also keeps the gates alive: its delayed check holds the gate weakly, so the app must retain it.
    private final class Counter {
        var shown = 0
        var gates: [DictationAnnouncementGate] = []
    }

    private func make(_ counter: Counter) -> DictationAnnouncementGate {
        let (o, r, c, p) = (onboarded, ready, compatibility, panel)
        let gate = DictationAnnouncementGate(
            store: store,
            clock: clock,
            predicates: .init(isOnboardingCompleted: { o }, isCompanionReady: { r }, isCompatibilityModeActive: { c }, isPanelVisible: { p }),
            present: { counter.shown += 1 }
        )
        counter.gates.append(gate)
        return gate
    }

    @Test func theKeysAreStable() {
        #expect(DictationDefaultsKey.announcementSeen == "helpii.dictationAnnouncement.seen.v1")
        #expect(DictationDefaultsKey.announcementTrackingInitialized == "helpii.dictationAnnouncement.trackingInitialized.v1")
        #expect(DictationDefaultsKey.announcementExistingUser == "helpii.dictationAnnouncement.existingUser.v1")
    }

    @Test func anExistingUserSeesItOnceAfter5Seconds() {
        let counter = Counter()
        make(counter).companionDidStart()
        clock.advance(by: 4.9)
        #expect(counter.shown == 0)
        clock.advance(by: 0.2)
        #expect(counter.shown == 1)
        #expect(store.bool(forKey: DictationDefaultsKey.announcementSeen))

        make(counter).companionDidStart()
        clock.advance(by: 10)
        #expect(counter.shown == 1)
    }

    @Test mutating func aFreshInstallNeverSeesItEvenAfterOnboarding() {
        onboarded = false
        let counter = Counter()
        make(counter).companionDidStart()
        #expect(clock.pendingDelays.isEmpty)
        #expect(store.bool(forKey: DictationDefaultsKey.announcementTrackingInitialized))

        onboarded = true
        make(counter).companionDidStart()
        clock.advance(by: 10)
        #expect(counter.shown == 0)
    }

    @Test(arguments: [(true, false, false), (false, true, false), (false, false, true)])
    func aBlockedPredicateAtFireTimeLeavesItUnseen(blocked: (notReady: Bool, compatibility: Bool, panel: Bool)) {
        var gate = self
        gate.ready = !blocked.notReady
        gate.compatibility = blocked.compatibility
        gate.panel = blocked.panel
        let counter = Counter()
        gate.make(counter).companionDidStart()
        gate.clock.advance(by: 6)
        #expect(counter.shown == 0)
        #expect(!gate.store.bool(forKey: DictationDefaultsKey.announcementSeen))
    }

    @Test func aBlockedPanelCanStillShowOnALaterLaunch() {
        var blocked = self
        blocked.panel = true
        let counter = Counter()
        blocked.make(counter).companionDidStart()
        blocked.clock.advance(by: 6)
        #expect(counter.shown == 0)
        blocked.panel = false
        blocked.make(counter).companionDidStart()
        blocked.clock.advance(by: 6)
        #expect(counter.shown == 1)
    }
}

@Suite @MainActor struct AnnouncementModelTests {
    private final class Editor: DictationAnnouncementShortcutEditing {
        var starts = 0
        var cancels = 0
        func startRecordingDictationShortcut() { starts += 1 }
        func cancelRecording() { cancels += 1 }
    }

    private let editor = Editor()
    private let store = InMemoryStore()

    private func make() -> DictationAnnouncementModel {
        DictationAnnouncementModel(settings: DictationLanguageSettings(store: store), editor: editor)
    }

    @Test func aLanguageTurnsAutoDetectOffAndStoresTheCode() {
        let model = make()
        #expect(model.languageMenuTitle == "Auto-detect")
        model.selectLanguage("de")
        #expect(store.object(forKey: DictationDefaultsKey.autoDetect) as? Bool == false)
        #expect(store.string(forKey: DictationDefaultsKey.language) == "de")
        #expect(model.languageMenuTitle == "German")
    }

    @Test func autoDetectCanBeChosenAgain() {
        let model = make()
        model.selectLanguage("de")
        model.selectAutoDetect()
        #expect(model.isAutoDetectEnabled)
        #expect(DictationLanguageSettings(store: store).effectiveLanguageCode == "multi")
    }

    @Test func aRefusedSaveShowsTheConflictAndKeepsRecording() {
        let model = make()
        model.beginChangingShortcut()
        #expect(editor.starts == 1)
        model.capturedShortcutSaved(false)
        #expect(model.showsShortcutConflict)
        #expect(model.isRecordingShortcut)
        #expect(editor.cancels == 0)
    }

    @Test func aSavedShortcutClearsTheConflictAndCancelsRecording() {
        let model = make()
        model.beginChangingShortcut()
        model.capturedShortcutSaved(false)
        model.capturedShortcutSaved(true, symbols: ["fn"])
        #expect(!model.showsShortcutConflict)
        #expect(!model.isRecordingShortcut)
        #expect(model.shortcutSymbols == ["fn"])
        #expect(editor.cancels == 1)
    }

    @Test func cancelClearsTheConflictAndCancelsRecording() {
        let model = make()
        model.beginChangingShortcut()
        model.capturedShortcutSaved(false)
        model.cancelChangingShortcut()
        #expect(!model.showsShortcutConflict)
        #expect(!model.isRecordingShortcut)
        #expect(editor.cancels == 1)
    }
}

@Suite @MainActor struct SettingsModelTests {
    private let store = InMemoryStore()

    @Test func autoDetectDimsAndDisablesTheList() {
        let model = DictationSettingsModel(store: store)
        #expect(model.languageListOpacity == 0.35)
        #expect(!model.isLanguageListEnabled)
        model.setAutoDetect(false)
        #expect(model.languageListOpacity == 1)
        #expect(model.isLanguageListEnabled)
        #expect(store.object(forKey: DictationDefaultsKey.autoDetect) as? Bool == false)
    }

    @Test func theSearchFiltersAndReportsNoMatches() {
        let model = DictationSettingsModel(store: store)
        #expect(model.emptyResultsText == nil)
        model.languageSearchText = " qqq "
        #expect(model.visibleLanguages.isEmpty)
        #expect(model.emptyResultsText == "No languages match \"qqq\"")
    }

    @Test func selectingStoresTheCode() {
        let model = DictationSettingsModel(store: store)
        model.selectLanguage(DictationLanguageCatalog.language(forCode: "fr"))
        #expect(store.string(forKey: DictationDefaultsKey.language) == "fr")
        #expect(model.isSelected(DictationLanguageCatalog.language(forCode: "fr")))
    }

    @Test func aBlankDraftIsDimmedAndAddsNothing() {
        let model = DictationSettingsModel(store: store)
        model.draftWord = "  "
        #expect(model.addButtonOpacity == 0.5)
        model.addDraftWord()
        #expect(model.words == ["HeyHelpii", "Claude"])
        #expect(model.draftWord == "  ")
    }

    @Test func theDraftClearsWhetherOrNotTheListGrew() {
        let model = DictationSettingsModel(store: store)
        model.draftWord = "Ada"
        #expect(model.addButtonOpacity == 1)
        model.addDraftWord()
        #expect(model.words == ["HeyHelpii", "Claude", "Ada"])
        #expect(model.draftWord == "")
        model.draftWord = "ada"
        model.addDraftWord()
        #expect(model.words.count == 3)
        #expect(model.draftWord == "")
    }

    @Test func removeTakesAWordOut() {
        let model = DictationSettingsModel(store: store)
        model.removeWord("claude")
        #expect(model.words == ["HeyHelpii"])
    }

    @Test func appearingPicksUpAWordLearnedElsewhereAndResetsMulti() {
        let model = DictationSettingsModel(store: store)
        DictationVocabulary(store: store).add("Learned")
        store.set("multi", forKey: DictationDefaultsKey.language)
        model.pageAppeared()
        #expect(model.words.contains("Learned"))
        #expect(model.selectedLanguageCode == "en")
    }

    @Test func availabilityComesFromTheInjectedCheck() {
        let model = DictationSettingsModel(store: store, hasLocalRecognizer: { $0 == "en" })
        #expect(model.isLanguageAvailableLocally(DictationLanguageCatalog.language(forCode: "en")))
        #expect(!model.isLanguageAvailableLocally(DictationLanguageCatalog.language(forCode: "rup")))
    }
}

/// "Batch", through its local rerun.
@Suite struct SessionAudioTests {
    private func audio(bytes: Int) -> DictationSessionAudio {
        var audio = DictationSessionAudio()
        audio.append(DictationAudioFrame(pcm16: Data(repeating: 1, count: bytes)))
        return audio
    }

    @Test func secondsAreBytesOverTwoOver16000() {
        #expect(audio(bytes: 32_000).seconds == 1)
    }

    @Test func aQuarterSecondIsTheMinimum() {
        #expect(audio(bytes: 8_000).isLongEnoughToTranscribe)
        #expect(!audio(bytes: 7_998).isLongEnoughToTranscribe)
    }

    @Test func theCapIs360Seconds() {
        #expect(DictationSessionAudio.byteCap == 360 * 16_000 * 2)
        var capped = audio(bytes: DictationSessionAudio.byteCap)
        capped.append(DictationAudioFrame(pcm16: Data(repeating: 1, count: 100)))
        #expect(capped.pcm16.count == DictationSessionAudio.byteCap)
    }

    @Test func theWavHeaderIsMono16BitAt16000() {
        let wav = audio(bytes: 4).wav
        func u32(_ at: Int) -> UInt32 { wav[at..<at + 4].reversed().reduce(0) { $0 << 8 | UInt32($1) } }
        func u16(_ at: Int) -> UInt16 { wav[at..<at + 2].reversed().reduce(0) { $0 << 8 | UInt16($1) } }
        #expect(wav.count == 48)
        #expect(String(decoding: wav[0..<4], as: UTF8.self) == "RIFF")
        #expect(u32(4) == 40)
        #expect(String(decoding: wav[8..<16], as: UTF8.self) == "WAVEfmt ")
        #expect(u16(20) == 1)
        #expect(u16(22) == 1)
        #expect(u32(24) == 16_000)
        #expect(u32(28) == 32_000)
        #expect(u16(32) == 2)
        #expect(u16(34) == 16)
        #expect(String(decoding: wav[36..<40], as: UTF8.self) == "data")
        #expect(u32(40) == 4)
    }
}

@Suite @MainActor struct BatchClientTests {
    private let recognizer = FakeBatchRecognizer()

    private func make(language: String = "de") -> DictationBatchClient {
        DictationBatchClient(recognizer: recognizer, languageCode: language, context: DictationClientContext(appName: "Notes"))
    }

    private final class Box { var results: [String] = [] }

    private func collect(_ client: DictationBatchClient) -> Box {
        let box = Box()
        client.finish { if case .success(let text) = $0 { box.results.append(text) } }
        return box
    }

    @Test func tooLittleAudioIsEmptyWithoutARecognizerRun() {
        let client = make()
        client.append(DictationAudioFrame(pcm16: Data(count: 100)))
        #expect(collect(client).results == [""])
        #expect(recognizer.requests.isEmpty)
    }

    @Test(arguments: [("de", "de"), ("multi", nil), ("", nil)] as [(String, String?)])
    func theLanguageIsSentWhenNonEmptyAndNotMulti(code: String, sent: String?) {
        let client = make(language: code)
        client.append(DictationAudioFrame(pcm16: Data(count: 8_000)))
        _ = collect(client)
        #expect(recognizer.requests.first?.languageCode == sent)
        #expect(recognizer.requests.first?.audioSeconds == 0.25)
    }

    @Test func theResultComesBack() {
        let client = make()
        client.append(DictationAudioFrame(pcm16: Data(count: 8_000)))
        let box = collect(client)
        recognizer.complete(.success("hello"))
        #expect(box.results == ["hello"])
    }

    @Test func cancelSilencesTheResultAndStopsTheWork() {
        let client = make()
        client.append(DictationAudioFrame(pcm16: Data(count: 8_000)))
        let box = collect(client)
        client.cancel()
        #expect(recognizer.works.first?.isCancelled == true)
        recognizer.complete(.success("late"))
        #expect(box.results.isEmpty)
    }

    @Test func knownTermsAreLimitedTo50() {
        let context = DictationClientContext(appName: "Notes", knownTerms: (0..<60).map { "t\($0)" })
        #expect(context.knownTerms.count == 50)
    }
}
