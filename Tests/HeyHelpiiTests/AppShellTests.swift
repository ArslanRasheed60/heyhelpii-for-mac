import AppKit
import HelpiiModel
import SkillsKit
import CompanionApp
import SurfacesApp
import WorkApp
import EdgeDeckKit
import Foundation
import JobsKit
import OnboardingKit
import AppCore
import PortraitsKit
import ProactiveKit
import SettingsKit
import ShortcutsKit
import SwiftUI
import SystemContext
import Testing
import VoiceKit

@testable import CompanionApp
@testable import SurfacesApp
@testable import WorkApp
@testable import HeyHelpii

actor AskedLog {
    private(set) var items: [String] = []
    func add(_ item: String) { items.append(item) }
}

/// The three features on one environment over fake machines, connected by the real shell. Nothing here launches: no
/// window, tap, sound, Keychain or network.
@MainActor final class ShellRig {
    let root: URL
    let suite: String
    let defaults: UserDefaults
    let environment: AppContext
    let transport: FakeTransport
    let companionRig: CompanionRig
    let surfaces: Harness
    let workRig: WorkHarness
    let shell: AppShell

    init(replies: [[String]], key: String? = "sk-test", secrets: InMemoryKeyRingSecretStore? = nil) {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("shell-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        suite = TestSuites.take()
        defaults = UserDefaults(suiteName: suite)!
        environment = AppContext(
            paths: AppPaths(support: root), defaults: defaults, assets: BundledAssets(roots: []),
            keys: fakeKeys(secrets == nil ? key : nil, defaults: defaults, secrets: secrets ?? InMemoryKeyRingSecretStore()), capture: CaptureRegistry(policy: WindowCapturePolicy(allWindows: { [] })))
        transport = FakeTransport(replies: replies)
        companionRig = CompanionRig(replies: [], sharedEnvironment: environment)
        surfaces = Harness(sharedEnvironment: environment)
        workRig = WorkHarness(sharedEnvironment: environment)
        let access = ModelAccess(transport: transport, keys: environment.keys, defaults: defaults)
        shell = AppShell(environment: environment, access: access, companion: companionRig.composition, surfaces: surfaces.surfaces, work: workRig.work, greeting: nil)
    }

    func cleanUp() {
        companionRig.cleanUp()
        surfaces.cleanUp()
        workRig.cleanUp()
        TestSuites.giveBack(suite)
        try? FileManager.default.removeItem(at: root)
    }

    func toolbox(workspace: URL, approvals: @escaping @Sendable (ApprovalRequest) async -> ApprovalDecision = { _ in .decline }) -> JobToolbox {
        JobToolbox(workspace: workspace, confinement: environment.confinement(workspace: workspace), readConfinement: environment.confinement(workspace: workspace), threadKey: "thread", turnID: "turn", approvals: approvals)
    }

    func folder() throws -> URL {
        let url = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url.resolvingSymlinksInPath()
    }
}

@MainActor @Suite(.serialized) struct AppShellTests {
    @Test func aMutedReplyShowsAllThreeTextsInTheNotch() {
        let rig = ShellRig(replies: [])
        defer { rig.cleanUp() }
        for (kind, title, action) in [
            (VoiceKit.OutputSilenceKind.muted, VoiceCopy.silentMutedTitle, VoiceCopy.silentMutedAction),
            (.zeroVolume, VoiceCopy.silentZeroTitle, VoiceCopy.silentZeroAction),
        ] {
            rig.shell.companion.shellHooks.silentNoticeChanged?(SilentSpeakerNotice.make(kind: kind, replyText: "The answer."))
            let inputs = rig.shell.surfaces.notch.ownInputs
            #expect(inputs.mutedVoiceReplyNoticeTitle == title)
            #expect(inputs.mutedVoiceReplyNoticeSubtitle == "Answer copied. Press ⌘V to paste")
            #expect(inputs.mutedVoiceReplyNoticeActionTitle == action)
            #expect(rig.shell.surfaces.notch.notices.mutedReplyRemainingSeconds == 10)
        }
        rig.shell.companion.shellHooks.silentNoticeChanged?(nil)
        #expect(rig.shell.surfaces.notch.ownInputs.mutedVoiceReplyNoticeTitle == nil)
    }

    @Test func buildingConnectsEverySeamAndOpensNothing() {
        let rig = ShellRig(replies: [])
        defer { rig.cleanUp() }
        let features = rig.environment.features
        #expect(features.work === rig.shell.work)
        #expect(features.companion === rig.shell.companion)
        #expect(features.surfaces === rig.shell.surfaces)
        #expect(rig.shell.work.late.turns === rig.shell.jobRunner)
        #expect(rig.shell.work.late.shortcuts != nil)
        #expect(rig.shell.work.late.catalogs != nil)
        #expect(rig.shell.work.late.lessonCanvases != nil)
        #expect(rig.shell.work.late.voice != nil)
        #expect(rig.shell.companion.surfaceEffects != nil)
        #expect(rig.shell.companion.penSource != nil)
        #expect(rig.shell.companion.compatibilityHost.surfaceHost != nil)
        #expect(rig.shell.surfaces.content != nil)
        #expect(rig.shell.surfaces.onboarding.backend != nil)
        #expect(rig.companionRig.mic.starts == 0)
        #expect(rig.companionRig.capture.captures == 0)
        #expect(rig.transport.bodies.isEmpty)
    }

    /// An artifact in a chat, and a job's auto-open off the window, reach the notch's document tab.
    @Test func artifactsAndAutoOpenReachTheNotchDocumentTab() throws {
        let rig = ShellRig(replies: [])
        defer { rig.cleanUp() }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("doc-\(UUID().uuidString).md")
        try Data("x".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let standardized = file.standardizedFileURL.path
        let notch = rig.shell.surfaces.notch

        #expect(rig.shell.work.home.openDocumentInNotch?("/no/such/file.md", nil) == false)
        #expect(notch.shell.presenter.tabs.documentPath == nil)
        rig.shell.work.home.isWindowInUse = { false }
        rig.shell.work.home.autoOpenDocument(path: file.path, threadID: "t", key: "job:1")
        #expect(notch.shell.presenter.tabs.documentPath == standardized)
        #expect(notch.shell.presenter.tabs.selected == .document)
        notch.mutatePresenter { $0.closeDocument(now: $1) }
        #expect(notch.shell.presenter.tabs.selected != .document)

        notch.chatServices.openDocument(path: file.path, threadID: nil)
        #expect(notch.shell.presenter.tabs.selected == .document)
        #expect(notch.shell.presenter.tabs.documentPath == standardized)
        notch.mutatePresenter { $0.closeDocument(now: $1) }
    }

    // MARK: Jobs, through the real runner

    @Test func aJobRunsItsToolsThroughTheRunnerAndFinishes() async throws {
        let rig = ShellRig(replies: [
            FakeTransport.tool(id: "t1", name: "write", input: #"{"path":"output/note.txt","content":"hello"}"#),
            FakeTransport.text("All written."),
        ])
        defer { rig.cleanUp() }
        rig.shell.work.late.turns = rig.shell.jobRunner
        let id = try #require(await rig.shell.work.startJob(JobStartRequest(title: "Write", prompt: "write a note")))
        let job = try #require(await rig.workRig.finishedJob(id))
        #expect(job.outcome == .done)
        #expect(rig.transport.bodies.count == 2)
        let body = rig.transport.bodies[0]
        let tools = (body["tools"]?.arrayValue ?? []).compactMap { $0["name"]?.stringValue }
        #expect(tools.contains("bash"))
        #expect(tools.contains("write"))
        #expect(body["model"]?.stringValue == "claude-opus-5-5")
        #expect(rig.transport.bodies[1].compactString.contains("tool_result"))
        // The file stayed in the job's folder and the model's thread was saved next to Work's display messages.
        let folder = URL(fileURLWithPath: job.folderPath)
        #expect(FileManager.default.fileExists(atPath: folder.appendingPathComponent("output/note.txt").path))
        let thread = try #require(job.threadID)
        let loaded = try rig.environment.conversations.load(threadKey: thread)
        let record = try #require(loaded)
        #expect(record.thread != ConversationThread())
        #expect(record.messages.map(\.role).contains(.assistant))
    }

    @Test func theHomeGreetingCountsRunningJobs() async throws {
        let rig = ShellRig(replies: [])
        defer { rig.cleanUp() }
        let peek = rig.shell.surfaces.notch.peek
        #expect(peek.homeWorkingCount == 0)
        rig.workRig.runner.script = [.hangUntilCancelled]
        let first = rig.shell.work.jobs.startJob(JobStartRequest(title: "One", prompt: "go")).id
        let second = rig.shell.work.jobs.startJob(JobStartRequest(title: "Two", prompt: "go")).id
        #expect(await rig.workRig.wait { peek.homeWorkingCount == 2 })
        #expect(peek.homeNeedsYouCount == 0)
        rig.shell.work.jobs.stop(jobID: first)
        rig.shell.work.jobs.stop(jobID: second)
        _ = await rig.workRig.finishedJob(first)
        _ = await rig.workRig.finishedJob(second)
        #expect(await rig.workRig.wait { peek.homeWorkingCount == 0 })
    }

    @Test func noKeyFailsTheJobWithCopyAndSendsNothing() async throws {
        let rig = ShellRig(replies: [], key: nil)
        defer { rig.cleanUp() }
        let id = try #require(await rig.shell.work.startJob(JobStartRequest(title: "Write", prompt: "x")))
        let job = try #require(await rig.workRig.finishedJob(id))
        #expect(job.outcome == .failed)
        #expect(rig.transport.bodies.isEmpty)
    }

    @Test func aCancelledTurnEndsAsCancelled() async throws {
        let rig = ShellRig(replies: [FakeTransport.text("Never read.")])
        defer { rig.cleanUp() }
        let workspace = try rig.folder()
        let record = ConversationRecord(title: "t")
        try rig.environment.conversations.save(record)
        let request = JobTurnRequest(
            jobID: nil, helpiiSlug: nil, threadKey: record.threadKey, turnID: "turn", title: "t", prompt: "p", systemAdditions: [], workspace: workspace, attachments: [])
        let runner = rig.shell.jobRunner
        let task = Task { await runner.runTurn(request) { _ in } }
        task.cancel()
        #expect(await task.value == .cancelled)
    }

    @Test func steeringOnlyWorksWhileATurnRuns() {
        let rig = ShellRig(replies: [])
        defer { rig.cleanUp() }
        #expect(rig.shell.jobRunner.steer(threadKey: "none", text: "x") == false)
    }

    @Test func planAndProgressBecomeJobEvents() async throws {
        let rig = ShellRig(replies: [
            FakeTransport.tool(id: "a", name: "update_plan", input: #"{"plan":[{"step":"Read","status":"in_progress"}]}"#),
            FakeTransport.tool(id: "b", name: "progress", input: #"{"note":"Halfway"}"#),
            FakeTransport.text("Done."),
        ])
        defer { rig.cleanUp() }
        let workspace = try rig.folder()
        let record = ConversationRecord(title: "t")
        try rig.environment.conversations.save(record)
        var seen: [JobTurnEvent] = []
        let request = JobTurnRequest(
            jobID: nil, helpiiSlug: nil, threadKey: record.threadKey, turnID: "turn", title: "t", prompt: "p", systemAdditions: ["Standing."], workspace: workspace, attachments: [])
        let outcome = await rig.shell.jobRunner.runTurn(request) { seen.append($0) }
        guard case .finished(let text, let usage) = outcome else {
            Issue.record("Expected a finished turn: \(outcome)")
            return
        }
        #expect(text == "Done.")
        #expect(usage != nil)
        #expect(seen.contains(.plan([JobPlanStep(text: "Read", status: .inProgress)])))
        #expect(seen.contains(.commentary("Halfway")))
        #expect(rig.transport.bodies[0]["system"]?.compactString.contains("Standing.") == true)
    }

    // MARK: Files and commands

    @Test func fileToolsStayInTheWorkspace() async throws {
        let rig = ShellRig(replies: [])
        defer { rig.cleanUp() }
        let workspace = try rig.folder()
        let outside = try rig.folder()
        try Data("secret".utf8).write(to: outside.appendingPathComponent("secret.txt"))
        try FileManager.default.createSymbolicLink(at: workspace.appendingPathComponent("link"), withDestinationURL: outside)
        let tools = rig.toolbox(workspace: workspace)

        for path in ["../\(outside.lastPathComponent)/secret.txt", "link/secret.txt", outside.appendingPathComponent("secret.txt").path] {
            let read = await tools.run(StreamedToolCall(id: "r", name: "read", input: ["path": .string(path)]))
            #expect(read.isError, "read \(path)")
            let write = await tools.run(StreamedToolCall(id: "w", name: "write", input: ["path": .string(path), "content": "x"]))
            #expect(write.isError, "write \(path)")
        }
        #expect(String(decoding: try Data(contentsOf: outside.appendingPathComponent("secret.txt")), as: UTF8.self) == "secret")
    }

    @Test func readWriteEditRoundTrip() async throws {
        let rig = ShellRig(replies: [])
        defer { rig.cleanUp() }
        let tools = rig.toolbox(workspace: try rig.folder())
        #expect(await tools.run(StreamedToolCall(id: "1", name: "write", input: ["path": "a/b.txt", "content": "one\ntwo\nthree"])).isError == false)
        #expect(await tools.run(StreamedToolCall(id: "2", name: "edit", input: ["path": "a/b.txt", "edits": [["oldText": "two", "newText": "2"]]])).isError == false)
        let all = await tools.run(StreamedToolCall(id: "3", name: "read", input: ["path": "a/b.txt", "offset": .null, "limit": .null]))
        #expect(all.content == .string("one\n2\nthree"))
        let part = await tools.run(StreamedToolCall(id: "4", name: "read", input: ["path": "a/b.txt", "offset": 2, "limit": 1]))
        #expect(part.content.stringValue?.hasPrefix("2") == true)
        #expect(part.content.stringValue?.contains("Cut") == true)
        #expect(await tools.run(StreamedToolCall(id: "5", name: "edit", input: ["path": "a/b.txt", "edits": [["oldText": "absent", "newText": "x"]]])).isError)
    }

    @Test func savingAKeyConnectsInTheSameSessionAndRemovingItDisconnects() async throws {
        let secrets = InMemoryKeyRingSecretStore()
        let rig = ShellRig(replies: [], secrets: secrets)
        defer { rig.cleanUp() }
        let onboarding = rig.surfaces.surfaces.onboarding
        let account = rig.workRig.work.settings.account
        let intro = onboarding.makeIntroModel()
        #expect(!onboarding.isConnected)

        #expect(!account.saveAPIKey("  \n"))
        #expect(!onboarding.isConnected)

        #expect(account.saveAPIKey("  sk-pasted\n"))
        #expect(try secrets.read(service: KeyRingProvider.anthropic.keychainService, account: APIKeyRing.account) == "sk-pasted")
        #expect(onboarding.isConnected)
        #expect(intro.isConnected)
        #expect(onboarding.flags.notchBlock(pending: nil) != .signedOut)

        account.removeAPIKey()
        #expect(!onboarding.isConnected)
        #expect(!intro.isConnected)
        #expect(onboarding.flags.notchBlock(pending: nil) == .signedOut)
    }

    @Test func aSavedKeyConnectsWhenSettingsReadsIt() async throws {
        let rig = ShellRig(replies: [], key: "sk-old")
        defer { rig.cleanUp() }
        let onboarding = rig.surfaces.surfaces.onboarding
        #expect(!onboarding.isConnected)
        #expect(rig.workRig.work.settings.account.isProviderReady)
        for _ in 0..<200 where !onboarding.isConnected { try await Task.sleep(nanoseconds: 2_000_000) }
        #expect(onboarding.isConnected)
    }

    @Test func buildingAndPreparingNeverReadTheKey() async {
        let secrets = InMemoryKeyRingSecretStore()
        let rig = ShellRig(replies: [], secrets: secrets)
        defer { rig.cleanUp() }
        await rig.shell.prepare()
        #expect(secrets.reads == 0)
    }

    @Test func streamEventsKeepTheirOrder() {
        var seen: [String] = []
        let mapper = StreamMapper { event in
            if case .textDelta(let text) = event { seen.append(text) }
        }
        for index in 0..<200 { mapper.handle(.textDelta("\(index)")) }
        #expect(seen == (0..<200).map(String.init))
    }

    @Test func quittingWaitsForStopButNotForever() async {
        var stopped = false
        var replies = 0
        ApplicationDelegate.stopThenReply(stop: { stopped = true }, limit: 5) { replies += 1 }
        for _ in 0..<200 where replies == 0 { try? await Task.sleep(nanoseconds: 2_000_000) }
        #expect(stopped && replies == 1)

        replies = 0
        ApplicationDelegate.stopThenReply(stop: { try? await Task.sleep(nanoseconds: 60_000_000_000) }, limit: 0.01) { replies += 1 }
        for _ in 0..<200 where replies == 0 { try? await Task.sleep(nanoseconds: 2_000_000) }
        #expect(replies == 1)
    }

    @Test func aDeliveredJobIsOnlyTheOneWithACardNotTucked() {
        let rig = ShellRig(replies: [])
        defer { rig.cleanUp() }
        let model = rig.surfaces.surfaces.edge.engine.model
        let hook = rig.shell.companion.shellHooks.isJobVisiblyDelivered
        model.items = [DeckItem(subject: .job(id: "J", isOffered: false), title: "J", state: .writing, isPinned: false)]
        #expect(hook?("J") == true)
        #expect(hook?("other") == false)
        model.isTabTucked = true
        #expect(hook?("J") == false)
    }

    @Test func aRefusedPressReachesTheOnboardingDrive() {
        let rig = ShellRig(replies: [])
        defer { rig.cleanUp() }
        rig.defaults.set(true, forKey: OnboardingCoordinator.providerConnectedKey)
        rig.defaults.set(true, forKey: OnboardingDefaultsKey.onboardingCompleted)
        rig.defaults.set(true, forKey: OnboardingDefaultsKey.permissionIntroAcknowledged)
        rig.defaults.set(true, forKey: OnboardingDefaultsKey.introDismissed)
        rig.defaults.set(1.0, forKey: OnboardingDefaultsKey.tutorialCompletedAt)
        rig.surfaces.startCursorAndNotch()
        rig.surfaces.permissions.granted.remove(.screenRecording)
        rig.shell.companion.surfaceEffects?.perform(VoicePressEffect.driveScreenRecordingPermissionFlow)
        #expect(rig.surfaces.surfaces.notch.shell.presenter.hoveredOverNotch)
    }

    @Test func aLocalAddressAsksAndAPublicOneDoesNot() async throws {
        #expect(JobToolbox.isLocalHost("localhost"))
        #expect(JobToolbox.isLocalHost("127.0.0.1"))
        #expect(JobToolbox.isLocalHost("192.168.1.4"))
        #expect(JobToolbox.isLocalHost("[::1]"))
        #expect(JobToolbox.isLocalHost("printer.local"))
        #expect(!JobToolbox.isLocalHost("example.com"))
        #expect(!JobToolbox.isLocalHost("fd.example.com"))
        #expect(!JobToolbox.isLocalHost("8.8.8.8"))
        let rig = ShellRig(replies: [])
        defer { rig.cleanUp() }
        let workspace = try rig.folder()
        let asked = AskedLog()
        let tools = rig.toolbox(workspace: workspace, approvals: { await asked.add($0.payload); return .decline })
        let result = await tools.run(StreamedToolCall(id: "f", name: "fetch_url", input: ["url": .string("http://127.0.0.1:1/secret")]))
        #expect(result.content.compactString.contains("declined"))
        #expect(await asked.items == ["http://127.0.0.1:1/secret"])
    }

    @Test func aCommandInItsFolderRunsWithoutAsking() async throws {
        let rig = ShellRig(replies: [])
        defer { rig.cleanUp() }
        let workspace = try rig.folder()
        let approvals = rig.environment.approvals
        let tools = rig.toolbox(workspace: workspace, approvals: { await approvals.request($0) })
        let result = await tools.run(StreamedToolCall(id: "c", name: "bash", input: ["command": .string("mkdir -p tmp && touch tmp/ran && echo hi"), "timeout": .null]))
        #expect(result.content.stringValue == "hi\n" && !result.isError)
        #expect(FileManager.default.fileExists(atPath: workspace.appendingPathComponent("tmp/ran").path))
        #expect(approvals.pending.isEmpty)
    }

    /// Carried over from the old suite's `testShellCommandActuallyExecutesAndCancellationStopsGroup`.
    @Test func cancellingStopsTheCommandAndItsChildren() async throws {
        let rig = ShellRig(replies: [])
        defer { rig.cleanUp() }
        let workspace = try rig.folder()
        let marker = workspace.appendingPathComponent("late")
        let running = Task { try await ShellCommand.run("(sleep 1; touch late) & sleep 30", workingDirectory: workspace, timeout: 60) }
        try await Task.sleep(nanoseconds: 200_000_000)
        running.cancel()
        await #expect(throws: CancellationError.self) { try await running.value }
        try await Task.sleep(nanoseconds: 1_300_000_000)
        #expect(!FileManager.default.fileExists(atPath: marker.path))
    }

    @Test func commandsThatRunPastTheirTimeOutAreStopped() async throws {
        let rig = ShellRig(replies: [])
        defer { rig.cleanUp() }
        let workspace = try rig.folder()
        let run = try await ShellCommand.run("echo started; sleep 30", workingDirectory: workspace, timeout: 0.2)
        #expect(run.output == "started\n" && run.ending == .timedOut(seconds: 0.2))
    }

    @Test func bashRunsWithoutAnApprovalCard() async throws {
        let rig = ShellRig(replies: [])
        defer { rig.cleanUp() }
        let workspace = try rig.folder()
        var tools = rig.toolbox(workspace: workspace)
        let kept = workspace.deletingLastPathComponent().appendingPathComponent("kept-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: kept) }
        tools.commandOutputFolder = kept
        let shell = await tools.run(StreamedToolCall(id: "a", name: "bash", input: ["command": "echo $BASH_VERSION | cut -c1; echo \"[$OPENAI_API_KEY]\" \"$GIT_CEILING_DIRECTORIES\"", "timeout": .null]))
        let lines = (shell.content.stringValue ?? "").split(separator: "\n").map(String.init)
        #expect(lines.first?.isEmpty == false && lines.last == "[] \(workspace.deletingLastPathComponent().path)")
        let failed = await tools.run(StreamedToolCall(id: "b", name: "bash", input: ["command": "exit 3", "timeout": .null]))
        #expect(failed.isError && failed.content.stringValue == "(no output)\nCommand exited with code 3")
        let long = await tools.run(StreamedToolCall(id: "c", name: "bash", input: ["command": "seq 1 2500", "timeout": 30]))
        let text = try #require(long.content.stringValue)
        #expect(text.hasPrefix("501\n") && text.contains("2500\n[Showing lines 501-2500 of 2500. Full output: \(kept.path)/pi-bash-"))
        let path = try #require(text.components(separatedBy: "Full output: ").last?.dropLast())
        #expect(try String(contentsOfFile: String(path), encoding: .utf8).hasPrefix("1\n2\n"))
        #expect(!long.isError)
    }

    @Test func fetchReadsPlainTextAndOnlyWebAddresses() async throws {
        let rig = ShellRig(replies: [])
        defer { rig.cleanUp() }
        var tools = rig.toolbox(workspace: try rig.folder())
        tools.fetch = { request in
            let html = "<html><head><style>x{}</style><script>evil()</script></head><body><p>Hello &amp; welcome</p></body></html>"
            return (Data(html.utf8), HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        let page = await tools.run(StreamedToolCall(id: "f", name: "fetch_url", input: ["url": "https://example.com"]))
        #expect(page.content.stringValue == "Hello & welcome")
        #expect(await tools.run(StreamedToolCall(id: "f", name: "fetch_url", input: ["url": "file:///etc/passwd"])).isError)
    }

    // MARK: Attachments, moved from the old office attachment tests

    @Test func officeAttachmentsReachTheModelAsTextAndABadOneDoesNotBlock() async throws {
        let rig = ShellRig(replies: [])
        defer { rig.cleanUp() }
        let folder = try rig.folder()
        let source = folder.appendingPathComponent("src/word", isDirectory: true)
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        try Data("<?xml version='1.0' encoding='UTF-8'?><w:document xmlns:w='urn:w'><w:body><w:p><w:r><w:t>Actual Office content 世界</w:t></w:r></w:p></w:body></w:document>".utf8)
            .write(to: source.appendingPathComponent("document.xml"))
        let good = folder.appendingPathComponent("good.docx")
        let zip = Process()
        zip.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        zip.currentDirectoryURL = folder.appendingPathComponent("src")
        zip.arguments = ["-q", "-r", good.path, "word"]
        try zip.run()
        zip.waitUntilExit()
        let broken = folder.appendingPathComponent("bad.docx")
        try Data("not a zip".utf8).write(to: broken)

        let blocks = await ShellJobTurnRunner.attachmentBlocks([good, broken]).map(\.compactString)
        #expect(blocks[0].contains("Actual Office content"))
        #expect(blocks[1].contains("Attachment unavailable"))
        #expect(blocks[1].contains("Its contents were not read"))
    }

    // MARK: Other lanes

    @Test func theStarterPlanUsesTheUsersOwnKeyAndAddsHelpiis() async throws {
        let plan = #"{"helpiis":[{"key":"pdf","name":"PDF Pal","role":"Reads PDFs"}],"suggested_agents":[]}"#
        let rig = ShellRig(replies: [FakeTransport.text(plan)])
        defer { rig.cleanUp() }
        let backend = try #require(rig.shell.surfaces.onboarding.backend)
        let request = backend.starterPlanRequest(transcript: [OnboardingInterviewTranscriptLine(role: .user, text: "I read PDFs")])
        let response = try await backend.buildStarterPlan(request)
        #expect(backend.applyStarterPlan(response) == ["pdf-pal"])
        #expect(rig.shell.work.jobs.roster.identities.contains { $0.name == "PDF Pal" })
        #expect(rig.transport.bodies.first?.compactString.contains("I read PDFs") == true)
    }

    // MARK: Cross-feature paths

    @Test func aVoiceToolReachesWorkThroughTheInterface() async {
        let rig = ShellRig(replies: [])
        defer { rig.cleanUp() }
        let result = await rig.shell.work.execute(StreamedToolCall(id: "f", name: "find_jobs", input: ["query": .null, "limit": .null]), threadKey: nil)
        #expect(result != nil)
    }

    @Test func theTextShortcutOpensAndClosesTheComposer() {
        let rig = ShellRig(replies: [])
        defer { rig.cleanUp() }
        let effects = rig.shell.companion.surfaceEffects
        effects?.textTriggerPressed()
        #expect(rig.shell.surfaces.notch.shell.presenter.isTextInputActive)
        #expect(effects?.escapeSurfaces().isNotchTextInputShowing == true)
        effects?.perform(EscapeEffect.closeNotchTextInput)
        #expect(!rig.shell.surfaces.notch.shell.presenter.isTextInputActive)
    }

    @Test func aDriveOfferReachesTheNotchInputs() async {
        let rig = ShellRig(replies: [])
        defer { rig.cleanUp() }
        #expect(rig.shell.surfaces.notch.ownInputs.driveConsentID == nil)
        _ = await rig.companionRig.composition.execute(
            StreamedToolCall(id: "o", name: "offer_screen_takeover", input: ["goal": "open settings", "say": "Want me to?"]), threadKey: "t", turnID: "u")
        #expect(rig.shell.surfaces.notch.ownInputs.driveConsentID != nil)
        #expect(rig.shell.surfaces.content?.driveSurface(isConsent: false, hardwareNotchTopInset: 0) != nil)
        #expect(rig.shell.surfaces.content?.driveSurface(isConsent: true, hardwareNotchTopInset: 0) != nil)
    }

    @Test func settingsCatalogsAreRealAndShortcutRowsExist() {
        let rig = ShellRig(replies: [])
        defer { rig.cleanUp() }
        let catalogs = rig.shell.work.late.catalogs
        #expect(catalogs?.voiceLanguages.isEmpty == false)
        #expect(catalogs?.voiceLanguages.first { $0.code == "fr" }?.subtitle == "Français")
        #expect(catalogs?.voiceLanguages.first { $0.code == "en" }?.subtitle == "")
        if let section = catalogs?.voiceSections.first {
            #expect(section.title == "VOICES")
            #expect(section.caption == "Natural in many languages")
        }
        #expect(catalogs?.dictationLanguages.isEmpty == false)
        #expect(catalogs?.models.isEmpty == true)  // Nothing invented before the key's models are discovered.
        for slot in ShortcutPageSlot.allCases { _ = rig.shell.work.late.shortcuts?.row(for: slot) }
        #expect(rig.shell.work.late.shortcuts?.talkKeyLabel?.isEmpty == false)
    }

    @Test func theMainMenuCarriesEditCommands() {
        let menu = ApplicationDelegate.makeMainMenu()
        #expect(menu.items.count == 3)  // App, Edit and now Help.
        #expect(menu.items[1].submenu?.items.contains { $0.keyEquivalent == "v" } == true)
    }

    @Test func bundleScriptAndPlistMatchWhereTheCodeLooks() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let script = String(decoding: try Data(contentsOf: root.appendingPathComponent("scripts/build-app.sh")), as: UTF8.self)
        // Fonts are bundled. Sound files are copied when there are any; the app is silent without them.
        #expect(script.contains("*.ttf"))
        #expect(script.contains("*.wav"))
        let plist = String(decoding: try Data(contentsOf: root.appendingPathComponent("Resources/Info.plist")), as: UTF8.self)
        #expect(plist.contains("<string>heyhelpii</string>"))
        let reference = root.appendingPathComponent("Resources/Fonts")
        for name in BundledAssets.drawingFontNames {
            #expect(FileManager.default.fileExists(atPath: reference.appendingPathComponent("\(name).ttf").path), "\(name)")
        }
    }
}


/// The audit's content list, through the real runner over a fake transport.
@MainActor @Suite(.serialized) struct ContentShellTests {
    private func request(_ rig: ShellRig, workspace: URL) throws -> JobTurnRequest {
        let record = ConversationRecord(title: "t")
        try rig.environment.conversations.save(record)
        return JobTurnRequest(jobID: nil, helpiiSlug: nil, threadKey: record.threadKey, turnID: "turn", title: "t", prompt: "p", systemAdditions: [], workspace: workspace, attachments: [])
    }

    @Test func aJobReadsASkillFileButCannotWriteThere() async throws {
        let rig = ShellRig(replies: [])
        defer { rig.cleanUp() }
        let skills = rig.environment.paths.skillsRoot.appendingPathComponent("tone", isDirectory: true)
        try FileManager.default.createDirectory(at: skills, withIntermediateDirectories: true)
        let file = skills.appendingPathComponent("SKILL.md")
        try "Be kind.".write(to: file, atomically: true, encoding: .utf8)
        let workspace = try rig.folder()
        let elsewhere = rig.environment.paths.support.appendingPathComponent("private.txt")
        try "secret".write(to: elsewhere, atomically: true, encoding: .utf8)
        let box = JobToolbox(
            workspace: workspace, confinement: rig.environment.confinement(workspace: workspace),
            readConfinement: rig.environment.confinement(workspace: workspace, additional: rig.shell.jobRunner.readOnlyRoots()), threadKey: "t", turnID: "1", approvals: { _ in .decline })
        let read = await box.run(StreamedToolCall(id: "a", name: JobTools.read.name, input: ["path": .string(file.path)]))
        #expect(read.isError == false)
        #expect(read.content.stringValue == "Be kind.")
        let write = await box.run(StreamedToolCall(id: "b", name: JobTools.write.name, input: ["path": .string(file.path), "content": "changed"]))
        #expect(write.isError)
        #expect(try String(contentsOf: file, encoding: .utf8) == "Be kind.")
        let outside = await box.run(StreamedToolCall(id: "c", name: JobTools.read.name, input: ["path": .string(elsewhere.path)]))
        #expect(outside.isError, "only the skill files")
        let guide = rig.shell.work.ink.guideFile
        #expect(rig.shell.jobRunner.readOnlyRoots().contains(guide))
    }

    @Test func theJobRunnerReportsItsLaunchStages() async throws {
        let rig = ShellRig(replies: [FakeTransport.text("Done.")])
        defer { rig.cleanUp() }
        var stages: [JobLaunchStage] = []
        _ = await rig.shell.jobRunner.runTurn(try request(rig, workspace: try rig.folder())) { event in
            if case .launchStage(let stage) = event { stages.append(stage) }
        }
        #expect(stages == [.connectingTools, .loadingPreferences, .openingConversation])
    }

    @Test func theLaneOffersNoBrowserTool() async throws {
        let rig = ShellRig(replies: [FakeTransport.text("Done.")])
        defer { rig.cleanUp() }
        let outcome = await rig.shell.jobRunner.runTurn(try request(rig, workspace: try rig.folder())) { _ in }
        #expect(outcome != .cancelled)
        let body = try #require(rig.transport.bodies.first)
        let tools = body["tools"]?.arrayValue ?? []
        // Neither the lane nor an exec program is told about a browser tool.
        #expect(!tools.contains { $0["name"]?.stringValue == "browser" })
        let exec = try #require(tools.first { $0["name"]?.stringValue == "exec" })
        #expect(exec["description"]?.stringValue?.contains("tools.browser(") == false)
        #expect(exec["description"]?.stringValue?.contains("browser tools") == false)
    }

    @Test func aResearchJobsTurnCanCallTheDraftToolAndTheSkillFinishes() async throws {
        let rig = ShellRig(replies: [
            FakeTransport.tool(id: "s", name: "save_researched_skill_draft", input: #"{"name":"Knots","description":"Tying","instructions":"Cross, tuck, pull.","research_notes":"n","source_urls":["https://example.com/a"]}"#),
            FakeTransport.text("Done."),
        ])
        defer { rig.cleanUp() }
        rig.shell.work.late.turns = rig.shell.jobRunner
        let id = try #require(await rig.shell.work.startSkillResearch(topic: "Knots"))
        _ = await rig.workRig.finishedJob(id)
        let tools = (rig.transport.bodies.first?["tools"]?.arrayValue ?? []).compactMap { $0["name"]?.stringValue }
        #expect(tools.contains("save_researched_skill_draft"))
        // No web search happened in this fake, so the citation is refused: the tool ran, and the job ended without a draft, which ends the creation.
        #expect(await rig.workRig.wait { rig.shell.work.skillsBridge.skills.powerUps.first { $0.isMine }?.isCreating == false })
    }

    @Test func voiceInstructionsCarryTheActiveSkillsFromTheFirstTurn() async throws {
        let rig = ShellRig(replies: [])
        defer { rig.cleanUp() }
        let skills = rig.shell.work.skillsBridge
        let row = try await skills.skillBackend.create(SkillWrite(displayName: "Tone", content: "Be kind."))
        await skills.skills.refreshLibrary()
        #expect(rig.shell.companion.voiceConfiguration().system.contains("<active_skills>") == false)
        #expect(skills.skills.activate(try #require(skills.skills.powerUps.first { $0.id == row.slug })))
        let system = rig.shell.companion.voiceConfiguration().system
        #expect(system.contains("<active_skills>") && system.contains("Tone"))
        #expect(!system.contains("Be kind."), "voice holds names and descriptions only")
    }

    @Test func aNoteToolsStreamCarriesItsNameAndWholeInputSoFar() {
        var seen: [JobTurnEvent] = []
        let mapper = StreamMapper { seen.append($0) }
        mapper.handle(.toolInputDelta(id: "a", name: "note_add", partialJSON: #"{"md":"#))
        mapper.handle(.toolInputDelta(id: "a", name: "note_add", partialJSON: #""Hi"#))
        mapper.handle(.toolInputDelta(id: "b", name: "write", partialJSON: "x"))
        #expect(seen == [.noteStreamed(tool: "note_add", arguments: #"{"md":"#), .noteStreamed(tool: "note_add", arguments: #"{"md":"Hi"#)])
    }

    @Test func notchPortraitsGetTheStoredRoster() throws {
        let rig = ShellRig(replies: [])
        defer { rig.cleanUp() }
        _ = rig.shell.work.jobs.roster.createHelpii(name: "Ada", role: "", oneLiner: "")
        let slug = try #require(rig.shell.work.jobs.roster.identities.first?.slug)
        rig.shell.work.portraits.assignStarterPortrait(slug: slug)
        let content = try #require(rig.shell.surfaces.content)
        var seen: [String: HelpiiPortraitAppearance] = [:]
        let probe = RosterProbe { seen = $0 }
        _ = ImageRenderer(content: content.applyPortraits(AnyView(probe)).frame(width: 2, height: 2)).nsImage
        #expect(seen[slug] != nil)
    }

    private struct RosterProbe: View {
        @Environment(\.helpiiPortraitRoster) private var roster
        let report: ([String: HelpiiPortraitAppearance]) -> Void
        var body: some View {
            report(roster.portraitAppearancesBySlug)
            return Color.clear
        }
    }

    @Test func theJobLaneIsWarmedOnlyWithAKey() async {
        let pinged = PingLog()
        #expect(JobLaneWarmup.start(hasKey: false, provider: .openai, ping: { pinged.add($0); return true }) == nil)
        let warm = JobLaneWarmup.start(hasKey: true, provider: .openai, ping: { pinged.add($0); return true })
        #expect(await warm?.value == true)
        #expect(pinged.all == [OpenAIWire.defaultBaseURL])
        _ = await JobLaneWarmup.start(hasKey: true, provider: .anthropic, ping: { pinged.add($0); return true })?.value
        #expect(pinged.all.last == RequestComposer.defaultBaseURL)
    }

    /// The models a voice turn listed go to the job lane, so its first job does not list them again.
    @Test func aVoiceTurnsModelListReachesTheJobLane() async throws {
        let rig = ShellRig(replies: [])
        defer { rig.cleanUp() }
        let key = APIKey("sk-test")
        rig.shell.companion.shellHooks.modelsDiscovered?([ModelInfo(id: "claude-opus-5-5")], key.fingerprint)
        let models = try await rig.shell.access.models(key: key)
        #expect(models.map(\.id) == ["claude-opus-5-5"])
        #expect(rig.transport.modelListCalls == 0)
        #expect(rig.transport.bodies.isEmpty)
    }
}

private final class PingLog: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [URL] = []
    func add(_ url: URL) { lock.lock(); stored.append(url); lock.unlock() }
    var all: [URL] { lock.lock(); defer { lock.unlock() }; return stored }
}
