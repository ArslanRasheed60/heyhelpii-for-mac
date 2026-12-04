import Foundation

public struct InkNotePage: Sendable, Equatable {
    public var number: Int
    public var userMessage: String
    public var isRoutineRun: Bool

    public init(number: Int, userMessage: String, isRoutineRun: Bool = false) {
        self.number = number
        self.userMessage = userMessage
        self.isRoutineRun = isRoutineRun
    }
}

/// Fresh pages: every new message or routine run clears the note.
@MainActor
public final class InkNotePages {
    public static let tapKeepsPageWindow = 10.0

    public private(set) var currentPages: [String: InkNotePage] = [:]
    private var lastInkActionAt: [String: Double] = [:]
    private let clock: any InkClock
    public var log: @Sendable (String) -> Void = { _ in }

    public init(clock: any InkClock = InkSystemClock()) {
        self.clock = clock
    }

    /// A note action was sent from this page.
    public func stampAction(noteID: String) {
        lastInkActionAt[noteID] = clock.now()
    }

    /// A message under 10 s after a tap came from the page, so the stamp clears and the page stays. Otherwise the
    /// note's files go and the page number moves on. Returns the new page, or nil when the page stays.
    @discardableResult
    public func beginMessage(noteID: String, notePath: String, message: String, store: InkNoteStore?, files: InkLiveNoteFiles?) -> InkNotePage? {
        if let stamp = lastInkActionAt[noteID], clock.now() - stamp < Self.tapKeepsPageWindow {
            lastInkActionAt[noteID] = nil
            return nil
        }
        return open(noteID: noteID, notePath: notePath, message: message, isRoutineRun: false, store: store, files: files)
    }

    @discardableResult
    public func beginRoutineRun(noteID: String, notePath: String, store: InkNoteStore?, files: InkLiveNoteFiles?) -> InkNotePage {
        open(noteID: noteID, notePath: notePath, message: "", isRoutineRun: true, store: store, files: files)
    }

    private func open(noteID: String, notePath: String, message: String, isRoutineRun: Bool, store: InkNoteStore?, files: InkLiveNoteFiles?) -> InkNotePage {
        let page = InkNotePage(
            number: (currentPages[noteID]?.number ?? 0) + 1,
            userMessage: message.inkTrimmedWhitespaceAndNewlines,
            isRoutineRun: isRoutineRun)
        currentPages[noteID] = page
        let manager = FileManager.default
        for path in [InkNotePaths.pagesPath(forNote: notePath), notePath] where manager.fileExists(atPath: path) {
            do {
                try manager.removeItem(atPath: path)
            } catch {
                log("[ink pages] couldn't clear \(path): \(error)")
            }
        }
        store?.clear(noteID)
        files?.forget(noteID: noteID)
        return page
    }

    /// Sets a job's note aside as `.helpii/previous-note.md`.
    @discardableResult
    public static func setAsidePreviousNote(notePath: String, jobFolder: String) -> Bool {
        let manager = FileManager.default
        guard manager.fileExists(atPath: notePath) else { return false }
        let destination = InkNotePaths.previousNotePath(inJobFolder: jobFolder)
        do {
            try manager.createDirectory(atPath: (destination as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            if manager.fileExists(atPath: destination) { try manager.removeItem(atPath: destination) }
            try manager.copyItem(atPath: notePath, toPath: destination)
            return true
        } catch {
            return false
        }
    }
}

/// Takes the agent's plan off the first page when the job finishes.
public enum InkPlanOff {
    private static let nowRegex = try! NSRegularExpression(pattern: #"\s*\{now\}"#)
    private static let bigRegex = try! NSRegularExpression(pattern: #"\{[^}]*big="#)
    private static let placeholderPrefixes = ["Checking", "Looking", "Finding"]

    /// Returns the text with the plan removed. Lines after the second `## ` are untouched.
    public static func removingPlan(from text: String) -> String {
        var lines: [String] = []
        var headings = 0
        var inContainer = false
        var pastFirstPage = false
        for line in text.components(separatedBy: "\n") {
            let trimmed = line.inkTrimmedWhitespace
            if pastFirstPage {
                lines.append(line)
                continue
            }
            if trimmed.hasPrefix("## ") {
                headings += 1
                if headings == 2 {
                    pastFirstPage = true
                    lines.append(line)
                    continue
                }
            }
            if inContainer {
                if trimmed == ":::" { inContainer = false }
                lines.append(line)
                continue
            }
            if trimmed.hasPrefix(":::"), trimmed.count > 3 {
                inContainer = true
                lines.append(line)
                continue
            }
            if isPlanBox(trimmed) || isPlaceholderAnswer(trimmed) { continue }
            lines.append(nowRegex.stringByReplacingMatches(in: line, range: line.inkFullNSRange, withTemplate: ""))
        }
        return lines.joined(separator: "\n")
    }

    /// An unmarked box. `{needs}` keeps it; `{now}` is the plan's own mark.
    private static func isPlanBox(_ trimmed: String) -> Bool {
        guard trimmed.hasPrefix("- [ ]") || trimmed.hasPrefix("- [x]") || trimmed.hasPrefix("- [X]") else { return false }
        guard let listed = InkListItems.parse(trimmed) else { return false }
        return listed.item.mark == nil || listed.item.mark == .now
    }

    private static func isPlaceholderAnswer(_ trimmed: String) -> Bool {
        guard trimmed.hasPrefix(">") else { return false }
        if bigRegex.firstMatch(in: trimmed, range: trimmed.inkFullNSRange) != nil { return false }
        let body = String(trimmed.dropFirst()).inkTrimmedWhitespace
        return placeholderPrefixes.contains { body.hasPrefix($0) }
    }
}

/// A live preview of a patch still streaming.
public enum InkPatchStream {
    public enum Kind: String, Sendable {
        case add, update
    }

    /// Applies what has arrived of a patch to the last saved text. Complete hunks apply; the incomplete
    /// tail waits. Returns nil when nothing can apply yet.
    public static func apply(kind: Kind, diff: String, to base: String?) -> String? {
        switch kind {
        case .add:
            return addedText(diff)
        case .update:
            guard let base, !base.isEmpty else { return nil }
            return updatedText(diff, base: base)
        }
    }

    /// An `Add File` body: `+` lines. The unfinished last line stays for the partial parser to trim.
    private static func addedText(_ diff: String) -> String? {
        var lines: [String] = []
        for line in diff.components(separatedBy: "\n") {
            if line.hasPrefix("+") {
                lines.append(String(line.dropFirst()))
            } else if line.hasPrefix("***") || line.hasPrefix("@@") {
                continue
            } else if !lines.isEmpty, !line.isEmpty {
                lines.append(line)
            }
        }
        return lines.isEmpty ? nil : lines.joined(separator: "\n")
    }

    private static func updatedText(_ diff: String, base: String) -> String? {
        let hasNewlineEnding = diff.hasSuffix("\n")
        var incoming = diff.components(separatedBy: "\n")
        // The last line is incomplete until its newline arrives.
        if !hasNewlineEnding { incoming.removeLast() } else if incoming.last == "" { incoming.removeLast() }

        var hunks: [[String]] = [[]]
        for line in incoming where !line.hasPrefix("***") {
            if line.hasPrefix("@@") {
                if !hunks[hunks.count - 1].isEmpty { hunks.append([]) }
            } else {
                hunks[hunks.count - 1].append(line)
            }
        }

        var result = base.components(separatedBy: "\n")
        var cursor = 0
        var applied = false
        for hunk in hunks where !hunk.isEmpty {
            guard let (lines, end) = applying(hunk: hunk, to: result, from: cursor) else { continue }
            result = lines
            cursor = end
            applied = true
        }
        return applied ? result.joined(separator: "\n") : nil
    }

    /// Finds the hunk's old lines in `lines` and swaps in its new lines.
    private static func applying(hunk: [String], to lines: [String], from cursor: Int) -> (lines: [String], end: Int)? {
        var old: [String] = []
        var new: [String] = []
        for line in hunk {
            if line.hasPrefix("-") {
                old.append(String(line.dropFirst()))
            } else if line.hasPrefix("+") {
                new.append(String(line.dropFirst()))
            } else {
                let context = line.hasPrefix(" ") ? String(line.dropFirst()) : line
                old.append(context)
                new.append(context)
            }
        }
        guard !old.isEmpty else {
            // Pure insertion with no context lands at the cursor.
            var updated = lines
            updated.insert(contentsOf: new, at: min(cursor, updated.count))
            return (updated, cursor + new.count)
        }
        guard old.count <= lines.count else { return nil }
        for start in stride(from: cursor, through: lines.count - old.count, by: 1) {
            let window = lines[start..<(start + old.count)]
            if zip(window, old).allSatisfy({ $0.inkTrimmedWhitespace == $1.inkTrimmedWhitespace }) {
                var updated = lines
                updated.replaceSubrange(start..<(start + old.count), with: new)
                return (updated, start + new.count)
            }
        }
        return nil
    }
}
