import Foundation
import Testing
@testable import InkNotesKit

final class TestClock: InkClock, @unchecked Sendable {
    private let lock = NSLock()
    private var value: Double

    init(_ value: Double = 1_000_000) {
        self.value = value
    }

    func now() -> Double {
        lock.lock()
        defer { lock.unlock() }
        return value
    }

    func advance(_ seconds: Double) {
        lock.lock()
        value += seconds
        lock.unlock()
    }
}

final class ManualTimer: InkRepeatingTimer {
    var isInvalidated = false
    func invalidate() { isInvalidated = true }
}

final class ManualScheduler: InkTimerScheduling, @unchecked Sendable {
    private(set) var intervals: [TimeInterval] = []
    private(set) var timers: [ManualTimer] = []

    func schedule(every interval: TimeInterval, action: @escaping @Sendable () -> Void) -> any InkRepeatingTimer {
        intervals.append(interval)
        let timer = ManualTimer()
        timers.append(timer)
        return timer
    }
}

private func tempDirectory() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("inknotes-tests-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

@Suite("Note store")
@MainActor
struct InkNoteStoreTests {
    private func makeStore(_ clock: TestClock = TestClock(), scheduler: ManualScheduler = ManualScheduler()) throws -> (InkNoteStore, URL, TestClock) {
        let base = try tempDirectory()
        return (InkNoteStore(baseDirectory: base, clock: clock, scheduler: scheduler), base, clock)
    }

    @Test func emptyTextIsNotAVersion() throws {
        let (store, base, _) = try makeStore()
        defer { try? FileManager.default.removeItem(at: base) }
        #expect(!store.save(noteID: "job:1", path: nil, text: "  \n ", isEdit: false))
        #expect(store.versions(for: "job:1").isEmpty)
    }

    @Test func sameTextIsNotAVersionUnlessItSettlesAPartial() throws {
        let (store, base, clock) = try makeStore()
        defer { try? FileManager.default.removeItem(at: base) }
        #expect(store.save(noteID: "n", path: nil, text: "# T\nhello\n", isEdit: false))
        #expect(!store.save(noteID: "n", path: nil, text: "# T\nhello\n", isEdit: false))
        clock.advance(1)
        #expect(store.save(noteID: "n", path: nil, text: "# T\nhello there\n", isEdit: true, isPartial: true))
        clock.advance(1)
        #expect(store.save(noteID: "n", path: nil, text: "# T\nhello there\n", isEdit: true))
    }

    @Test func partialsUnderPointFourFiveSecondsApartAreDropped() throws {
        let (store, base, clock) = try makeStore()
        defer { try? FileManager.default.removeItem(at: base) }
        store.save(noteID: "n", path: nil, text: "# T\nfirst\n", isEdit: false)
        #expect(store.save(noteID: "n", path: nil, text: "# T\nfirst a \n", isEdit: true, isPartial: true))
        clock.advance(0.44)
        #expect(!store.save(noteID: "n", path: nil, text: "# T\nfirst a b \n", isEdit: true, isPartial: true))
        clock.advance(0.02)
        #expect(store.save(noteID: "n", path: nil, text: "# T\nfirst a b c \n", isEdit: true, isPartial: true))
    }

    @Test func aSavedVersionNeverGoesBackInTime() throws {
        let (store, base, _) = try makeStore()
        defer { try? FileManager.default.removeItem(at: base) }
        let first = Date(timeIntervalSince1970: 2_000)
        store.save(noteID: "n", path: nil, text: "# T\none\n", isEdit: false, at: first)
        store.save(noteID: "n", path: nil, text: "# T\ntwo\n", isEdit: true, at: Date(timeIntervalSince1970: 1_000))
        #expect(store.versions(for: "n")[1].at == first)
    }

    @Test func versionCapKeepsFirstAndNewest() throws {
        let (store, base, clock) = try makeStore()
        defer { try? FileManager.default.removeItem(at: base) }
        for index in 0..<260 {
            store.save(noteID: "n", path: nil, text: "# T\nline \(index)\n", isEdit: index > 0)
            clock.advance(1)
        }
        let versions = store.versions(for: "n")
        #expect(versions.count == 240)
        #expect(versions[0].text.contains("line 0\n"))
        #expect(versions[1].text.contains("line 21\n"))
        #expect(versions[239].text.contains("line 259\n"))
    }

    @Test func settledSaveDropsEarlierPartialsButKeepsTheFirst() throws {
        let (store, base, clock) = try makeStore()
        defer { try? FileManager.default.removeItem(at: base) }
        store.save(noteID: "n", path: nil, text: "# T\nzero\n", isEdit: false)
        clock.advance(1)
        store.save(noteID: "n", path: nil, text: "# T\nzero a \n", isEdit: true, isPartial: true)
        clock.advance(1)
        store.save(noteID: "n", path: nil, text: "# T\nzero a b \n", isEdit: true, isPartial: true)
        clock.advance(1)
        store.save(noteID: "n", path: nil, text: "# T\nzero a b\n", isEdit: true)
        #expect(store.versions(for: "n").map(\.wasPartial) == [false, false])
    }

    @Test func versionFileIsSecondsSince1970JSONWithTheContractKeys() throws {
        let clock = TestClock(1_700_000_000)
        let (store, base, _) = try makeStore(clock)
        defer { try? FileManager.default.removeItem(at: base) }
        store.save(noteID: "job:abc/1", path: nil, text: "# T\nhi\n", isEdit: false)
        store.flushDiskWork()
        let url = base.appendingPathComponent("local/jobabc1.json")
        let object = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        #expect(object["version"] as? Int == 1)
        let versions = try #require(object["versions"] as? [[String: Any]])
        #expect(versions[0]["at"] as? Double == 1_700_000_000)
        #expect(versions[0]["text"] as? String == "# T\nhi\n")
        #expect(versions[0]["isEdit"] as? Bool == false)
    }

    @Test func versionsReloadFromDisk() throws {
        let clock = TestClock()
        let (store, base, _) = try makeStore(clock)
        defer { try? FileManager.default.removeItem(at: base) }
        store.save(noteID: "n", path: nil, text: "# T\nhi\n", isEdit: false)
        store.flushDiskWork()
        let reopened = InkNoteStore(baseDirectory: base, clock: clock, scheduler: ManualScheduler())
        #expect(reopened.versions(for: "n").map(\.text) == ["# T\nhi\n"])
        #expect(reopened.liveNote(for: "n").title?.text == "T")
    }

    @Test func partialsAreNotPersisted() throws {
        let (store, base, _) = try makeStore()
        defer { try? FileManager.default.removeItem(at: base) }
        store.save(noteID: "n", path: nil, text: "# T\nhi there \n", isEdit: false, isPartial: true)
        store.flushDiskWork()
        #expect(!FileManager.default.fileExists(atPath: store.versionFileURL("n").path))
    }

    @Test func safeIDFiltersAndTakesTheLast200() {
        #expect(InkNotePaths.safeID("job:abc-1_2/x y") == "jobabc-1_2xy")
        #expect(InkNotePaths.safeID(String(repeating: "a", count: 300)).count == 200)
    }

    @Test func storeUsesTheAppsFolderAndScope() {
        #expect(InkNotePaths.defaultBaseDirectory().path.hasSuffix("HeyHelpii/Ink"))
        let store = InkNoteStore(scopeKey: "someone", baseDirectory: URL(fileURLWithPath: "/tmp/x"), scheduler: ManualScheduler())
        #expect(store.versionFileURL("n").path == "/tmp/x/someone/n.json")
    }

    @Test func liveNoteAdvancesIncrementally() throws {
        let (store, base, clock) = try makeStore()
        defer { try? FileManager.default.removeItem(at: base) }
        store.save(noteID: "n", path: nil, text: "# T\none\n", isEdit: false)
        #expect(store.liveNote(for: "n").versionCount == 1)
        clock.advance(10)
        store.save(noteID: "n", path: nil, text: "# T\none two\n", isEdit: true)
        #expect(store.liveNote(for: "n").versionCount == 2)
        #expect(store.liveNote(for: "n").pages[0].blocks[0].words.text == "one two")
    }

    @Test func revisionBumpsOnSave() throws {
        let (store, base, _) = try makeStore()
        defer { try? FileManager.default.removeItem(at: base) }
        let before = store.revision
        store.save(noteID: "n", path: nil, text: "# T\none\n", isEdit: false)
        #expect(store.revision == before + 1)
    }

    @Test func problemsFileIsWrittenAndRemoved() throws {
        let (store, base, clock) = try makeStore()
        defer { try? FileManager.default.removeItem(at: base) }
        let folder = base.appendingPathComponent("job", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let notePath = folder.appendingPathComponent("note.md").path
        let problems = InkNotePaths.problemsPath(forNote: notePath)
        store.save(noteID: "n", path: notePath, text: "no title here\n", isEdit: false)
        store.flushDiskWork()
        #expect(FileManager.default.fileExists(atPath: problems))
        clock.advance(1)
        store.save(noteID: "n", path: notePath, text: "# Title\nall good\n", isEdit: true)
        store.flushDiskWork()
        #expect(!FileManager.default.fileExists(atPath: problems))
    }

    @Test func watcherReadsChangedFilesAndIgnoresHugeOnes() throws {
        let scheduler = ManualScheduler()
        let (store, base, clock) = try makeStore(scheduler: scheduler)
        defer { try? FileManager.default.removeItem(at: base) }
        let path = base.appendingPathComponent("note.md").path
        try "# T\none\n".write(toFile: path, atomically: true, encoding: .utf8)
        store.startWatching(noteID: "n", path: path)
        #expect(store.isWatching("n"))
        #expect(scheduler.intervals == [0.4])
        store.pollWatched()
        #expect(store.versions(for: "n").count == 1)
        #expect(store.versions(for: "n")[0].isEdit == false)
        clock.advance(1)
        store.pollWatched()
        #expect(store.versions(for: "n").count == 1)
        let huge = "# T\n" + String(repeating: "x", count: 524_289)
        try huge.write(toFile: path, atomically: true, encoding: .utf8)
        store.pollWatched()
        #expect(store.versions(for: "n").count == 1)
        store.stopWatching(noteID: "n")
        #expect(scheduler.timers[0].isInvalidated)
    }

    @Test func aNoteWithVersionsIsAnEditFromTheNextWatch() throws {
        let (store, base, clock) = try makeStore()
        defer { try? FileManager.default.removeItem(at: base) }
        let path = base.appendingPathComponent("note.md").path
        store.save(noteID: "n", path: nil, text: "# T\none\n", isEdit: false)
        clock.advance(1)
        try "# T\none two\n".write(toFile: path, atomically: true, encoding: .utf8)
        store.startWatching(noteID: "n", path: path)
        store.pollWatched()
        let last = try #require(store.versions(for: "n").last)
        #expect(last.isEdit)
        #expect(last.startsNewEdit == true)
    }

    @Test func tickSwapsTheBoxAndSavesAVersion() throws {
        let (store, base, clock) = try makeStore()
        defer { try? FileManager.default.removeItem(at: base) }
        let path = base.appendingPathComponent("note.md").path
        let text = "# T\n- [ ] Book flights\n- [X] Pack\n"
        try text.write(toFile: path, atomically: true, encoding: .utf8)
        store.save(noteID: "n", path: path, text: text, isEdit: false)
        clock.advance(1)
        #expect(store.tick(noteID: "n", path: path, itemText: "Book flights"))
        #expect(try String(contentsOfFile: path, encoding: .utf8) == "# T\n- [x] Book flights\n- [X] Pack\n")
        #expect(store.versions(for: "n").count == 2)
        clock.advance(1)
        #expect(store.tick(noteID: "n", path: path, itemText: "Pack"))
        #expect(try String(contentsOfFile: path, encoding: .utf8) == "# T\n- [x] Book flights\n- [ ] Pack\n")
        // The tick already recorded this file state, so the watcher doesn't read it again.
        store.startWatching(noteID: "n", path: path)
        let count = store.versions(for: "n").count
        store.pollWatched()
        #expect(store.versions(for: "n").count == count)
    }

    @Test func tickSkipsFencedCode() {
        let text = "```\n- [ ] Same\n```\n- [ ] Same\n"
        #expect(InkNoteTick.toggling(itemText: "Same", in: text) == "```\n- [ ] Same\n```\n- [x] Same\n")
    }

    @Test func tickWithNoMatchIsNil() {
        #expect(InkNoteTick.toggling(itemText: "Nope", in: "- [ ] Same\n") == nil)
    }

    @Test func settlingAndHomeLookup() throws {
        let clock = TestClock(1_000)
        let (store, base, _) = try makeStore(clock)
        defer { try? FileManager.default.removeItem(at: base) }
        store.save(noteID: "n", path: nil, text: "# T\none\n", isEdit: false)
        let free = store.liveNote(for: "n").penFreeAt
        #expect(!store.isSettled("n", at: free + 0.6 + 1.5))
        #expect(store.isSettled("n", at: free + 0.6 + 1.7))
        #expect(abs(store.settleWait("n", at: free) - (0.6 + 1.8)) < 1e-9)
        let recent = try #require(store.homeNote(for: "n"))
        #expect(recent.startedAt == Date(timeIntervalSince1970: 1_000))
        clock.advance(3_601)
        #expect(store.homeNote(for: "n")?.startedAt == .distantPast)
        #expect(store.homeNote(for: "none") == nil)
    }

    @Test func clearForgetsAndMarksFresh() throws {
        let (store, base, clock) = try makeStore()
        defer { try? FileManager.default.removeItem(at: base) }
        store.save(noteID: "n", path: nil, text: "# T\none\n", isEdit: false)
        store.flushDiskWork()
        store.clear("n")
        store.flushDiskWork()
        #expect(store.versions(for: "n").isEmpty)
        #expect(!FileManager.default.fileExists(atPath: store.versionFileURL("n").path))
        #expect(store.homeNote(for: "n")?.note.versionCount == 0)
        #expect(!store.isSettled("n", at: clock.now() + 1_000))
    }
}

@Suite("Live note files")
@MainActor
struct InkLiveNoteFilesTests {
    @Test func pollsAtHalfASecondAndForwardsSavedText() throws {
        let base = try tempDirectory()
        defer { try? FileManager.default.removeItem(at: base) }
        let scheduler = ManualScheduler()
        let files = InkLiveNoteFiles(scheduler: scheduler)
        var saved: [String] = []
        files.onSaved = { _, _, text in saved.append(text) }
        let path = base.appendingPathComponent("note.md").path
        try "one".write(toFile: path, atomically: true, encoding: .utf8)
        files.watch(noteID: "n", path: path)
        #expect(scheduler.intervals == [0.5])
        #expect(saved == ["one"])
        files.poll()
        #expect(saved == ["one"])
        #expect(files.notes["n"]?.text == "one")
        #expect(files.notes["n"]?.isBeingWritten == false)
    }

    @Test func aDisappearingFileClearsTheNote() throws {
        let base = try tempDirectory()
        defer { try? FileManager.default.removeItem(at: base) }
        let files = InkLiveNoteFiles(scheduler: ManualScheduler())
        let path = base.appendingPathComponent("note.md").path
        try "one".write(toFile: path, atomically: true, encoding: .utf8)
        files.watch(noteID: "n", path: path)
        try FileManager.default.removeItem(atPath: path)
        files.poll()
        #expect(files.notes["n"] == nil)
    }

    @Test func oversizedFilesAreIgnored() throws {
        let base = try tempDirectory()
        defer { try? FileManager.default.removeItem(at: base) }
        let files = InkLiveNoteFiles(scheduler: ManualScheduler())
        var saved = 0
        files.onSaved = { _, _, _ in saved += 1 }
        let path = base.appendingPathComponent("note.md").path
        try String(repeating: "x", count: 524_289).write(toFile: path, atomically: true, encoding: .utf8)
        files.watch(noteID: "n", path: path)
        #expect(saved == 0)
    }

    @Test func streamedTextPublishesThroughTheDebounce() throws {
        let files = InkLiveNoteFiles(scheduler: ManualScheduler())
        var streamed: [String] = []
        files.onStreamed = { _, _, text in streamed.append(text) }
        files.watch(noteID: "n", path: "/nonexistent/note.md")
        files.streamed(noteID: "n", text: "a")
        files.streamed(noteID: "n", text: "ab")
        files.publishStreamed()
        #expect(streamed == ["ab"])
        #expect(files.notes["n"]?.isBeingWritten == true)
        #expect(InkLiveNoteFiles.streamDebounce == 0.12)
    }

    @Test func stateLabelsAndColors() {
        #expect(InkLiveNoteState.writing.label == "Writing")
        #expect(InkLiveNoteState.needsYou.label == "Needs you")
        #expect(InkLiveNoteState.ready.label == "Ready")
        #expect(InkLiveNoteState.done.label == "Done")
        #expect(InkLiveNoteState.writing.colorHex == 0x3A7BF0)
        #expect(InkLiveNoteState.needsYou.colorHex == 0xC77A00)
        #expect(InkLiveNoteState.ready.colorHex == 0x1F9D57)
        #expect(InkLiveNoteState.done.colorHex == 0x8E93A3)
    }
}

@Suite("Fresh pages, plan removal, patches, tools")
@MainActor
struct InkAgentTests {
    private func noteFolder() throws -> (URL, String) {
        let base = try tempDirectory()
        return (base, base.appendingPathComponent("note.md").path)
    }

    @Test func aMessageOpensAFreshPageAndClearsTheFiles() throws {
        let (base, path) = try noteFolder()
        defer { try? FileManager.default.removeItem(at: base) }
        try "# T\n".write(toFile: path, atomically: true, encoding: .utf8)
        let pagesDir = InkNotePaths.pagesPath(forNote: path)
        try FileManager.default.createDirectory(atPath: pagesDir, withIntermediateDirectories: true)
        let clock = TestClock()
        let pages = InkNotePages(clock: clock)
        let store = InkNoteStore(baseDirectory: base, clock: clock, scheduler: ManualScheduler())
        store.save(noteID: "n", path: nil, text: "# T\nhi\n", isEdit: false)
        let page = pages.beginMessage(noteID: "n", notePath: path, message: "  do this \n", store: store, files: nil)
        #expect(page == InkNotePage(number: 1, userMessage: "do this"))
        #expect(!FileManager.default.fileExists(atPath: path))
        #expect(!FileManager.default.fileExists(atPath: pagesDir))
        #expect(store.versions(for: "n").isEmpty)
        let next = pages.beginMessage(noteID: "n", notePath: path, message: "next", store: nil, files: nil)
        #expect(next?.number == 2)
    }

    @Test func aMessageUnderTenSecondsAfterATapKeepsThePage() throws {
        let (base, path) = try noteFolder()
        defer { try? FileManager.default.removeItem(at: base) }
        try "# T\n".write(toFile: path, atomically: true, encoding: .utf8)
        let clock = TestClock()
        let pages = InkNotePages(clock: clock)
        pages.stampAction(noteID: "n")
        clock.advance(9.9)
        #expect(pages.beginMessage(noteID: "n", notePath: path, message: "tap", store: nil, files: nil) == nil)
        #expect(FileManager.default.fileExists(atPath: path))
        // The stamp clears, so the next message is a fresh page.
        #expect(pages.beginMessage(noteID: "n", notePath: path, message: "again", store: nil, files: nil) != nil)
    }

    @Test func aMessageOverTenSecondsAfterATapOpensAPage() throws {
        let (base, path) = try noteFolder()
        defer { try? FileManager.default.removeItem(at: base) }
        let clock = TestClock()
        let pages = InkNotePages(clock: clock)
        pages.stampAction(noteID: "n")
        clock.advance(10)
        #expect(pages.beginMessage(noteID: "n", notePath: path, message: "m", store: nil, files: nil) != nil)
    }

    @Test func routineRunIsMarked() throws {
        let (base, path) = try noteFolder()
        defer { try? FileManager.default.removeItem(at: base) }
        let pages = InkNotePages(clock: TestClock())
        #expect(pages.beginRoutineRun(noteID: "n", notePath: path, store: nil, files: nil).isRoutineRun)
    }

    @Test func previousNoteIsSetAside() throws {
        let (base, path) = try noteFolder()
        defer { try? FileManager.default.removeItem(at: base) }
        try "# Old\n".write(toFile: path, atomically: true, encoding: .utf8)
        #expect(InkNotePages.setAsidePreviousNote(notePath: path, jobFolder: base.path))
        let previous = InkNotePaths.previousNotePath(inJobFolder: base.path)
        #expect(try String(contentsOfFile: previous, encoding: .utf8) == "# Old\n")
    }

    @Test func planOffRemovesUnmarkedBoxesAndKeepsNeeds() {
        let text = """
        # T
        ## In short
        > Checking prices now
        - [ ] Find flights {now}
        - [x] Read reviews
        - [ ] Send the form {needs}
        Real line {now}
        :::todo[Theirs]
        - [ ] Their box
        :::
        ## Second
        - [ ] Kept box
        """
        let result = InkPlanOff.removingPlan(from: text)
        #expect(!result.contains("Find flights"))
        #expect(!result.contains("Read reviews"))
        #expect(result.contains("- [ ] Send the form {needs}"))
        #expect(result.contains("Real line"))
        #expect(!result.contains("Real line {now}"))
        #expect(result.contains("Their box"))
        #expect(result.contains("Kept box"))
        #expect(!result.contains("Checking prices"))
    }

    @Test func planOffKeepsAnAnswerWithBig() {
        #expect(InkPlanOff.removingPlan(from: "> Checking done {big=\"3\"}").contains("Checking done"))
        #expect(InkPlanOff.removingPlan(from: "> Finding things") == "")
        #expect(InkPlanOff.removingPlan(from: "> Looking around") == "")
        #expect(InkPlanOff.removingPlan(from: "> The answer").contains("The answer"))
    }

    @Test func patchAddTakesPlusLines() {
        #expect(InkPatchStream.apply(kind: .add, diff: "+# Title\n+hello", to: nil) == "# Title\nhello")
    }

    @Test func patchUpdateAppliesCompleteHunksAndStopsAtTheTail() {
        let base = "# T\n- one\n- two\n"
        let diff = "@@\n - one\n-- two\n+- three\n+- four"
        // `- four` has no newline yet, so it isn't applied.
        let result = InkPatchStream.apply(kind: .update, diff: diff, to: base)
        #expect(result == "# T\n- one\n- three\n")
    }

    @Test func patchUpdateWithNoBaseIsNil() {
        #expect(InkPatchStream.apply(kind: .update, diff: "@@\n-a\n+b\n", to: nil) == nil)
    }

    @Test func patchWithNoMatchingContextIsNil() {
        #expect(InkPatchStream.apply(kind: .update, diff: "@@\n-nope\n+b\n", to: "a\n") == nil)
    }

    @Test func noteToolNames() {
        #expect(InkNoteTools.names == ["note", "note_add", "note_tick", "note_answer", "note_replace", "note_remove"])
    }

    @Test func noteToolsEditWithTheEditorRules() throws {
        #expect(try InkNoteTools.apply(tool: "note", arguments: ["md": "# T"], to: nil) == "# T")
        #expect(throws: InkNoteTools.Failure.edit("find is empty")) { try InkNoteTools.apply(tool: "note_replace", arguments: [:], to: "a") }
        #expect(throws: InkNoteTools.Failure.edit("unknown op zzz")) { try InkNoteTools.apply(tool: "zzz", arguments: [:], to: "a") }
        #expect(InkNoteTools.definitions.map(\.name) == ["note_add", "note_replace", "note_remove", "note_tick", "note_answer", "note"])
    }

    @Test func briefHeadingPathWriterAndWrapper() {
        let brief = InkBrief.compose(.init(target: .job(id: "1"), notePath: "/w/note.md", writer: .noteTools, freshPage: InkNotePage(number: 2, userMessage: "m"), currentNoteText: "# T\n", guidePath: "/g/note-guide.md"))
        #expect(brief.hasPrefix("THIS JOB'S NOTE: /w/note.md"))
        #expect(brief.contains("note_add"))
        #expect(brief.contains("A FRESH PAGE FOR THIS MESSAGE"))
        #expect(brief.contains("<note_as_it_is_now>\n# T\n</note_as_it_is_now>"))
        #expect(brief.contains("/g/note-guide.md"))
        #expect(brief.contains("note.problems"))
    }

    @Test func briefVariantsByTargetWriterAndRun() {
        let helpii = InkBrief.compose(.init(target: .helpii(slug: "s"), notePath: "/p", writer: .applyPatch))
        #expect(helpii.hasPrefix("THIS HELPII'S NOTE"))
        #expect(helpii.contains("apply_patch"))
        let tools = InkBrief.compose(.init(target: .job(id: "1"), notePath: "/p", writer: .fileTools, freshPage: InkNotePage(number: 1, userMessage: "", isRoutineRun: true)))
        #expect(tools.contains("write tool"))
        #expect(tools.contains("A FRESH PAGE FOR THIS RUN"))
    }

    @Test func briefTruncatesTheNoteAtTheLimit() {
        let brief = InkBrief.compose(.init(target: .job(id: "1"), notePath: "/p", writer: .fileTools, currentNoteText: String(repeating: "x", count: 50), noteTextLimit: 10))
        #expect(brief.contains("<note_as_it_is_now>\nxxxxxxxxxx\n</note_as_it_is_now>"))
    }

    @Test func writerSelectionFollowsTheStreamPatchesDefault() {
        let defaults = UserDefaults(suiteName: "ink-brief-tests-\(UUID().uuidString)")!
        #expect(InkBrief.streamsPatches(defaults: defaults))
        defaults.set(false, forKey: "HelpiiLiveNotesStreamPatches")
        #expect(!InkBrief.streamsPatches(defaults: defaults))
        #expect(InkBrief.writer(streamPatches: true, hasNoteTools: false) == .applyPatch)
        #expect(InkBrief.writer(streamPatches: false, hasNoteTools: false) == .fileTools)
        #expect(InkBrief.writer(streamPatches: true, hasNoteTools: true) == .noteTools)
    }

    @Test func briefContainsNoVendorName() {
        let brief = InkBrief.compose(.init(target: .job(id: "1"), notePath: "/p", writer: .noteTools))
        #expect(!brief.contains("HeyHelpii"))
        #expect(!InkBrief.guide.contains("HeyHelpii"))
    }

    @Test func guideWrites() throws {
        let base = try tempDirectory()
        defer { try? FileManager.default.removeItem(at: base) }
        let url = try InkBrief.writeGuide(toDirectory: base)
        #expect(try String(contentsOf: url, encoding: .utf8).hasPrefix("# How to write note.md"))
    }
}

@Suite("Note actions")
@MainActor
struct InkActionTests {
    private let question = InkDocument.Block(kind: .question, text: "Which one?", attributes: ["yes": "A", "no": "B"])

    @Test func objectKeys() {
        #expect(InkObjectKey.key(for: .init(kind: .letter, attributes: ["to": "Dana", "subject": "Hi"])) == "letter|Dana|Hi")
        #expect(InkObjectKey.key(for: question) == "question|Which one?")
        #expect(InkObjectKey.key(for: .init(kind: .ask, text: "Go")) == "ask")
        #expect(InkObjectKey.key(for: .init(kind: .review, text: "R", items: [.init(text: "a"), .init(text: "b")])) == "review|R|a|b")
    }

    @Test func builderShortStrings() {
        let ask = InkNoteActions.ask(block: .init(kind: .ask, text: "Find it", attributes: ["say": "Find it cheaper"]))
        #expect(ask.kind == .ask)
        #expect(ask.marginWords == "you asked: Find it")
        #expect(ask.helpiiLine == "On it.")
        #expect(ask.analyticsAction == "ask_tapped")
        #expect(ask.message.contains("Find it cheaper"))

        let answer = InkNoteActions.question(block: question, label: "Yes", value: "A")
        #expect(answer.kind == .answer)
        #expect(answer.marginWords == "you said: Yes")
        #expect(answer.helpiiLine == "Got it.")
        #expect(answer.analyticsAction == "question_answered")

        let send = InkNoteActions.letterSend(block: .init(kind: .letter, attributes: ["send": "Send to Dana"]))
        #expect(send.kind == .send)
        #expect(send.marginWords == "you said: send it")
        #expect(send.helpiiLine == "Okay, I'll send it.")
        #expect(send.analyticsAction == "letter_send")

        let review = InkNoteActions.review(block: .init(kind: .review), ticked: ["a", "b"], total: 3)
        #expect(review.kind == .review)
        #expect(review.helpiiLine == "Okay, those 2.")
        #expect(review.reviewedItems == ["a", "b"])
        #expect(review.analyticsAction == "review_go_ahead")
        #expect(InkNoteActions.review(block: .init(kind: .review), ticked: ["a"], total: 3).helpiiLine == "Okay, that one.")

        let skipped = InkNoteActions.reviewSkipped(block: .init(kind: .review))
        #expect(skipped.marginWords == "you said: not now")
        #expect(skipped.helpiiLine == "Okay, none of them.")
        #expect(skipped.analyticsAction == "review_skipped")

        let option = InkNoteActions.option(block: question, chosen: "Porto", wasTyped: false)
        #expect(option.marginWords == "you said: Porto")
        #expect(option.helpiiLine == "Got it.")
        #expect(option.analyticsMethod == "option")
        #expect(InkNoteActions.option(block: question, chosen: "x", wasTyped: true).analyticsMethod == "typed")

        let form = InkNoteActions.form(block: .init(kind: .form), answers: [("Town", "Porto"), ("Age", "")], usedBestGuess: false)
        #expect(form.marginWords == "you sent 1 answer")
        #expect(form.helpiiLine == "Thanks, carrying on.")
        #expect(form.analyticsAction == "form_sent")
        #expect(form.analyticsCounts["fields_total"] == 2)
        #expect(InkNoteActions.form(block: .init(kind: .form), answers: [("A", "1"), ("B", "2")], usedBestGuess: false).marginWords == "you sent 2 answers")
        let guess = InkNoteActions.form(block: .init(kind: .form), answers: [("A", "")], usedBestGuess: true)
        #expect(guess.marginWords == "you said: use your best guess")
        #expect(guess.message.contains("best guess"))

        let connect = InkNoteActions.connect(block: .init(kind: .connect), app: "Gmail")
        #expect(connect.marginWords == "you said: Gmail is connected")
        #expect(connect.helpiiLine == "Trying again.")
        #expect(connect.analyticsAction == "connect_confirmed")

        let item = InkNoteActions.item(block: .init(kind: .items), action: "Draft", row: "Smile")
        #expect(item.marginWords == "you said: Draft")
        #expect(item.helpiiLine == "On it.")
        #expect(item.analyticsAction == "item_action")

        let quiz = InkNoteActions.quizScore(block: .init(kind: .quiz), right: 3, total: 5, misses: [])
        #expect(quiz.marginWords == "you sent your score: 3/5")
        #expect(quiz.helpiiLine == "Nice work.")
        #expect(quiz.analyticsAction == "quiz_score_sent")

        let pick = InkNoteActions.galleryPick(block: .init(kind: .gallery), pick: "Logo A")
        #expect(pick.marginWords == "you picked: Logo A")
        #expect(pick.helpiiLine == "Good pick.")
        #expect(pick.analyticsAction == "gallery_pick")

        let criteria = InkNoteActions.criteria(block: .init(kind: .criteria), changed: [("Pay", "$50")])
        #expect(criteria.marginWords == "you changed 1 criteria")
        #expect(criteria.helpiiLine == "Updated.")
        #expect(criteria.analyticsAction == "criteria_saved")

        let retone = InkNoteActions.letterRetone(block: .init(kind: .letter), tone: "Shorter")
        #expect(retone.helpiiLine == "Rewriting it.")
        #expect(retone.analyticsAction == "letter_retone")
        #expect(retone.message.contains("Do not send"))
    }

    @Test func messagesContainNoVendorName() {
        let actions = [
            InkNoteActions.ask(block: .init(kind: .ask, text: "x")),
            InkNoteActions.letterSend(block: .init(kind: .letter)),
            InkNoteActions.reviewSkipped(block: .init(kind: .review)),
        ]
        #expect(actions.allSatisfy { !$0.message.contains("HeyHelpii") })
    }

    @Test func resolvePathRules() {
        #expect(InkNoteActions.resolvePath("/a/b.png", notePath: "/w/note.md") == "/a/b.png")
        #expect(InkNoteActions.resolvePath("https://x.example/a", notePath: "/w/note.md") == "https://x.example/a")
        #expect(InkNoteActions.resolvePath("out/a.png", notePath: "/w/note.md") == "/w/out/a.png")
        #expect(InkNoteActions.resolvePath("~/a.png", notePath: "/w/note.md") == (("~/a.png") as NSString).expandingTildeInPath)
    }

    @Test func openEventNames() {
        #expect(InkNoteActions.openEventName(for: "https://a") == "link_opened")
        #expect(InkNoteActions.openEventName(for: "http://a") == "link_opened")
        #expect(InkNoteActions.openEventName(for: "/a/b") == "file_opened")
    }

    @Test func aDuplicateUnderThreeSecondsIsIgnored() {
        let clock = TestClock()
        let sender = InkActionSender(clock: clock)
        var sent: [String] = []
        sender.sendToAgent = { _, message in sent.append(message) }
        let action = InkNoteActions.ask(block: .init(kind: .ask, text: "x"))
        #expect(sender.perform(action, noteID: "n", thingID: "t", isRunning: false))
        clock.advance(2.9)
        #expect(!sender.perform(action, noteID: "n", thingID: "t", isRunning: false))
        clock.advance(0.2)
        #expect(sender.perform(action, noteID: "n", thingID: "t", isRunning: false))
        #expect(sent.count == 2)
    }

    @Test func sendingStampsThePageRecordsAndTracks() throws {
        let base = try tempDirectory()
        defer { try? FileManager.default.removeItem(at: base) }
        let clock = TestClock(1_700_000_000)
        let pages = InkNotePages(clock: clock)
        let store = InkActionsStore(baseDirectory: base)
        let sender = InkActionSender(clock: clock, pages: pages, actions: store)
        var events: [String: [String: String]] = [:]
        var volume: Float?
        sender.track = { events[$0] = $1 }
        sender.playSound = { volume = $0 }
        sender.perform(InkNoteActions.ask(block: .init(kind: .ask, text: "x")), noteID: "n", thingID: "job1", isRunning: true)
        #expect(pages.beginMessage(noteID: "n", notePath: base.appendingPathComponent("note.md").path, message: "m", store: nil, files: nil) == nil)
        #expect(store.actions(for: "job1").count == 1)
        #expect(store.actions(for: "job1")[0].wasSentWhileRunning)
        #expect(events["note_ask_tapped"]?["action"] == "ask_tapped")
        #expect(events["note_ask_tapped"]?["was_running"] == "true")
        #expect(volume == 0.2)
    }

    @Test func actionsFileHasTheContractKeysAndReloads() throws {
        let base = try tempDirectory()
        defer { try? FileManager.default.removeItem(at: base) }
        let store = InkActionsStore(baseDirectory: base)
        store.record(InkSentAction(kind: .review, objectKey: "review|x", marginWords: "w", sentAt: Date(timeIntervalSince1970: 123), wasSentWhileRunning: false, reviewedItems: ["a"]), thingID: "job1")
        store.flushDiskWork()
        let url = base.appendingPathComponent("local/note-actions.json")
        let object = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        #expect(object["version"] as? Int == 1)
        let byThing = try #require(object["actionsByThingID"] as? [String: [[String: Any]]])
        let entry = try #require(byThing["job1"]?.first)
        #expect(entry["kind"] as? String == "review")
        #expect(entry["objectKey"] as? String == "review|x")
        #expect(entry["marginWords"] as? String == "w")
        #expect(entry["sentAt"] as? Double == 123)
        #expect(entry["wasSentWhileRunning"] as? Bool == false)
        #expect(entry["reviewedItems"] as? [String] == ["a"])
        let reopened = InkActionsStore(baseDirectory: base)
        reopened.load()
        #expect(reopened.actions(for: "job1").count == 1)
    }

    @Test func feedbackPendingUntilTheNoteChangesOrNineHundredSeconds() {
        let sent = InkSentAction(kind: .ask, objectKey: "ask", marginWords: "w", sentAt: Date(timeIntervalSince1970: 100), wasSentWhileRunning: false)
        let pending = InkActionFeedback.from(sent: [sent], noteChangedAt: Date(timeIntervalSince1970: 50), now: Date(timeIntervalSince1970: 200))
        #expect(pending.pending == sent)
        #expect(pending.answered.isEmpty)
        let expired = InkActionFeedback.from(sent: [sent], noteChangedAt: nil, now: Date(timeIntervalSince1970: 1_001))
        #expect(expired.pending == nil)
        let answered = InkActionFeedback.from(sent: [sent], noteChangedAt: Date(timeIntervalSince1970: 150), now: Date(timeIntervalSince1970: 200))
        #expect(answered.pending == nil)
        #expect(answered.answered["ask"] == sent)
    }
}

final class FakeProvider: InkConnections.Provider, @unchecked Sendable {
    var apps: [InkConnections.App] = [.init(slug: "gmail", displayName: "Gmail")]
    var signInThrows = false
    var signInFinishes = true
    var confirms = true

    func apps() async -> [InkConnections.App] { apps }
    func beginSignIn(slug: String, source: String) async throws {
        if signInThrows { throw CocoaError(.userCancelled) }
    }
    func waitForSignIn(slug: String) async -> Bool { signInFinishes }
    func confirmConnection(slug: String) async -> Bool { confirms }
}

@Suite("Connections")
@MainActor
struct InkConnectionTests {
    @Test func stageNames() {
        #expect(InkConnections.Phase.opening.stage == "opening")
        #expect(InkConnections.Phase.waitingForSignIn.stage == "waiting_for_sign_in")
        #expect(InkConnections.Phase.checking.stage == "checking")
        #expect(InkConnections.Phase.connected.stage == "connected")
    }

    @Test func copyMatchesTheContract() {
        #expect(InkConnections.Message.cantConnect == "Connecting this app isn't supported yet.")
        #expect(InkConnections.Message.couldntOpen == "The sign-in page didn't open. Try again.")
        #expect(InkConnections.Message.notFinished == "Sign-in wasn't completed. Try again.")
        #expect(InkConnections.Message.stillSyncing == "Still syncing. Give it a moment and try again.")
        #expect(InkConnections.Message.connect("Gmail") == "Connect Gmail")
        #expect(InkConnections.Message.reconnect("Gmail") == "Reconnect Gmail")
        #expect(InkConnections.Message.connected("Gmail") == "Gmail is connected")
        #expect(InkConnections.Message.signIn("Gmail") == "Finish signing in to Gmail in your browser, then return here.")
        #expect(InkConnections.analyticsSource == "ink_note")
    }

    @Test func successRunsCompletionOnce() async {
        let provider = FakeProvider()
        let connections = InkConnections(provider: provider)
        await connections.refresh()
        var completed = 0
        var events: [String] = []
        connections.track = { name, _ in events.append(name) }
        await connections.connect(slug: "gmail") { completed += 1 }
        #expect(connections.phases["gmail"] == .connected)
        #expect(completed == 1)
        #expect(connections.apps["gmail"]?.isConnected == true)
        #expect(events == ["connect_started", "connect_confirmed"])
        await connections.connect(slug: "gmail")
        #expect(completed == 1)
    }

    @Test func unknownSlugFails() async {
        let connections = InkConnections(provider: FakeProvider())
        await connections.refresh()
        await connections.connect(slug: "nope")
        #expect(connections.phases["nope"] == .failed(InkConnections.Message.cantConnect))
    }

    @Test func eachFailureHasItsMessageAndStage() async {
        let provider = FakeProvider()
        let connections = InkConnections(provider: provider)
        await connections.refresh()
        var stages: [String] = []
        connections.track = { name, properties in
            if name == "connect_failed" { stages.append(properties["stage"] ?? "") }
        }
        provider.signInThrows = true
        await connections.connect(slug: "gmail")
        #expect(connections.phases["gmail"] == .failed(InkConnections.Message.couldntOpen))
        provider.signInThrows = false
        provider.signInFinishes = false
        await connections.connect(slug: "gmail", isRetry: true)
        #expect(connections.phases["gmail"] == .failed(InkConnections.Message.notFinished))
        provider.signInFinishes = true
        provider.confirms = false
        await connections.connect(slug: "gmail", isRetry: true)
        #expect(connections.phases["gmail"] == .failed(InkConnections.Message.stillSyncing))
        #expect(stages == ["opening", "waiting_for_sign_in", "checking"])
    }

    @Test func alreadyConnectedConfirmsWithoutSignIn() async {
        let provider = FakeProvider()
        provider.apps = [.init(slug: "gmail", displayName: "Gmail", isConnected: true)]
        let connections = InkConnections(provider: provider)
        await connections.refresh()
        var properties: [String: String] = [:]
        connections.track = { name, values in
            if name == "connect_confirmed" { properties = values }
        }
        await connections.connect(slug: "gmail")
        #expect(connections.phases["gmail"] == .connected)
        #expect(properties["already_connected"] == "true")
        #expect(properties["after_sign_in"] == "false")
    }

    @Test func slugFromBlock() {
        #expect(InkConnections.slug(for: .init(kind: .connect, text: "Google Sheets")) == "google_sheets")
        #expect(InkConnections.slug(for: .init(kind: .connect, text: "x", attributes: ["app": "GMAIL"])) == "gmail")
    }
}

@Suite("Live steps")
@MainActor
struct InkLiveStepTests {
    @Test(arguments: [
        (InkWorkStep.Kind.search, "searching X", "searched X", "searching the web", "searched the web", "magnifyingglass"),
        (.read, "reading X", "read X", "reading a page", "read a page", "doc.text"),
        (.file, "working on X", "worked on X", "working on a file", "worked on a file", "doc"),
        (.apps, "checking X", "checked X", "checking your apps", "checked your apps", "square.grid.2x2"),
    ])
    func objectKinds(kind: InkWorkStep.Kind, present: String, past: String, presentFallback: String, pastFallback: String, symbol: String) {
        #expect(kind.present("X") == present)
        #expect(kind.past("X") == past)
        #expect(kind.present(nil) == presentFallback)
        #expect(kind.past(nil) == pastFallback)
        #expect(kind.symbol == symbol)
    }

    @Test(arguments: [
        (InkWorkStep.Kind.look, "looking through the page", "looked through the page", "text.magnifyingglass"),
        (.math, "doing the math", "did the math", "function"),
        (.note, "writing the note", "wrote the note", "pencil.line"),
        (.mac, "using your Mac", "used your Mac", "cursorarrow"),
    ])
    func fixedKinds(kind: InkWorkStep.Kind, present: String, past: String, symbol: String) {
        #expect(kind.present(nil) == present)
        #expect(kind.past(nil) == past)
        #expect(kind.symbol == symbol)
    }

    @Test(arguments: ["gmail_send", "outlook read", "google calendar", "drive list", "notion_query", "LINEAR_create", "github search", "slack_post", "composio tool", "multi execute", "tool schema"])
    func appTools(name: String) {
        #expect(InkStepMapper.step(tool: name, argument: nil, at: 0).kind == .apps)
    }

    @Test(arguments: ["screenshot", "list window", "click", "type text", "launch app", "scroll", "hotkey", "press key", "desktop thing"])
    func macTools(name: String) {
        #expect(InkStepMapper.step(tool: name, argument: nil, at: 0).kind == .mac)
    }

    @Test func mathNoteAndFileTools() {
        #expect(InkStepMapper.step(tool: "calculator", argument: "1+2", at: 0).kind == .math)
        #expect(InkStepMapper.step(tool: "apply_patch", argument: "/w/note.md", at: 0).kind == .note)
        #expect(InkStepMapper.step(tool: "note_add", argument: nil, at: 0).kind == .note)
        let file = InkStepMapper.step(tool: "write_file", argument: "/w/report.pdf", at: 0)
        #expect(file.kind == .file)
        #expect(file.object == "report.pdf")
    }

    @Test func commentaryPrefixes() {
        #expect(InkStepMapper.step(commentary: "Search: best desks", at: 0)?.kind == .search)
        #expect(InkStepMapper.step(commentary: "Reading: a page", at: 0)?.kind == .read)
        #expect(InkStepMapper.step(commentary: "Finding: x", at: 0)?.kind == .look)
        #expect(InkStepMapper.step(commentary: "Editing: x", at: 0)?.kind == .file)
        #expect(InkStepMapper.step(commentary: "Using: x", at: 0)?.kind == .apps)
        #expect(InkStepMapper.step(commentary: "Other", at: 0) == nil)
    }

    @Test func searchTextIsCleaned() {
        #expect(InkStepMapper.cleanSearch("site:a.example intitle:desk best | desk") == "a.example desk best desk")
        #expect(InkStepMapper.cleanSearch("www.example.com") == "example.com")
    }

    @Test func batchesJoin() {
        #expect(InkLiveLine.batchText(["a"]) == "a")
        #expect(InkLiveLine.batchText(["a", "b"]) == "a and b")
        #expect(InkLiveLine.batchText(["a", "b", "c"]) == "a, b and c")
        #expect(InkLiveLine.batchText(["a", "b", "c", "d"]) == "a, b and 2 more")
    }

    @Test func aBatchLineIsReplacedInPlace() {
        let clock = TestClock()
        let steps = InkLiveSteps(clock: clock)
        steps.recordBatch(kind: .search, text: "rent prices", icons: [], batchID: "p1", threadID: "t")
        clock.advance(0.5)
        let icons = (0..<6).map { InkLiveLine.Icon.site(host: "s\($0).com") }
        steps.recordBatch(kind: .read, text: "2 searches · 1 of 6 sites", icons: icons, batchID: "p1", threadID: "t")
        #expect(steps.lines["t"]?.text == "2 searches · 1 of 6 sites")
        #expect(steps.lines["t"]?.icons.count == 4 && steps.lines["t"]?.moreIcons == 2)
        steps.recordBatch(kind: .search, text: "other", icons: [], batchID: "p2", threadID: "t")
        #expect(steps.lines["t"]?.text == "2 searches · 1 of 6 sites")
        clock.advance(2.5)
        steps.tick(threadID: "t")
        #expect(steps.lines["t"]?.text == "other")
    }

    @Test func aHeldLineShowsWhenItsWaitIsOver() {
        let clock = TestClock()
        var pending: [(TimeInterval, @MainActor () -> Void)] = []
        let steps = InkLiveSteps(clock: clock, schedule: { pending.append(($0, $1)) })
        steps.record(InkWorkStep(kind: .search, object: "a", at: 0), threadID: "t")
        clock.advance(1)
        steps.record(InkWorkStep(kind: .read, object: "b", at: 1), threadID: "t")
        #expect(steps.lines["t"]?.text == "searching a")
        #expect(pending.count == 1 && abs(pending[0].0 - 1.5) < 1e-9)
        clock.advance(1.5)
        pending[0].1()
        #expect(steps.lines["t"]?.text == "reading b")
    }

    @Test func linesAreRateLimited() {
        let clock = TestClock()
        let steps = InkLiveSteps(clock: clock)
        steps.record(InkWorkStep(kind: .search, object: "a", at: 0), threadID: "t")
        #expect(steps.lines["t"]?.text == "searching a")
        clock.advance(1)
        steps.record(InkWorkStep(kind: .read, object: "b", at: 1), threadID: "t")
        #expect(steps.lines["t"]?.text == "searching a")
        steps.tick(threadID: "t")
        #expect(steps.lines["t"]?.text == "searching a")
        clock.advance(1.6)
        steps.tick(threadID: "t")
        #expect(steps.lines["t"]?.text == "reading b")
        #expect(steps.steps["t"]?.kind == .read)
    }
}
