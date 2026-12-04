import Foundation
import Testing
@testable import JobsKit

@Suite("Launch stages and cancel window")
struct LaunchTests {
    @Test func labelsText() {
        #expect(JobLaunchStage.launching.label == "Launching Agent Mode...")
        #expect(JobLaunchStage.connectingTools.label == "Connecting agent and tools…")
        #expect(JobLaunchStage.connectingTools.slowLabel == "Still connecting tools — no action needed")
        #expect(JobLaunchStage.loadingPreferences.label == "Loading your preferences…")
        #expect(JobLaunchStage.checkingAccess.slowLabel == "Still checking task access — no action needed")
        #expect(JobLaunchStage.openingConversation.label == "Opening conversation and tools…")
    }

    @Test func ownKeySequenceDropsVendorAccessCheck() {
        #expect(!JobLaunchStage.ownKeySequence.contains(.checkingAccess))
        #expect(JobLaunchStage.ownKeySequence.first == .launching)
    }

    @Test func slowLabelAfterThreshold() {
        #expect(JobLaunchStage.connectingTools.displayLabel(elapsed: 7.9) == "Connecting agent and tools…")
        #expect(JobLaunchStage.connectingTools.displayLabel(elapsed: 8) == "Still connecting tools — no action needed")
        #expect(JobLaunchStage.launching.displayLabel(elapsed: 99) == "Launching Agent Mode...")
    }

    @Test func labelText() {
        #expect(PreLaunchCancelWindow.label(remaining: 5) == "Click ✕ to cancel · 5")
    }

    @Test func skipRules() {
        #expect(PreLaunchCancelWindow.decide(hasTargetThread: true, shouldOffer: true) == .skipFollowUp)
        #expect(PreLaunchCancelWindow.decide(hasTargetThread: false, shouldOffer: false) == .skipIntentional)
        #expect(PreLaunchCancelWindow.decide(hasTargetThread: false, shouldOffer: true) == .offer)
    }

    actor Recorder {
        var ticks: [Int] = []
        var sleeps: [TimeInterval] = []
        func tick(_ value: Int) { ticks.append(value) }
        func slept(_ value: TimeInterval) { sleeps.append(value) }
    }

    @Test func countdownTicksFiveToOneOneSecondEach() async throws {
        let recorder = Recorder()
        try await PreLaunchCancelWindow.run(sleep: { await recorder.slept($0) }, onTick: { await recorder.tick($0) })
        #expect(await recorder.ticks == [5, 4, 3, 2, 1])
        #expect(await recorder.sleeps == [1, 1, 1, 1, 1])
    }

    @Test func cancellingStopsTheCountdown() async {
        let recorder = Recorder()
        let task = Task {
            try await PreLaunchCancelWindow.run(sleep: { _ in
                await recorder.slept(1)
                withUnsafeCurrentTask { $0?.cancel() }
            }, onTick: { await recorder.tick($0) })
        }
        let result = await task.result
        #expect(throws: CancellationError.self) { try result.get() }
        #expect(await recorder.ticks == [5])
    }
}

@Suite("Plan motion data")
struct PlanMotionTests {
    @Test func constants() {
        #expect(PlanMotion.rowStagger == 0.09)
        #expect(PlanMotion.toAnswerSpring == .init(response: 0.42, dampingFraction: 0.82))
        #expect(PlanMotion.toGoneSpring == .init(response: 0.42, dampingFraction: 0.86))
        #expect(PlanMotion.cascadeSpring == .init(response: 0.3, dampingFraction: 0.62))
        #expect(PlanMotion.answerHold == 1.35 && PlanMotion.goneHold == 0.12)
        #expect(PlanMotion.strikeEaseOut == 0.26 && PlanMotion.strikeDelay == 0.08)
    }

    @Test func foldTimeline() {
        let steps = PlanMotion.foldTimeline(remainingRows: 2)
        #expect(steps.map(\.phase) == [.ticking, .answer, .gone])
        #expect(abs(steps[1].at - (2 * 0.09 + 0.7)) < 1e-9)
        #expect(abs(steps[2].at - (2 * 0.09 + 0.7 + 1.35)) < 1e-9)
        #expect(abs(PlanMotion.foldDuration(remainingRows: 2) - (2 * 0.09 + 0.7 + 1.35 + 0.12)) < 1e-9)
        #expect(PlanMotion.tickingHold(remainingRows: -1) == 0.7)
    }

    @Test func cascade() {
        #expect(PlanMotion.cascadeTimes(rows: 3).count == 3)
        #expect(abs(PlanMotion.cascadeTimes(rows: 3)[2] - 0.18) < 1e-9)
    }
}

@Suite("Activity labels and tapback")
struct ActivityTests {
    @Test func labels() {
        #expect(AgentActivityLabel.tool("read_file") == "Using: read file")
        #expect(AgentActivityLabel.webPage("https://a") == "Reading: https://a")
        #expect(AgentActivityLabel.findInPage("x") == "Finding: x")
        #expect(AgentActivityLabel.webSearch("cats") == "Search: cats")
        #expect(AgentActivityLabel.webSearch(nil) == "Search: the web")
        #expect(AgentActivityLabel.fileChange(["a", "b"]) == "Editing: a, b")
    }

    @Test func shellWrapperStripped() {
        #expect(AgentActivityLabel.shellCommand("/bin/zsh -lc 'ls -la'") == "ls -la")
        #expect(AgentActivityLabel.shellCommand("/bin/zsh -lc \"ls\"") == "ls")
        #expect(AgentActivityLabel.shellCommand("ls") == "ls")
    }

    @Test(arguments: [
        ("Reconnecting... 2/5", "Reconnecting 2/5"),
        ("retry attempt 3 of 7", "Reconnecting 3/7"),
        ("stream error (4/9)", "Reconnecting 4/9"),
        ("network went away", "Reconnecting..."),
    ])
    func reconnect(detail: String, label: String) {
        #expect(AgentActivityLabel.reconnectNotice(detail) == label)
    }

    @Test func tapbackEligibility() {
        #expect(SteerTapback.isEligible("Use the blue one"))
        #expect(!SteerTapback.isEligible("Which one?"))
        #expect(!SteerTapback.isEligible("どれ？"))
        for word in ["stop", "Stop, please", "cancel it", "never mind", "nevermind.", "wait", "hold on a sec", "pause", "abort", "forget it"] {
            #expect(!SteerTapback.isEligible(word), "\(word)")
        }
        #expect(SteerTapback.isEligible("stopwatch the run"))
        #expect(SteerTapback.isEligible("Please wait"))
    }

    @Test func tapbackChanceAndDelay() {
        #expect(SteerTapback.shouldTapback("ok go", roll: 0.59))
        #expect(!SteerTapback.shouldTapback("ok go", roll: 0.6))
        #expect(SteerTapback.delay(unit: 0) == 1)
        #expect(SteerTapback.delay(unit: 1) == 3)
    }
}

@Suite("Pending requests")
struct PendingRequestTests {
    @Test func roundTripAndKey() throws {
        let files = InMemoryJobFileAccess()
        let documents = JobDocumentStore(directory: "/d", files: files)
        let store = PendingRequestStore(documents: documents)
        #expect(store.load().isEmpty)
        let request = HelpiiPendingAgentRequest(threadID: "t", kind: .computerUse, requestText: "Click", jobID: "j", prompt: "P", askedAt: referenceDate)
        try store.save([request])
        #expect(store.load() == [request])
        #expect(files.fileExists(atPath: "/d/helpii.agent.pendingRequests.v1.json"))
    }
}

@Suite("Root resolver step 5")
struct RootResolverTests {
    @Test func defaultRootIsUnderAppSupport() {
        let files = InMemoryJobFileAccess()
        let resolver = JobRootResolver(paths: JobPaths(support: "/s"), files: files, now: { referenceDate })
        #expect(resolver.root() == "/s/projects")
        #expect(files.isDirectory(atPath: "/s/projects"))
    }

    @Test func applicationSupportPathIsTheAppsOwnFolder() {
        let paths = JobPaths.applicationSupport()
        #expect(paths.support.hasSuffix("/HeyHelpii"))
    }

    @Test func configuredPathUsedOnlyWhenValidAndCachedFiveSeconds() throws {
        let files = InMemoryJobFileAccess()
        try files.createDirectory(atPath: "/custom")
        let clock = TestClock()
        final class Box: @unchecked Sendable { var path: String? = "/custom" }
        let box = Box()
        let resolver = JobRootResolver(paths: JobPaths(support: "/s"), files: files, configuredPath: { box.path }, now: { clock.now })
        #expect(resolver.root() == "/custom")
        box.path = "/missing"
        clock.advance(4.9)
        #expect(resolver.root() == "/custom")
        clock.advance(0.1)
        #expect(resolver.root() == "/s/projects")
    }
}

@Suite("Document store")
struct DocumentStoreTests {
    @Test func keyBecomesFileAndNilRemoves() throws {
        let files = InMemoryJobFileAccess()
        let documents = JobDocumentStore(directory: "/d", files: files)
        try documents.set(Data("x".utf8), forKey: "helpii.jobs.v1")
        #expect(files.readText(atPath: "/d/helpii.jobs.v1.json") == "x")
        try documents.set(nil, forKey: "helpii.jobs.v1")
        #expect(documents.data(forKey: "helpii.jobs.v1") == nil)
        try documents.setBool(true, forKey: "flag")
        #expect(documents.bool(forKey: "flag"))
        #expect(!documents.bool(forKey: "other"))
    }

    @Test func localFileAccessWritesAndLists() throws {
        let local = LocalJobFileAccess()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("jobskit-test-\(UUID().uuidString)").path
        defer { try? local.removeItem(atPath: directory) }
        try local.writeText("hello", toPath: directory + "/a/b.txt")
        #expect(local.readText(atPath: directory + "/a/b.txt") == "hello")
        #expect(local.isDirectory(atPath: directory + "/a"))
        #expect(try local.contentsOfDirectory(atPath: directory + "/a") == ["b.txt"])
        #expect(local.modificationDate(atPath: directory + "/a/b.txt") != nil)
    }
}

@Suite struct JobNamingTests {
    @Test func picksUnnamedLiveJobsNewestFirstUpToTheLimit() {
        var named = sampleJob(id: "a", createdAt: referenceDate.addingTimeInterval(30))
        named.nickname = "Tax Hunter"
        var blank = sampleJob(id: "b", createdAt: referenceDate.addingTimeInterval(20))
        blank.nickname = "  "
        var archived = sampleJob(id: "c", createdAt: referenceDate.addingTimeInterval(40))
        archived.isArchived = true
        let older = sampleJob(id: "d", createdAt: referenceDate)
        let busy = sampleJob(id: "e", createdAt: referenceDate.addingTimeInterval(50))
        let jobs = [named, blank, archived, older, busy]
        #expect(JobNaming.candidates(jobs, naming: ["e"], limit: nil).map(\.id) == ["b", "d"])
        #expect(JobNaming.candidates(jobs, naming: [], limit: 1).map(\.id) == ["e"])
        #expect(JobNaming.namesInUse(jobs, except: "b") == ["Tax Hunter"])
        #expect(JobNaming.sidebarLimit == 12)
        #expect(JobNaming.allNamedAfterUpdateKey == "helpii.jobNames.allNamedAfterUpdate.v1")
    }
}

/// `sitesReadThisTurn`: a `Reading:` line's site.
@Suite struct SitesReadTests {
    @Test func aReadingLineNamesItsSite() {
        #expect(AgentActivityLabel.siteRead(tool: "fetch_url", argument: "https://www.Example.com/a?b=1") == "www.example.com")
        #expect(AgentActivityLabel.siteRead(tool: "web_fetch", argument: "http://docs.swift.org") == "docs.swift.org")
        #expect(AgentActivityLabel.siteRead(tool: "read", argument: "report.pdf") == nil)
        #expect(AgentActivityLabel.siteRead(tool: "fetch_url", argument: "file:///etc/hosts") == nil)
        #expect(AgentActivityLabel.siteRead(tool: "web_search", argument: "swift") == nil)
    }
}
