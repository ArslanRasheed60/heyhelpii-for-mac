import HelpiiModel
import Foundation
import SystemContext
import JobsKit
import AppCore

/// `HelpiiArtifactsTool`, window-chrome-plumbing. Pure over the file system. A file outside its owner's folder is
/// listed by name, never read.
enum HelpiiArtifactsTool {
    struct Artifact: Equatable {
        var path: String
        var isLink: Bool
        var byteCount: Int?
        var modifiedAt: Date?

        var name: String { isLink ? path : (path as NSString).lastPathComponent }
    }

    static let listLimit = 8
    static let outputScanLimit = 12
    static let readLimit = 12000
    static let previewLimit = 1200
    static let listNote = "Newest first. To read one in full, pass file (a name or path); to open one, use open_artifact (path); to copy its text, use copy_to_clipboard."
    static let noTextNote = "There is no readable text in this kind of file (an image, an app, a binary file). Use open_artifact to show it."
    static let outsideNote = "That file lies outside this folder, so it can't be read here. Use open_artifact to show it."

    /// Regular files and apps, three levels down, newest first.
    static func scanOutput(folder: String, limit: Int = outputScanLimit) -> [String] {
        let keys: [URLResourceKey] = [.isRegularFileKey, .isPackageKey, .contentModificationDateKey]
        guard let walk = FileManager.default.enumerator(at: URL(fileURLWithPath: folder), includingPropertiesForKeys: keys, options: [.skipsHiddenFiles]) else { return [] }
        var found: [(path: String, date: Date)] = []
        for case let url as URL in walk {
            if walk.level >= 3 { walk.skipDescendants() }
            guard let values = try? url.resourceValues(forKeys: Set(keys)) else { continue }
            let isApp = values.isPackage == true && url.pathExtension == "app"
            if isApp { walk.skipDescendants() }
            guard values.isRegularFile == true || isApp else { continue }
            found.append((url.path, values.contentModificationDate ?? .distantPast))
        }
        return found.sorted { $0.date > $1.date }.prefix(limit).map(\.path)
    }

    /// Relative paths belong to `folder`.
    static func collect(paths: [String], folder: String) -> [Artifact] {
        var seen = Set<String>()
        var artifacts: [Artifact] = []
        for raw in paths + scanOutput(folder: (folder as NSString).appendingPathComponent("output")) {
            guard !raw.isEmpty else { continue }
            let isLink = raw.hasPrefix("http://") || raw.hasPrefix("https://")
            let path = isLink || raw.hasPrefix("/") ? raw : (folder as NSString).appendingPathComponent(raw)
            guard seen.insert(path).inserted else { continue }
            if isLink {
                artifacts.append(Artifact(path: path, isLink: true))
                continue
            }
            let attributes = try? FileManager.default.attributesOfItem(atPath: path)
            artifacts.append(Artifact(
                path: path, isLink: false,
                byteCount: attributes?[.type] as? FileAttributeType == .typeRegular ? (attributes?[.size] as? NSNumber)?.intValue : nil,
                modifiedAt: attributes?[.modificationDate] as? Date))
        }
        return Array(artifacts.enumerated().sorted {
            let (a, b) = ($0.element.modifiedAt ?? .distantPast, $1.element.modifiedAt ?? .distantPast)
            return a == b ? $0.offset < $1.offset : a > b
        }.map(\.element).prefix(listLimit))
    }

    /// Path, then name, then every word of the query in the name. Words split at non-alphanumerics.
    static func match(_ file: String, in artifacts: [Artifact], folder: String) -> Artifact? {
        let query = file.lowercased()
        let joined = (folder as NSString).appendingPathComponent(file)
        if let exact = artifacts.first(where: { $0.path == file || $0.path == joined }) { return exact }
        if let named = artifacts.first(where: { $0.name.lowercased() == query }) { return named }
        let words = query.components(separatedBy: CharacterSet.alphanumerics.inverted).filter { $0.count > 1 }
        guard !words.isEmpty else { return nil }
        return artifacts.first { artifact in words.allSatisfy { artifact.name.lowercased().contains($0) } }
    }

    static func strippedHTML(_ html: String) -> String {
        var text = html
        for pattern in ["(?is)<script.*?</script>", "(?is)<style.*?</style>", "(?s)<[^>]+>"] {
            text = text.replacingOccurrences(of: pattern, with: " ", options: .regularExpression)
        }
        for (entity, value) in [("&nbsp;", " "), ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'"), ("&amp;", "&")] {
            text = text.replacingOccurrences(of: entity, with: value)
        }
        return text.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The open document's reader, trimmed, nothing when empty; a web page file stripped to its text; past `limit`
    /// characters, or already cut by the reader, the first `limit` and "…".
    static func readText(path: String, limit: Int) -> (text: String, truncated: Bool)? {
        let url = URL(fileURLWithPath: path)
        let result = OpenDocumentText.readNow(url: url)
        guard var text = result.text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        if ["html", "htm"].contains(url.pathExtension.lowercased()) { text = strippedHTML(text) }
        guard !text.isEmpty else { return nil }
        guard text.count > limit || result.truncated else { return (text, false) }
        return (String(text.prefix(limit)) + "…", true)
    }

    static func entry(_ artifact: Artifact) -> [String: JSONValue] {
        if artifact.isLink { return ["name": .string(artifact.path), "kind": "link", "path": .string(artifact.path)] }
        let suffix = (artifact.path as NSString).pathExtension.lowercased()
        var fields: [String: JSONValue] = ["name": .string(artifact.name), "kind": .string(suffix.isEmpty ? "folder or file" : suffix), "path": .string(artifact.path)]
        if let size = artifact.byteCount { fields["size"] = .string(ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file)) }
        if let date = artifact.modifiedAt { fields["modified"] = .string(ISO8601DateFormatter().string(from: date)) }
        return fields
    }

    /// The tool result for one owner.
    static func result(base: [String: JSONValue], displayName: String, artifacts: [Artifact], file: String?, folder: String, mayRead: (String) -> Bool) -> JSONValue {
        var fields = base
        fields["status"] = "ok"
        let listed = artifacts.map { JSONValue.object(entry($0)) }
        if artifacts.isEmpty {
            fields["files"] = .array([])
            fields["message"] = .string("\(displayName) hasn't made any files yet. Its answers live in its replies (helpii_memory).")
            return .object(fields)
        }
        if let file = file?.trimmingCharacters(in: .whitespacesAndNewlines), !file.isEmpty {
            guard let artifact = match(file, in: artifacts, folder: folder) else {
                return .object(base.merging(["status": "not_found", "message": .string("No file of \(displayName)'s matches \"\(file)\"."), "files": .array(listed)]) { _, new in new })
            }
            var description = entry(artifact)
            if !artifact.isLink, !mayRead(artifact.path) {
                fields["text_note"] = .string(outsideNote)
            } else if !artifact.isLink, let read = readText(path: artifact.path, limit: readLimit) {
                description["text"] = .string(read.text)
                if read.truncated { description["truncated"] = true }
            } else {
                fields["text_note"] = .string(noTextNote)
            }
            fields["file"] = .object(description)
            return .object(fields)
        }
        var rows = artifacts.map(entry)
        // The first readable file carries a preview.
        if let index = artifacts.firstIndex(where: { !$0.isLink }), mayRead(artifacts[index].path), let read = readText(path: artifacts[index].path, limit: previewLimit) {
            rows[index]["opening_text"] = .string(read.text)
            if read.truncated { rows[index]["more_text"] = true }
        }
        fields["files"] = .array(rows.map(JSONValue.object))
        fields["note"] = .string(listNote)
        return .object(fields)
    }
}

/// Open and reveal for artifacts.
enum ArtifactAction: String {
    case open, reveal

    /// First existing parent; at `/`, home.
    static func nearestFolder(of path: String, exists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }) -> String {
        var current = (path as NSString).deletingLastPathComponent
        while current != "/", !current.isEmpty {
            if exists(current) { return current }
            current = (current as NSString).deletingLastPathComponent
        }
        return NSHomeDirectory()
    }

    func summary(title: String, opened: Bool, fileExists: Bool, isWeb: Bool) -> String {
        guard opened else { return "Could not \(rawValue) \(title)." }
        if self == .open, fileExists || isWeb { return "Opened \(title)." }
        if self == .reveal, fileExists { return "Revealed \(title) in Finder." }
        return "Couldn't find \(title), so I opened the closest folder that exists."
    }
}

@MainActor
extension WorkFeature {
    /// `sessions_spawn`, as the voice loop's branch does: check, start, record what the start returned.
    func guardedSpawn(task: String, start: () async -> ToolRunResult) async -> ToolRunResult {
        if case .refused(_, let jobID, let name) = jobs.claimSpawn(task: task) {
            return ToolRunResult(content: ToolResults.spawnRepeated(jobID: jobID, startedName: name))
        }
        let result = await start()
        jobs.recordSpawn(task: task, status: result.content["status"]?.stringValue ?? "", startedName: result.content["taken_by"]?.stringValue)
        return result
    }

    func artifacts(_ input: JSONValue) -> ToolRunResult {
        let file = input["file"]?.stringValue
        let content: JSONValue
        if let raw = input["helpii_slug"]?.stringValue {
            let slug = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !slug.isEmpty, let identity = jobs.roster.identityIncludingArchived(slug: slug) else {  // Archived ones too.
                return ToolRunResult(content: ToolResults.status(
                    "unknown_helpii", message: "That helpii_slug doesn't match any Helpii; pick a slug from the [Your Helpiis] note.",
                    extra: ["known_slugs": .array(jobs.roster.identities.map { .string($0.slug) })]))
            }
            let folder = (HelpiiRosterRules.workspacePath(root: jobs.root.root(), slug: slug) as NSString).deletingLastPathComponent
            content = artifactResult(
                base: ["helpii_slug": .string(slug), "helpii_name": .string(identity.name)], name: identity.name, paths: [], folder: folder, file: file)
        } else {
            guard let id = input["job_id"]?.stringValue, let job = jobs.store.book.job(id: id) else { return ToolRunResult(content: ToolResults.status("error", message: "Say which job."), isError: true) }
            var base: [String: JSONValue] = ["job_id": .string(id), "job_title": .string(job.displayName)]
            if let thread = job.threadID { base["codexThreadId"] = .string(thread) }
            content = artifactResult(base: base, name: "\"\(job.displayName)\"", paths: artifactPaths(job), folder: job.folderPath, file: file)
        }
        return ToolRunResult(content: content)
    }

    /// The job's named files; when it named none, the files its turn created or changed.
    func artifactPaths(_ job: HelpiiJob) -> [String] {
        let named = (job.latestReplyArtifactEntries ?? []) + job.artifactEntries
        if !named.isEmpty { return named }
        return (jobs.tasks[job.id]?.fileDiffItems ?? []).filter { $0.kind != .deleted }.map(\.path)
    }

    private func artifactResult(base: [String: JSONValue], name: String, paths: [String], folder: String, file: String?) -> JSONValue {
        let confinement = environment.confinement(workspace: URL(fileURLWithPath: folder))
        return HelpiiArtifactsTool.result(
            base: base, displayName: name, artifacts: HelpiiArtifactsTool.collect(paths: paths, folder: folder), file: file, folder: folder, mayRead: confinement.allows)
    }

    /// An id with no result, or no id, falls to the most recent work.
    func resolveArtifact(_ input: JSONValue, threadKey: String?) -> String? {
        let named = input["job_id"]?.stringValue.flatMap { jobs.store.book.job(id: $0) }
        let threads = [input["codexThreadId"]?.stringValue, input["childSessionId"]?.stringValue].compactMap { $0 }.filter { !$0.isEmpty }
        let threaded = threads.lazy.compactMap { [jobs] thread in jobs.store.book.jobs.first { $0.threadID == thread } }.first { !$0.artifactEntries.isEmpty }
        let caller = threadKey.flatMap { jobs.jobID(forThread: $0) }.flatMap { jobs.store.book.job(id: $0) }
        func path(_ value: String, in job: HelpiiJob?) -> String? {
            if value.hasPrefix("/") || value.hasPrefix("http") { return value }
            return job.map { ($0.folderPath as NSString).appendingPathComponent(value) }
        }
        if let raw = input["artifactId"]?.stringValue ?? input["path"]?.stringValue, !raw.isEmpty,
           let value = path(raw, in: named ?? threaded ?? caller) {
            return value
        }
        for job in [named, threaded].compactMap({ $0 }) {
            if let first = artifactPaths(job).first { return path(first, in: job) }
        }
        let recent = jobs.store.visibleJobs.max { ($0.finishedAt ?? $0.createdAt) < ($1.finishedAt ?? $1.createdAt) }
        return recent.flatMap { artifactPaths($0).first }.flatMap { path($0, in: recent) }
    }

    func artifactAction(_ action: ArtifactAction, input: JSONValue, threadKey: String?) async -> ToolRunResult {
        let toolName = "\(action.rawValue)_artifact"
        func blocked(_ summary: String) -> ToolRunResult {
            ToolRunResult(content: .object(["status": "blocked", "toolName": .string(toolName), "summary": .string(summary)]), isError: true)
        }
        guard let target = resolveArtifact(input, threadKey: threadKey) else { return blocked("Nothing matched that artifact request. Call session_status first for the agent's job_id.") }
        let title = URL(string: target)?.lastPathComponent ?? (target as NSString).lastPathComponent
        let isWeb = target.hasPrefix("http://") || target.hasPrefix("https://")
        if isWeb, action == .reveal { return blocked("\(title) is a web address, not a local file that can be revealed.") }
        let turn = threadKey.flatMap { jobs.request(threadKey: $0)?.turnID }
        func reply(opened: Bool, path: String?, exists: Bool?, url: URL) -> ToolRunResult {
            let summary = action.summary(title: title, opened: opened, fileExists: exists ?? false, isWeb: isWeb && path == nil)
            let details: [String: JSONValue] = [
                "action": .string(action.rawValue), "title": .string(title), "uri": .string(target), "openedURL": .string(url.absoluteString),
                "openedPath": path.map(JSONValue.string) ?? .null, "fileExists": exists.map(JSONValue.bool) ?? .null, "opened": .bool(opened),
            ]
            return ToolRunResult(
                content: .object(["status": opened ? "completed" : "failed", "toolName": .string(toolName), "summary": .string(summary), "result": .object(details)]),
                isError: !opened)
        }
        if isWeb, let url = URL(string: target) {
            // A web page is an external action, so it asks. Fire and forget.
            let decision = await environment.approvals.request(ApprovalRequest(kind: .externalTool, title: "Open this link", payload: target, threadKey: threadKey, turnID: turn))
            guard decision != .decline else { return declinedArtifact }
            platform.openURL(url)
            return reply(opened: true, path: nil, exists: nil, url: url)
        }
        guard let allowed = await artifactPath(target, title: action == .open ? "Open this file" : "Show this file in Finder", needsPlainDocument: action == .open, threadKey: threadKey) else { return declinedArtifact }
        let exists = FileManager.default.fileExists(atPath: allowed.path)
        if exists {
            let url = URL(fileURLWithPath: allowed.path)
            if action == .reveal {
                home.revealFile(path: allowed.path)
                return reply(opened: true, path: allowed.path, exists: true, url: url)
            }
            return reply(opened: platform.openReporting(url), path: allowed.path, exists: true, url: url)
        }
        // A missing file opens the nearest folder. When that climbs out of the job's folder and no card was shown yet,
        // it asks now.
        let folder = ArtifactAction.nearestFolder(of: allowed.path)
        if !allowed.wasApproved, !jobs.store.book.jobs.contains(where: { environment.confinement(workspace: URL(fileURLWithPath: $0.folderPath)).allows(folder) }) {
            let decision = await environment.approvals.request(ApprovalRequest(kind: .externalTool, title: "Open this folder", payload: folder, threadKey: threadKey, turnID: turn))
            guard decision != .decline else { return declinedArtifact }
        }
        let url = URL(fileURLWithPath: folder)
        return reply(opened: platform.openReporting(url), path: allowed.path, exists: false, url: url)
    }
}
