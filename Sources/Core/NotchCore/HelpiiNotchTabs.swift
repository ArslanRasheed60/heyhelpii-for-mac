import CoreGraphics
import Foundation

public enum HelpiiNotchTab: UInt8, Hashable, Sendable, CaseIterable {
    case home = 0
    case chat = 1
    case settings = 2
    case document = 3

    /// Raw names, also the analytics suffix in `tab_<raw>`.
    public var name: String {
        switch self {
        case .home: "home"
        case .chat: "chat"
        case .settings: "settings"
        case .document: "document"
        }
    }

    public var title: String {
        switch self {
        case .home: "Home"
        case .chat: "Chat"
        case .settings: "Settings"
        case .document: "Document"
        }
    }

    public var symbolName: String {
        switch self {
        case .home: "house.fill"
        case .chat: "bubble.left.and.bubble.right.fill"
        case .settings: "gearshape.fill"
        case .document: "doc.text.fill"
        }
    }
}

public enum HelpiiNotchFullReplyOpenSource: String, Hashable, Sendable, CaseIterable {
    case showMore = "show_more"
    case arcCard = "arc_card"
    case notchCard = "notch_card"
}

public enum HelpiiNotchFullReplyCloseReason: String, Hashable, Sendable, CaseIterable {
    case escape
    case closeButton = "close_button"
    case followUpSent = "follow_up_sent"
    case expandedToWindow = "expanded_to_window"
}

/// What restoring a remembered place needs from the outside world.
public protocol HelpiiNotchTabsEnvironment: Sendable {
    func documentExists(atPath path: String) -> Bool
    /// The hand-off store still resolves this reply entry.
    func replyEntryExists(_ entryID: String) -> Bool
}

/// Analytics hook points, inert unless the app drains them.
public enum HelpiiNotchTabsEvent: Equatable, Sendable {
    case tabSelected(HelpiiNotchTab)
    case documentOpened
    case fullReplyOpened(entryID: String, source: HelpiiNotchFullReplyOpenSource)
    case fullReplyClosed(entryID: String, reason: HelpiiNotchFullReplyCloseReason)
}

/// `HelpiiNotchTabs`: which tab the single `agentPeek` event shows.
public struct HelpiiNotchTabs: Equatable, Sendable {
    /// Lifetime of a remembered place.
    public static let rememberedPlaceLifetime: TimeInterval = 900

    public struct ExpandedReply: Equatable, Sendable {
        public var entryID: String
        public var tabBeforeFullReply: HelpiiNotchTab?
    }

    public struct RememberedDocument: Equatable, Sendable {
        public var path: String
        public var threadID: String?
        public var tabBefore: HelpiiNotchTab
        public var expandedReplyBefore: ExpandedReply?
    }

    public struct RememberedPlace: Equatable, Sendable {
        public var tab: HelpiiNotchTab
        public var expandedReplyEntryID: String?
        public var tabBeforeFullReply: HelpiiNotchTab?
        public var document: RememberedDocument?
        public var closedAt: Date
    }

    public private(set) var selected: HelpiiNotchTab = .home
    public var chatFocusEntryID: String?
    public private(set) var expandedReplyEntryID: String?
    public var fullReplyContentHeight: CGFloat?
    /// Index into the settings sections; 0 is the first case.
    public var settingsSectionIndex = 0
    public private(set) var documentPath: String?
    public private(set) var documentThreadID: String?
    public private(set) var tabBeforeDocument: HelpiiNotchTab = .home
    public private(set) var expandedReplyBeforeDocument: ExpandedReply?
    public var composerDraftText = ""
    public var composerDraftAttachmentURLs: [URL] = []
    public private(set) var composerFocusRequestID = 0
    public private(set) var hasPendingComposerFocusRequest = false
    public private(set) var pendingTab: HelpiiNotchTab?
    public private(set) var pendingExpandedReplyEntryID: String?
    public private(set) var tabBeforeFullReply: HelpiiNotchTab?
    public private(set) var rememberedPlace: RememberedPlace?
    public private(set) var documentLeftOnClose: RememberedDocument?
    public var forgetsReplyAndDocumentOnClose = false
    private var events: [HelpiiNotchTabsEvent] = []

    public init() {}

    public mutating func takeEvents() -> [HelpiiNotchTabsEvent] {
        defer { events = [] }
        return events
    }

    /// Leaving chat always drops the expanded reply.
    public mutating func select(_ tab: HelpiiNotchTab) {
        guard selected != tab else { return }
        selected = tab
        if tab != .chat {
            expandedReplyEntryID = nil
            tabBeforeFullReply = nil
        }
        events.append(.tabSelected(tab))
    }

    /// Selects now and leaves `tab` pending for the next non-hover open.
    public mutating func show(_ tab: HelpiiNotchTab, chatFocusEntryID: String? = nil) {
        pendingTab = tab
        pendingExpandedReplyEntryID = nil
        tabBeforeFullReply = nil
        self.chatFocusEntryID = chatFocusEntryID
        expandedReplyEntryID = nil
        select(tab)
    }

    /// Chat opens through `show` when the notch was closed, and directly when it was already on peek.
    public mutating func showChatForSession(wasOnAgentPeek: Bool) {
        if wasOnAgentPeek {
            chatFocusEntryID = nil
            expandedReplyEntryID = nil
            tabBeforeFullReply = nil
            select(.chat)
        } else {
            show(.chat)
        }
    }

    /// The presenter's `openDocument` also sets `isNotchDocumentOpen`.
    public mutating func openDocument(path: String, threadID: String?, isOnAgentPeek: Bool) {
        if selected != .document {
            tabBeforeDocument = isOnAgentPeek ? selected : .home
            if isOnAgentPeek, selected == .chat, let entryID = expandedReplyEntryID {
                expandedReplyBeforeDocument = ExpandedReply(entryID: entryID, tabBeforeFullReply: tabBeforeFullReply)
            } else {
                expandedReplyBeforeDocument = nil
            }
        }
        documentPath = path
        documentThreadID = threadID
        show(.document)
        events.append(.documentOpened)
    }

    /// The presenter's `closeDocument` also clears `isNotchDocumentOpen`.
    public mutating func closeDocument() {
        if selected == .document {
            let target = tabBeforeDocument == .document ? HelpiiNotchTab.home : tabBeforeDocument
            select(target)
            if target == .chat, let saved = expandedReplyBeforeDocument {
                expandedReplyEntryID = saved.entryID
                tabBeforeFullReply = saved.tabBeforeFullReply
            }
        }
        expandedReplyBeforeDocument = nil
    }

    public func isDocumentChromeVisible(isOnAgentPeek: Bool) -> Bool {
        selected == .document && isOnAgentPeek
    }

    /// The direct set carries no analytics event.
    public mutating func leaveDocumentOnClose() {
        if selected == .document {
            if let path = documentPath, !forgetsReplyAndDocumentOnClose {
                documentLeftOnClose = RememberedDocument(
                    path: path,
                    threadID: documentThreadID,
                    tabBefore: tabBeforeDocument,
                    expandedReplyBefore: expandedReplyBeforeDocument
                )
            }
            selected = tabBeforeDocument == .document ? .home : tabBeforeDocument
        }
        expandedReplyBeforeDocument = nil
    }

    /// Tabs half; the presenter's `openFullReply` also runs its peek request. A reply that opens in a window instead is
    /// the caller's check, before calling this.
    public mutating func openFullReply(
        entryID: String,
        source: HelpiiNotchFullReplyOpenSource?,
        isOnAgentPeek: Bool
    ) {
        let tabBefore = tabToReturnToFromFullReply(isOnAgentPeek: isOnAgentPeek)
        events.append(.fullReplyOpened(entryID: entryID, source: source ?? (isOnAgentPeek ? .arcCard : .notchCard)))
        pendingTab = isOnAgentPeek ? nil : .chat
        pendingExpandedReplyEntryID = isOnAgentPeek ? nil : entryID
        chatFocusEntryID = nil
        select(.chat)
        tabBeforeFullReply = tabBefore
        expandedReplyEntryID = entryID
    }

    private func tabToReturnToFromFullReply(isOnAgentPeek: Bool) -> HelpiiNotchTab? {
        guard isOnAgentPeek else { return .home }
        switch selected {
        case .chat: return nil
        case .document: return .home
        default: return selected
        }
    }

    /// A nil reason skips analytics.
    public mutating func closeFullReply(reason: HelpiiNotchFullReplyCloseReason?) {
        if let reason, let entryID = expandedReplyEntryID {
            events.append(.fullReplyClosed(entryID: entryID, reason: reason))
        }
        let previous = tabBeforeFullReply
        tabBeforeFullReply = nil
        expandedReplyEntryID = nil
        if let previous { select(previous) }
    }

    public mutating func requestComposerFocus() {
        hasPendingComposerFocusRequest = true
        composerFocusRequestID += 1
    }

    public mutating func clearPendingComposerFocusRequest() {
        hasPendingComposerFocusRequest = false
    }

    /// Runs when the published presentation leaves `agentPeek`.
    public mutating func rememberOnClose(now: Date) {
        if forgetsReplyAndDocumentOnClose {
            forgetsReplyAndDocumentOnClose = false
            if let entryID = expandedReplyEntryID {
                events.append(.fullReplyClosed(entryID: entryID, reason: .expandedToWindow))
            }
            expandedReplyEntryID = nil
            tabBeforeFullReply = nil
            documentLeftOnClose = nil
            rememberedPlace = RememberedPlace(tab: .home, closedAt: now)
        } else {
            let document = documentLeftOnClose ?? currentDocumentForRemembering
            documentLeftOnClose = nil
            let onChat = selected == .chat
            rememberedPlace = RememberedPlace(
                tab: document != nil ? .document : selected,
                expandedReplyEntryID: onChat ? expandedReplyEntryID : nil,
                tabBeforeFullReply: onChat ? tabBeforeFullReply : nil,
                document: document,
                closedAt: now
            )
        }
        pendingTab = nil
        pendingExpandedReplyEntryID = nil
    }

    private var currentDocumentForRemembering: RememberedDocument? {
        guard selected == .document, let path = documentPath else { return nil }
        return RememberedDocument(
            path: path,
            threadID: documentThreadID,
            tabBefore: tabBeforeDocument,
            expandedReplyBefore: expandedReplyBeforeDocument
        )
    }

    /// The hover path passes true and the hold path false. With false, a pending tab wins; with no pending tab both
    /// paths read the remembered place. So the panel opens on Home unless a place younger than 15 minutes exists.
    public mutating func restoreOnOpen(ignoringPendingTab: Bool, now: Date, environment: some HelpiiNotchTabsEnvironment) {
        forgetsReplyAndDocumentOnClose = false
        if !ignoringPendingTab, let pending = pendingTab {
            pendingTab = nil
            if pending != .chat { chatFocusEntryID = nil }
            expandedReplyEntryID = pendingExpandedReplyEntryID
            pendingExpandedReplyEntryID = nil
            if expandedReplyEntryID == nil { tabBeforeFullReply = nil }
            selected = pending
            return
        }

        pendingTab = nil
        pendingExpandedReplyEntryID = nil
        chatFocusEntryID = nil
        guard let place = rememberedPlace, now.timeIntervalSince(place.closedAt) < Self.rememberedPlaceLifetime else {
            rememberedPlace = nil
            settingsSectionIndex = 0
            expandedReplyEntryID = nil
            tabBeforeFullReply = nil
            selected = .home
            return
        }

        if place.tab == .document, let document = place.document, environment.documentExists(atPath: document.path) {
            documentPath = document.path
            documentThreadID = document.threadID
            tabBeforeDocument = document.tabBefore
            expandedReplyBeforeDocument = document.expandedReplyBefore
            expandedReplyEntryID = nil
            tabBeforeFullReply = nil
            selected = .document
            return
        }

        var resolved = place.tab
        if resolved == .document {
            resolved = place.document?.tabBefore ?? .home
            if resolved == .document { resolved = .home }
        }
        if resolved == .chat, let entryID = place.expandedReplyEntryID, environment.replyEntryExists(entryID) {
            expandedReplyEntryID = entryID
            tabBeforeFullReply = place.tabBeforeFullReply
        } else {
            expandedReplyEntryID = nil
            tabBeforeFullReply = nil
        }
        selected = resolved
    }
}

private extension HelpiiNotchTabs.RememberedPlace {
    init(tab: HelpiiNotchTab, closedAt: Date) {
        self.init(tab: tab, expandedReplyEntryID: nil, tabBeforeFullReply: nil, document: nil, closedAt: closedAt)
    }
}
