import Drawing3DKernel
import DrawingMarks
import Foundation

/// A no-mark call the host reads: `plan`, `seen`, `noted`, `lessonTitle`, `task`, `waitForUser`, `onScreen`. `at` is
/// the mark count when it ran.
public struct ProgramDirective: Sendable, Equatable {
    public var name: String
    public var value: MarkValue
    public var at: Int

    public init(name: String, value: MarkValue, at: Int) {
        self.name = name
        self.value = value
        self.at = at
    }
}

public struct ShapeRequest: Sendable, Equatable {
    public var kind: String
    public var recipeJSON: String

    public init(kind: String, recipeJSON: String) {
        self.kind = kind
        self.recipeJSON = recipeJSON
    }
}

/// The real marks behind the pacer's `PacedMark`s, by mark index. The session only carries the paced form.
///
/// Every run of a stream's program is the same program with the same seed, so run order does not matter: whichever run got
/// furthest has the longest list and shorter runs agree on what they share. After a continuation shortens the program,
/// the latest write at an index wins.
public final class ProgramLedger: @unchecked Sendable {
    private let lock = NSLock()
    private var storedMarks: [Mark] = []
    private var storedDirectives: [ProgramDirective] = []
    private var storedShapes: [ShapeRequest] = []
    private var storedCardType = false
    private var mostMarks = -1
    private var furthest: ProgramScope?

    public init() {}

    public func reset() {
        lock.lock()
        defer { lock.unlock() }
        storedMarks = []
        storedDirectives = []
        storedShapes = []
        storedCardType = false
        mostMarks = -1
        furthest = nil
    }

    func publish(marks: [Mark], directives: [ProgramDirective], shapes: [ShapeRequest], usesCardType: Bool = false, from scope: ProgramScope) {
        lock.lock()
        defer { lock.unlock() }
        if marks.count >= mostMarks { storedCardType = usesCardType }
        if storedMarks.count < marks.count { storedMarks += Array(repeating: Mark(kind: .edit), count: marks.count - storedMarks.count) }
        storedMarks.replaceSubrange(0..<marks.count, with: marks)
        if directives.count >= storedDirectives.count { storedDirectives = directives }
        if shapes.count >= storedShapes.count { storedShapes = shapes }
        // The live scope runs before the analysis of the same prefix, so it gets here first and keeps its tick functions'
        // closure state. A throwaway analysis run never takes over at an equal count.
        if marks.count > mostMarks {
            mostMarks = marks.count
            furthest = scope
        }
    }

    public var marks: [Mark] {
        lock.lock()
        defer { lock.unlock() }
        return storedMarks
    }

    public func mark(at index: Int) -> Mark? {
        lock.lock()
        defer { lock.unlock() }
        return storedMarks.indices.contains(index) ? storedMarks[index] : nil
    }

    public var directives: [ProgramDirective] {
        lock.lock()
        defer { lock.unlock() }
        return storedDirectives
    }

    public var shapeRequests: [ShapeRequest] {
        lock.lock()
        defer { lock.unlock() }
        return storedShapes
    }

    /// The program set `globalThis.__helpiiCardType = true` (a Library card's program does, before it draws), so its
    /// words are set in Barlow (engine `usesCardType`, read when text is painted).
    public var usesCardType: Bool {
        lock.lock()
        defer { lock.unlock() }
        return storedCardType
    }

    /// The scope holding this stream's live tick functions.
    func tickScope() -> ProgramScope? {
        lock.lock()
        defer { lock.unlock() }
        return furthest
    }
}
