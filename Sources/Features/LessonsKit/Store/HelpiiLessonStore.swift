import Combine
import CoreGraphics
import Foundation

/// Finder and Trash actions, kept behind a protocol so tests never touch the real Trash.
public protocol LessonWorkspace: Sendable {
    func recycle(_ url: URL) async throws
    func reveal(_ url: URL)
    func open(_ url: URL)
}

public enum LessonStorageLocation {
    public static let lessonsFolderName = "Lessons"
    public static let appSupportFolderName = "HeyHelpii"

    public static func defaultRoot(fileManager: FileManager = .default, supportFolderName: String = appSupportFolderName) -> URL {
        let support = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support", isDirectory: true)
        return support
            .appendingPathComponent(supportFolderName, isDirectory: true)
            .appendingPathComponent(lessonsFolderName, isDirectory: true)
    }
}

/// The saved lessons on disk, newest first.
@MainActor
public final class HelpiiLessonStore: ObservableObject {
    @Published public private(set) var lessons: [StoredHelpiiLesson] = []
    @Published public private(set) var hasLoaded = false

    public let root: URL
    private let writer: LessonFolderWriter
    private let workspace: any LessonWorkspace
    private let date: @Sendable () -> Date
    private let makeID: @Sendable () -> UUID
    private let log: LessonLog
    private var loading: Task<Void, Never>?

    public init(
        root: URL = LessonStorageLocation.defaultRoot(),
        writer: LessonFolderWriter = LessonFolderWriter(),
        workspace: any LessonWorkspace,
        date: @escaping @Sendable () -> Date = { Date() },
        makeID: @escaping @Sendable () -> UUID = { UUID() },
        log: @escaping LessonLog = LessonLogging.system
    ) {
        self.root = root
        self.writer = writer
        self.workspace = workspace
        self.date = date
        self.makeID = makeID
        self.log = log
        hasLoaded = true
        reload()
    }

    /// Lists the root on a utility task and replaces `lessons`.
    public func reload() {
        let root = root
        loading = Task { [weak self] in
            let loaded = await Task.detached(priority: .utility) { Self.readLessons(root: root) }.value
            self?.lessons = loaded
        }
    }

    /// Resolves once the listing started by the last `reload` is in.
    public func waitUntilLoaded() async {
        await loading?.value
    }

    /// A listing failure gives nothing. A folder with no readable `lesson.json` is dropped silently. Newest first.
    public nonisolated static func readLessons(root: URL) -> [StoredHelpiiLesson] {
        let urls = (try? FileManager.default.contentsOfDirectory(
            at: root,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        )) ?? []
        let decoder = HelpiiLesson.jsonDecoder()
        let stored = urls.compactMap { folder -> StoredHelpiiLesson? in
            let file = folder.appendingPathComponent(LessonFolderLayout.lesson)
            guard let data = try? Data(contentsOf: file), let lesson = try? decoder.decode(HelpiiLesson.self, from: data) else {
                return nil
            }
            return StoredHelpiiLesson(lesson: lesson, folderURL: folder)
        }
        return stored.sorted { $0.lesson.createdAt > $1.lesson.createdAt }
    }

    /// The fields a saved lesson takes from its draft, stamped with a new id and date.
    public nonisolated static func lesson(from draft: HelpiiLessonDraft, id: UUID, createdAt: Date) -> HelpiiLesson {
        HelpiiLesson(
            id: id,
            title: draft.title,
            createdAt: createdAt,
            question: draft.question,
            model: draft.model,
            canvasWidth: Int(draft.canvasSize.width),
            canvasHeight: Int(draft.canvasSize.height),
            displayWidth: Double(draft.displaySize.width),
            displayHeight: Double(draft.displaySize.height),
            lines: draft.lines,
            duration: draft.duration,
            hasNarration: !draft.narrationSamples.isEmpty
        )
    }

    /// Writes on a utility task. On success the lesson goes first in `lessons`. On failure logs and returns nil.
    public func save(_ draft: HelpiiLessonDraft) async -> StoredHelpiiLesson? {
        let lesson = Self.lesson(from: draft, id: makeID(), createdAt: date())
        let writer = writer
        let root = root
        let result = await Task.detached(priority: .utility) {
            Result { try writer.write(lesson: lesson, draft: draft, root: root) }
        }.value
        switch result {
        case let .success(stored):
            lessons.insert(stored, at: 0)
            log(String(
                format: "lesson saved: \"%@\" (%ld lines, %.1f s) in %@",
                lesson.title, lesson.lines.count, lesson.duration, stored.folderURL.lastPathComponent
            ))
            return stored
        case let .failure(error):
            log("lesson not saved: \(error)")
            return nil
        }
    }

    /// Out of the list first, then to the Trash. A Trash failure only logs.
    public func delete(_ stored: StoredHelpiiLesson) async {
        lessons.removeAll { $0.id == stored.id }
        do {
            try await workspace.recycle(stored.folderURL)
        } catch {
            log("lesson could not go to the Trash: \(error)")
        }
    }

    public func reveal(_ stored: StoredHelpiiLesson) {
        workspace.reveal(stored.folderURL)
    }

    /// Creates the root first so there is always something to open.
    public func openFolder() {
        try? writer.files.createDirectory(at: root)
        workspace.open(root)
    }

    /// Account reset: removes the Lessons root and reloads.
    public func removeAll() {
        try? FileManager.default.removeItem(at: root)
        reload()
    }

    public func stored(id: UUID) -> StoredHelpiiLesson? {
        lessons.first { $0.id == id }
    }
}
