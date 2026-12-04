import Foundation

/// All writes on one serial queue of utility priority.
public final class WorkFolderFiles: @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.heyhelpii.work-folder-files", qos: .utility)
    private let files: any JobFileAccess
    private let timeZone: TimeZone
    private let onError: (@Sendable (Error) -> Void)?
    // Touched on `queue` only.
    private var lastWrittenRunsBlockByJobID: [String: String] = [:]
    private var lastIndexLinesByPath: [String: String] = [:]
    private var reportedTurnKeys: Set<String> = []
    private var isBackfillingReports = false
    private let ownerStamp: String?

    public init(files: any JobFileAccess, ownerUserID: String? = nil, timeZone: TimeZone = .current, onError: (@Sendable (Error) -> Void)? = nil) {
        self.files = files
        self.timeZone = timeZone
        self.onError = onError
        ownerStamp = WorkFolderFormat.ownerStamp(userID: ownerUserID)
    }

    /// Runs everything queued so far. For app termination and tests.
    public func flush() {
        queue.sync {}
    }

    // MARK: Sync on save

    /// State.md per job, WORK.md per root; both only when their text changed.
    public func syncJobs(_ jobs: [HelpiiJob], force: Bool = false) {
        queue.async { [self] in
            for job in jobs { writeRunsBlock(job, force: force) }
            // Case-folded because the migrated `<workspace>/Jobs` and a new `<workspace>/jobs` are one directory on APFS.
            for group in Dictionary(grouping: jobs, by: { Self.indexPath(forFolder: $0.folderPath).lowercased() }).values {
                let indexPath = Self.indexPath(forFolder: group[0].folderPath)
                let sorted = group.sorted { $0.lastActive > $1.lastActive }
                let lines = sorted.map { WorkFolderFormat.indexLine(job: $0, timeZone: timeZone) }.joined(separator: "\n")
                if !force && lastIndexLinesByPath[indexPath] == lines { continue }
                lastIndexLinesByPath[indexPath] = lines
                writeIndex(atPath: indexPath, jobs: sorted)
            }
        }
    }

    /// The WORK.md beside a job's folder.
    public static func indexPath(forFolder folder: String) -> String {
        JobText.join(JobText.parent(folder), WorkFolderFormat.indexFileName)
    }

    private func writeRunsBlock(_ job: HelpiiJob, force: Bool) {
        let block = WorkFolderFormat.runsBlock(job: job, timeZone: timeZone)
        if !force && lastWrittenRunsBlockByJobID[job.id] == block { return }
        lastWrittenRunsBlockByJobID[job.id] = block
        let path = JobText.join(job.folderPath, WorkFolderFormat.stateFileName)
        let existing = files.readText(atPath: path)
        let merged = WorkFolderFormat.mergedStateFile(existing: existing, title: job.title, block: block)
        guard merged != existing else { return }
        attempt { try files.writeText(merged, toPath: path) }
    }

    private func writeIndex(atPath path: String, jobs: [HelpiiJob]) {
        let directory = JobText.parent(path)
        let known = Set(jobs.map { JobText.standardized($0.folderPath) })
        let scanned = scanFolders(in: directory, excluding: known)
        var dated: [(Date, String)] = jobs.map { ($0.lastActive, WorkFolderFormat.indexLine(job: $0, timeZone: timeZone)) }
        dated += scanned.map { ($0.lastActive, WorkFolderFormat.indexLine(entry: $0, timeZone: timeZone)) }
        let text = WorkFolderFormat.indexFile(lines: dated.sorted { $0.0 > $1.0 }.map(\.1))
        guard files.readText(atPath: path) != text else { return }
        attempt { try files.writeText(text, toPath: path) }
    }

    // MARK: Folder scan

    /// Other folders owned by this user; dot folders are dropped.
    public func scanFolders(in directory: String, excluding known: Set<String>) -> [HelpiiWorkEntry] {
        guard let ownerStamp, let names = try? files.contentsOfDirectory(atPath: directory) else { return [] }
        return names.compactMap { name -> HelpiiWorkEntry? in
            guard !name.hasPrefix(".") else { return nil }
            let folder = JobText.join(directory, name)
            guard files.isDirectory(atPath: folder), !known.contains(JobText.standardized(folder)) else { return nil }
            guard readOwner(folder: folder) == ownerStamp else { return nil }
            let report = files.readText(atPath: JobText.join(folder, WorkFolderFormat.reportFileName))
            let parsed = report.map(WorkFolderFormat.parseReport)
            let id = WorkFolderFormat.folderID(name)
            return HelpiiWorkEntry(
                id: id,
                title: parsed?.title ?? WorkFolderFormat.folderTitle(name, id: id),
                lastActive: files.modificationDate(atPath: folder) ?? .distantPast,
                asks: parsed?.asks ?? [],
                result: parsed?.lastResult,
                state: parsed?.lastState ?? WorkFolderFormat.noRecordState,
                folderPath: folder,
                reportText: report
            )
        }
    }

    private func readOwner(folder: String) -> String? {
        JobText.nonEmpty(files.readText(atPath: JobText.join(folder, WorkFolderFormat.ownerPath)))
    }

    private func writeOwner(folder: String) {
        guard let ownerStamp, readOwner(folder: folder) != ownerStamp else { return }
        attempt { try files.writeText(ownerStamp, toPath: JobText.join(folder, WorkFolderFormat.ownerPath)) }
    }

    // MARK: Reports

    /// One section per finished turn; a repeated turn key writes nothing.
    public func appendReport(job: HelpiiJob, turnKey: String, ask: String, state: String, body: String?, summary: String?, files reportFiles: [String], date: Date) {
        queue.async { [self] in
            guard reportedTurnKeys.insert(job.id + "|" + turnKey).inserted else { return }
            let section = WorkFolderFormat.reportSection(date: date, state: state, ask: ask, body: body, summary: summary, files: reportFiles, folder: job.folderPath, timeZone: timeZone)
            appendSection(section, job: job)
        }
    }

    private func appendSection(_ section: String, job: HelpiiJob) {
        let path = JobText.join(job.folderPath, WorkFolderFormat.reportFileName)
        let header = WorkFolderFormat.reportHeader(title: job.title, jobID: job.id)
        let text = WorkFolderFormat.appendedReport(existing: files.readText(atPath: path), header: header, section: section)
        attempt { try files.writeText(text, toPath: path) }
        writeOwner(folder: job.folderPath)
    }

    /// Once per owner: jobs from before reports existed get one rebuilt from their runs. Existing report.md files are
    /// left alone.
    public func backfillReports(jobs: [HelpiiJob], documents: JobDocumentStore, ownerKey: String) {
        queue.async { [self] in
            let key = JobKeys.reportsBackfilledPrefix + ownerKey
            guard !isBackfillingReports, !documents.bool(forKey: key) else { return }
            isBackfillingReports = true
            defer { isBackfillingReports = false }
            for job in jobs where !files.fileExists(atPath: JobText.join(job.folderPath, WorkFolderFormat.reportFileName)) {
                var migrated = job
                migrated.migrateLegacyRuns()
                let runs = migrated.runs ?? []
                for (index, run) in runs.enumerated() where run.outcome != .working {
                    let isLast = index == runs.count - 1
                    let section = WorkFolderFormat.reportSection(
                        date: run.finishedAt ?? run.startedAt,
                        state: WorkFolderFormat.reportState(run.outcome),
                        ask: run.ask,
                        body: isLast ? job.replyText : nil,
                        summary: run.summary,
                        files: isLast ? (job.latestReplyArtifactEntries ?? job.artifactEntries) : [],
                        folder: job.folderPath,
                        timeZone: timeZone
                    )
                    appendSection(section, job: job)
                }
            }
            attempt { try documents.setBool(true, forKey: key) }
        }
    }

    // MARK: Previous note

    /// Empty or nil removes the file.
    public func setPreviousNote(_ note: String?, folder: String) {
        queue.async { [self] in
            let path = JobText.join(folder, WorkFolderFormat.previousNotePath)
            if let note = JobText.nonEmpty(note) {
                attempt { try files.writeText(note, toPath: path) }
            } else if files.fileExists(atPath: path) {
                attempt { try files.removeItem(atPath: path) }
            }
        }
    }

    public func hasPreviousNote(folder: String) -> Bool {
        queue.sync { files.fileExists(atPath: JobText.join(folder, WorkFolderFormat.previousNotePath)) }
    }

    public func readReport(folder: String) -> String? {
        queue.sync { files.readText(atPath: JobText.join(folder, WorkFolderFormat.reportFileName)) }
    }

    private func attempt(_ work: () throws -> Void) {
        do { try work() } catch { onError?(error) }
    }
}
