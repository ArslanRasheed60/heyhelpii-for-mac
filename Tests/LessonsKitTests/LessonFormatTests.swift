import AVFoundation
import Foundation
import Testing
@testable import LessonsKit

@Suite("Lesson record")
struct LessonRecordTests {
    @Test func jsonUsesFieldNamesSortedAndISODates() throws {
        let lesson = Fixtures.lesson(
            id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!,
            lines: [.init(text: "a", start: 1, length: 2), .init(text: "b", start: 3)],
            duration: 4,
            hasNarration: true
        )
        let data = try HelpiiLesson.jsonEncoder().encode(lesson)
        let text = String(decoding: data, as: UTF8.self)
        #expect(text.contains("\n"), "pretty printed")
        #expect(text.contains("\"createdAt\" : \"2023-11-14T22:13:20Z\""))

        let keyOrder = ["canvasHeight", "canvasWidth", "createdAt", "displayHeight", "displayWidth", "duration", "hasNarration", "id", "lines", "model", "question", "title"]
        let positions = keyOrder.compactMap { text.range(of: "\"\($0)\"")?.lowerBound }
        #expect(positions.count == keyOrder.count)
        #expect(positions == positions.sorted())

        let object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let lines = try #require(object["lines"] as? [[String: Any]])
        #expect(lines[0]["length"] as? Double == 2)
        #expect(lines[1]["length"] == nil, "an unknown length leaves the key out")
    }

    @Test func roundTrips() throws {
        let lesson = Fixtures.lesson()
        let data = try HelpiiLesson.jsonEncoder().encode(lesson)
        #expect(try HelpiiLesson.jsonDecoder().decode(HelpiiLesson.self, from: data) == lesson)
    }

    @Test func storedLessonIsIdentifiedByItsLessonAndNamesItsFiles() {
        let stored = StoredHelpiiLesson(lesson: Fixtures.lesson(), folderURL: URL(fileURLWithPath: "/x/y"))
        #expect(stored.id == stored.lesson.id)
        #expect(stored.programURL.path == "/x/y/program.js")
        #expect(stored.screenURL.path == "/x/y/screen.jpg")
        #expect(stored.posterURL.path == "/x/y/poster.jpg")
        #expect(stored.photosURL.path == "/x/y/photos")
        #expect(stored.narrationURL.path == "/x/y/narration.caf")
        #expect(stored.lessonURL.path == "/x/y/lesson.json")
    }
}

@Suite("Folder name")
struct LessonFolderNameTests {
    private let utc = TimeZone(identifier: "UTC")!

    @Test func dateThenTitle() {
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        #expect(LessonFolderName.baseName(title: "Tides", createdAt: date, timeZone: utc) == "2023-11-14 22.13 Tides")
    }

    @Test func forbiddenScalarsAreRemovedNotReplaced() {
        #expect(LessonFolderName.cleanedTitle("a/b\\c:d?e%f*g|h\"i<j>k") == "abcdefghijk")
        #expect(LessonFolderName.cleanedTitle("line\none\u{7}") == "lineone")
    }

    @Test func cutToSixtyThenTrimmed() {
        let title = String(repeating: "x", count: 59) + " " + String(repeating: "y", count: 10)
        #expect(LessonFolderName.cleanedTitle(title) == String(repeating: "x", count: 59))
    }

    @Test func emptyBecomesLesson() {
        #expect(LessonFolderName.cleanedTitle("   ") == "Lesson")
        #expect(LessonFolderName.cleanedTitle("///") == "Lesson")
    }

    @Test func collisionsCountFromTwo() {
        #expect(LessonFolderName.unique("n") { _ in false } == "n")
        var taken: Set<String> = ["n"]
        #expect(LessonFolderName.unique("n") { taken.contains($0) } == "n 2")
        taken.insert("n 2")
        #expect(LessonFolderName.unique("n") { taken.contains($0) } == "n 3")
    }
}

@Suite("JPEG")
struct LessonJPEGTests {
    @Test func constants() {
        #expect(LessonJPEG.lessonQuality == 0.86)
        #expect(LessonJPEG.whiteBoardQuality == 0.9)
        #expect(LessonJPEG.posterMaximumWidth == 1800)
        #expect(LessonJPEG.photoMaximumWidth == 1100)
    }

    @Test func imagesWithinTheLimitAreNotRedrawn() {
        #expect(LessonJPEG.scaledSize(width: 1800, height: 900, maximumWidth: 1800) == nil)
    }

    @Test func largerImagesKeepTheirShapeRoundedToNearest() throws {
        let size = try #require(LessonJPEG.scaledSize(width: 3000, height: 1001, maximumWidth: 1800))
        #expect(size.width == 1800)
        #expect(size.height == 601)
        let tie = try #require(LessonJPEG.scaledSize(width: 4, height: 1, maximumWidth: 2))
        #expect(tie.height == 1)  // 0.5 rounds away from zero
    }

    @Test func encodesAJPEGAtTheScaledSize() throws {
        let data = try #require(LessonJPEG.encode(Fixtures.image(width: 2000, height: 1000), maximumWidth: 1800))
        #expect(data.prefix(2) == Data([0xFF, 0xD8]))
        let decoded = try #require(LessonJPEG.decode(data))
        #expect(decoded.width == 1800)
        #expect(decoded.height == 900)
    }

    @Test func whiteBoardIsWhiteAtTheCanvasSizeNeverBelowOne() throws {
        let data = try #require(LessonJPEG.whiteBoard(canvasWidth: 32, canvasHeight: 20))
        let image = try #require(LessonJPEG.decode(data))
        #expect(image.width == 32)
        #expect(image.height == 20)
        let pixels = rgba(of: image)
        #expect(pixel(pixels, x: 10, yFromBottom: 10).r >= 254)

        let tiny = try #require(LessonJPEG.decode(LessonJPEG.whiteBoard(canvasWidth: 0, canvasHeight: -3)!))
        #expect(tiny.width == 1)
        #expect(tiny.height == 1)
    }

    @Test func finalPictureLaysTheWindowOverTheScreenshot() throws {
        let window = LessonJPEG.makeContext(width: 20, height: 20)!
        window.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
        window.fill(CGRect(x: 0, y: 0, width: 10, height: 20))
        let image = try #require(window.makeImage())

        let screen = LessonJPEG.encode(Fixtures.image(width: 20, height: 20, red: 0, green: 0, blue: 1), maximumWidth: 100)!
        let composite = try #require(LessonFinalPicture.composite(window: image, screenJPEG: screen))
        let pixels = rgba(of: composite)
        #expect(pixel(pixels, x: 5, yFromBottom: 5).r > 200, "ink on top")
        #expect(pixel(pixels, x: 15, yFromBottom: 5).b > 200, "screenshot underneath")

        let onWhite = try #require(LessonFinalPicture.composite(window: image, screenJPEG: Data()))
        #expect(pixel(rgba(of: onWhite), x: 15, yFromBottom: 5).g > 250, "white when the screenshot can't be read")
    }
}

@Suite("Photo names")
struct LessonPhotoNameTests {
    @Test func slugKeepsAlphanumericsOfTheNormalizedKey() {
        #expect(LessonPhotoNames.fileName(forKey: "  The Eiffel Tower! ") == "the-eiffel-tower-.jpg")
    }

    @Test func longKeysGetAHashedSuffix() {
        let key = String(repeating: "a", count: 81)
        var hash: UInt64 = 5381
        for _ in 0..<81 { hash = hash &* 33 &+ 97 }
        #expect(LessonPhotoNames.fileName(forKey: key) == String(repeating: "a", count: 80) + "-" + String(hash, radix: 16) + ".jpg")
    }

    @Test func eightyCharactersStayPlain() {
        let key = String(repeating: "a", count: 80)
        #expect(LessonPhotoNames.fileName(forKey: key) == key + ".jpg")
    }

    @Test func programMentionTestIgnoresTheNoPeoplePrefix() {
        #expect(LessonPhotoNames.program("photo(1,2,3,4,'eiffel tower')", mentions: "nopeople: eiffel tower"))
        #expect(LessonPhotoNames.program("photo(1,2,3,4,'eiffel tower')", mentions: "eiffel tower"))
        #expect(!LessonPhotoNames.program("photo(1,2,3,4,'cat')", mentions: "eiffel tower"))
        #expect(!LessonPhotoNames.program("anything", mentions: "nopeople:"))
    }
}

@Suite("Narration file")
struct LessonNarrationTests {
    @Test func formatIsSixteenBitMonoLPCM() {
        let format = LessonNarrationFile.format(sampleRate: 24_000)
        #expect(format.mSampleRate == 24_000)
        #expect(format.mFormatID == kAudioFormatLinearPCM)
        #expect(format.mFormatFlags == 0xC)
        #expect(format.mBytesPerPacket == 2)
        #expect(format.mFramesPerPacket == 1)
        #expect(format.mBytesPerFrame == 2)
        #expect(format.mChannelsPerFrame == 1)
        #expect(format.mBitsPerChannel == 16)
    }

    @Test func writesACAFThatReadsBackSampleForSample() throws {
        let folder = TemporaryFolder()
        let url = folder.file("narration.caf")
        let samples: [Int16] = [0, 1000, -1000, 32767, -32768]
        try LessonNarrationFile.write(samples: samples, sampleRate: 24_000, to: url)

        let file = try AVAudioFile(forReading: url, commonFormat: .pcmFormatInt16, interleaved: true)
        #expect(file.fileFormat.sampleRate == 24_000)
        #expect(file.fileFormat.channelCount == 1)
        #expect(file.length == 5)
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 5))
        try file.read(into: buffer)
        let read = Array(UnsafeBufferPointer(start: buffer.int16ChannelData![0], count: 5))
        #expect(read == samples)
    }

    @Test func failureThrowsAnOSStatusError() {
        let url = URL(fileURLWithPath: "/nonexistent-folder-for-lessonskit/narration.caf")
        #expect {
            try LessonNarrationFile.write(samples: [1], sampleRate: 24_000, to: url)
        } throws: { error in
            (error as NSError).domain == NSOSStatusErrorDomain
        }
    }
}

/// Watches the order of file operations and can refuse one.
final class RecordingFiles: LessonFileWriting, @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [String] = []
    private var existing: Set<String> = []
    var failOn: String?

    var operations: [String] {
        lock.lock()
        defer { lock.unlock() }
        return stored
    }

    private func record(_ url: URL, kind: String) throws {
        lock.lock()
        defer { lock.unlock() }
        if url.lastPathComponent == failOn {
            throw NSError(domain: "test", code: 1)
        }
        stored.append("\(kind) \(url.lastPathComponent)")
        existing.insert(url.path)
    }

    func createDirectory(at url: URL) throws {
        try record(url, kind: "dir")
    }

    func write(_ data: Data, to url: URL) throws {
        try record(url, kind: "file")
    }

    func writeNarration(samples: [Int16], sampleRate: Double, to url: URL) throws {
        try record(url, kind: "audio")
    }

    func fileExists(at url: URL) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return existing.contains(url.path)
    }

    func markExisting(_ url: URL) {
        lock.lock()
        defer { lock.unlock() }
        existing.insert(url.path)
    }
}

@Suite("Folder writer")
struct LessonFolderWriterTests {
    private let root = URL(fileURLWithPath: "/lessons-root")
    private let utc = TimeZone(identifier: "UTC")!

    @Test func writesInTheContractsOrderWithLessonJSONLast() throws {
        let files = RecordingFiles()
        let writer = LessonFolderWriter(files: files, timeZone: utc)
        let draft = Fixtures.draft(narrationSamples: [1, 2], poster: Fixtures.image(), photos: ["eiffel": Fixtures.image()])
        let lesson = HelpiiLessonStore.lesson(from: draft, id: UUID(), createdAt: Date(timeIntervalSince1970: 1_700_000_000))
        let stored = try writer.write(lesson: lesson, draft: draft, root: root)
        #expect(stored.folderURL.lastPathComponent == "2023-11-14 22.13 How tides work")
        #expect(files.operations == [
            "dir lessons-root",
            "dir 2023-11-14 22.13 How tides work",
            "file program.js",
            "file screen.jpg",
            "file poster.jpg",
            "dir photos",
            "file eiffel.jpg",
            "audio narration.caf",
            "file lesson.json",
        ])
    }

    @Test func optionalFilesAreLeftOutWhenThereIsNothingToWrite() throws {
        let files = RecordingFiles()
        let draft = Fixtures.draft()
        let lesson = HelpiiLessonStore.lesson(from: draft, id: UUID(), createdAt: Date())
        _ = try LessonFolderWriter(files: files).write(lesson: lesson, draft: draft, root: root)
        #expect(!files.operations.contains { $0.contains("poster") || $0.contains("photos") || $0.contains("narration") })
    }

    @Test func aFailureStopsBeforeLessonJSONAndLeavesTheFolder() {
        let files = RecordingFiles()
        files.failOn = "screen.jpg"
        let draft = Fixtures.draft()
        let lesson = HelpiiLessonStore.lesson(from: draft, id: UUID(), createdAt: Date())
        #expect(throws: Error.self) {
            try LessonFolderWriter(files: files).write(lesson: lesson, draft: draft, root: root)
        }
        #expect(!files.operations.contains("file lesson.json"))
        #expect(files.operations.contains("file program.js"))
    }

    @Test func aTakenNameGetsANumber() throws {
        let files = RecordingFiles()
        let writer = LessonFolderWriter(files: files, timeZone: utc)
        let draft = Fixtures.draft()
        let lesson = HelpiiLessonStore.lesson(from: draft, id: UUID(), createdAt: Date(timeIntervalSince1970: 1_700_000_000))
        files.markExisting(root.appendingPathComponent("2023-11-14 22.13 How tides work", isDirectory: true))
        let stored = try writer.write(lesson: lesson, draft: draft, root: root)
        #expect(stored.folderURL.lastPathComponent == "2023-11-14 22.13 How tides work 2")
    }

    @Test func aRealFolderHoldsTheRightBytes() throws {
        let folder = TemporaryFolder()
        let draft = Fixtures.draft(narrationSamples: [5, 6, 7], poster: Fixtures.image(width: 2000, height: 1000), photos: ["big photo": Fixtures.image(width: 1200, height: 600)])
        let lesson = HelpiiLessonStore.lesson(from: draft, id: UUID(), createdAt: Date(timeIntervalSince1970: 1_700_000_000))
        let stored = try LessonFolderWriter().write(lesson: lesson, draft: draft, root: folder.url)

        #expect(try String(contentsOf: stored.programURL, encoding: .utf8) == draft.program)
        #expect(try Data(contentsOf: stored.screenURL) == draft.screenJPEG, "the screenshot's bytes are unchanged")
        let poster = try #require(LessonJPEG.decode(try Data(contentsOf: stored.posterURL)))
        #expect(poster.width == 1800)
        let photo = try #require(LessonJPEG.decode(try Data(contentsOf: stored.photosURL.appendingPathComponent("big-photo.jpg"))))
        #expect(photo.width == 1100)
        #expect(try AVAudioFile(forReading: stored.narrationURL).length == 3)
        let read = try HelpiiLesson.jsonDecoder().decode(HelpiiLesson.self, from: Data(contentsOf: stored.lessonURL))
        #expect(read == lesson)
    }
}

@MainActor
@Suite("Store")
struct HelpiiLessonStoreTests {
    private func writeFolder(_ lesson: HelpiiLesson, root: URL, name: String) throws {
        let folder = root.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try HelpiiLesson.jsonEncoder().encode(lesson).write(to: folder.appendingPathComponent("lesson.json"))
    }

    @Test func loadSortsNewestFirstAndIgnoresBadFolders() async throws {
        let folder = TemporaryFolder()
        let older = Fixtures.lesson(title: "Older", createdAt: Date(timeIntervalSince1970: 1000))
        let newer = Fixtures.lesson(title: "Newer", createdAt: Date(timeIntervalSince1970: 2000))
        try writeFolder(older, root: folder.url, name: "a")
        try writeFolder(newer, root: folder.url, name: "b")
        try FileManager.default.createDirectory(at: folder.url.appendingPathComponent("no json"), withIntermediateDirectories: true)
        let corrupt = folder.url.appendingPathComponent("corrupt", isDirectory: true)
        try FileManager.default.createDirectory(at: corrupt, withIntermediateDirectories: true)
        try Data("nope".utf8).write(to: corrupt.appendingPathComponent("lesson.json"))
        try writeFolder(Fixtures.lesson(title: "Hidden"), root: folder.url, name: ".hidden")

        let store = HelpiiLessonStore(root: folder.url, workspace: FakeWorkspace())
        #expect(store.hasLoaded)
        await store.waitUntilLoaded()
        #expect(store.lessons.map(\.lesson.title) == ["Newer", "Older"])
    }

    @Test func aMissingRootLoadsEmpty() async {
        let store = HelpiiLessonStore(root: URL(fileURLWithPath: "/nonexistent-lessons-root"), workspace: FakeWorkspace())
        await store.waitUntilLoaded()
        #expect(store.lessons.isEmpty)
    }

    @Test func saveBuildsTheLessonFromTheDraftAndInsertsFirst() async throws {
        let folder = TemporaryFolder()
        let log = LogRecorder()
        let id = UUID()
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let store = HelpiiLessonStore(root: folder.url, workspace: FakeWorkspace(), date: { date }, makeID: { id }, log: log.closure)
        await store.waitUntilLoaded()

        let stored = try #require(await store.save(Fixtures.draft(narrationSamples: [1, 2, 3])))
        let lesson = stored.lesson
        #expect(lesson.id == id)
        #expect(lesson.createdAt == date)
        #expect(lesson.canvasWidth == 1280)
        #expect(lesson.canvasHeight == 800)
        #expect(lesson.displayWidth == 1440)
        #expect(lesson.displayHeight == 900)
        #expect(lesson.hasNarration)
        #expect(store.lessons.first == stored)
        #expect(log.messages.last == "lesson saved: \"How tides work\" (1 lines, 3.3 s) in \(stored.folderURL.lastPathComponent)")

        let again = try #require(await store.save(Fixtures.draft()))
        #expect(!again.lesson.hasNarration, "no samples means no narration")
        #expect(store.lessons.first == again)
    }

    @Test func aFailedSaveLogsAndReturnsNil() async {
        let files = RecordingFiles()
        files.failOn = "program.js"
        let log = LogRecorder()
        let store = HelpiiLessonStore(root: URL(fileURLWithPath: "/nowhere"), writer: LessonFolderWriter(files: files), workspace: FakeWorkspace(), log: log.closure)
        await store.waitUntilLoaded()
        #expect(await store.save(Fixtures.draft()) == nil)
        #expect(store.lessons.isEmpty)
        #expect(log.messages.last?.hasPrefix("lesson not saved: ") == true)
    }

    @Test func deleteRemovesFromTheListThenRecycles() async throws {
        let folder = TemporaryFolder()
        let workspace = FakeWorkspace()
        let store = HelpiiLessonStore(root: folder.url, workspace: workspace)
        await store.waitUntilLoaded()
        let stored = try #require(await store.save(Fixtures.draft()))
        await store.delete(stored)
        #expect(store.lessons.isEmpty)
        #expect(workspace.recycled == [stored.folderURL])
    }

    @Test func aTrashFailureOnlyLogs() async throws {
        let folder = TemporaryFolder()
        let workspace = FakeWorkspace()
        workspace.recycleError = NSError(domain: "test", code: 1)
        let log = LogRecorder()
        let store = HelpiiLessonStore(root: folder.url, workspace: workspace, log: log.closure)
        await store.waitUntilLoaded()
        let stored = try #require(await store.save(Fixtures.draft()))
        await store.delete(stored)
        #expect(store.lessons.isEmpty)
        #expect(log.messages.last?.hasPrefix("lesson could not go to the Trash: ") == true)
    }

    @Test func revealAndOpenGoThroughTheWorkspaceAndOpenCreatesTheRoot() async throws {
        let folder = TemporaryFolder()
        let root = folder.url.appendingPathComponent("not yet", isDirectory: true)
        let workspace = FakeWorkspace()
        let store = HelpiiLessonStore(root: root, workspace: workspace)
        await store.waitUntilLoaded()
        store.openFolder()
        #expect(FileManager.default.fileExists(atPath: root.path))
        #expect(workspace.opened == [root])
        let stored = try #require(await store.save(Fixtures.draft()))
        store.reveal(stored)
        #expect(workspace.revealed == [stored.folderURL])
    }

    @Test func accountResetRemovesEverything() async throws {
        let folder = TemporaryFolder()
        let root = folder.url.appendingPathComponent("Lessons", isDirectory: true)
        let store = HelpiiLessonStore(root: root, workspace: FakeWorkspace())
        await store.waitUntilLoaded()
        _ = try #require(await store.save(Fixtures.draft()))
        store.removeAll()
        await store.waitUntilLoaded()
        #expect(store.lessons.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: root.path))
    }

    @Test func defaultRootUsesTheAppsOwnSupportFolder() {
        let root = LessonStorageLocation.defaultRoot()
        #expect(root.lastPathComponent == "Lessons")
        #expect(root.deletingLastPathComponent().lastPathComponent == "HeyHelpii")
    }
}
