import Foundation

public protocol DictationTranscriptArchiving: AnyObject {
    func append(text: String, app: String?, at date: Date)
    func deleteAll()
}

/// One JSONL file per day of delivered and salvaged transcripts, kept 14 days.
public final class DictationTranscriptArchive: DictationTranscriptArchiving, @unchecked Sendable {
    public static let retention: TimeInterval = 1_209_600
    public static let fileExtension = "jsonl"
    public static let directoryName = "DictationTranscripts"
    public static let queueLabel = "com.devfamz.helpii.dictation.transcript-archive"

    private let directory: URL
    private let fileManager: FileManager
    private let queue = DispatchQueue(label: DictationTranscriptArchive.queueLabel, qos: .utility)
    private let dayFormatter: DateFormatter
    private let timestampFormatter = ISO8601DateFormatter()
    private let enabledLock = NSLock()
    private var enabled = true

    public init(directory: URL, fileManager: FileManager = .default) {
        self.directory = directory
        self.fileManager = fileManager
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        dayFormatter = formatter
    }

    public static func defaultDirectory(applicationSupport: URL) -> URL {
        applicationSupport
            .appendingPathComponent("HeyHelpii", isDirectory: true)
            .appendingPathComponent(directoryName, isDirectory: true)
    }

    /// A visible off control can be added if people want one.
    public var isEnabled: Bool {
        get { enabledLock.withLock { enabled } }
        set { enabledLock.withLock { enabled = newValue } }
    }

    /// Trimmed; empty text is dropped.
    public func append(text: String, app: String?, at date: Date) {
        let trimmed = text.trimmedForDictation
        guard !trimmed.isEmpty, isEnabled else { return }
        queue.async { [self] in
            write(text: trimmed, app: app, at: date)
        }
    }

    /// Removes the directory.
    public func deleteAll() {
        queue.async { [self] in
            try? fileManager.removeItem(at: directory)
        }
    }

    /// Runs after everything queued so far.
    public func waitUntilIdle() {
        queue.sync {}
    }

    private func write(text: String, app: String?, at date: Date) {
        do {
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
            var line = try JSONSerialization.data(withJSONObject: entry(text: text, app: app, at: date), options: [.sortedKeys])
            line.append(0x0A)
            let url = directory.appendingPathComponent(dayFormatter.string(from: date)).appendingPathExtension(Self.fileExtension)
            if fileManager.fileExists(atPath: url.path) {
                let handle = try FileHandle(forWritingTo: url)
                defer { try? handle.close() }
                try handle.seekToEnd()
                try handle.write(contentsOf: line)
            } else {
                try line.write(to: url)
            }
            prune(before: date.addingTimeInterval(-Self.retention))
        } catch {
            DictationLogging.system("dictation archive write failed: \(error.localizedDescription)")
        }
    }

    private func entry(text: String, app: String?, at date: Date) -> [String: String] {
        var entry = ["at": timestampFormatter.string(from: date), "text": text]
        if let app, !app.isEmpty { entry["app"] = app }
        return entry
    }

    /// Dates come from file names, so a file this code did not name stays.
    private func prune(before cutoff: Date) {
        guard let files = try? fileManager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) else { return }
        for file in files where file.pathExtension == Self.fileExtension {
            guard let day = dayFormatter.date(from: file.deletingPathExtension().lastPathComponent), day < cutoff else { continue }
            try? fileManager.removeItem(at: file)
        }
    }
}
