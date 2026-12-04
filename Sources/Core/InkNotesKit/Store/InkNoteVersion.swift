import Foundation

/// One saved version of a note.
public struct InkNoteVersion: Sendable, Equatable, Codable {
    public var at: Date
    public var text: String
    public var isEdit: Bool
    public var isPartial: Bool?
    public var startsNewEdit: Bool?

    public init(at: Date, text: String, isEdit: Bool, isPartial: Bool? = nil, startsNewEdit: Bool? = nil) {
        self.at = at
        self.text = text
        self.isEdit = isEdit
        self.isPartial = isPartial
        self.startsNewEdit = startsNewEdit
    }

    public var wasPartial: Bool { isPartial == true }
}

/// `{ "version": <int>, "versions": [...] }`, dates as seconds since 1970..
struct InkVersionFile: Codable {
    static let currentVersion = 1
    var version: Int
    var versions: [InkNoteVersion]
}

/// What a job or Helpii's note hangs off.
public enum InkNoteTarget: Sendable, Equatable, Hashable {
    case helpii(slug: String)
    case job(id: String)

    public var noteID: String {
        switch self {
        case .helpii(let slug): "helpii:\(slug)"
        case .job(let id): "job:\(id)"
        }
    }
}

/// Note files beside the note.
public enum InkNotePaths {
    public static let noteFileName = "note.md"
    public static let pagesDirectoryName = "note-pages"
    public static let previousNoteRelativePath = ".helpii/previous-note.md"

    public static func notePath(inFolder folder: String) -> String {
        ((folder as NSString).appendingPathComponent(noteFileName) as NSString).standardizingPath
    }

    public static func problemsPath(forNote notePath: String) -> String {
        ((notePath as NSString).deletingLastPathComponent as NSString).appendingPathComponent(InkLint.fileName)
    }

    public static func pagesPath(forNote notePath: String) -> String {
        ((notePath as NSString).deletingLastPathComponent as NSString).appendingPathComponent(pagesDirectoryName)
    }

    public static func previousNotePath(inJobFolder folder: String) -> String {
        (folder as NSString).appendingPathComponent(previousNoteRelativePath)
    }

    /// `<safe id>`: the ID filtered to letters, digits, `-` and `_`, last 200 characters.
    public static func safeID(_ noteID: String) -> String {
        let filtered = noteID.filter { ($0.isASCII && ($0.isLetter || $0.isNumber)) || $0 == "-" || $0 == "_" }
        return String(filtered.suffix(200))
    }

    public static func defaultBaseDirectory() -> URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return support.appendingPathComponent("HeyHelpii/Ink", isDirectory: true)
    }
}

/// A live note's state, with its label and color.
public enum InkLiveNoteState: String, Sendable, CaseIterable {
    case writing, needsYou, ready, done

    public var label: String {
        switch self {
        case .writing: "Writing"
        case .needsYou: "Needs you"
        case .ready: "Ready"
        case .done: "Done"
        }
    }

    public var colorHex: UInt32 {
        switch self {
        case .writing: 0x3A7BF0
        case .needsYou: 0xC77A00
        case .ready: 0x1F9D57
        case .done: 0x8E93A3
        }
    }
}

public struct InkHomeNote: Sendable, Equatable {
    public var note: InkLiveNote
    public var startedAt: Date

    public init(note: InkLiveNote, startedAt: Date) {
        self.note = note
        self.startedAt = startedAt
    }
}
