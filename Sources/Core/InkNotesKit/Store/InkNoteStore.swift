import Combine
import Foundation

/// Versions, live notes and the watcher behind every note.
@MainActor
public final class InkNoteStore: ObservableObject {
    public static let maxVersions = 240
    public static let partialSpacing = 0.45
    public static let watchInterval = 0.4
    public static let settleMargin = 1.6
    public static let settleWaitMargin = 1.8
    public static let homeAnimationAge = 3600.0

    @Published public private(set) var revision = 0

    public let scopeKey: String
    public let baseDirectory: URL
    private let clock: any InkClock
    private let writeQueue = DispatchQueue(label: "heyhelpii.ink.write", qos: .utility)
    private let problemsQueue = DispatchQueue(label: "heyhelpii.ink.problems", qos: .utility)
    private let scheduler: any InkTimerScheduling

    private var versionsByNoteID: [String: [InkNoteVersion]] = [:]
    private var lastDocumentByNoteID: [String: InkDocument] = [:]
    private var liveNotes: [String: InkLiveNote] = [:]
    private var keptNoteIDs = Set<String>()
    private var watched: [String: Watched] = [:]
    private var finishTimes: [String: [Double]] = [:]
    private var turnsAwaitingTheirFirstEdit = Set<String>()
    private var freshPageNoteIDs = Set<String>()
    private var lastReadStat: [String: NoteStat] = [:]
    private var watchTimer: (any InkRepeatingTimer)?

    private struct Watched {
        var isEdit: Bool
        var path: String
    }

    private struct NoteStat: Equatable {
        var modifiedAt: Date
        var size: Int
    }

    public var log: @Sendable (String) -> Void = { _ in }

    public init(scopeKey: String = "local", baseDirectory: URL? = nil, clock: any InkClock = InkSystemClock(), scheduler: any InkTimerScheduling = InkDispatchTimerScheduler()) {
        self.scopeKey = scopeKey
        self.baseDirectory = (baseDirectory ?? InkNotePaths.defaultBaseDirectory()).appendingPathComponent(scopeKey, isDirectory: true)
        self.clock = clock
        self.scheduler = scheduler
    }

    // MARK: Reading

    public func versions(for noteID: String) -> [InkNoteVersion] { loadVersions(noteID) }

    public func isKept(_ noteID: String) -> Bool { keptNoteIDs.contains(noteID) }
    public func isWatching(_ noteID: String) -> Bool { watched[noteID] != nil }

    /// The timeline for a note, built from saved versions on first use.
    public func liveNote(for noteID: String) -> InkLiveNote {
        if let live = liveNotes[noteID] { return live }
        let note = InkLiveNote.replay(loadVersions(noteID).map(Self.input(from:)))
        liveNotes[noteID] = note
        return note
    }

    /// Nothing is writing and the pen has been free for the margin.
    public func isSettled(_ noteID: String, at now: Double) -> Bool {
        guard watched[noteID] == nil, !freshPageNoteIDs.contains(noteID) else { return false }
        return now > liveNote(for: noteID).tailEndsAt + Self.settleMargin
    }

    /// Seconds to wait until a note can have settled.
    public func settleWait(_ noteID: String, at now: Double) -> Double {
        max(0, liveNote(for: noteID).tailEndsAt + Self.settleWaitMargin - now)
    }

    /// A kept note uses its saved versions, a fresh page with none is empty, and a note last written over an hour ago
    /// starts at the distant past, so it does not animate.
    public func homeNote(for noteID: String) -> InkHomeNote? {
        let versions = loadVersions(noteID)
        if versions.isEmpty {
            return freshPageNoteIDs.contains(noteID) || keptNoteIDs.contains(noteID)
                ? InkHomeNote(note: InkLiveNote(), startedAt: Date(timeIntervalSince1970: clock.now()))
                : nil
        }
        let note = liveNote(for: noteID)
        let last = versions[versions.count - 1].at
        let age = clock.now() - last.timeIntervalSince1970
        let startedAt = age > Self.homeAnimationAge ? Date.distantPast : versions[0].at
        return InkHomeNote(note: note, startedAt: startedAt)
    }

    // MARK: Saving

    /// Returns whether the note gained a version.
    @discardableResult
    public func save(noteID: String, path: String?, text: String, isEdit: Bool, isPartial: Bool = false, at date: Date? = nil) -> Bool {
        guard !text.inkTrimmedWhitespaceAndNewlines.isEmpty else { return false }
        var versions = loadVersions(noteID)
        let last = versions.last
        if let last, last.text == text, !(last.wasPartial && !isPartial) { return false }
        let now = date ?? Date(timeIntervalSince1970: clock.now())
        if isPartial, let last, last.wasPartial, now.timeIntervalSince(last.at) < Self.partialSpacing { return false }

        let document = InkParser.parse(text, isPartial: isPartial)
        if document.isEmpty, let previous = lastDocument(noteID, versions: versions), !previous.isEmpty { return false }
        // A settled save that reads the same as what the page already shows is not a new version.
        if let last, !last.wasPartial, !isPartial, let previous = lastDocument(noteID, versions: versions), previous == document {
            return false
        }

        let startsNewEdit: Bool? = turnsAwaitingTheirFirstEdit.remove(noteID) != nil ? true : nil
        // Streamed previews collapse when the real save lands; the first version stays.
        if !isPartial, versions.count >= 2 {
            versions = [versions[0]] + versions.dropFirst().filter { !$0.wasPartial }
        }
        let stamped = max(now, versions.last?.at ?? now)
        let version = InkNoteVersion(at: stamped, text: text, isEdit: isEdit, isPartial: isPartial ? true : nil, startsNewEdit: startsNewEdit)
        versions.append(version)
        if versions.count > Self.maxVersions {
            versions = [versions[0]] + versions.suffix(Self.maxVersions - 1)
        }

        versionsByNoteID[noteID] = versions
        lastDocumentByNoteID[noteID] = document
        if var live = liveNotes[noteID] {
            live.advance(Self.input(from: version))
            liveNotes[noteID] = live
        }
        if !isPartial {
            persist(noteID: noteID, versions: versions)
            freshPageNoteIDs.remove(noteID)
            if let path { writeProblems(for: document, notePath: path) }
        }
        revision += 1
        return true
    }

    private func lastDocument(_ noteID: String, versions: [InkNoteVersion]) -> InkDocument? {
        if let known = lastDocumentByNoteID[noteID] { return known }
        guard let last = versions.last else { return nil }
        return InkParser.parse(last.text, isPartial: last.wasPartial)
    }

    static func input(from version: InkNoteVersion) -> InkLiveNote.Input {
        InkLiveNote.Input(
            at: version.at.timeIntervalSince1970,
            document: InkParser.parse(version.text, isPartial: version.wasPartial),
            isEdit: version.isEdit,
            isPartial: version.wasPartial,
            startsNewEdit: version.startsNewEdit)
    }

    /// Text from the live store. The first text on a note that has none is not an edit.
    @discardableResult
    public func ingest(noteID: String, path: String?, text: String, isPartial: Bool = false, at date: Date? = nil) -> Bool {
        let isEdit = watched[noteID]?.isEdit ?? !loadVersions(noteID).isEmpty
        return save(noteID: noteID, path: path, text: text, isEdit: isEdit, isPartial: isPartial, at: date)
    }

    // MARK: Fresh pages

    /// Forgets everything about a note, for a fresh page.
    public func clear(_ noteID: String) {
        versionsByNoteID[noteID] = []
        lastDocumentByNoteID[noteID] = nil
        liveNotes[noteID] = nil
        lastReadStat[noteID] = nil
        turnsAwaitingTheirFirstEdit.remove(noteID)
        finishTimes[noteID] = nil
        freshPageNoteIDs.insert(noteID)
        let url = versionFileURL(noteID)
        writeQueue.async { try? FileManager.default.removeItem(at: url) }
        revision += 1
    }

    public func recordFinish(_ noteID: String) {
        finishTimes[noteID, default: []].append(clock.now())
    }

    // MARK: Watching

    /// A note that already has versions is an edit from here on.
    public func startWatching(noteID: String, path: String, isKept: Bool = false) {
        if isKept { keptNoteIDs.insert(noteID) } else { keptNoteIDs.remove(noteID) }
        guard watched[noteID] == nil else {
            watched[noteID]?.path = path
            return
        }
        let hasVersions = !loadVersions(noteID).filter { !$0.wasPartial }.isEmpty
        watched[noteID] = Watched(isEdit: hasVersions, path: path)
        if hasVersions { turnsAwaitingTheirFirstEdit.insert(noteID) }
        startTimerIfNeeded()
    }

    public func stopWatching(noteID: String) {
        watched[noteID] = nil
        if watched.isEmpty {
            watchTimer?.invalidate()
            watchTimer = nil
        }
        revision += 1
    }

    private func startTimerIfNeeded() {
        guard watchTimer == nil else { return }
        watchTimer = scheduler.schedule(every: Self.watchInterval) { [weak self] in
            Task { @MainActor in self?.pollWatched() }
        }
    }

    public func pollWatched() {
        for (noteID, watch) in watched {
            guard let read = readIfChanged(noteID: noteID, path: watch.path) else { continue }
            save(noteID: noteID, path: watch.path, text: read, isEdit: watch.isEdit)
        }
    }

    private func readIfChanged(noteID: String, path: String) -> String? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: path),
              let modified = attributes[.modificationDate] as? Date,
              let size = (attributes[.size] as? NSNumber)?.intValue else { return nil }
        let stat = NoteStat(modifiedAt: modified, size: size)
        guard stat != lastReadStat[noteID] else { return nil }
        lastReadStat[noteID] = stat
        guard size <= InkDocumentLimits.maxNoteBytes else { return nil }
        return try? String(contentsOfFile: path, encoding: .utf8)
    }

    // MARK: Tick

    /// A user tick is a real edit to `note.md`.
    @discardableResult
    public func tick(noteID: String, path: String, itemText: String) -> Bool {
        guard let text = try? String(contentsOfFile: path, encoding: .utf8),
              let updated = InkNoteTick.toggling(itemText: itemText, in: text) else { return false }
        do {
            try updated.write(toFile: path, atomically: true, encoding: .utf8)
        } catch {
            log("[ink] failed to toggle the checkbox in \(path): \(error)")
            return false
        }
        if let attributes = try? FileManager.default.attributesOfItem(atPath: path),
           let modified = attributes[.modificationDate] as? Date,
           let size = (attributes[.size] as? NSNumber)?.intValue {
            lastReadStat[noteID] = NoteStat(modifiedAt: modified, size: size)
        }
        return save(noteID: noteID, path: path, text: updated, isEdit: true)
    }

    // MARK: Disk

    public func versionFileURL(_ noteID: String) -> URL {
        baseDirectory.appendingPathComponent(InkNotePaths.safeID(noteID) + ".json")
    }

    private func loadVersions(_ noteID: String) -> [InkNoteVersion] {
        if let cached = versionsByNoteID[noteID] { return cached }
        var versions: [InkNoteVersion] = []
        if let data = try? Data(contentsOf: versionFileURL(noteID)) {
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .secondsSince1970
            versions = (try? decoder.decode(InkVersionFile.self, from: data).versions) ?? []
        }
        versionsByNoteID[noteID] = versions
        return versions
    }

    /// Atomic, seconds since 1970, on the utility queue.
    private func persist(noteID: String, versions: [InkNoteVersion]) {
        let url = versionFileURL(noteID)
        let directory = baseDirectory
        let log = self.log
        writeQueue.async {
            do {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                let encoder = JSONEncoder()
                encoder.dateEncodingStrategy = .secondsSince1970
                let data = try encoder.encode(InkVersionFile(version: InkVersionFile.currentVersion, versions: versions))
                try data.write(to: url, options: .atomic)
            } catch {
                log("[ink] couldn't save \(noteID)'s versions: \(error)")
            }
        }
    }

    /// `note.problems` beside the note, gone when the page is clean.
    private func writeProblems(for document: InkDocument, notePath: String) {
        let contents = InkLint.fileContents(for: document)
        let path = InkNotePaths.problemsPath(forNote: notePath)
        problemsQueue.async {
            if let contents {
                try? contents.write(toFile: path, atomically: true, encoding: .utf8)
            } else {
                try? FileManager.default.removeItem(atPath: path)
            }
        }
    }

    /// Waits for queued disk work. For tests and shutdown.
    public func flushDiskWork() {
        writeQueue.sync {}
        problemsQueue.sync {}
    }
}

/// Finding and swapping a checkbox in note text.
public enum InkNoteTick {
    /// Returns the text with the matching item's box swapped, or nil when nothing matches. Fenced code is skipped.
    public static func toggling(itemText: String, in text: String) -> String? {
        let target = InkInlineMarker.strip(itemText).inkTrimmedWhitespace
        var lines = text.components(separatedBy: "\n")
        var inFence = false
        for index in lines.indices {
            let trimmed = lines[index].inkTrimmedWhitespace
            if trimmed.hasPrefix("```") {
                inFence.toggle()
                continue
            }
            guard !inFence, let listed = InkListItems.parse(trimmed), listed.item.isChecked != nil,
                  InkInlineMarker.strip(listed.item.text).inkTrimmedWhitespace == target else { continue }
            guard let swapped = swappingBox(in: lines[index]) else { continue }
            lines[index] = swapped
            return lines.joined(separator: "\n")
        }
        return nil
    }

    private static func swappingBox(in line: String) -> String? {
        if let range = line.range(of: "[ ]") { return line.replacingCharacters(in: range, with: "[x]") }
        if let range = line.range(of: "[x]") { return line.replacingCharacters(in: range, with: "[ ]") }
        if let range = line.range(of: "[X]") { return line.replacingCharacters(in: range, with: "[ ]") }
        return nil
    }
}
