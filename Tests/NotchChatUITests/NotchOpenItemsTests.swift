import AppKit
import Foundation
import Testing
@testable import NotchChatUI

private let start = Date(timeIntervalSince1970: 1_000_000)
private func file(_ n: Int) -> URL { URL(fileURLWithPath: "/tmp/open-items-\(n).png") }

/// The notch's open items.
@MainActor @Suite struct NotchComposerFollowUpTests {
    /// Passes the full reply's `entryID` to the composer, so its send is a follow-up to that reply.
    @Test func aFullReplyComposerSendsAFollowUpToItsReply() {
        let services = RecordingServices()
        let model = NotchChatComposerModel(services: services, scheduler: ManualScheduler())
        let reply = HeyHelpiiChatHandOff(id: "r1", kind: .cameBack, title: "Report", createdAt: start, outcome: .finished)
        model.setFollowUpEntry(reply)
        model.setText("and the totals?")
        model.send()
        #expect(services.followUps.map(\.0) == ["and the totals?"])
        #expect(services.chats.isEmpty)
        #expect(services.opened.isEmpty)
        #expect(model.placeholder == "Follow up…")
    }

    /// The same reply keeps the draft.
    @Test func anotherReplyStartsWithAnEmptyDraft() {
        let model = NotchChatComposerModel(services: nil, scheduler: ManualScheduler())
        let first = HeyHelpiiChatHandOff(id: "a", kind: .cameBack, title: "A", createdAt: start, outcome: .finished)
        model.setFollowUpEntry(first)
        model.setText("draft")
        model.setFollowUpEntry(first)
        #expect(model.draft.text == "draft")
        model.setFollowUpEntry(HeyHelpiiChatHandOff(id: "b", kind: .cameBack, title: "B", createdAt: start, outcome: .finished))
        #expect(model.draft.text.isEmpty)
    }

    /// Only the composer with no follow-up entry writes the tabs' draft and the presenter's draft flag.
    @Test func aFollowUpComposerKeepsItsDraftOutOfTheTabs() {
        let model = NotchChatComposerModel(services: nil, scheduler: ManualScheduler(),
                                           followUpEntry: HeyHelpiiChatHandOff(id: "a", kind: .cameBack, title: "A", createdAt: start))
        var saved = 0, flags: [Bool] = []
        model.saveDraft = { _ in saved += 1 }
        model.hasDraftChanged = { flags.append($0) }
        model.setText("x")
        model.addAttachments([file(1)])
        #expect(saved == 0)
        #expect(flags.isEmpty)
    }
}

@MainActor @Suite struct NotchComposerDraftRestoreTests {
    @Test func theChatDraftComesBackFromTheTabsWhenTheComposerAppears() {
        let model = NotchChatComposerModel(services: nil, scheduler: ManualScheduler(), fileExists: { $0 == file(2) })
        var flags: [Bool] = []
        model.hasDraftChanged = { flags.append($0) }
        model.loadDraft = { NotchComposerDraft(text: "half a question", attachments: [file(1), file(2)]) }
        model.viewAppeared()
        #expect(model.draft.text == "half a question")
        #expect(model.draft.attachments == [file(2)])
        #expect(flags == [true])
    }

    /// A local draft wins over the tabs; whitespace alone is not a draft for the presenter.
    @Test func aLocalDraftIsNotReplaced() {
        let model = NotchChatComposerModel(services: nil, scheduler: ManualScheduler())
        var saved: [NotchComposerDraft] = []
        var flags: [Bool] = []
        model.saveDraft = { saved.append($0) }
        model.hasDraftChanged = { flags.append($0) }
        model.loadDraft = { NotchComposerDraft(text: "old") }
        model.setText("  ")
        model.viewAppeared()
        #expect(model.draft.text == "  ")
        #expect(saved.last?.text == "  ")
        #expect(flags == [false, false])
    }

    /// The tabs keep it and the next appear restores it. A second view still mounted keeps it.
    @Test func disappearingDropsTheLocalDraftOnlyWhenNoViewRemains() {
        let model = NotchChatComposerModel(services: nil, scheduler: ManualScheduler(), fileExists: { _ in true })
        var tabsDraft = NotchComposerDraft()
        model.saveDraft = { tabsDraft = $0 }
        model.loadDraft = { tabsDraft }
        model.viewAppeared()
        model.setText("keep me")
        model.viewAppeared()
        model.viewDisappeared()
        #expect(model.draft.text == "keep me")
        model.viewDisappeared()
        #expect(model.draft.text.isEmpty)
        #expect(tabsDraft.text == "keep me")
        model.viewAppeared()
        #expect(model.draft.text == "keep me")
    }
}

@MainActor @Suite struct NotchComposerFocusRequestTests {
    private func pendingModel(sessionOpen: Bool, focusesAt: Int?) -> (NotchChatComposerModel, ManualScheduler, Counter) {
        let scheduler = ManualScheduler()
        let model = NotchChatComposerModel(services: nil, scheduler: scheduler)
        let counter = Counter()
        model.isChatSessionOpen = { sessionOpen }
        model.clearPendingFocusRequest = { counter.cleared += 1 }
        model.focusAttempt = { activates in
            counter.attempts.append(activates)
            return focusesAt.map { counter.attempts.count - 1 >= $0 } ?? false
        }
        model.focusRequest = NotchComposerFocusRequest(id: 1, isPending: true)
        return (model, scheduler, counter)
    }

    final class Counter {
        var attempts: [Bool] = []
        var cleared = 0
    }

    @Test func aPendingRequestRunsTheStagedAttemptsAndEndsOnTheLast() {
        let (model, scheduler, counter) = pendingModel(sessionOpen: true, focusesAt: nil)
        model.viewAppeared()
        scheduler.advance(to: 0.31)
        #expect(counter.attempts == [false, false, false, true])
        #expect(counter.cleared == 0)
        scheduler.advance(to: 1.2)
        #expect(counter.attempts == [false, false, false, true, true, true, true])
        #expect(counter.cleared == 1)
        #expect(!model.focusRequest.isPending)
    }

    @Test func aFocusedFieldEndsTheRequestEarly() {
        let (model, scheduler, counter) = pendingModel(sessionOpen: true, focusesAt: 1)
        model.viewAppeared()
        scheduler.advance(to: 2)
        #expect(counter.attempts.count == 2)
        #expect(counter.cleared == 1)
    }

    /// With the chat session closed the request is dropped and nothing is focused.
    @Test func aClosedSessionDropsTheRequest() {
        let (model, scheduler, counter) = pendingModel(sessionOpen: false, focusesAt: nil)
        model.viewAppeared()
        scheduler.advance(to: 2)
        #expect(counter.attempts.isEmpty)
        #expect(counter.cleared == 1)
    }

    /// A new request id reaches a mounted chat composer; with nothing pending, appearing focuses nothing.
    @Test func aNewRequestIDRunsWhileMountedAndNothingPendingDoesNothing() {
        let scheduler = ManualScheduler()
        let model = NotchChatComposerModel(services: nil, scheduler: scheduler)
        var attempts = 0
        model.isChatSessionOpen = { true }
        model.focusAttempt = { _ in attempts += 1; return true }
        model.viewAppeared()
        scheduler.advance(to: 2)
        #expect(attempts == 0)
        model.focusRequest = NotchComposerFocusRequest(id: 1, isPending: true)
        scheduler.advance(to: 4)
        #expect(attempts == 1)
    }

    @Test func aFollowUpComposerIgnoresTheChatsRequest() {
        let scheduler = ManualScheduler()
        let model = NotchChatComposerModel(services: nil, scheduler: scheduler,
                                           followUpEntry: HeyHelpiiChatHandOff(id: "a", kind: .cameBack, title: "A", createdAt: start))
        var attempts = 0
        model.isChatSessionOpen = { true }
        model.focusAttempt = { _ in attempts += 1; return true }
        model.viewAppeared()
        model.focusRequest = NotchComposerFocusRequest(id: 1, isPending: true)
        model.hostWindowAttached()
        scheduler.advance(to: 2)
        #expect(attempts == 0)
    }

    /// A follow-up composer does not open the session.
    @Test func focusingOpensTheChatSessionAndMovesTheCaret() {
        let services = RecordingServices()
        let scheduler = ManualScheduler()
        let model = NotchChatComposerModel(services: services, scheduler: scheduler)
        var focus: [Bool] = []
        var carets = 0
        model.focusDidChange = { focus.append($0) }
        model.caretToEnd = { carets += 1 }
        model.isFocused = true
        scheduler.advance(to: 0.1)
        #expect(services.opened == [.composerClick])
        #expect(focus == [true])
        #expect(carets == 2)
        model.isFocused = false
        #expect(focus == [true, false])

        let follow = NotchChatComposerModel(services: services, scheduler: ManualScheduler(),
                                            followUpEntry: HeyHelpiiChatHandOff(id: "a", kind: .cameBack, title: "A", createdAt: start))
        follow.isFocused = true
        #expect(services.opened == [.composerClick])
    }
}

@Suite struct NotchSentToRowsTests {
    private func msg(_ id: String, _ offset: TimeInterval, name: String? = nil, key: String? = nil, replaced: String? = nil, role: HeyHelpiiConversationMessage.Role = .user) -> HeyHelpiiConversationMessage {
        .init(id: id, role: role, content: id, createdAt: start + offset, replacedLocalID: replaced, sentToAgentName: name, sentToAgentTargetKey: key)
    }

    /// The newest message per target gets the live row after its status row; older ones get the status only.
    @Test func theNewestMessagePerTargetGetsTheLiveRow() {
        let rows = NotchChatTimeline.rows(.init(messages: [msg("a", 0, name: "Ada", key: "helpii:ada"), msg("b", 1, name: "Ada", key: "helpii:ada")],
                                                activeAgentTargetKeys: ["helpii:ada"], now: start + 90_000))
        #expect(rows.map(\.id) == ["a", "sent-to-a", "b", "sent-to-b", "sent-to-live-b"])
        #expect(rows.contains(.liveWork(targetKey: "helpii:ada", key: "sent-to-live-b")))
        #expect(rows.contains(.status("Sent to Ada", key: "sent-to-a")))
    }

    /// A newer hand-off row for the same work marks it seen, so no live row; the row id prefers `replacedLocalID`.
    @Test func aNewerHandOffTakesTheLiveRowAway() {
        let handOff = HeyHelpiiChatHandOff(id: "h", kind: .started, jobID: "j1", title: "Job", createdAt: start + 5)
        let rows = NotchChatTimeline.rows(.init(messages: [msg("a", 0, name: "Job", key: "job:j1", replaced: "local-a")], handOffs: [handOff],
                                                activeAgentTargetKeys: ["job:j1"], now: start + 90_000))
        #expect(rows.map(\.id) == ["a", "sent-to-local-a", "handoff-h"])
    }

    @Test func idleWorkGetsNoLiveRow() {
        let rows = NotchChatTimeline.rows(.init(messages: [msg("a", 0, name: "Ada", key: "helpii:ada")], now: start + 90_000))
        #expect(rows.map(\.id) == ["a", "sent-to-a"])
    }

    /// The last user message gets `Delivered` or `Read` only when it was not sent to an agent.
    @Test func noDeliveredRowUnderAMessageSentToAnAgent() {
        let rows = NotchChatTimeline.rows(.init(messages: [msg("a", 0, name: "Ada", key: "helpii:ada")], now: start + 100))
        #expect(!rows.map(\.id).contains("sent-status"))
    }
}

@MainActor @Suite struct NotchDocumentEntryTests {
    /// Newest first among finished returns, the one listing the standardized path; else the thread's.
    @Test func theDocumentsHandOffIsTheNewestFinishedReturnListingIt() {
        let store = HeyHelpiiChatHandOffs(persistence: MemoryPersistence())
        let old = store.recordCameBack(jobID: "a", title: "t", outcome: .finished, artifactEntries: ["/x/y.md"], threadID: "t-old")
        let failed = store.recordCameBack(jobID: "b", title: "t", outcome: .failed, artifactEntries: ["/x/y.md"], threadID: "t-failed")
        #expect(store.documentEntry(forPath: "/x/./y.md", threadID: nil)?.id == old?.id)
        #expect(failed != nil)
        let newer = store.recordCameBack(jobID: "c", title: "t", outcome: .finished, artifactEntries: ["/x/../x/y.md"], threadID: "t-new")
        #expect(store.documentEntry(forPath: "/x/y.md", threadID: nil)?.id == newer?.id)
    }

    @Test func withNoListingTheThreadOrItsJobMatches() {
        let store = HeyHelpiiChatHandOffs(persistence: MemoryPersistence())
        let byThread = store.recordCameBack(jobID: "a", title: "t", outcome: .finished, threadID: "t1")
        let byJob = store.recordCameBack(jobID: "j9", title: "t", outcome: .finished)
        store.recordStarted(jobID: "z", title: "t", threadID: "t2")
        #expect(store.documentEntry(forPath: "/none.md", threadID: nil) == nil)
        #expect(store.documentEntry(forPath: "/none.md", threadID: "t1")?.id == byThread?.id)
        #expect(store.documentEntry(forPath: "/none.md", threadID: "t9", jobIDForThread: { $0 == "t9" ? "j9" : nil })?.id == byJob?.id)
        #expect(store.documentEntry(forPath: "/none.md", threadID: "t2") == nil)  // A start is not a finished return.
    }
}

@Suite struct NotchSitesReadTests {
    /// Trimmed, lowercased, `www.` dropped, needs a dot, no repeats, at most 60.
    @Test func hostsAreNormalized() {
        #expect(HandOffRowRules.addingSitesRead([" WWW.Example.com ", "example.com", "localhost", "", "docs.swift.org"]) == ["example.com", "docs.swift.org"])
        let many = (0..<70).map { "h\($0).com" }
        #expect(HandOffRowRules.addingSitesRead(many).count == 60)
        #expect(HandOffRowRules.addingSitesRead(["b.com"], to: ["a.com"]) == ["a.com", "b.com"])
    }
}

@Suite struct NotchComposerFadeTests {
    @Test func theFadeIsDrawnOnBlackAndNotOnGlassAndKeepsItsHeight() {
        #expect(NotchHeyHelpiiComposerFade.opacity(glassIsActive: false) == 1)
        #expect(NotchHeyHelpiiComposerFade.opacity(glassIsActive: true) == 0)
        #expect(NotchHeyHelpiiComposerFade.height == 38)
    }
}
