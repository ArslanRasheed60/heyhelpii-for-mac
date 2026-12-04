import Foundation
import JobsKit
import Testing
@testable import EdgeDeckKit

private let t0 = Date(timeIntervalSinceReferenceDate: 1000)
private func job(_ id: String, card: UUID? = nil, thread: String? = "t", outcome: HelpiiJob.Outcome = .done, seen: Bool = false, dismissed: Bool = false) -> HelpiiJob {
    HelpiiJob(id: id, title: id, prompt: "p", threadID: thread, folderPath: "/f", createdAt: t0, outcome: outcome, isSeen: seen, isDismissed: dismissed, suggestionCardID: card)
}

@Suite struct OrderTests {
    private func agent(_ slug: String, active: Bool, at: TimeInterval) -> DockOrder.Agent {
        .init(slug: slug, title: slug, state: .writing, recency: DockRecency(isActive: active, date: Date(timeIntervalSinceReferenceDate: at)))
    }
    private func jobRow(_ id: String, active: Bool, at: TimeInterval) -> DockOrder.Job {
        .init(id: id, title: id, state: .ready, isOffered: false, recency: DockRecency(isActive: active, date: Date(timeIntervalSinceReferenceDate: at)))
    }

    @Test func activeBeatsInactiveThenNewerBeatsOlder() {
        let entries = DockOrder.entries(
            agents: [agent("old-active", active: true, at: 1), agent("new-idle", active: false, at: 100)],
            jobs: [jobRow("new-active", active: true, at: 50), jobRow("old-idle", active: false, at: 2)],
            pinned: []
        )
        #expect(entries.map(\.key) == ["job:new-active", "helpii:old-active", "helpii:new-idle", "job:old-idle"])
    }

    @Test func deckIsReversedSoLastIsMostActive() {
        let entries = DockOrder.entries(agents: [agent("a", active: true, at: 5), agent("b", active: false, at: 5)], jobs: [], pinned: [])
        #expect(DockOrder.deck(entries).last?.key == "helpii:a")
    }

    @Test func keysAndRailIDs() {
        let item = DeckItem(subject: .helpii(slug: "s"), title: "", state: .done, isPinned: false)
        #expect(item.railID == "helpii:s" && item.key == "helpii:s")
        let jobItem = DeckItem(subject: .job(id: "x", isOffered: true), title: "", state: .done, isPinned: false)
        #expect(jobItem.railID == "job-slot:x" && jobItem.key == "job:x")
        #expect(jobItem.subject.windowKind == "suggested")
        #expect(item.subject.windowKind == "helpii")
        #expect(DeckSubject.job(id: "x", isOffered: false).windowKind == "job")
    }

    @Test func pinnedFlagFollowsPins() {
        let entries = DockOrder.entries(agents: [agent("a", active: false, at: 1)], jobs: [], pinned: ["a"])
        #expect(entries[0].isPinned)
    }

    @Test func helpiiBeingPinnedTakesJobSlot() {
        let transitions = PinTransitions(pinningJobIDs: ["j"], originJobIDBySlug: ["s": "j"])
        let entries = DockOrder.entries(
            agents: [agent("s", active: false, at: 1)],
            jobs: [jobRow("j", active: true, at: 50), jobRow("k", active: false, at: 40)],
            pinned: [], transitions: transitions
        )
        #expect(entries.map(\.key) == ["helpii:s", "job:k"])
    }

    @Test func helpiiRecencyFallbackChain() {
        let a = Date(timeIntervalSinceReferenceDate: 1), b = Date(timeIntervalSinceReferenceDate: 2), c = Date(timeIntervalSinceReferenceDate: 3)
        #expect(DockRecency.helpii(isActive: false, taskStartedAt: a, taskCreatedAt: b, threadDate: c).date == a)
        #expect(DockRecency.helpii(isActive: false, taskStartedAt: nil, taskCreatedAt: b, threadDate: c).date == b)
        #expect(DockRecency.helpii(isActive: false, taskStartedAt: nil, taskCreatedAt: nil, threadDate: c).date == c)
        #expect(DockRecency.helpii(isActive: false, taskStartedAt: nil, taskCreatedAt: nil, threadDate: nil).date == .distantPast)
    }

    @Test func offeredJobLeavesWhenItsCardIsGone() {
        let card = UUID()
        let offered = job("o", card: card, thread: nil)
        #expect(offered.isOffered)
        #expect(DockOrder.dockJobs(visibleJobs: [offered, job("n")], offeredCardIDs: []).map(\.id) == ["n"])
        #expect(DockOrder.dockJobs(visibleJobs: [offered], offeredCardIDs: [card]).map(\.id) == ["o"])
    }
}

@Suite struct MembershipTests {
    private func base() -> DockMembership.Input {
        var input = DockMembership.Input()
        input.roster = ["p", "t", "r", "d", "u", "x"]
        return input
    }

    @Test func ineligibleIsEmpty() {
        var input = base()
        input.isEligible = false
        input.pinned = ["p"]
        #expect(DockMembership.resolve(input).slugs.isEmpty)
    }

    @Test func orderAndDedupe() {
        var input = base()
        input.pinned = ["p", "gone"]
        input.tasks = [.init(slug: "t", isFinished: false, createdAt: t0), .init(slug: "p", isFinished: false, createdAt: t0)]
        input.recent = ["r"]
        input.docked = ["d", "t"]
        input.recentlyUnpinned = ["u"]
        let output = DockMembership.resolve(input)
        #expect(output.slugs == ["p", "t", "r", "d", "u"])
        #expect(output.newlyDocked == ["p", "r"])
    }

    @Test func demoTaskSkipped() {
        var input = base()
        input.tasks = [.init(slug: "t", isDemo: true, isFinished: false, createdAt: t0)]
        #expect(DockMembership.resolve(input).slugs.isEmpty)
    }

    @Test func finishedTaskReturnsOnlyIfActiveAfterClose() {
        var input = base()
        input.closedFromDockAt["t"] = t0.addingTimeInterval(10)
        input.tasks = [.init(slug: "t", isFinished: true, startedAt: t0, createdAt: t0)]
        #expect(DockMembership.resolve(input).slugs.isEmpty)
        input.tasks = [.init(slug: "t", isFinished: true, startedAt: t0.addingTimeInterval(20), createdAt: t0)]
        #expect(DockMembership.resolve(input).slugs == ["t"])
        input.tasks = [.init(slug: "t", isFinished: false, createdAt: t0)]
        #expect(DockMembership.resolve(input).slugs == ["t"])
    }

    @Test func closedRecentlyUnpinnedStaysOut() {
        var input = base()
        input.recentlyUnpinned = ["u"]
        input.closedFromDockAt["u"] = t0
        #expect(DockMembership.resolve(input).slugs.isEmpty)
    }
}

@MainActor
@Suite struct PinsTests {
    @Test func keysAreFixed() {
        #expect(HelpiiEdgeShelfPins.pinnedKey == "helpii.helpiiApps.pinnedSlugs.v1")
        #expect(HelpiiEdgeShelfPins.dockedKey == "helpii.helpiiApps.dockedUnpinnedSlugs.v1")
    }

    @Test func pinPersistsAndChimes() {
        let defaults = MemoryDefaults()
        let sound = FakeSound()
        let pins = HelpiiEdgeShelfPins(defaults: defaults, sound: sound)
        pins.togglePin("a", isDockOpen: true)
        #expect(pins.isPinned("a"))
        #expect(defaults.stringArray(forKey: HelpiiEdgeShelfPins.pinnedKey) == ["a"])
        #expect(sound.chimes.first?.0 == .skillUp && sound.chimes.first?.1 == 0.22)
    }

    @Test func unpinWhileOpenKeepsItDockedAndRecent() {
        let defaults = MemoryDefaults()
        let sound = FakeSound()
        let pins = HelpiiEdgeShelfPins(defaults: defaults, sound: sound)
        pins.togglePin("a", isDockOpen: true)
        pins.togglePin("a", isDockOpen: true)
        #expect(!pins.isPinned("a"))
        #expect(pins.docked == ["a"])
        #expect(pins.transitions.recentlyUnpinnedSlugs == ["a"])
        #expect(sound.chimes.last?.0 == .skillDown)
        pins.togglePin("a", isDockOpen: true)
        #expect(pins.transitions.recentlyUnpinnedSlugs.isEmpty)
    }

    @Test func unpinWhileClosedIsNotRecentAndSoundOptional() {
        let sound = FakeSound()
        let pins = HelpiiEdgeShelfPins(defaults: MemoryDefaults(), sound: sound)
        pins.togglePin("a", playsSound: false, isDockOpen: false)
        pins.togglePin("a", playsSound: false, isDockOpen: false)
        #expect(pins.transitions.recentlyUnpinnedSlugs.isEmpty)
        #expect(sound.chimes.isEmpty)
    }

    @Test func loadsSavedState() {
        let defaults = MemoryDefaults()
        defaults.set(["p"], forKey: HelpiiEdgeShelfPins.pinnedKey)
        defaults.set(["d"], forKey: HelpiiEdgeShelfPins.dockedKey)
        let pins = HelpiiEdgeShelfPins(defaults: defaults)
        #expect(pins.pinned == ["p"] && pins.docked == ["d"])
    }
}

@Suite struct StateMappingTests {
    @Test func liveNoteState() {
        #expect(HelpiiLiveNoteState(phase: .queued, isSeen: false) == .writing)
        #expect(HelpiiLiveNoteState(phase: .working, isSeen: true) == .writing)
        #expect(HelpiiLiveNoteState(phase: .needsYou, isSeen: true) == .needsYou)
        #expect(HelpiiLiveNoteState(phase: .failed, isSeen: true) == .needsYou)
        #expect(HelpiiLiveNoteState(phase: .done, isSeen: false) == .ready)
        #expect(HelpiiLiveNoteState(phase: .done, isSeen: true) == .done)
        #expect(HelpiiLiveNoteState(phase: .stopped, isSeen: false) == .done)
    }

    @Test func headerStateOrderIsFixed() {
        #expect(HelpiiStickyHeaderState.allCases.map(\.rawValue) == Array(0...9))
        #expect(HelpiiStickyHeaderState.suggested.rawValue == 9 && HelpiiStickyHeaderState.new.rawValue == 5)
    }

    @Test func headerFromJob() {
        #expect(HelpiiStickyHeaderState(job: job("a"), phase: .done) == .new)
        #expect(HelpiiStickyHeaderState(job: job("a", seen: true), phase: .done) == .done)
        #expect(HelpiiStickyHeaderState(job: job("a"), phase: .done, isPinning: true) == .pinning)
        #expect(HelpiiStickyHeaderState(job: job("a", card: UUID(), thread: nil), phase: .queued) == .suggested)
    }
}

/// The starter cast keeps its own pin list (`helpii.starterAgents.pinnedSlugs.v1`) in step with the dock's.
@MainActor @Suite struct StarterAgentPinsTests {
    @Test func pinningAStarterAlsoRecordsItInTheStarterList() throws {
        let defaults = MemoryDefaults()
        let pins = HelpiiEdgeShelfPins(defaults: defaults)
        let starter = try #require(HelpiiRosterRules.starterCast.first).slug
        pins.togglePin(starter, playsSound: false, isDockOpen: false)
        pins.togglePin("my-own-helpii", playsSound: false, isDockOpen: false)
        #expect(defaults.stringArray(forKey: HelpiiStarterAgentPins.pinnedKey) == [starter])
        #expect(HelpiiStarterAgentPins(defaults: defaults).isPinned(starter))
        pins.togglePin(starter, playsSound: false, isDockOpen: false)
        #expect(defaults.stringArray(forKey: HelpiiStarterAgentPins.pinnedKey) == [])
    }

    @Test func setPinnedMovesTheSlugToTheEndAndClearRemovesTheKey() {
        let defaults = MemoryDefaults()
        let list = HelpiiStarterAgentPins(defaults: defaults)
        list.setPinned(true, slug: "a")
        list.setPinned(true, slug: "b")
        list.setPinned(true, slug: "a")
        #expect(list.pinned == ["b", "a"])
        list.clear()
        #expect(list.pinned.isEmpty && defaults.values[HelpiiStarterAgentPins.pinnedKey] == nil)
    }
}

/// The shade behind the open deck is full in the black look and light under glass.
@Suite struct TopArcShadeTests {
    @Test func shadeIsLightUnderGlass() {
        #expect(HelpiiTopArcBackground.shadeOpacity(isOpen: true, isGlass: false) == 1)
        #expect(HelpiiTopArcBackground.shadeOpacity(isOpen: true, isGlass: true) == 0.3)
        #expect(HelpiiTopArcBackground.shadeOpacity(isOpen: false, isGlass: true) == 0)
    }
}
