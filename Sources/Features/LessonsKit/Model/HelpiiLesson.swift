import CoreGraphics
import Foundation

/// The record in `lesson.json`. JSON keys are these field names, sorted, with ISO 8601 dates.
public struct HelpiiLesson: Codable, Identifiable, Equatable, Sendable {
    public struct Line: Codable, Equatable, Sendable {
        public var text: String
        public var start: Double
        /// nil when the voice audio of some line was not captured; the key is then absent.
        public var length: Double?

        public init(text: String, start: Double, length: Double? = nil) {
            self.text = text
            self.start = start
            self.length = length
        }
    }

    public var id: UUID
    public var title: String
    public var createdAt: Date
    public var question: String
    public var model: String
    public var canvasWidth: Int
    public var canvasHeight: Int
    public var displayWidth: Double
    public var displayHeight: Double
    public var lines: [Line]
    public var duration: Double
    public var hasNarration: Bool

    public init(
        id: UUID,
        title: String,
        createdAt: Date,
        question: String,
        model: String,
        canvasWidth: Int,
        canvasHeight: Int,
        displayWidth: Double,
        displayHeight: Double,
        lines: [Line],
        duration: Double,
        hasNarration: Bool
    ) {
        self.id = id
        self.title = title
        self.createdAt = createdAt
        self.question = question
        self.model = model
        self.canvasWidth = canvasWidth
        self.canvasHeight = canvasHeight
        self.displayWidth = displayWidth
        self.displayHeight = displayHeight
        self.lines = lines
        self.duration = duration
        self.hasNarration = hasNarration
    }

    public static func jsonEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }

    public static func jsonDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}

/// A lesson and where its folder is.
public struct StoredHelpiiLesson: Identifiable, Equatable, Sendable {
    public var lesson: HelpiiLesson
    public var folderURL: URL

    public init(lesson: HelpiiLesson, folderURL: URL) {
        self.lesson = lesson
        self.folderURL = folderURL
    }

    public var id: UUID { lesson.id }

    public var programURL: URL { folderURL.appendingPathComponent(LessonFolderLayout.program) }
    public var screenURL: URL { folderURL.appendingPathComponent(LessonFolderLayout.screen) }
    public var posterURL: URL { folderURL.appendingPathComponent(LessonFolderLayout.poster) }
    public var photosURL: URL { folderURL.appendingPathComponent(LessonFolderLayout.photos, isDirectory: true) }
    public var narrationURL: URL { folderURL.appendingPathComponent(LessonFolderLayout.narration) }
    public var lessonURL: URL { folderURL.appendingPathComponent(LessonFolderLayout.lesson) }
}

/// File names inside a lesson folder.
public enum LessonFolderLayout {
    public static let program = "program.js"
    public static let screen = "screen.jpg"
    public static let poster = "poster.jpg"
    public static let photos = "photos"
    public static let narration = "narration.caf"
    public static let lesson = "lesson.json"
}

/// What the recorder hands over at the end of an answer. Nothing is on disk yet.
public struct HelpiiLessonDraft: @unchecked Sendable {
    public var title: String
    public var question: String
    public var model: String
    public var program: String
    public var screenJPEG: Data
    public var canvasSize: CGSize
    public var displaySize: CGSize
    public var lines: [HelpiiLesson.Line]
    public var duration: Double
    public var narrationSamples: [Int16]
    public var narrationSampleRate: Double
    public var poster: CGImage?
    public var photos: [String: CGImage]

    public init(
        title: String,
        question: String,
        model: String,
        program: String,
        screenJPEG: Data,
        canvasSize: CGSize,
        displaySize: CGSize,
        lines: [HelpiiLesson.Line],
        duration: Double,
        narrationSamples: [Int16],
        narrationSampleRate: Double,
        poster: CGImage? = nil,
        photos: [String: CGImage] = [:]
    ) {
        self.title = title
        self.question = question
        self.model = model
        self.program = program
        self.screenJPEG = screenJPEG
        self.canvasSize = canvasSize
        self.displaySize = displaySize
        self.lines = lines
        self.duration = duration
        self.narrationSamples = narrationSamples
        self.narrationSampleRate = narrationSampleRate
        self.poster = poster
        self.photos = photos
    }
}
