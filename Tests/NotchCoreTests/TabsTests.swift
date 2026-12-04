import CoreGraphics
import Foundation
import Testing
@testable import NotchCore

private let environment = FakeTabsEnvironment(documents: ["/exists.md"], replies: ["entry"])

@Suite("HelpiiNotchTabs")
struct TabsTests {
    @Test func enumStrings() {
        #expect(HelpiiNotchTab.allCases.map(\.name) == ["home", "chat", "settings", "document"])
        #expect(HelpiiNotchTab.allCases.map(\.title) == ["Home", "Chat", "Settings", "Document"])
        #expect(HelpiiNotchTab.allCases.map(\.symbolName) == [
            "house.fill", "bubble.left.and.bubble.right.fill", "gearshape.fill", "doc.text.fill",
        ])
        #expect(HelpiiNotchTab.settings.rawValue == 2)
        #expect(HelpiiNotchFullReplyOpenSource.allCases.map(\.rawValue) == ["show_more", "arc_card", "notch_card"])
        #expect(HelpiiNotchFullReplyCloseReason.allCases.map(\.rawValue) == ["escape", "close_button", "follow_up_sent", "expanded_to_window"])
    }

    @Test func selectIsNoOpWhenEqualAndLeavingChatDropsTheReply() {
        var tabs = HelpiiNotchTabs()
        tabs.select(.home)
        #expect(tabs.takeEvents().isEmpty)

        tabs.openFullReply(entryID: "entry", source: .arcCard, isOnAgentPeek: true)
        #expect(tabs.expandedReplyEntryID == "entry")
        _ = tabs.takeEvents()
        tabs.select(.settings)
        #expect(tabs.expandedReplyEntryID == nil)
        #expect(tabs.tabBeforeFullReply == nil)
        #expect(tabs.takeEvents() == [.tabSelected(.settings)])
    }

    @Test func showClearsTheReplyAndLeavesThePendingTab() {
        var tabs = HelpiiNotchTabs()
        tabs.openFullReply(entryID: "entry", source: nil, isOnAgentPeek: false)
        tabs.show(.chat, chatFocusEntryID: "focus")
        #expect(tabs.selected == .chat)
        #expect(tabs.chatFocusEntryID == "focus")
        #expect(tabs.expandedReplyEntryID == nil)
        #expect(tabs.tabBeforeFullReply == nil)
        #expect(tabs.pendingTab == .chat)
        #expect(tabs.pendingExpandedReplyEntryID == nil)
    }

    @Test func documentOpenSavesPlaceOnlyWhenOnPeek() {
        var onPeek = HelpiiNotchTabs()
        onPeek.select(.chat)
        onPeek.openFullReply(entryID: "entry", source: .showMore, isOnAgentPeek: true)
        onPeek.openDocument(path: "/exists.md", threadID: "t", isOnAgentPeek: true)
        #expect(onPeek.selected == .document)
        #expect(onPeek.tabBeforeDocument == .chat)
        #expect(onPeek.expandedReplyBeforeDocument?.entryID == "entry")
        #expect(onPeek.documentPath == "/exists.md")
        #expect(onPeek.documentThreadID == "t")
        #expect(onPeek.isDocumentChromeVisible(isOnAgentPeek: true))
        #expect(!onPeek.isDocumentChromeVisible(isOnAgentPeek: false))

        var closed = HelpiiNotchTabs()
        closed.select(.settings)
        closed.openDocument(path: "/exists.md", threadID: nil, isOnAgentPeek: false)
        #expect(closed.tabBeforeDocument == .home)
        #expect(closed.expandedReplyBeforeDocument == nil)
    }

    @Test func aSecondDocumentKeepsTheSavedPlace() {
        var tabs = HelpiiNotchTabs()
        tabs.select(.settings)
        tabs.openDocument(path: "/a", threadID: nil, isOnAgentPeek: true)
        tabs.openDocument(path: "/b", threadID: nil, isOnAgentPeek: true)
        #expect(tabs.tabBeforeDocument == .settings)
        #expect(tabs.documentPath == "/b")
    }

    @Test func documentCloseReturnsAndRestoresTheReply() {
        var tabs = HelpiiNotchTabs()
        tabs.select(.chat)
        tabs.openFullReply(entryID: "entry", source: nil, isOnAgentPeek: true)
        tabs.openDocument(path: "/d", threadID: nil, isOnAgentPeek: true)
        tabs.closeDocument()
        #expect(tabs.selected == .chat)
        #expect(tabs.expandedReplyEntryID == "entry")
        #expect(tabs.expandedReplyBeforeDocument == nil)

        var fromHome = HelpiiNotchTabs()
        fromHome.openDocument(path: "/d", threadID: nil, isOnAgentPeek: false)
        fromHome.closeDocument()
        #expect(fromHome.selected == .home)
    }

    @Test func fullReplyOpenWhileClosedSetsPending() {
        var tabs = HelpiiNotchTabs()
        tabs.select(.settings)
        tabs.openFullReply(entryID: "entry", source: nil, isOnAgentPeek: false)
        #expect(tabs.selected == .chat)
        #expect(tabs.expandedReplyEntryID == "entry")
        #expect(tabs.tabBeforeFullReply == .home)
        #expect(tabs.pendingTab == .chat)
        #expect(tabs.pendingExpandedReplyEntryID == "entry")
        #expect(tabs.takeEvents().contains(.fullReplyOpened(entryID: "entry", source: .notchCard)))
    }

    @Test func fullReplyOpenOnPeekRemembersWhereToReturn() {
        var fromSettings = HelpiiNotchTabs()
        fromSettings.select(.settings)
        fromSettings.openFullReply(entryID: "entry", source: nil, isOnAgentPeek: true)
        #expect(fromSettings.tabBeforeFullReply == .settings)
        #expect(fromSettings.pendingTab == nil)
        #expect(fromSettings.takeEvents().contains(.fullReplyOpened(entryID: "entry", source: .arcCard)))

        var fromChat = HelpiiNotchTabs()
        fromChat.select(.chat)
        fromChat.openFullReply(entryID: "entry", source: .showMore, isOnAgentPeek: true)
        #expect(fromChat.tabBeforeFullReply == nil)

        var fromDocument = HelpiiNotchTabs()
        fromDocument.openDocument(path: "/d", threadID: nil, isOnAgentPeek: true)
        fromDocument.openFullReply(entryID: "entry", source: .showMore, isOnAgentPeek: true)
        #expect(fromDocument.tabBeforeFullReply == .home)
    }

    @Test func fullReplyCloseReturns() {
        var tabs = HelpiiNotchTabs()
        tabs.select(.settings)
        tabs.openFullReply(entryID: "entry", source: nil, isOnAgentPeek: true)
        _ = tabs.takeEvents()
        tabs.closeFullReply(reason: .escape)
        #expect(tabs.expandedReplyEntryID == nil)
        #expect(tabs.selected == .settings)
        #expect(tabs.takeEvents() == [.fullReplyClosed(entryID: "entry", reason: .escape), .tabSelected(.settings)])

        var stay = HelpiiNotchTabs()
        stay.select(.chat)
        stay.openFullReply(entryID: "entry", source: nil, isOnAgentPeek: true)
        _ = stay.takeEvents()
        stay.closeFullReply(reason: nil)
        #expect(stay.selected == .chat)
        #expect(stay.takeEvents().isEmpty)
    }

    @Test func composerFocusCounter() {
        var tabs = HelpiiNotchTabs()
        tabs.requestComposerFocus()
        tabs.requestComposerFocus()
        #expect(tabs.composerFocusRequestID == 2)
        #expect(tabs.hasPendingComposerFocusRequest)
        tabs.clearPendingComposerFocusRequest()
        #expect(!tabs.hasPendingComposerFocusRequest)
    }

    // MARK: Restore

    @Test func opensOnHomeWithoutARememberedPlace() {
        var tabs = HelpiiNotchTabs()
        tabs.select(.settings)
        tabs.settingsSectionIndex = 4
        tabs.restoreOnOpen(ignoringPendingTab: true, now: t0, environment: environment)
        #expect(tabs.selected == .home)
        #expect(tabs.settingsSectionIndex == 0)
    }

    @Test func rememberedPlaceLivesFifteenMinutes() {
        var tabs = HelpiiNotchTabs()
        tabs.select(.settings)
        tabs.settingsSectionIndex = 3
        tabs.rememberOnClose(now: t0)
        #expect(tabs.rememberedPlace?.tab == .settings)

        var fresh = tabs
        fresh.select(.home)
        fresh.restoreOnOpen(ignoringPendingTab: true, now: at(899.9), environment: environment)
        #expect(fresh.selected == .settings)
        #expect(fresh.settingsSectionIndex == 3)

        var stale = tabs
        stale.restoreOnOpen(ignoringPendingTab: true, now: at(900), environment: environment)
        #expect(stale.selected == .home)
        #expect(stale.rememberedPlace == nil)
        #expect(stale.settingsSectionIndex == 0)
        #expect(HelpiiNotchTabs.rememberedPlaceLifetime == 900)
    }

    @Test func pendingTabWinsOnTheHoldPathAndIsIgnoredOnTheHoverPath() {
        var tabs = HelpiiNotchTabs()
        tabs.show(.settings, chatFocusEntryID: "focus")
        tabs.select(.home)
        var held = tabs
        held.restoreOnOpen(ignoringPendingTab: false, now: t0, environment: environment)
        #expect(held.selected == .settings)
        #expect(held.pendingTab == nil)
        #expect(held.chatFocusEntryID == nil)

        var hovered = tabs
        hovered.restoreOnOpen(ignoringPendingTab: true, now: t0, environment: environment)
        #expect(hovered.selected == .home)
        #expect(hovered.pendingTab == nil)
    }

    @Test func holdPathWithoutPendingReadsTheRememberedPlace() {
        var tabs = HelpiiNotchTabs()
        tabs.select(.settings)
        tabs.rememberOnClose(now: t0)
        tabs.select(.home)
        tabs.restoreOnOpen(ignoringPendingTab: false, now: at(10), environment: environment)
        #expect(tabs.selected == .settings)
    }

    @Test func pendingChatKeepsItsFocusEntryAndReply() {
        var tabs = HelpiiNotchTabs()
        tabs.openFullReply(entryID: "entry", source: nil, isOnAgentPeek: false)
        tabs.chatFocusEntryID = "focus"
        tabs.select(.home)
        tabs.restoreOnOpen(ignoringPendingTab: false, now: t0, environment: environment)
        #expect(tabs.selected == .chat)
        #expect(tabs.chatFocusEntryID == "focus")
        #expect(tabs.expandedReplyEntryID == "entry")
    }

    @Test func expandedReplyRestoresOnlyIfItStillResolves() {
        var tabs = HelpiiNotchTabs()
        tabs.select(.settings)
        tabs.openFullReply(entryID: "entry", source: nil, isOnAgentPeek: true)
        tabs.rememberOnClose(now: t0)
        #expect(tabs.rememberedPlace?.expandedReplyEntryID == "entry")
        #expect(tabs.rememberedPlace?.tabBeforeFullReply == .settings)

        var found = tabs
        found.select(.home)
        found.restoreOnOpen(ignoringPendingTab: true, now: at(1), environment: environment)
        #expect(found.selected == .chat)
        #expect(found.expandedReplyEntryID == "entry")
        #expect(found.tabBeforeFullReply == .settings)

        var gone = tabs
        gone.select(.home)
        gone.restoreOnOpen(ignoringPendingTab: true, now: at(1), environment: FakeTabsEnvironment())
        #expect(gone.selected == .chat)
        #expect(gone.expandedReplyEntryID == nil)
    }

    @Test func documentRestoresOnlyIfItStillExists() {
        var tabs = HelpiiNotchTabs()
        tabs.select(.settings)
        tabs.openDocument(path: "/exists.md", threadID: "t", isOnAgentPeek: true)
        tabs.leaveDocumentOnClose()
        #expect(tabs.selected == .settings)
        tabs.rememberOnClose(now: t0)
        #expect(tabs.rememberedPlace?.tab == .document)
        #expect(tabs.documentLeftOnClose == nil)

        var found = tabs
        found.select(.home)
        found.restoreOnOpen(ignoringPendingTab: true, now: at(1), environment: environment)
        #expect(found.selected == .document)
        #expect(found.documentPath == "/exists.md")
        #expect(found.documentThreadID == "t")
        #expect(found.tabBeforeDocument == .settings)

        var gone = tabs
        gone.select(.home)
        gone.restoreOnOpen(ignoringPendingTab: true, now: at(1), environment: FakeTabsEnvironment())
        #expect(gone.selected == .settings)
    }

    @Test func rememberOnCloseWhileStillOnDocumentBuildsItFromCurrentState() {
        var tabs = HelpiiNotchTabs()
        tabs.openDocument(path: "/exists.md", threadID: nil, isOnAgentPeek: true)
        tabs.rememberOnClose(now: t0)
        #expect(tabs.rememberedPlace?.tab == .document)
        #expect(tabs.rememberedPlace?.document?.path == "/exists.md")
    }

    @Test func rememberOnCloseClearsPending() {
        var tabs = HelpiiNotchTabs()
        tabs.show(.settings)
        tabs.rememberOnClose(now: t0)
        #expect(tabs.pendingTab == nil)
    }

    @Test func forgetsFlagDropsReplyAndDocumentOnClose() {
        var tabs = HelpiiNotchTabs()
        tabs.select(.chat)
        tabs.openFullReply(entryID: "entry", source: nil, isOnAgentPeek: true)
        tabs.forgetsReplyAndDocumentOnClose = true
        _ = tabs.takeEvents()
        tabs.rememberOnClose(now: t0)
        #expect(!tabs.forgetsReplyAndDocumentOnClose)
        #expect(tabs.expandedReplyEntryID == nil)
        #expect(tabs.rememberedPlace?.tab == .home)
        #expect(tabs.rememberedPlace?.document == nil)
        #expect(tabs.takeEvents() == [.fullReplyClosed(entryID: "entry", reason: .expandedToWindow)])
    }

    @Test func forgetsFlagSkipsSavingTheDocumentOnLeave() {
        var tabs = HelpiiNotchTabs()
        tabs.openDocument(path: "/d", threadID: nil, isOnAgentPeek: true)
        tabs.forgetsReplyAndDocumentOnClose = true
        tabs.leaveDocumentOnClose()
        #expect(tabs.documentLeftOnClose == nil)
        #expect(tabs.selected == .home)
    }

    @Test func restoreClearsTheForgetsFlag() {
        var tabs = HelpiiNotchTabs()
        tabs.forgetsReplyAndDocumentOnClose = true
        tabs.restoreOnOpen(ignoringPendingTab: true, now: t0, environment: environment)
        #expect(!tabs.forgetsReplyAndDocumentOnClose)
    }

    @Test func showChatForSession() {
        var closed = HelpiiNotchTabs()
        closed.showChatForSession(wasOnAgentPeek: false)
        #expect(closed.selected == .chat)
        #expect(closed.pendingTab == .chat)

        var open = HelpiiNotchTabs()
        open.showChatForSession(wasOnAgentPeek: true)
        #expect(open.selected == .chat)
        #expect(open.pendingTab == nil)
    }
}
