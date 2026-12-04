import HelpiiDesign
import Foundation
import HomeWindowKit
import JobsKit
import AppCore
import ProactiveKit
import SettingsKit
import Testing

@testable import WorkApp

/// Findings of the "work" audit, through real composition over the harness's fakes.
@MainActor
struct VerifyWorkFindingsTests {
    // MARK: Home window

    @Test func closingRestoresTheDockSettingAndAbsentMeansOn() {
        let h = WorkHarness(); defer { h.cleanUp() }
        h.work.home.windowClosed()
        #expect(h.dockPolicySets == [true])
        h.defaults.set(false, forKey: SharedPreferenceKey.dockIcon)
        h.work.home.windowClosed()
        #expect(h.dockPolicySets == [true])  // The fake still reads accessory, which is what "off" wants.
    }

    @Test func aRemovedKeyIsNotSelected() {
        let h = WorkHarness(); defer { h.cleanUp() }
        h.work.home.show(key: "job:gone")
        #expect(h.work.home.model.selectedKey == HeyHelpiiWindowKey.mainRaw)
        h.work.home.show(key: "lesson:abc")
        #expect(h.work.home.model.selectedKey == HeyHelpiiWindowKey.mainRaw)
        h.work.home.show(key: HeyHelpiiWindowKey.settingsRaw)
        #expect(h.work.home.model.selectedKey == HeyHelpiiWindowKey.settingsRaw)
    }

    @Test func dismissedJobLandsInEarlierAndKeepsItsThread() async throws {
        let h = WorkHarness(); defer { h.cleanUp() }
        let job = h.work.jobs.startJob(JobStartRequest(title: "Tidy", prompt: "Do it"), offersCancelWindow: false)
        _ = await h.finishedJob(job.id)
        let key = "job:\(job.id)"
        h.work.home.refresh()
        #expect(h.work.home.viewModel.recentKeys.contains(key))
        h.work.shelf.dismissJob(id: job.id)
        h.work.home.refresh()
        let view = h.work.home.viewModel
        #expect(!view.recentKeys.contains(key))
        #expect(view.sidebarEntries.earlier.contains { $0.key == key })
        #expect(view.thread(forKey: key) != nil)
    }

    private func runningTurn(date: Date) -> HeyHelpiiWindowTurn {
        HeyHelpiiWindowTurn(id: UUID().uuidString, date: date, prompt: "ask", attachedFiles: [], threadID: "t", ending: .running)
    }

    @Test func aTurnFromBeforeThisLaunchReadsAsNotFinished() {
        let launch = Date()
        let old = HomeBridge.splittingLive([runningTurn(date: launch.addingTimeInterval(-60))], liveText: nil, isRunning: false, launchedAt: launch)
        #expect(old.stored.last?.ending == .failed)
        #expect(old.turn == nil)
        // Just sent in this launch, before the running flag: not a cut-off turn.
        let fresh = HomeBridge.splittingLive([runningTurn(date: launch.addingTimeInterval(5))], liveText: nil, isRunning: false, launchedAt: launch)
        #expect(fresh.stored.last?.ending == .running)
    }

    @Test func aRunningTurnIsLiveBeforeItsFirstText() {
        let launch = Date()
        let result = HomeBridge.splittingLive([runningTurn(date: launch)], liveText: nil, isRunning: true, launchedAt: launch)
        #expect(result.stored.isEmpty)
        guard let turn = result.turn else { Issue.record("no live turn"); return }
        let rows = HeyHelpiiWindowThreadRows.build(stored: [], live: (id: UUID(), turn: turn))
        #expect(rows.contains { $0.kind == .typing })
    }

    // MARK: Settings

    @Test func settingsMetricsComeFromTheModelsSurface() {
        let metrics = SettingsBridge.windowSurfaceMetrics
        #expect(abs(metrics.density - 80.0 / 430.0) < 0.0001)
        #expect(metrics.settingsSidebarWidth == 189)
        #expect(abs(metrics.settingsPageInset - 25.49) < 0.01)
        #expect(SettingsBridge.windowSidebarWidth == 224)
    }

    @Test func routineMetaLeadsWithCadenceAndCountsRuns() throws {
        let h = WorkHarness(); defer { h.cleanUp() }
        let routines = h.work.proactive.coordinator.routines
        let routine = routines.create(title: "R", taskPrompt: "T", intervalSeconds: 3600)
        let row = RoutineRowViewModel(routine: routine, isRunning: false)
        let now = Date()
        let item = try #require(h.work.settings.routineItems(now: now, calendar: .current).first)
        #expect(item.meta == row.detailLine(now: now, calendar: .current))
        #expect(item.meta.hasPrefix(row.cadence(calendar: .current)))
    }

    @Test func swatchesDrawTheRealCursorShape() {
        let h = WorkHarness(); defer { h.cleanUp() }
        let description = String(describing: h.work.settings.slots().cursorGlyph(.red))
        #expect(description.contains("CursorSwatchGlyph"))
        #expect(!description.contains("FallbackCursorGlyph"))
    }

    @Test func bugReportCarriesStateWithoutSecretsAndFoldsThePeek() throws {
        let h = WorkHarness(); defer { h.cleanUp() }
        var folded = 0
        h.work.late.collapseNotchPeek = { folded += 1 }
        h.work.home.refresh()
        h.work.settings.models.general.reportBug()
        #expect(folded == 1)
        let state = try #require(h.diagnostics.written.first { $0.key.lastPathComponent.hasPrefix("state-") })
        #expect(state.key.lastPathComponent.contains("helpii-"))
        #expect(state.value.contains("savedAgentThreadCount"))
        #expect(state.value.contains("voiceStateDescription"))
        #expect(!state.value.contains("lastTranscript"))
    }

    // MARK: Offered jobs

    @Test func tourCardWaitsOnTheDeckAndApprovalReusesItsJob() async throws {
        let h = WorkHarness(); defer { h.cleanUp() }
        h.work.proactive.offerTourJob(title: "Tidy Downloads", description: "Sort", prompt: "Sort it")
        let offered = try #require(h.work.jobs.store.visibleJobs.first { $0.title == "Tidy Downloads" })
        #expect(offered.isOffered)
        let card = try #require(h.work.proactive.coordinator.suggestions.cards.first)
        #expect(offered.suggestionCardID == card.id)
        #expect(h.work.proactive.coordinator.suggestions.approve(cardID: card.id)?.launchDispatched == true)
        #expect(await h.wait { !h.runner.requests.isEmpty })
        #expect(h.work.jobs.store.jobs.count == 1)
        #expect(h.runner.requests[0].jobID == offered.id)
    }

    @Test func anApprovedCardsChatShowsItsDescription() async throws {
        let h = WorkHarness(); defer { h.cleanUp() }
        _ = h.work.proactive.coordinator.suggestions.addOffer(
            ProactiveSuggestedAgentCard(title: "Sort receipts", description: "Six receipts need a folder.", agentPrompt: "File the receipts by month.", checkReason: .conversation, createdAt: Date()))
        let card = try #require(h.work.proactive.coordinator.suggestions.cards.first)
        #expect(h.work.proactive.coordinator.suggestions.approve(cardID: card.id)?.launchDispatched == true)
        #expect(await h.wait { !h.runner.requests.isEmpty })
        let thread = try #require(h.runner.requests.first?.threadKey)
        let record = try #require(try? h.environment.conversations.load(threadKey: thread))
        let first = try #require(record.messages.first { $0.role == .user })
        #expect(first.text.hasPrefix("[Suggested task \"Sort receipts\" approved]"))
        #expect(HeyHelpiiWindowPromptDisplay.displayText(first.text) == "Six receipts need a folder.")
    }

    @Test func startingFromTheDeckTakesTheCardOffTheQueue() async throws {
        let h = WorkHarness(); defer { h.cleanUp() }
        h.work.proactive.offerTourJob(title: "Plan", description: "P", prompt: "Plan it")
        let offered = try #require(h.work.jobs.store.visibleJobs.first)
        h.work.proactive.startOffered(jobID: offered.id, adjustedWords: nil)
        #expect(await h.wait { !h.runner.requests.isEmpty })
        #expect(h.work.proactive.coordinator.suggestions.cards.isEmpty)
        #expect(h.work.jobs.store.jobs.count == 1)
    }

    // MARK: Relaunch

    @Test func aWaitingComputerUseQuestionComesBackAfterRelaunch() async throws {
        let h = WorkHarness(); defer { h.cleanUp() }
        await h.work.prepare()
        let job = h.work.jobs.store.createJob(prompt: "Do it", title: "Tidy")
        h.work.jobs.tasks[job.id] = JobTaskSnapshot(jobIdentifier: job.id, lifecycle: .running)
        h.work.jobs.tasks[job.id]?.pendingComputerUseRequest = "Can I open Notes?"
        #expect(PendingRequestStore(documents: h.environment.jobDocuments).load().map(\.requestText) == ["Can I open Notes?"])

        let relaunched = WorkHarness(sharedEnvironment: h.environment); defer { relaunched.cleanUp() }
        await relaunched.work.prepare()
        let restored = try #require(relaunched.work.jobs.tasks[job.id])
        #expect(restored.pendingComputerUseRequest == "Can I open Notes?")
        #expect(restored.lifecycle == .interrupted)

        relaunched.work.jobs.tasks[job.id]?.pendingComputerUseRequest = nil
        #expect(PendingRequestStore(documents: h.environment.jobDocuments).load().isEmpty)
    }
}
