import Foundation

/// How a job's turn touched a file: created, changed or deleted.
public enum JobFileDiffKind: String, Codable, Sendable, CaseIterable {
    case created, changed, deleted

    public var label: String {
        switch self {
        case .created: "Created"
        case .changed: "Changed"
        case .deleted: "Deleted"
        }
    }

    var order: Int {
        switch self {
        case .created: 0
        case .changed: 1
        case .deleted: 2
        }
    }
}

public struct JobFileDiffItem: Codable, Equatable, Sendable, Identifiable {
    public var path: String
    public var kind: JobFileDiffKind
    public var id: String { path }

    public init(path: String, kind: JobFileDiffKind) {
        self.path = path
        self.kind = kind
    }
}

/// One file's size and modification time; equal when both are.
public struct JobFileSnapshot: Equatable, Sendable {
    public var fileSize: UInt64
    public var modificationTime: Double
}

public enum JobFileDiffs {
    /// One level of `directory`, regular files only, hidden files and package contents skipped; keyed by the
    /// standardized path; size and modification date as the file system gives them (0 when missing).
    public static func snapshot(directory: URL, fileManager: FileManager = .default) -> [String: JobFileSnapshot] {
        let keys: [URLResourceKey] = [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]
        guard let enumerator = fileManager.enumerator(
            at: directory, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles, .skipsPackageDescendants, .skipsSubdirectoryDescendants])
        else { return [:] }
        var result: [String: JobFileSnapshot] = [:]
        for case let url as URL in enumerator {
            guard let values = try? url.resourceValues(forKeys: Set(keys)), values.isRegularFile == true else { continue }
            let path = url.standardizedFileURL.path
            guard !path.isEmpty else { continue }
            result[path] = JobFileSnapshot(
                fileSize: UInt64(values.fileSize ?? 0), modificationTime: values.contentModificationDate?.timeIntervalSince1970 ?? 0)
        }
        return result
    }

    /// Only after is created, only before is deleted, both and different is changed; sorted by kind (created, changed,
    /// deleted), then path.
    public static func diff(before: [String: JobFileSnapshot], after: [String: JobFileSnapshot]) -> [JobFileDiffItem] {
        var items: [JobFileDiffItem] = []
        for (path, snapshot) in after {
            if let old = before[path] {
                if old != snapshot { items.append(JobFileDiffItem(path: path, kind: .changed)) }
            } else {
                items.append(JobFileDiffItem(path: path, kind: .created))
            }
        }
        for path in before.keys where after[path] == nil { items.append(JobFileDiffItem(path: path, kind: .deleted)) }
        return sorted(items)
    }

    public static func sorted(_ items: [JobFileDiffItem]) -> [JobFileDiffItem] {
        items.sorted { $0.kind.order != $1.kind.order ? $0.kind.order < $1.kind.order : $0.path < $1.path }
    }

    /// A new deleted wins; an old deleted takes the new kind; either created stays created; else changed.
    public static func merged(_ old: JobFileDiffKind, _ new: JobFileDiffKind) -> JobFileDiffKind {
        if new == .deleted { return .deleted }
        if old == .deleted { return new }
        if old == .created || new == .created { return .created }
        return .changed
    }

    /// Trimmed of whitespace and `` `'" ``, the part after ` -> `, the part after a tab, no leading `./`.
    public static func cleanPath(_ raw: String) -> String {
        var path = raw.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "`'\""))
        if let arrow = path.range(of: " -> ", options: .backwards) { path = String(path[arrow.upperBound...]) }
        if let tab = path.range(of: "\t", options: .backwards) { path = String(path[tab.upperBound...]) }
        if path.hasPrefix("./") { path.removeFirst(2) }
        return path.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Each item recorded once by path, in order of first appearance, kinds merged.
    public static func record(_ items: [JobFileDiffItem], into list: inout [JobFileDiffItem]) {
        for item in items {
            let path = cleanPath(item.path)
            guard !path.isEmpty else { continue }
            if let index = list.firstIndex(where: { $0.path == path }) {
                list[index].kind = merged(list[index].kind, item.kind)
            } else {
                list.append(JobFileDiffItem(path: path, kind: item.kind))
            }
        }
    }

    /// Absolute and with an extension.
    static func isCandidate(_ path: String) -> Bool {
        path.hasPrefix("/") && !(path as NSString).pathExtension.isEmpty
    }

    static let outputLine = JobText.regex("^(/\\S+\\.[A-Za-z0-9][A-Za-z0-9._-]*)", options: .anchorsMatchLines)
}

/// The collector of one running turn: which paths existed before each command, and the first snapshot of every
/// directory a command touched.
public final class JobFileDiffCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var existedBefore: [String: Bool] = [:]
    private var initialSnapshots: [String: [String: JobFileSnapshot]] = [:]
    private let turnStartedAt: Date
    private let home: String
    private let fileManager: FileManager

    public init(turnStartedAt: Date, home: String = NSHomeDirectory(), fileManager: FileManager = .default) {
        self.turnStartedAt = turnStartedAt
        self.home = home
        self.fileManager = fileManager
    }

    /// Before a command, whether each path it names existed, and a snapshot of each new folder it touches.
    public func commandStarted(_ command: String) {
        let paths = ArtifactDiscovery.parse(command, home: home).map(\.path).filter(JobFileDiffs.isCandidate)
        lock.lock(); defer { lock.unlock() }
        for path in paths {
            if existedBefore[path] == nil { existedBefore[path] = fileManager.fileExists(atPath: path) }
            let folder = (path as NSString).deletingLastPathComponent
            var isDirectory: ObjCBool = false
            if initialSnapshots[folder] == nil, fileManager.fileExists(atPath: folder, isDirectory: &isDirectory), isDirectory.boolValue {
                initialSnapshots[folder] = JobFileDiffs.snapshot(directory: URL(fileURLWithPath: folder, isDirectory: true), fileManager: fileManager)
            }
        }
    }

    /// (exact order): (1) the command's words: written paths changed when the file was there before, else created,
    /// rm/trash targets deleted, each checked; (2) output lines that start with an absolute path (the regex, else the
    /// line's first word), changed; (3) showable files of a known kind named in the command or the output, created; (2)
    /// and (3) only when the file exists and was touched since 2 s before the turn began. One item per path, kinds
    /// merged.
    public func commandCompleted(_ command: String, output: String) -> [JobFileDiffItem] {
        var items: [JobFileDiffItem] = []
        lock.lock()
        for (path, use) in ArtifactDiscovery.parse(command, home: home) {
            let kind: JobFileDiffKind
            switch use {
            case .auto: kind = (existedBefore[path] ?? fileManager.fileExists(atPath: path)) ? .changed : .created
            case .deleted: kind = .deleted
            }
            let item = JobFileDiffItem(path: path, kind: kind)
            if isValid(item) { items.append(item) }
        }
        lock.unlock()
        for raw in output.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard line.hasPrefix("/") else { continue }
            let range = NSRange(line.startIndex..., in: line)
            let path = JobFileDiffs.outputLine.firstMatch(in: line, range: range).flatMap { Range($0.range(at: 1), in: line) }.map { String(line[$0]) }
                ?? line.split(whereSeparator: \.isWhitespace).first.map(String.init) ?? line
            if isRegularFile(path), isRecent(path) { items.append(JobFileDiffItem(path: path, kind: .changed)) }
        }
        for text in [command, output] {
            for path in ArtifactDiscovery.mentionedPaths(in: text) where ArtifactDiscovery.isDisplayable(path: path) {
                if fileManager.fileExists(atPath: path), isRecent(path) { items.append(JobFileDiffItem(path: path, kind: .created)) }
            }
        }
        var merged: [JobFileDiffItem] = []
        for item in items {
            if let index = merged.firstIndex(where: { $0.path == item.path }) {
                merged[index].kind = JobFileDiffs.merged(merged[index].kind, item.kind)
            } else {
                merged.append(item)
            }
        }
        return merged
    }

    public func fileWritten(path: String, existedBefore: Bool) -> [JobFileDiffItem] {
        [JobFileDiffItem(path: path, kind: existedBefore ? .changed : .created)]
    }

    /// At the end of the turn every folder snapshotted is looked at again and compared.
    public func turnCompleted() -> [JobFileDiffItem] {
        lock.lock()
        let folders = initialSnapshots
        lock.unlock()
        var items: [JobFileDiffItem] = []
        for (folder, before) in folders {
            items += JobFileDiffs.diff(before: before, after: JobFileDiffs.snapshot(directory: URL(fileURLWithPath: folder, isDirectory: true), fileManager: fileManager))
        }
        return JobFileDiffs.sorted(items)
    }

    private func isValid(_ item: JobFileDiffItem) -> Bool {
        guard JobFileDiffs.isCandidate(item.path) || item.path.hasPrefix(home + "/") && !(item.path as NSString).pathExtension.isEmpty else { return false }
        var isDirectory: ObjCBool = false
        let exists = fileManager.fileExists(atPath: item.path, isDirectory: &isDirectory)
        switch item.kind {
        case .created, .changed: return exists && !isDirectory.boolValue
        case .deleted: return !exists || !isDirectory.boolValue
        }
    }

    private func isRegularFile(_ path: String) -> Bool {
        var isDirectory: ObjCBool = false
        return fileManager.fileExists(atPath: path, isDirectory: &isDirectory) && !isDirectory.boolValue
    }

    /// Modified or created no earlier than 2 s before the turn began.
    private func isRecent(_ path: String) -> Bool {
        guard let values = try? URL(fileURLWithPath: path).resourceValues(forKeys: [.contentModificationDateKey, .creationDateKey]) else { return false }
        let latest = [values.contentModificationDate, values.creationDate].compactMap { $0 }.max() ?? .distantPast
        return latest >= turnStartedAt.addingTimeInterval(-2)
    }
}
