import CoreGraphics
import Foundation

/// The file operations a lesson folder needs, so a test can watch their order or make one fail.
public protocol LessonFileWriting: Sendable {
    func createDirectory(at url: URL) throws
    func write(_ data: Data, to url: URL) throws
    func writeNarration(samples: [Int16], sampleRate: Double, to url: URL) throws
    func fileExists(at url: URL) -> Bool
}

public struct DiskLessonFiles: LessonFileWriting {
    public init() {}

    public func createDirectory(at url: URL) throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    public func write(_ data: Data, to url: URL) throws {
        try data.write(to: url)
    }

    public func writeNarration(samples: [Int16], sampleRate: Double, to url: URL) throws {
        try LessonNarrationFile.write(samples: samples, sampleRate: sampleRate, to: url)
    }

    public func fileExists(at url: URL) -> Bool {
        FileManager.default.fileExists(atPath: url.path)
    }
}

/// Writes one lesson folder in the order. `lesson.json` goes last, so a folder that failed partway has none and load
/// ignores it. Any throw aborts, and the partial folder is left where it is, as there.
public struct LessonFolderWriter: Sendable {
    public var files: any LessonFileWriting
    public var timeZone: TimeZone

    public init(files: any LessonFileWriting = DiskLessonFiles(), timeZone: TimeZone = .current) {
        self.files = files
        self.timeZone = timeZone
    }

    public func write(lesson: HelpiiLesson, draft: HelpiiLessonDraft, root: URL) throws -> StoredHelpiiLesson {
        try files.createDirectory(at: root)

        let base = LessonFolderName.baseName(title: lesson.title, createdAt: lesson.createdAt, timeZone: timeZone)
        let name = LessonFolderName.unique(base) { files.fileExists(at: root.appendingPathComponent($0, isDirectory: true)) }
        let folder = root.appendingPathComponent(name, isDirectory: true)
        try files.createDirectory(at: folder)
        let stored = StoredHelpiiLesson(lesson: lesson, folderURL: folder)

        try files.write(Data(draft.program.utf8), to: stored.programURL)
        try files.write(draft.screenJPEG, to: stored.screenURL)

        if let poster = draft.poster, let data = LessonJPEG.encode(poster, maximumWidth: LessonJPEG.posterMaximumWidth) {
            try files.write(data, to: stored.posterURL)
        }

        if !draft.photos.isEmpty {
            try files.createDirectory(at: stored.photosURL)
            for (key, image) in draft.photos {
                guard let data = LessonJPEG.encode(image, maximumWidth: LessonJPEG.photoMaximumWidth) else { continue }
                try files.write(data, to: stored.photosURL.appendingPathComponent(LessonPhotoNames.fileName(forKey: key)))
            }
        }

        if !draft.narrationSamples.isEmpty {
            try files.writeNarration(samples: draft.narrationSamples, sampleRate: draft.narrationSampleRate, to: stored.narrationURL)
        }

        try files.write(try HelpiiLesson.jsonEncoder().encode(lesson), to: stored.lessonURL)
        return stored
    }
}
