import EdgeDeckKit
import Foundation
import HomeWindowKit
import JobsKit
import AppCore
import Testing
@testable import WorkApp

@MainActor
@Suite(.serialized)
struct HomeSidebarDockTests {
    @Test func recentsAreTheDocksMembersAndPinnedHelpiisKeepNoXmark() {
        let h = WorkHarness(); defer { h.cleanUp() }
        let pins = HelpiiEdgeShelfPins(defaults: h.defaults)
        h.work.shelf.pins = pins
        let docked = h.work.jobs.roster.createHelpii(name: "Docked", role: "r", oneLiner: "o")
        let pinned = h.work.jobs.roster.createHelpii(name: "Pinned", role: "r", oneLiner: "o")
        let away = h.work.jobs.roster.createHelpii(name: "Away", role: "r", oneLiner: "o")
        pins.addToDocked(docked.slug)
        pins.togglePin(pinned.slug, playsSound: false, isDockOpen: false)
        h.work.home.refresh()
        let view = h.work.home.viewModel
        #expect(view.recentKeys == ["helpii:\(docked.slug)", "helpii:\(pinned.slug)"])
        #expect(view.sidebarEntries.earlier.map(\.key) == ["helpii:\(away.slug)"])
        let pinnedEntry = try? #require(view.entries.first { $0.key == "helpii:\(pinned.slug)" })
        #expect(pinnedEntry?.isPinned == true && pinnedEntry?.isMovableToEarlier == false)

        // No deck in this harness: the same removal goes to the dock's stores.
        h.work.home.moveToEarlier(key: "helpii:\(docked.slug)")
        #expect(!pins.docked.contains(docked.slug))
        #expect(!view.recentKeys.contains("helpii:\(docked.slug)"))
        #expect(view.sidebarEntries.earlier.contains { $0.key == "helpii:\(docked.slug)" })
        h.work.home.moveToEarlier(key: "helpii:\(pinned.slug)")
        #expect(view.recentKeys.contains("helpii:\(pinned.slug)"))
    }

    @Test func aHelpiiIsPinnedAndUnpinnedFromHome() {
        final class Chimes: EdgeDeckSoundPlaying {
            var played: [(EdgeDeckChime, Float)] = []
            func playChime(_ chime: EdgeDeckChime, volume: Float) { played.append((chime, volume)) }
            func prepareDrawingSounds() {}
            func scheduleDrawingClip(_ name: String, after delay: TimeInterval, volume: Float) {}
        }
        let h = WorkHarness(); defer { h.cleanUp() }
        let chimes = Chimes()
        let pins = HelpiiEdgeShelfPins(defaults: h.defaults, sound: chimes)
        h.work.shelf.pins = pins
        let helpii = h.work.jobs.roster.createHelpii(name: "Ada", role: "r", oneLiner: "o")
        h.work.home.togglePin(slug: helpii.slug)
        #expect(pins.isPinned(helpii.slug) && h.work.home.viewModel.threads["helpii:\(helpii.slug)"]?.isPinned == true)
        h.work.home.togglePin(slug: helpii.slug)
        #expect(!pins.isPinned(helpii.slug) && pins.docked.contains(helpii.slug))
        #expect(chimes.played.map(\.0) == [.skillUp, .skillDown] && chimes.played.allSatisfy { $0.1 == 0.22 })
        #expect(HeyHelpiiWindowLookMenu.pinTitle == "Pin to dock" && HeyHelpiiWindowLookMenu.unpinTitle == "Unpin from dock")
    }

    @Test func pinningAJobChimesAndBringsItBack() async throws {
        final class Chimes: EdgeDeckSoundPlaying {
            var played: [(EdgeDeckChime, Float)] = []
            func playChime(_ chime: EdgeDeckChime, volume: Float) { played.append((chime, volume)) }
            func prepareDrawingSounds() {}
            func scheduleDrawingClip(_ name: String, after delay: TimeInterval, volume: Float) {}
        }
        let h = WorkHarness(); defer { h.cleanUp() }
        let chimes = Chimes()
        let pins = HelpiiEdgeShelfPins(defaults: h.defaults, sound: chimes)
        h.work.shelf.pins = pins
        let job = try #require(await h.finishedJob(h.work.jobs.startJob(JobStartRequest(title: "Rent", prompt: "a")).id))
        h.work.shelf.dismissJob(id: job.id)
        #expect(h.work.jobs.store.book.job(id: job.id)?.isDismissed == true)
        h.work.shelf.pinJob(id: job.id)
        #expect(h.work.jobs.store.book.job(id: job.id)?.isDismissed == false)
        #expect(chimes.played.count == 1 && chimes.played[0].0 == .skillUp && chimes.played[0].1 == 0.22)
        withExtendedLifetime(pins) {}
    }

    @Test func theDockIsOrdered() async throws {
        let h = WorkHarness(); defer { h.cleanUp() }
        let pins = HelpiiEdgeShelfPins(defaults: h.defaults)
        h.work.shelf.pins = pins
        let old = try #require(await h.finishedJob(h.work.jobs.startJob(JobStartRequest(title: "Old", prompt: "a")).id))
        let newer = try #require(await h.finishedJob(h.work.jobs.startJob(JobStartRequest(title: "Newer", prompt: "b")).id))
        h.work.jobs.store.mutate(old.id) { $0.finishedAt = Date(timeIntervalSince1970: 1_000) }
        h.work.jobs.store.mutate(newer.id) { $0.finishedAt = Date(timeIntervalSince1970: 2_000) }
        let pinned = h.work.jobs.roster.createHelpii(name: "Pinned", role: "r", oneLiner: "o")
        pins.togglePin(pinned.slug, playsSound: false, isDockOpen: false)
        h.runner.script = [.hangUntilCancelled]
        let running = h.work.jobs.startJob(JobStartRequest(title: "Running", prompt: "c")).id
        #expect(await h.wait { h.work.jobs.tasks[running]?.lifecycle == .running })
        let offered = h.work.jobs.store.offerJob(card: OfferedJobCard(id: UUID(), title: "Offer", agentPrompt: "d"))
        let keys = h.work.shelf.rebuildItems().map(\.key)
        // The list is pinned, running, newer, old; the deck is it reversed, the pinned Helpii last.
        #expect(keys == ["job:\(old.id)", "job:\(newer.id)", "job:\(running)", "helpii:\(pinned.slug)"])
        #expect(!keys.contains("job:\(offered.id)"))
        h.work.shelf.offeredCardIDs = { Set([offered.suggestionCardID].compactMap { $0 }) }
        #expect(h.work.shelf.rebuildItems().map(\.key).contains("job:\(offered.id)"))
        for index in 0..<35 { pins.addToDocked(h.work.jobs.roster.createHelpii(name: "C\(index)", role: "r", oneLiner: "o").slug) }
        #expect(h.work.shelf.rebuildItems().filter { if case .helpii = $0.subject { return true }; return false }.count == DockOrder.helpiiLimit)
        h.work.jobs.stop(jobID: running)
        _ = await h.finishedJob(running)
    }

    @Test func aDeckThatTakesTheRequestDoesTheRemoval() {
        let h = WorkHarness(); defer { h.cleanUp() }
        let id = h.work.jobs.startJob(JobStartRequest(title: "My job", prompt: "ask")).id
        var asked: [String] = []
        let observer = NotificationCenter.default.addObserver(forName: EdgeShelfRequest.moveToEarlier, object: h.environment.features, queue: nil) { note in
            asked.append(note.userInfo?[EdgeShelfRequest.keyInfo] as? String ?? "")
            (note.userInfo?[EdgeShelfRequest.receiptInfo] as? EdgeShelfRequest.Receipt)?.handled = true
        }
        defer { NotificationCenter.default.removeObserver(observer) }
        h.work.home.moveToEarlier(key: "job:\(id)")
        #expect(asked == ["job:\(id)"])
        // The deck took it, so Home did not dismiss the job itself.
        #expect(h.work.jobs.store.book.job(id: id)?.isDismissed == false)
    }

    @Test func rowsWearTheirKeysPaper() {
        let h = WorkHarness(); defer { h.cleanUp() }
        let id = h.work.jobs.startJob(JobStartRequest(title: "My job", prompt: "ask")).id
        let helpii = h.work.jobs.roster.createHelpii(name: "Buddy", role: "r", oneLiner: "o")
        h.work.home.refresh()
        let stored = h.defaults.dictionary(forKey: HelpiiPaperStockAssignments.defaultsKey) as? [String: String] ?? [:]
        for key in ["job:\(id)", "helpii:\(helpii.slug)"] {
            let entry = h.work.home.viewModel.entries.first { $0.key == key }
            #expect(stored[key] != nil && entry?.stock.rawValue == stored[key])
            #expect(entry?.stock != .cream)
        }
        let before = h.work.home.viewModel.entries.map(\.stock)
        h.work.home.refresh()
        #expect(h.work.home.viewModel.entries.map(\.stock) == before)
    }

    @Test func aJobsHeaderShowsItsKind() {
        let h = WorkHarness(); defer { h.cleanUp() }
        let deck = h.work.jobs.startJob(JobStartRequest(title: "Quarterly review", prompt: "make it")).id
        h.work.jobs.store.mutate(deck) { $0.artifactEntries = ["/tmp/review.pptx"] }
        let mail = h.work.jobs.startJob(JobStartRequest(title: "Reply to Sam", prompt: "write an email back")).id
        let plain = h.work.jobs.startJob(JobStartRequest(title: "Look into flights", prompt: "what are the options")).id
        h.work.home.refresh()
        let threads = h.work.home.viewModel.threads
        #expect(threads["job:\(deck)"]?.kindSymbolName == "rectangle.on.rectangle.angled.fill")
        #expect(threads["job:\(mail)"]?.kindSymbolName == "paperplane.fill")
        #expect(threads["job:\(plain)"]?.kindSymbolName == "magnifyingglass")
        #expect(threads["job:\(deck)"]?.symbolName == "checklist")
        #expect(threads[HeyHelpiiWindowKey.mainRaw]?.kindSymbolName == nil)
    }

    @Test func sidebarShowsTheShortName() {
        let h = WorkHarness(); defer { h.cleanUp() }
        let id = h.work.jobs.startJob(JobStartRequest(title: "A long first line of a request", prompt: "ask")).id
        h.work.jobs.store.mutate(id) { $0.nickname = "Scout" }
        h.work.home.refresh()
        #expect(h.work.home.viewModel.entries.first { $0.key == "job:\(id)" }?.name == "Scout")
        #expect(h.work.home.viewModel.threads["job:\(id)"]?.title == "Scout")
    }

    /// `HomeSpaceSidebarUnreadDot`: a job's row carries the routine flag while its newest turn was a routine run, and drops it at
    /// the person's own follow-up.
    @Test func aRoutineRunsRowSaysScheduledMessage() {
        let h = WorkHarness(); defer { h.cleanUp() }
        let id = h.work.jobs.startJob(JobStartRequest(title: "Daily digest", prompt: "ask")).id
        h.work.home.refresh()
        #expect(h.work.home.viewModel.entries.first { $0.key == "job:\(id)" }?.isRoutineMessage == false)
        h.work.jobs.routineResultJobs.insert(id)
        h.work.home.refresh()
        #expect(h.work.home.viewModel.entries.first { $0.key == "job:\(id)" }?.isRoutineMessage == true)
    }

    /// Build list 16: spoken words reach an agent's chat through the window's send, shown at once; the main chat never takes them.
    @Test func spokenWordsGoToTheOpenAgentChat() {
        let h = WorkHarness(); defer { h.cleanUp() }
        let id = h.work.jobs.startJob(JobStartRequest(title: "Trip", prompt: "plan it")).id
        h.work.home.refresh()
        #expect(h.work.home.sendVoice(key: "job:\(id)", transcript: "make it Friday"))
        #expect(h.work.home.model.pendingSent(forKey: "job:\(id)", now: Date()).map(\.text) == ["make it Friday"])
        #expect(!h.work.home.sendVoice(key: HeyHelpiiWindowKey.mainRaw, transcript: "hi"))
        #expect(!h.work.home.sendVoice(key: "job:none", transcript: "hi"))
        #expect(!h.work.home.sendVoice(key: "job:\(id)", transcript: "   "))
    }

    /// The window shows a reply without the pointing tags the model wrote for the app, stored or streaming.
    @Test func repliesAreShownWithoutPointingTags() {
        var record = ConversationRecord(title: "Helpii")
        record.messages = [
            ConversationMessage(role: .user, text: "where do I click"),
            ConversationMessage(role: .assistant, text: "Click Save. [POINT:412,300:Save]\n(called point_at)"),
            ConversationMessage(role: .assistant, text: "[POINT:none]"),
        ]
        let turns = HomeBridge.turns(record, artifacts: [])
        #expect(turns.count == 1)
        #expect(turns[0].replySegments == ["Click Save."])
        #expect(turns[0].ending == .finished)

        var running = ConversationRecord(title: "Helpii")
        running.messages = [ConversationMessage(role: .user, text: "and now")]
        let live = HomeBridge.splittingLive(HomeBridge.turns(running, artifacts: []), liveText: "Press it [CLICK:1,2] now", isRunning: true, launchedAt: .distantPast)
        #expect(live.turn?.replySegments == ["Press it  now"])
    }

    /// A job named meanwhile keeps its own; the once-only pass runs one time.
    @Test func theSidebarNamesUnnamedJobsFromTheirAsk() async {
        let h = WorkHarness(); defer { h.cleanUp() }
        let named = h.work.jobs.store.createJob(prompt: "Find tax forms", title: "Tax", startsNow: false)
        h.work.jobs.store.mutate(named.id) { $0.nickname = "Tax Hunter" }
        let job = h.work.jobs.store.createJob(prompt: "Plan the offsite", title: "Offsite", startsNow: false)
        var asked: [(String, [String])] = []
        h.work.jobs.requestJobName = { prompt, names in asked.append((prompt, names)); return "  Offsite Planner " }
        h.work.home.sidebarAppeared()
        #expect(await h.wait { h.work.jobs.store.book.job(id: job.id)?.nickname == "Offsite Planner" })
        #expect(asked.map(\.0) == ["Plan the offsite"])
        #expect(asked.first?.1 == ["Tax Hunter"])
        #expect(h.work.jobs.store.book.job(id: named.id)?.nickname == "Tax Hunter")
        h.work.jobs.nameAllJobsOnce()
        #expect(h.defaults.bool(forKey: JobNaming.allNamedAfterUpdateKey))
        h.work.jobs.nameAllJobsOnce()
        #expect(asked.count == 1)
    }
}
