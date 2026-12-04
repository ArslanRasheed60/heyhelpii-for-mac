import Foundation

/// The pure half of the `edit` tool.
public enum TextEdits {
    public struct Edit: Sendable, Equatable {
        public var oldText: String
        public var newText: String

        public init(oldText: String, newText: String) {
            self.oldText = oldText
            self.newText = newText
        }
    }

    public enum Failure: Error, Sendable, Equatable, LocalizedError {
        case noEdits
        case emptyOldText(index: Int)
        case notFound(index: Int)
        case notUnique(index: Int, count: Int)
        case overlapping(first: Int, second: Int)

        public var errorDescription: String? {
            switch self {
            case .noEdits: return "No edits were given. Nothing changed."
            case .emptyOldText(let index): return "Edit \(index + 1) has empty oldText. Nothing changed."
            case .notFound(let index): return "Edit \(index + 1): oldText was not found. Nothing changed."
            case .notUnique(let index, let count): return "Edit \(index + 1): oldText appears \(count) times and must appear once. Nothing changed."
            case .overlapping(let first, let second): return "Edits \(first + 1) and \(second + 1) overlap. Nothing changed."
            }
        }
    }

    public static func parse(_ input: JSONValue) -> [Edit]? {
        input["edits"]?.arrayValue?.compactMap { edit in
            guard let oldText = edit["oldText"]?.stringValue, let newText = edit["newText"]?.stringValue else { return nil }
            return Edit(oldText: oldText, newText: newText)
        }
    }

    public static func apply(_ edits: [Edit], to original: String) throws -> String {
        guard !edits.isEmpty else { throw Failure.noEdits }
        let source = Array(original.utf16)

        var matches: [(index: Int, start: Int, end: Int)] = []
        for (index, edit) in edits.enumerated() {
            let needle = Array(edit.oldText.utf16)
            guard !needle.isEmpty else { throw Failure.emptyOldText(index: index) }
            let found = occurrences(of: needle, in: source)
            guard let first = found.first else { throw Failure.notFound(index: index) }
            guard found.count == 1 else { throw Failure.notUnique(index: index, count: found.count) }
            matches.append((index, first, first + needle.count))
        }

        let ordered = matches.sorted { $0.start < $1.start }
        for (earlier, later) in zip(ordered, ordered.dropFirst()) where later.start < earlier.end {
            throw Failure.overlapping(first: min(earlier.index, later.index), second: max(earlier.index, later.index))
        }

        var result: [UInt16] = []
        result.reserveCapacity(source.count)
        var cursor = 0
        for match in ordered {
            result += source[cursor..<match.start]
            result += Array(edits[match.index].newText.utf16)
            cursor = match.end
        }
        result += source[cursor...]
        return String(decoding: result, as: UTF16.self)
    }

    private static func occurrences(of needle: [UInt16], in haystack: [UInt16]) -> [Int] {
        guard needle.count <= haystack.count else { return [] }
        var found: [Int] = []
        var index = 0
        while index <= haystack.count - needle.count {
            if haystack[index] == needle[0], haystack[index..<(index + needle.count)].elementsEqual(needle) {
                found.append(index)
            }
            index += 1
        }
        return found
    }
}
