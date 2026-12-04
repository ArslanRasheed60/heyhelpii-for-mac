import Foundation
import CryptoKit

/// A piece of earlier work: a job, or a folder on disk with no job record.
public struct HelpiiWorkEntry: Equatable, Identifiable, Sendable {
    public var id: String
    public var title: String
    public var lastActive: Date
    public var asks: [String]
    public var result: String?
    public var state: String
    public var folderPath: String?
    public var isEarlierHelpii: Bool
    public var reportText: String?

    public init(id: String, title: String, lastActive: Date, asks: [String], result: String? = nil, state: String, folderPath: String? = nil, isEarlierHelpii: Bool = false, reportText: String? = nil) {
        self.id = id
        self.title = title
        self.lastActive = lastActive
        self.asks = asks
        self.result = result
        self.state = state
        self.folderPath = folderPath
        self.isEarlierHelpii = isEarlierHelpii
        self.reportText = reportText
    }
}

/// Exact file formats of the work folder.
public enum WorkFolderFormat {
    public static let stateFileName = "state.md"
    public static let reportFileName = "report.md"
    public static let indexFileName = "WORK.md"
    public static let previousNotePath = ".helpii/previous-note.md"
    public static let ownerPath = ".helpii/owner"
    public static let runsStart = "<!-- helpii:runs -->"
    public static let runsEnd = "<!-- /helpii:runs -->"
    public static let runsHeading = "## Runs (newest last; HeyHelpii maintains this list)"
    public static let indexHeading = "# What HeyHelpii has worked on for the user\n\nEach piece of work has its own folder, newest first. Inside: report.md (every run's request and what it reported) and output/ (the files it produced).\n\n"
    public static let noRecordState = "no record"

    public static func dateText(_ date: Date, timeZone: TimeZone = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        formatter.timeZone = timeZone
        return formatter.string(from: date)
    }

    public static func stateWords(outcome: HelpiiJob.Outcome, summary: String?) -> String {
        let suffix = JobText.nonEmpty(summary).map { ": " + JobText.collapsed($0, limit: 220) } ?? ""
        switch outcome {
        case .working: return "working now"
        case .done: return "done" + suffix
        case .failed: return "failed" + suffix
        case .stopped: return "stopped by the user" + suffix
        }
    }

    /// The word after the date in a report section.
    public static func reportState(_ outcome: HelpiiJob.Outcome) -> String {
        switch outcome {
        case .working: "working"
        case .done: "done"
        case .failed: "failed"
        case .stopped: "stopped by the user"
        }
    }

    // MARK: state.md

    public static func runLine(_ run: HelpiiJob.Run, timeZone: TimeZone = .current) -> String {
        "- \(dateText(run.startedAt, timeZone: timeZone)) · asked: \"\(JobText.collapsed(run.ask, limit: 240))\" · \(stateWords(outcome: run.outcome, summary: run.summary))"
    }

    public static func runsBlock(job: HelpiiJob, timeZone: TimeZone = .current) -> String {
        ([runsStart, runsHeading] + (job.runs ?? []).map { runLine($0, timeZone: timeZone) } + [runsEnd]).joined(separator: "\n")
    }

    /// Swaps the marked block in place, or adds it, keeping the agent's own notes.
    public static func mergedStateFile(existing: String?, title: String, block: String) -> String {
        let text = existing ?? ""
        if let start = text.range(of: runsStart), let end = text.range(of: runsEnd, range: start.upperBound..<text.endIndex) {
            return text.replacingCharacters(in: start.lowerBound..<end.upperBound, with: block)
        }
        if JobText.trimmed(text).isEmpty { return "# \(title)\n\n\(block)\n" }
        if text.hasPrefix("# "), let newline = text.firstIndex(of: "\n") {
            let after = text.index(after: newline)
            return String(text[..<after]) + "\n" + block + "\n" + String(text[after...])
        }
        return block + "\n\n" + text
    }

    // MARK: WORK.md

    public static func indexLine(job: HelpiiJob, timeZone: TimeZone = .current) -> String {
        let folder = JobText.last(job.folderPath)
        return "- \(dateText(job.lastActive, timeZone: timeZone)) · \(JobText.collapsed(job.title, limit: 80)) · \(folder)/ · asked: \"\(JobText.collapsed(job.latestAsk, limit: 160))\" · \(stateWords(outcome: job.outcome, summary: job.summary))"
    }

    public static func indexLine(entry: HelpiiWorkEntry, timeZone: TimeZone = .current) -> String {
        let folder = JobText.last(entry.folderPath ?? entry.id)
        let asked = entry.asks.last.map { " · asked: \"\(JobText.collapsed($0, limit: 160))\"" } ?? ""
        let result = JobText.nonEmpty(entry.result).map { ": " + JobText.collapsed($0, limit: 220) } ?? ""
        return "- \(dateText(entry.lastActive, timeZone: timeZone)) · \(JobText.collapsed(entry.title, limit: 80)) · \(folder)/\(asked) · \(entry.state)\(result)"
    }

    /// Lines are sorted newest first by the caller.
    public static func indexFile(lines: [String]) -> String {
        indexHeading + lines.joined(separator: "\n") + "\n"
    }

    // MARK: report.md

    public static func reportHeader(title: String, jobID: String) -> String {
        "# \(title)\n\nHeyHelpii's log for this job (job_id \(jobID)): every run's request and what it reported, oldest first.\n"
    }

    private static let shallowHeading = JobText.regex("^#{1,4} ")

    /// Outside code fences, headings up to level 4 gain `##` so a reply can never fake a section boundary.
    public static func demotedHeadings(_ text: String) -> String {
        var inFence = false
        return text.components(separatedBy: "\n").map { line -> String in
            let stripped = line.trimmingCharacters(in: .whitespaces)
            if stripped.hasPrefix("```") || stripped.hasPrefix("~~~") {
                inFence.toggle()
                return line
            }
            if !inFence, line.hasPrefix("#"), JobText.matches(shallowHeading, line) { return "##" + line }
            return line
        }.joined(separator: "\n")
    }

    public static func reportSection(date: Date, state: String, ask: String, body: String?, summary: String?, files: [String], folder: String, timeZone: TimeZone = .current) -> String {
        var lines = ["## \(dateText(date, timeZone: timeZone)) · \(state)", "", "Asked: \(JobText.collapsed(ask, limit: 2000))", ""]
        if let body = JobText.nonEmpty(body) {
            lines.append(demotedHeadings(body))
        } else if let summary = JobText.nonEmpty(summary) {
            lines.append(summary)
        } else {
            lines.append("(no report)")
        }
        if !files.isEmpty {
            let prefix = folder.hasSuffix("/") ? folder : folder + "/"
            lines += ["", "Files:"]
            lines += files.map { "- " + ($0.hasPrefix(prefix) ? String($0.dropFirst(prefix.count)) : $0) }
        }
        return lines.joined(separator: "\n") + "\n"
    }

    public static func appendedReport(existing: String?, header: String, section: String) -> String {
        guard let existing, !existing.isEmpty else { return header + "\n" + section }
        return existing + (existing.hasSuffix("\n") ? "\n" : "\n\n") + section
    }

    private static let sectionBoundary = JobText.regex("^## \\d{4}-\\d{2}-\\d{2} \\d{2}:\\d{2} · ")

    public static func isSectionBoundary(_ line: String) -> Bool {
        JobText.matches(sectionBoundary, line)
    }

    /// Keeps the header and the newest sections that fit.
    public static func trimmedReport(_ report: String, limit: Int) -> String {
        guard report.count > limit else { return report }
        var header: [String] = []
        var sections: [[String]] = []
        for line in report.components(separatedBy: "\n") {
            if isSectionBoundary(line) {
                sections.append([line])
            } else if sections.isEmpty {
                header.append(line)
            } else {
                sections[sections.count - 1].append(line)
            }
        }
        var kept: [String] = []
        var used = 0
        for section in sections.reversed().map({ $0.joined(separator: "\n") }) {
            if used + section.count + 1 > limit { break }
            kept.insert(section, at: 0)
            used += section.count + 1
        }
        let omitted = sections.count - kept.count
        var text = header.joined(separator: "\n")
        if omitted > 0 { text += "\n(\(omitted) older run\(omitted == 1 ? "" : "s") left out)\n" }
        return text + "\n" + kept.joined(separator: "\n")
    }

    public struct ParsedReport: Equatable, Sendable {
        public var title: String?
        public var asks: [String] = []
        public var lastState: String?
        public var lastResult: String?
    }

    /// What a folder's report says when the job record is gone.
    public static func parseReport(_ report: String) -> ParsedReport {
        var parsed = ParsedReport()
        var awaitingResult = false
        for line in report.components(separatedBy: "\n") {
            let value = line.trimmingCharacters(in: .whitespaces)
            if isSectionBoundary(line) {
                parsed.lastState = line.components(separatedBy: " · ").dropFirst().joined(separator: " · ")
                parsed.lastResult = nil
                awaitingResult = false
            } else if line.hasPrefix("# "), parsed.title == nil, parsed.lastState == nil {
                parsed.title = JobText.nonEmpty(String(line.dropFirst(2)))
            } else if value.hasPrefix("Asked: ") {
                parsed.asks.append(JobText.trimmed(String(value.dropFirst(7))))
                awaitingResult = true
            } else if awaitingResult, !value.isEmpty {
                parsed.lastResult = value == "(no report)" ? nil : value
                awaitingResult = false
            }
        }
        return parsed
    }

    // MARK: Owner stamp

    /// SHA-256 hex of `helpii-work-owner:<user id>`; nil without a user id.
    public static func ownerStamp(userID: String?) -> String? {
        guard let userID, !userID.isEmpty else { return nil }
        return SHA256.hash(data: Data("helpii-work-owner:\(userID)".utf8)).map { String(format: "%02x", $0) }.joined()
    }

    // MARK: Folder names

    /// The trailing 10-hex id of a job folder, else the whole name.
    public static func folderID(_ name: String) -> String {
        guard let last = name.split(separator: "-").last, last.count == JobLimits.idLength, last.allSatisfy(\.isHexDigit) else { return name }
        return String(last)
    }

    /// A readable title from a folder name.
    public static func folderTitle(_ name: String, id: String) -> String {
        var parts = name.split(separator: "-").map(String.init)
        if id != name { parts = Array(parts.dropLast()) }
        let joined = parts.joined(separator: " ")
        return joined.prefix(1).uppercased() + joined.dropFirst()
    }
}
