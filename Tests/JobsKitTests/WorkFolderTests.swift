import Foundation
import Testing
@testable import JobsKit

@Suite("Work folder formats")
struct WorkFolderFormatTests {
    @Test func dateFormat() {
        #expect(WorkFolderFormat.dateText(Date(timeIntervalSince1970: 0), timeZone: utc) == "1970-01-01 00:00")
    }

    @Test func stateWords() {
        #expect(WorkFolderFormat.stateWords(outcome: .working, summary: "ignored") == "working now")
        #expect(WorkFolderFormat.stateWords(outcome: .done, summary: nil) == "done")
        #expect(WorkFolderFormat.stateWords(outcome: .done, summary: "Fine") == "done: Fine")
        #expect(WorkFolderFormat.stateWords(outcome: .failed, summary: "Bad") == "failed: Bad")
        #expect(WorkFolderFormat.stateWords(outcome: .stopped, summary: nil) == "stopped by the user")
    }

    @Test func truncationCollapsesThenCutsWithEllipsis() {
        #expect(JobText.collapsed("  a   b\n\tc ", limit: 10) == "a b c")
        #expect(JobText.collapsed("abcdefghij", limit: 10) == "abcdefghij")
        #expect(JobText.collapsed("abcdefghijk", limit: 10) == "abcdefghi…")
        #expect(JobText.collapsed("abcdefgh ijk", limit: 10) == "abcdefgh…")
    }

    @Test func runLineFormat() {
        let run = HelpiiJob.Run(startedAt: Date(timeIntervalSince1970: 0), ask: "Do it", outcome: .done, summary: "ok")
        #expect(WorkFolderFormat.runLine(run, timeZone: utc) == "- 1970-01-01 00:00 · asked: \"Do it\" · done: ok")
    }

    @Test func runLineAskLimit240() {
        let run = HelpiiJob.Run(startedAt: referenceDate, ask: String(repeating: "a", count: 300))
        let line = WorkFolderFormat.runLine(run, timeZone: utc)
        #expect(line.contains(String(repeating: "a", count: 239) + "…\""))
    }

    @Test func runsBlockHasMarkersHeadingAndLines() {
        let job = sampleJob()
        let block = WorkFolderFormat.runsBlock(job: job, timeZone: utc)
        let lines = block.components(separatedBy: "\n")
        #expect(lines.first == "<!-- helpii:runs -->")
        #expect(lines[1] == "## Runs (newest last; HeyHelpii maintains this list)")
        #expect(lines[2].hasPrefix("- "))
        #expect(lines.last == "<!-- /helpii:runs -->")
    }

    @Test func stateFileForms() {
        let block = "<!-- helpii:runs -->\nB\n<!-- /helpii:runs -->"
        #expect(WorkFolderFormat.mergedStateFile(existing: nil, title: "T", block: block) == "# T\n\n\(block)\n")
        #expect(WorkFolderFormat.mergedStateFile(existing: "  \n", title: "T", block: block) == "# T\n\n\(block)\n")
        #expect(WorkFolderFormat.mergedStateFile(existing: "# Mine\nNotes", title: "T", block: block) == "# Mine\n\n\(block)\nNotes")
        #expect(WorkFolderFormat.mergedStateFile(existing: "Notes only", title: "T", block: block) == "\(block)\n\nNotes only")
        let existing = "# Mine\n\n<!-- helpii:runs -->\nOLD\n<!-- /helpii:runs -->\nKeep me\n"
        #expect(WorkFolderFormat.mergedStateFile(existing: existing, title: "T", block: block) == "# Mine\n\n\(block)\nKeep me\n")
    }

    @Test func jobIndexLineFormat() {
        var job = sampleJob(title: "My Title", prompt: "first ask", folder: "/r/jobs/my-title-abc")
        job.createdAt = Date(timeIntervalSince1970: 0)
        job.runs = [HelpiiJob.Run(startedAt: Date(timeIntervalSince1970: 60), ask: "latest ask")]
        #expect(WorkFolderFormat.indexLine(job: job, timeZone: utc) == "- 1970-01-01 00:01 · My Title · my-title-abc/ · asked: \"latest ask\" · working now")
        job.outcome = .done
        job.finishedAt = Date(timeIntervalSince1970: 120)
        job.summary = "Done it"
        #expect(WorkFolderFormat.indexLine(job: job, timeZone: utc) == "- 1970-01-01 00:02 · My Title · my-title-abc/ · asked: \"latest ask\" · done: Done it")
    }

    @Test func jobIndexLineLimits() {
        let job = sampleJob(title: String(repeating: "t", count: 100), prompt: String(repeating: "p", count: 200))
        let line = WorkFolderFormat.indexLine(job: job, timeZone: utc)
        #expect(line.contains(String(repeating: "t", count: 79) + "… · "))
        #expect(line.contains(String(repeating: "p", count: 159) + "…\""))
    }

    @Test func entryIndexLineFormat() {
        let entry = HelpiiWorkEntry(id: "x", title: "Old", lastActive: Date(timeIntervalSince1970: 0), asks: ["one", "two"], result: "Got it", state: "done", folderPath: "/r/jobs/old-x")
        #expect(WorkFolderFormat.indexLine(entry: entry, timeZone: utc) == "- 1970-01-01 00:00 · Old · old-x/ · asked: \"two\" · done: Got it")
        let bare = HelpiiWorkEntry(id: "x", title: "Old", lastActive: Date(timeIntervalSince1970: 0), asks: [], state: "no record", folderPath: "/r/jobs/old-x")
        #expect(WorkFolderFormat.indexLine(entry: bare, timeZone: utc) == "- 1970-01-01 00:00 · Old · old-x/ · no record")
    }

    @Test func indexFileIntro() {
        let text = WorkFolderFormat.indexFile(lines: ["- a", "- b"])
        #expect(text.hasPrefix("# What HeyHelpii has worked on for the user\n\n"))
        #expect(text.hasSuffix("\n\n- a\n- b\n"))
    }

    @Test func reportHeaderExact() {
        #expect(WorkFolderFormat.reportHeader(title: "T", jobID: "abc") == "# T\n\nHeyHelpii's log for this job (job_id abc): every run's request and what it reported, oldest first.\n")
    }

    @Test func reportSectionFormat() {
        let section = WorkFolderFormat.reportSection(date: Date(timeIntervalSince1970: 0), state: "done", ask: "Ask\nme", body: "Body", summary: "S", files: ["/f/output/a.txt", "https://x"], folder: "/f", timeZone: utc)
        #expect(section == "## 1970-01-01 00:00 · done\n\nAsked: Ask me\n\nBody\n\nFiles:\n- output/a.txt\n- https://x\n")
    }

    @Test func reportSectionFallsBackToSummaryThenPlaceholder() {
        #expect(WorkFolderFormat.reportSection(date: referenceDate, state: "done", ask: "A", body: " ", summary: "Sum", files: [], folder: "/f", timeZone: utc).contains("\n\nSum\n"))
        #expect(WorkFolderFormat.reportSection(date: referenceDate, state: "failed", ask: "A", body: nil, summary: nil, files: [], folder: "/f", timeZone: utc).contains("\n\n(no report)\n"))
    }

    @Test func headingsAreDemotedOutsideFences() {
        let text = "# One\n## Two\n#### Four\n##### Five\n```\n# code\n```\nplain # not"
        #expect(WorkFolderFormat.demotedHeadings(text) == "### One\n#### Two\n###### Four\n##### Five\n```\n# code\n```\nplain # not")
    }

    @Test func bodyCannotFakeASectionBoundary() {
        let body = "## 2026-01-01 10:00 · done\nfake"
        let section = WorkFolderFormat.reportSection(date: referenceDate, state: "done", ask: "A", body: body, summary: nil, files: [], folder: "/f", timeZone: utc)
        let boundaries = section.components(separatedBy: "\n").filter(WorkFolderFormat.isSectionBoundary)
        #expect(boundaries.count == 1)
    }

    @Test func appendRules() {
        #expect(WorkFolderFormat.appendedReport(existing: nil, header: "H\n", section: "S\n") == "H\n\nS\n")
        #expect(WorkFolderFormat.appendedReport(existing: "E\n", header: "H\n", section: "S\n") == "E\n\nS\n")
        #expect(WorkFolderFormat.appendedReport(existing: "E", header: "H\n", section: "S\n") == "E\n\nS\n")
    }

    @Test func boundaryRegex() {
        #expect(WorkFolderFormat.isSectionBoundary("## 2026-10-31 12:30 · done"))
        #expect(!WorkFolderFormat.isSectionBoundary("## Notes"))
        #expect(!WorkFolderFormat.isSectionBoundary(" ## 2026-10-31 12:30 · done"))
    }

    @Test func shortReportIsUntouched() {
        #expect(WorkFolderFormat.trimmedReport("short", limit: 100) == "short")
    }

    @Test func trimmedReportKeepsNewestSectionsAndCountsOmitted() {
        let header = "# T\n\nRecord."
        let sections = (1...4).map { "## 2026-01-0\($0) 10:00 · done\n\nAsked: \($0)\n\n\(String(repeating: "x", count: 50))" }
        let report = ([header] + sections).joined(separator: "\n")
        let limit = sections[3].count + sections[2].count + 2 + 5
        let trimmed = WorkFolderFormat.trimmedReport(report, limit: limit)
        #expect(trimmed.contains("\n(2 older runs left out)\n"))
        #expect(trimmed.contains("Asked: 4") && trimmed.contains("Asked: 3"))
        #expect(!trimmed.contains("Asked: 2"))
        #expect(trimmed.hasPrefix("# T"))
    }

    @Test func trimmedReportSingularWording() {
        let sections = (1...2).map { "## 2026-01-0\($0) 10:00 · done\n\(String(repeating: "x", count: 30))" }
        let report = (["# T"] + sections).joined(separator: "\n")
        #expect(WorkFolderFormat.trimmedReport(report, limit: sections[1].count + 2).contains("(1 older run left out)"))
    }

    @Test func parseReportReadsTitleAsksStateResult() {
        let header = WorkFolderFormat.reportHeader(title: "My Job", jobID: "a")
        let one = WorkFolderFormat.reportSection(date: referenceDate, state: "done", ask: "First", body: "First result", summary: nil, files: [], folder: "/f", timeZone: utc)
        let two = WorkFolderFormat.reportSection(date: referenceDate, state: "stopped by the user", ask: "Second", body: nil, summary: nil, files: [], folder: "/f", timeZone: utc)
        let parsed = WorkFolderFormat.parseReport(header + "\n" + one + "\n" + two)
        #expect(parsed.title == "My Job")
        #expect(parsed.asks == ["First", "Second"])
        #expect(parsed.lastState == "stopped by the user")
        #expect(parsed.lastResult == nil)
    }

    @Test func ownerStampIsSHA256Hex() {
        // printf 'helpii-work-owner:user-1' | shasum -a 256
        #expect(WorkFolderFormat.ownerStamp(userID: "user-1") == "e4c66e1aac326ddfe23fcec72c56c3239c0566d60cff4eb9fd23fd66c4af0607")
        #expect(WorkFolderFormat.ownerStamp(userID: nil) == nil)
        #expect(WorkFolderFormat.ownerStamp(userID: "") == nil)
    }

    @Test func folderNameParsing() {
        #expect(WorkFolderFormat.folderID("plan-a-trip-abcdef0123") == "abcdef0123")
        #expect(WorkFolderFormat.folderID("plan-a-trip") == "plan-a-trip")
        #expect(WorkFolderFormat.folderTitle("plan-a-trip-abcdef0123", id: "abcdef0123") == "Plan a trip")
        #expect(WorkFolderFormat.folderTitle("plan-a-trip", id: "plan-a-trip") == "Plan a trip")
    }
}

@Suite("Work folder files")
struct WorkFolderFilesTests {
    func make(owner: String? = "me") -> (InMemoryJobFileAccess, WorkFolderFiles) {
        let files = InMemoryJobFileAccess()
        return (files, WorkFolderFiles(files: files, ownerUserID: owner, timeZone: utc))
    }

    @Test func syncWritesStateAndIndexAndSkipsUnchanged() throws {
        let (files, work) = make()
        let job = sampleJob(folder: "/r/jobs/a-aaaaaaaaaa")
        work.syncJobs([job])
        work.flush()
        let state = try #require(files.readText(atPath: "/r/jobs/a-aaaaaaaaaa/state.md"))
        #expect(state.hasPrefix("# Sample\n\n<!-- helpii:runs -->"))
        let index = try #require(files.readText(atPath: "/r/jobs/WORK.md"))
        #expect(index.contains("a-aaaaaaaaaa/"))
        let writes = files.writeCount
        work.syncJobs([job])
        work.flush()
        #expect(files.writeCount == writes)
    }

    @Test func forceRewritesOnlyIfTextDiffers() {
        let (files, work) = make()
        let job = sampleJob(folder: "/r/jobs/a")
        work.syncJobs([job])
        work.flush()
        let writes = files.writeCount
        work.syncJobs([job], force: true)
        work.flush()
        #expect(files.writeCount == writes)
    }

    @Test func runChangeUpdatesBlockButKeepsAgentNotes() throws {
        let (files, work) = make()
        var job = sampleJob(folder: "/r/jobs/a")
        work.syncJobs([job])
        work.flush()
        let path = "/r/jobs/a/state.md"
        try files.writeText(try #require(files.readText(atPath: path)) + "\nAgent notes\n", toPath: path)
        job.outcome = .done
        job.runs?[0].outcome = .done
        work.syncJobs([job])
        work.flush()
        let text = try #require(files.readText(atPath: path))
        #expect(text.contains("Agent notes"))
        #expect(text.contains("· done"))
    }

    @Test func indexIsGroupedByRootAndNewestFirst() throws {
        let (files, work) = make()
        let old = sampleJob(id: "old", title: "Old", createdAt: referenceDate, folder: "/r/jobs/old")
        let new = sampleJob(id: "new", title: "New", createdAt: referenceDate.addingTimeInterval(100), folder: "/r/jobs/new")
        let other = sampleJob(id: "oth", title: "Other", folder: "/s/jobs/oth")
        work.syncJobs([old, new, other])
        work.flush()
        let index = try #require(files.readText(atPath: "/r/jobs/WORK.md"))
        let newRange = try #require(index.range(of: "New"))
        let oldRange = try #require(index.range(of: "Old"))
        #expect(newRange.lowerBound < oldRange.lowerBound)
        #expect(!index.contains("Other"))
        #expect(files.fileExists(atPath: "/s/jobs/WORK.md"))
    }

    @Test func differentCaseJobsDirectoriesShareOneIndex() throws {
        let (files, work) = make()
        work.syncJobs([sampleJob(id: "a", title: "Lower", folder: "/r/jobs/a"), sampleJob(id: "b", title: "Upper", folder: "/r/Jobs/b")])
        work.flush()
        let written = files.allFilePaths.filter { $0.hasSuffix("WORK.md") }
        #expect(written.count == 1)
        let index = try #require(files.readText(atPath: written[0]))
        #expect(index.contains("Lower") && index.contains("Upper"))
    }

    @Test func scanListsOwnedFoldersOnly() throws {
        let (files, work) = make()
        let stamp = try #require(WorkFolderFormat.ownerStamp(userID: "me"))
        try files.writeText(stamp, toPath: "/r/jobs/mine-abcdef0123/.helpii/owner")
        try files.writeText(WorkFolderFormat.reportHeader(title: "Mine Title", jobID: "abcdef0123") + "\n" + WorkFolderFormat.reportSection(date: referenceDate, state: "done", ask: "Ask", body: "Result", summary: nil, files: [], folder: "/f", timeZone: utc), toPath: "/r/jobs/mine-abcdef0123/report.md")
        files.setModificationDate(referenceDate, atPath: "/r/jobs/mine-abcdef0123")
        try files.writeText("other", toPath: "/r/jobs/theirs/.helpii/owner")
        try files.createDirectory(atPath: "/r/jobs/.hidden")
        try files.createDirectory(atPath: "/r/jobs/unstamped")
        try files.createDirectory(atPath: "/r/jobs/known")
        let entries = work.scanFolders(in: "/r/jobs", excluding: ["/r/jobs/known"])
        #expect(entries.count == 1)
        #expect(entries[0].id == "abcdef0123")
        #expect(entries[0].title == "Mine Title")
        #expect(entries[0].asks == ["Ask"])
        #expect(entries[0].result == "Result")
        #expect(entries[0].state == "done")
        #expect(entries[0].lastActive == referenceDate)
    }

    @Test func scanWithoutReportSaysNoRecordAndTitleFromFolder() throws {
        let (files, work) = make()
        try files.writeText(try #require(WorkFolderFormat.ownerStamp(userID: "me")), toPath: "/r/jobs/my-old-work/.helpii/owner")
        let entries = work.scanFolders(in: "/r/jobs", excluding: [])
        #expect(entries.first?.title == "My old work")
        #expect(entries.first?.state == "no record")
    }

    @Test func noOwnerMeansNoScan() throws {
        let (files, work) = make(owner: nil)
        try files.createDirectory(atPath: "/r/jobs/x")
        #expect(work.scanFolders(in: "/r/jobs", excluding: []).isEmpty)
    }

    @Test func reportAppendsHeaderOnceDedupesTurnsAndWritesOwner() throws {
        let (files, work) = make()
        let job = sampleJob(folder: "/r/jobs/a")
        work.appendReport(job: job, turnKey: "t1", ask: "One", state: "done", body: "B1", summary: nil, files: [], date: referenceDate)
        work.appendReport(job: job, turnKey: "t1", ask: "One", state: "done", body: "B1", summary: nil, files: [], date: referenceDate)
        work.appendReport(job: job, turnKey: "t2", ask: "Two", state: "failed", body: nil, summary: "Broke", files: [], date: referenceDate)
        work.flush()
        let text = try #require(work.readReport(folder: "/r/jobs/a"))
        #expect(text.hasPrefix("# Sample\n\nHeyHelpii's log"))
        #expect(text.components(separatedBy: "Asked: One").count == 2)
        #expect(text.contains("Asked: Two"))
        #expect(text.contains("Broke"))
        #expect(files.readText(atPath: "/r/jobs/a/.helpii/owner") == WorkFolderFormat.ownerStamp(userID: "me"))
    }

    @Test func previousNoteWritesAndRemoves() {
        let (files, work) = make()
        work.setPreviousNote("Page", folder: "/r/jobs/a")
        work.flush()
        #expect(files.readText(atPath: "/r/jobs/a/.helpii/previous-note.md") == "Page")
        #expect(work.hasPreviousNote(folder: "/r/jobs/a"))
        work.setPreviousNote("  ", folder: "/r/jobs/a")
        work.flush()
        #expect(!work.hasPreviousNote(folder: "/r/jobs/a"))
    }

    @Test func backfillBuildsMissingReportsOnceAndSkipsExisting() throws {
        let (files, work) = make()
        let documents = JobDocumentStore(directory: "/d", files: files)
        var job = sampleJob(id: "bf", folder: "/r/jobs/bf")
        job.outcome = .done
        job.finishedAt = referenceDate
        job.replyText = "Reply"
        job.runs = [HelpiiJob.Run(startedAt: referenceDate, ask: "Ask", finishedAt: referenceDate, outcome: .done, summary: "S")]
        let existing = sampleJob(id: "has", folder: "/r/jobs/has")
        try files.writeText("OLD REPORT", toPath: "/r/jobs/has/report.md")
        work.backfillReports(jobs: [job, existing], documents: documents, ownerKey: "me")
        work.flush()
        #expect(files.readText(atPath: "/r/jobs/bf/report.md")?.contains("Reply") == true)
        #expect(files.readText(atPath: "/r/jobs/has/report.md") == "OLD REPORT")
        #expect(documents.bool(forKey: "helpii.work.reportsBackfilled.v2.me"))
        try files.removeItem(atPath: "/r/jobs/bf/report.md")
        work.backfillReports(jobs: [job], documents: documents, ownerKey: "me")
        work.flush()
        #expect(!files.fileExists(atPath: "/r/jobs/bf/report.md"))
    }

    @Test func writeErrorsAreReportedNotThrown() {
        let files = InMemoryJobFileAccess()
        files.failingWritePaths = ["/r/jobs/WORK.md"]
        final class Box: @unchecked Sendable { var count = 0 }
        let box = Box()
        let work = WorkFolderFiles(files: files, onError: { _ in box.count += 1 })
        work.syncJobs([sampleJob(folder: "/r/jobs/a")])
        work.flush()
        #expect(box.count == 1)
    }
}
