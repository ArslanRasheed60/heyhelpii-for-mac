import Foundation
import JobsKit

/// `NotchAgentPeekFileIndex`: for each Helpii, the newest files it made: its task's files, the files its replies
/// brought back (newest first), then the newest files in its `output` folder, one per name, ordered by modification
/// date and cut to three; and all of them as one list, newest first. A refresh starts at most every 2 seconds and never
/// while one runs. It is kept warm the same way, from the same four places.
@MainActor
public final class AgentFileIndex: ObservableObject {
    public struct ProducedFile: Equatable, Sendable {
        public var entry: String
        public var helpiiSlug: String
        public var modifiedAt: Date?
    }

    public static let throttleSeconds: TimeInterval = 2
    public static let workspaceFileLimit = 12
    public static let perHelpiiLimit = 3
    public static let enumerationLimit = 2000

    @Published public private(set) var artifactEntriesBySlug: [String: [String]] = [:]
    @Published public private(set) var producedFiles: [ProducedFile] = []
    private(set) var modificationDatesByPath: [String: Date] = [:]
    private var refreshTask: Task<Void, Never>?
    private var lastRefreshStartedAt: Date?

    /// The Helpiis in roster order with their working folders, and what each has made (task and reply files, newest first).
    struct Source {
        var slug: String
        var workspaceFolder: String
        var madeEntries: [String]
    }

    private let sources: @MainActor () -> [Source]
    private let workingDirectory: @MainActor () -> String
    private let now: () -> Date

    init(sources: @escaping @MainActor () -> [Source], workingDirectory: @escaping @MainActor () -> String, now: @escaping () -> Date = { Date() }) {
        self.sources = sources
        self.workingDirectory = workingDirectory
        self.now = now
    }

    public func refresh() {
        guard refreshTask == nil else { return }
        let time = now()
        if let last = lastRefreshStartedAt, time.timeIntervalSince(last) < Self.throttleSeconds { return }
        lastRefreshStartedAt = time
        refreshTask = Task { @MainActor [weak self] in
            await self?.performRefresh()
            self?.refreshTask = nil
        }
    }

    /// The account wipe's.
    public func reset() {
        refreshTask?.cancel()
        refreshTask = nil
        lastRefreshStartedAt = nil
        modificationDatesByPath = [:]
        if !artifactEntriesBySlug.isEmpty { artifactEntriesBySlug = [:] }
        if !producedFiles.isEmpty { producedFiles = [] }
    }

    func performRefresh() async {
        let sources = sources()
        let workdir = workingDirectory()
        let folders = sources.map { ($0.slug, ($0.workspaceFolder as NSString).appendingPathComponent("output")) }
        let workspaceFiles = await Task.detached(priority: .userInitiated) { () -> [String: [String]] in
            var result: [String: [String]] = [:]
            for (slug, folder) in folders {
                let files = Self.recentFiles(in: URL(fileURLWithPath: folder, isDirectory: true), limit: Self.workspaceFileLimit)
                if !files.isEmpty { result[slug] = files }
            }
            return result
        }.value
        if Task.isCancelled { return }

        var entriesBySlug: [String: [String]] = [:]
        for source in sources {
            let list = Self.deduplicated(Self.deduplicated(source.madeEntries) + (workspaceFiles[source.slug] ?? []))
            if !list.isEmpty { entriesBySlug[source.slug] = list }
        }

        let paths = Set(entriesBySlug.values.joined().filter { !Self.isLink($0) }.map { HomeBridge.normalizedDocumentPath($0, workingDirectory: workdir) })
        let dates = await Task.detached(priority: .userInitiated) { () -> [String: Date] in
            var dates: [String: Date] = [:]
            for path in paths {
                if let date = try? URL(fileURLWithPath: path).resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate {
                    dates[path] = date
                }
            }
            return dates
        }.value
        if Task.isCancelled { return }
        modificationDatesByPath = dates

        let capped = entriesBySlug.mapValues { entries in
            Self.newestFirst(entries, date: { dates[HomeBridge.normalizedDocumentPath($0, workingDirectory: workdir)] }).prefix(Self.perHelpiiLimit).map { $0 }
        }
        if capped != artifactEntriesBySlug { artifactEntriesBySlug = capped }
        let produced = capped.flatMap { slug, entries in
            entries.map { ProducedFile(entry: $0, helpiiSlug: slug, modifiedAt: dates[HomeBridge.normalizedDocumentPath($0, workingDirectory: workdir)]) }
        }
        .sorted { ($0.modifiedAt ?? .distantPast) > ($1.modifiedAt ?? .distantPast) }
        if produced != producedFiles { producedFiles = produced }
    }

    // MARK: Rules

    static func isLink(_ entry: String) -> Bool {
        let lower = entry.lowercased()
        return lower.hasPrefix("http://") || lower.hasPrefix("https://")
    }

    /// Trimmed, blanks dropped, one per link and one per file name (case-insensitive); the first one stays.
    static func deduplicated(_ entries: [String]) -> [String] {
        var seen = Set<String>()
        var out: [String] = []
        for raw in entries {
            let entry = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !entry.isEmpty else { continue }
            let key = isLink(entry) ? "link:\(entry)" : "file:\((entry as NSString).lastPathComponent.lowercased())"
            if seen.insert(key).inserted { out.append(entry) }
        }
        return out
    }

    /// Dated before undated, newer first; otherwise the given order.
    static func newestFirst(_ entries: [String], date: (String) -> Date?) -> [String] {
        entries.enumerated()
            .map { (index: $0.offset, entry: $0.element, date: date($0.element)) }
            .sorted { a, b in
                switch (a.date, b.date) {
                case let (x?, y?) where x != y: return x > y
                case (_?, nil): return true
                case (nil, _?): return false
                default: return a.index < b.index
                }
            }
            .map(\.entry)
    }

    /// The newest files at most two folders down (hidden ones and package insides skipped; an `.app` counts as a file),
    /// giving up after 2,000 items.
    nonisolated static func recentFiles(in folder: URL, limit: Int) -> [String] {
        let keys: [URLResourceKey] = [.isRegularFileKey, .isPackageKey, .contentModificationDateKey]
        guard let enumerator = FileManager.default.enumerator(
            at: folder, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles, .skipsPackageDescendants])
        else { return [] }
        var found: [(path: String, date: Date)] = []
        var count = 0
        while let url = enumerator.nextObject() as? URL {
            count += 1
            if count > enumerationLimit { break }
            if enumerator.level > 2 {
                enumerator.skipDescendants()
                continue
            }
            let values = try? url.resourceValues(forKeys: Set(keys))
            let isApp = values?.isPackage == true && url.pathExtension.lowercased() == "app"
            guard values?.isRegularFile == true || isApp else { continue }
            found.append((url.path, values?.contentModificationDate ?? .distantPast))
        }
        return found.sorted { $0.date > $1.date }.prefix(limit).map(\.path)
    }
}
