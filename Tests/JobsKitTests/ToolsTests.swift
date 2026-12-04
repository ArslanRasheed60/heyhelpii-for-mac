import Foundation
import Testing
@testable import JobsKit

@Suite("find_jobs and read_job")
struct JobToolsTests {
    func entry(_ id: String, title: String = "t", asks: [String] = [], result: String? = nil, report: String? = nil, age: TimeInterval = 0) -> HelpiiWorkEntry {
        HelpiiWorkEntry(id: id, title: title, lastActive: referenceDate.addingTimeInterval(-age), asks: asks, result: result, state: "done", folderPath: "/f/\(id)", reportText: report)
    }

    @Test func tokensFoldLowercaseAndDropSingleLetters() {
        #expect(JobTools.tokens("Café  A b2B-site!") == ["cafe", "b2b", "site"])
    }

    @Test func emptyStoreMessage() {
        let result = JobTools.findJobs(entries: [], query: nil)
        #expect(result["status"] == .string("none"))
        #expect(result["message"] == .string("Nothing has been done on this Mac yet."))
    }

    @Test func noMatchMessageQuotesQuery() {
        let result = JobTools.findJobs(entries: [entry("a", title: "Flights")], query: " zebra ")
        #expect(result["status"] == .string("none"))
        #expect(result["message"] == .string("Nothing matches \"zebra\". Search again with different words (a name, a site, a topic)."))
    }

    @Test func weightsTitleOverAsksResultOverReport() {
        let entries = [
            entry("report", report: "flights"),
            entry("result", result: "flights"),
            entry("title", title: "flights"),
        ]
        #expect(JobTools.search(entries, query: "flights").map(\.id) == ["title", "result", "report"])
        #expect(JobTools.score(entries[2], terms: ["flights"]) == 4)
        #expect(JobTools.score(entry("x", asks: ["flights"]), terms: ["flights"]) == 2)
        #expect(JobTools.score(entries[0], terms: ["flights"]) == 1)
    }

    @Test func prefixMatchesNeedThreeLetters() {
        #expect(JobTools.score(entry("x", title: "flights"), terms: ["fli"]) == 4)
        #expect(JobTools.score(entry("x", title: "flights"), terms: ["fl"]) == 0)
        #expect(JobTools.score(entry("x", title: "go"), terms: ["go"]) == 4)
    }

    @Test func stopWordsAreIgnoredAndOnlyStopWordsListsRecent() {
        let entries = [entry("older", title: "the job", age: 10), entry("newer", title: "x", age: 1)]
        #expect(JobTools.search(entries, query: "the job about that").map(\.id) == ["newer", "older"])
        #expect(JobTools.stopWords.count == 21)
    }

    @Test func tieBreaksOnRecency() {
        let entries = [entry("older", title: "flights", age: 10), entry("newer", title: "flights", age: 1)]
        #expect(JobTools.search(entries, query: "flights").map(\.id) == ["newer", "older"])
    }

    @Test func limitClampsToOneThroughTenAndDefaultsToFive() {
        let entries = (0..<20).map { entry("e\($0)", age: Double($0)) }
        #expect(JobTools.search(entries, query: "").count == 5)
        #expect(JobTools.search(entries, query: "", limit: 100).count == 10)
        #expect(JobTools.search(entries, query: "", limit: 0).count == 1)
    }

    @Test func entryKeys() {
        let value = JobTools.entryValue(HelpiiWorkEntry(id: "a", title: "T", lastActive: Date(timeIntervalSince1970: 0), asks: ["one", "two", "three"], result: "R", state: "done", folderPath: "/f", isEarlierHelpii: true), includeFolder: true, isThisJob: true, timeZone: utc)
        #expect(value["job_id"] == .string("a"))
        #expect(value["title"] == .string("T"))
        #expect(value["last_active"] == .string("1970-01-01 00:00"))
        #expect(value["state"] == .string("done"))
        #expect(value["asked"] == .string("one"))
        #expect(value["latest_ask"] == .string("three"))
        #expect(value["runs"] == .int(3))
        #expect(value["result"] == .string("R"))
        #expect(value["kind"] == .string("a Helpii from before jobs"))
        #expect(value["folder"] == .string("/f"))
        #expect(value["this_job"] == .bool(true))
    }

    @Test func singleAskOmitsLatestAskAndRuns() {
        let value = JobTools.entryValue(entry("a", asks: ["only"]), includeFolder: false, isThisJob: false)
        #expect(value["latest_ask"] == nil && value["runs"] == nil && value["folder"] == nil && value["this_job"] == nil && value["kind"] == nil)
        #expect(value["result"] == nil)
    }

    @Test func entryTextCappedAt300() {
        let value = JobTools.entryValue(entry("a", asks: [String(repeating: "a", count: 400)]), includeFolder: false, isThisJob: false)
        if case .string(let text)? = value["asked"] {
            #expect(text.count == 300 && text.hasSuffix("…"))
        } else {
            Issue.record("asked missing")
        }
    }

    @Test func foundResultListsJobsAndMarksThisJob() {
        let result = JobTools.findJobs(entries: [entry("a", title: "Flights")], query: "flights", thisJobID: "a")
        #expect(result["status"] == .string("found"))
        if case .array(let jobs)? = result["jobs"] {
            #expect(jobs.count == 1 && jobs[0]["this_job"] == .bool(true))
        } else {
            Issue.record("jobs missing")
        }
        #expect(result["message"] == nil)
    }

    @Test func entryFromJobUsesRunsAndFallsBackToPrompt() {
        var job = sampleJob(prompt: "Prompt")
        job.runs = []
        job.summary = "S"
        #expect(JobTools.entry(job: job).asks == ["Prompt"])
        #expect(JobTools.entry(job: job).result == "S")
        job.runs = [HelpiiJob.Run(startedAt: referenceDate, ask: "A"), HelpiiJob.Run(startedAt: referenceDate, ask: "B")]
        #expect(JobTools.entry(job: job).asks == ["A", "B"])
        #expect(JobTools.entry(job: job).state == "working now")
    }

    @Test func readJobErrors() {
        #expect(JobTools.readJob(jobID: " ", job: nil, entry: nil, reportText: nil)["error"] == .string("Name the job by its job_id (find_jobs has them)."))
        #expect(JobTools.readJob(jobID: "x", job: nil, entry: nil, reportText: nil)["error"] == .string("No job with that job_id. find_jobs lists them."))
    }

    @Test func readJobReturnsReportTrimmedTo24000() {
        let section = "## 2026-01-01 10:00 · done\n" + String(repeating: "x", count: 15_000)
        let report = "# T\n" + section + "\n" + section
        let value = JobTools.readJob(jobID: "a", job: sampleJob(id: "a", title: "T"), entry: nil, reportText: report)
        #expect(value["job_id"] == .string("a") && value["title"] == .string("T"))
        if case .string(let text)? = value["report"] {
            #expect(text.contains("(1 older run left out)"))
            #expect(text.count <= 24_100)
        } else {
            Issue.record("report missing")
        }
    }

    @Test func readJobWithoutReportBuildsFromRuns() {
        var job = sampleJob(id: "a")
        job.runs = [HelpiiJob.Run(startedAt: referenceDate, ask: "Ask", finishedAt: Date(timeIntervalSince1970: 0), outcome: .done, summary: "Ok"), HelpiiJob.Run(startedAt: referenceDate, ask: "Now")]
        job.replyText = "Last reply"
        let value = JobTools.readJob(jobID: "a", job: job, entry: nil, reportText: nil, timeZone: utc)
        #expect(value["report"] == .string("- 1970-01-01 00:00 · asked: Ask · done: Ok\n- working · asked: Now · working\n\nLatest reply:\nLast reply"))
        job.replyText = nil
        if case .string(let text)? = JobTools.readJob(jobID: "a", job: job, entry: nil, reportText: nil)["report"] {
            #expect(text.hasSuffix("Latest reply:\n(none)"))
        }
    }

    @Test func readJobFolderWithoutReportHasFallback() {
        let value = JobTools.readJob(jobID: "a", job: nil, entry: entry("a"), reportText: nil)
        #expect(value["report"] == .string("(this folder has no report; read its conversation or the files in output/)"))
    }

    @Test func conversationDetail() {
        let turns = [JobTranscriptTurn(userMessages: ["Hi"], assistantMessages: ["Hello"], steps: ["Read a.txt"]), JobTranscriptTurn(userMessages: ["More"], assistantMessages: [])]
        let value = JobTools.readJob(jobID: "a", detail: .conversation, job: sampleJob(id: "a"), entry: nil, reportText: "ignored", turns: turns)
        #expect(value["conversation"] == .string("They asked: Hi\nIt did:\nRead a.txt\nIt replied:\nHello\n\nThey asked: More\nIt replied:\n(no reply)"))
        #expect(JobTools.conversationText(turns: []) == "(nothing recorded)")
        #expect(JobTools.conversationText(turns: [JobTranscriptTurn(userMessages: ["A"], assistantMessages: ["B"], ending: "stopped")]) == "They asked: A\nIt replied (stopped):\nB")
    }

    @Test func jsonTextSortedAndUnescaped() {
        #expect(JobToolValue.object(["b": .int(1), "a": .string("x/y")]).jsonText == #"{"a":"x\/y","b":1}"#.replacingOccurrences(of: "\\/", with: "/"))
    }
}

@Suite("Voice jobs context")
struct JobVoiceContextTests {
    typealias Item = JobVoiceContext.Item

    func finished(_ id: String, age: TimeInterval, seen: Bool = true) -> HelpiiJob {
        var job = sampleJob(id: id, title: id)
        job.outcome = .done
        job.isSeen = seen
        job.finishedAt = referenceDate.addingTimeInterval(-age)
        return job
    }

    @Test func emptyTextExact() {
        #expect(JobVoiceContext.text(items: []).hasSuffix("\n(nothing to attend to; use find_jobs for earlier work)"))
    }

    @Test func attentionPlusSixMostRecentOthersOldestFirst() {
        var items = (0..<9).map { Item(job: finished("old\($0)", age: Double(100 + $0))) }
        var working = sampleJob(id: "work", title: "work")
        working.createdAt = referenceDate
        items.append(Item(job: working))
        let text = JobVoiceContext.text(items: items)
        for index in 0..<6 { #expect(text.contains("job_id: old\(index)")) }
        for index in 6..<9 { #expect(!text.contains("job_id: old\(index)")) }
        #expect(text.contains("job_id: work"))
        let oldest = text.range(of: "old5")!.lowerBound
        let newest = text.range(of: "old0")!.lowerBound
        #expect(oldest < newest)
    }

    @Test func statePhrases() {
        #expect(JobVoiceContext.line(Item(job: finished("a", age: 1, seen: false))).contains("done, not opened yet"))
        #expect(JobVoiceContext.line(Item(job: finished("a", age: 1))).contains("(job_id: a, done)"))
        #expect(JobVoiceContext.line(Item(job: sampleJob())).contains("WORKING NOW"))
        #expect(JobVoiceContext.line(Item(job: sampleJob(), task: JobTaskSnapshot(lifecycle: .queued))).contains("STARTING"))
        var offered = sampleJob()
        offered.markOffered(cardID: UUID(), now: referenceDate)
        #expect(JobVoiceContext.line(Item(job: offered)).contains("OFFERED, NOT STARTED"))
        var step = finished("s", age: 1)
        step.waitingStep = HelpiiJobUserStep(step: "Log in", doneWhenURLContains: "x", askedAt: referenceDate)
        let line = JobVoiceContext.line(Item(job: step))
        #expect(line.contains("WAITING ON THE USER to: Log in") && line.contains("moves on by itself"))
    }

    @Test func repeatingJobNamesRoutineID() {
        let item = Item(job: finished("r", age: 1), routineID: "R1")
        #expect(JobVoiceContext.needsAttention(item))
        let text = JobVoiceContext.text(items: [item])
        #expect(text.contains("repeats (routine_id R1)"))
        #expect(text.contains("routines tool"))
    }
}
