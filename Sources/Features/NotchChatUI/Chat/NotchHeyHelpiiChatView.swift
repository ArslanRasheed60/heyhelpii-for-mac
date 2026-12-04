import HelpiiDesign
import NotchCore
import SwiftUI
import ViewersKit

@MainActor
public final class NotchChatViewModel: ObservableObject {
    public enum LoadState: Equatable, Sendable { case loading, failed, loaded }

    @Published public var loadState = LoadState.loaded
    @Published public var messages: [HeyHelpiiConversationMessage] = []
    @Published public var live: NotchLiveReply?
    @Published public var activeAgentTargetKeys: Set<String> = []
    @Published public private(set) var window = NotchChatWindow()
    @Published public private(set) var isWaitingForEarlierPage = false
    @Published public private(set) var earlierPagesLoadedCount = 0
    @Published public var isAwayFromBottom = false
    @Published public var focusedEntryID: String?
    @Published public var hasMoreOnServer = true

    public let handOffs: HeyHelpiiChatHandOffs
    public let composer: NotchChatComposerModel
    public weak var services: NotchChatServices?
    public weak var liveWork: NotchLiveWorkProviding?
    public var isInWindow = false
    public var openFullReply: (HeyHelpiiChatHandOff) -> Void = { _ in }
    private let clock: @MainActor () -> Date

    public init(handOffs: HeyHelpiiChatHandOffs, composer: NotchChatComposerModel, services: NotchChatServices?, liveWork: NotchLiveWorkProviding?, clock: @escaping @MainActor () -> Date = { Date() }) {
        self.handOffs = handOffs
        self.composer = composer
        self.services = services
        self.liveWork = liveWork
        self.clock = clock
    }

    public var allRows: [NotchChatRow] {
        NotchChatTimeline.rows(.init(messages: messages, handOffs: handOffs.entries, live: live, activeAgentTargetKeys: activeAgentTargetKeys, now: clock()))
    }

    public var shownRows: [NotchChatRow] {
        let rows = allRows
        return Array(rows[window.startIndex(rowIDs: rows.map(\.id))...])
    }

    public var hasEarlier: Bool { allRows.count > window.shownRowCount || hasMoreOnServer }

    public func loadEarlier(trigger: String) {
        guard !isWaitingForEarlierPage else { return }
        let source = window.loadEarlier(rowCount: allRows.count)
        if source == .server {
            guard hasMoreOnServer else { return }
            isWaitingForEarlierPage = true
            services?.loadEarlierPage()
        }
        earlierPagesLoadedCount += 1
        services?.telemetry("earlier_messages_loaded", ["trigger": trigger, "source": source.rawValue, "page_count": "\(earlierPagesLoadedCount)"])
    }

    /// The app calls this when a server page lands; the new rows come in through `messages`.
    public func earlierPageFinished(hasMore: Bool) {
        isWaitingForEarlierPage = false
        hasMoreOnServer = hasMore
        window.shownRowCount += NotchChatWindow.pageSize
    }

    public func captions(for message: HeyHelpiiConversationMessage) -> [NotchActionCaption] {
        services?.actionSummary(for: message).map(NotchActionCaption.parse(summary:)) ?? []
    }
}

public struct NotchHeyHelpiiChatView: View {
    @ObservedObject var model: NotchChatViewModel
    @ObservedObject var handOffs: HeyHelpiiChatHandOffs
    @ObservedObject var composer: NotchChatComposerModel
    @ViewState private var scrollRequest = 0

    public init(model: NotchChatViewModel) {
        self.model = model
        handOffs = model.handOffs
        composer = model.composer
    }

    private var composerBase: CGFloat { NotchChatComposerMetrics.baseReservedHeight + composer.extraHeight }

    public var body: some View {
        ZStack(alignment: .bottom) {
            content
                .padding(.bottom, composerBase)
            VStack(spacing: 0) {
                NotchHeyHelpiiComposerFade()
                NotchHeyHelpiiComposer(model: composer).accessibilityLabel("Ask HeyHelpii…")
            }
        }
        .overlay(alignment: .top) { NotchHeyHelpiiTopFade().opacity(HelpiiGlass.shared.isActive ? 0 : 1).allowsHitTesting(false) }
        .overlay(alignment: .bottomTrailing) {
            if model.isAwayFromBottom {
                Button {
                    scrollRequest += 1
                    model.services?.telemetry("chat_scroll_to_bottom", [:])
                } label: {
                    Image(systemName: "arrow.down")
                        .font(.system(size: 11, weight: .bold))
                        .frame(width: 28, height: 28)
                        .background(Circle().fill(Color.white.opacity(0.14)))
                }
                .buttonStyle(.plain)
                .padding(.trailing, 12)
                .padding(.bottom, composerBase + 8)
                .transition(.opacity.combined(with: .scale(scale: 0.8)))
            }
        }
        .animation(.easeOut(duration: 0.18), value: model.isAwayFromBottom)
    }

    @ViewBuilder private var content: some View {
        switch model.loadState {
        case .loading:
            ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
        case .failed:
            VStack(spacing: 8) {
                Text("Your conversation didn't load").font(.system(size: 14, weight: .semibold))
                Button { model.services?.retryLoadingConversation() } label: {
                    Text("Try again")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Color(red: 0.06, green: 0.16, blue: 0.36))
                        .padding(.horizontal, 14)
                        .frame(height: 28)
                        .background(Capsule().fill(Color.white))
                }
                .buttonStyle(.plain)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .loaded:
            if model.messages.isEmpty && handOffs.entries.isEmpty && model.live == nil {
                VStack(spacing: 8) {
                    Text("Say hi to HeyHelpii").font(.system(size: 15, weight: .semibold))
                    Text("Your chats show up here.").font(.system(size: 12)).multilineTextAlignment(.center)
                }
                .padding(24)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                timeline
            }
        }
    }

    private var timeline: some View {
        let rows = model.shownRows
        return ScrollViewReader { proxy in
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 0) {
                    if model.isWaitingForEarlierPage {
                        ProgressView().controlSize(.small).frame(maxWidth: .infinity)
                    } else if model.hasEarlier {
                        Button("Earlier messages") { model.loadEarlier(trigger: "button") }
                            .buttonStyle(.plain)
                            .font(.system(size: 11, weight: .medium))
                            .frame(maxWidth: .infinity)
                    }
                    ForEach(rows) { row in
                        NotchChatRowView(row: row, model: model, handOffs: handOffs)
                            .id(row.id)
                    }
                    Color.clear.frame(height: 1).id("notch-chat-bottom")
                }
                .animation(.spring(response: 0.34, dampingFraction: 0.86), value: rows.suffix(3).map(\.id))
                .frame(maxWidth: 500)
                .padding(.horizontal, 18)
                .frame(maxWidth: .infinity)
            }
            .defaultScrollAnchor(.bottom)
            .modifier(NotchChatScrollTracking(model: model))
            .onChange(of: scrollRequest) { _, _ in
                withAnimation(.easeInOut(duration: 0.35)) { proxy.scrollTo("notch-chat-bottom", anchor: .bottom) }
            }
            .onChange(of: model.focusedEntryID) { _, id in
                guard let id else { return }
                for delay in NotchChatScrollRules.focusRetries {
                    DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                        withAnimation(.easeInOut(duration: 0.3)) { proxy.scrollTo("handoff-\(id)", anchor: .top) }
                    }
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + NotchChatScrollRules.focusClear) {
                    if model.focusedEntryID == id { model.focusedEntryID = nil }
                }
            }
        }
    }
}

/// The three macOS 15 modifiers.
struct NotchChatScrollTracking: ViewModifier {
    let model: NotchChatViewModel

    func body(content: Content) -> some View {
        if #available(macOS 15, *) {
            content
                .defaultScrollAnchor(.bottom, for: .sizeChanges)
                .onScrollGeometryChange(for: Bool.self) { geometry in
                    NotchChatScrollRules.isAwayFromBottom(contentHeight: geometry.contentSize.height, bottomInset: geometry.contentInsets.bottom, offsetY: geometry.contentOffset.y, containerHeight: geometry.containerSize.height)
                } action: { _, away in
                    model.isAwayFromBottom = away
                }
                .onScrollGeometryChange(for: Bool.self) { geometry in
                    NotchChatScrollRules.isNearTop(offsetY: geometry.contentOffset.y, topInset: geometry.contentInsets.top)
                } action: { old, near in
                    if near && !old { model.loadEarlier(trigger: "scroll") }
                }
        } else {
            content
        }
    }
}

struct NotchChatRowView: View {
    let row: NotchChatRow
    let model: NotchChatViewModel
    let handOffs: HeyHelpiiChatHandOffs

    @ViewBuilder var body: some View {
        switch row {
        case .separator(let date):
            Text(date, format: .dateTime.weekday(.abbreviated).hour().minute())
                .font(.system(size: 10.5))
                .foregroundStyle(HomeSpaceTheme.secondary)
                .lineLimit(1)
                .frame(maxWidth: .infinity)
                .padding(.top, 12)
                .padding(.bottom, 4)
        case .message(let message, let isLast, let isFirst):
            NotchHeyHelpiiMessageRow(message: message, isLastOfRun: isLast, captions: model.captions(for: message)) { url in
                model.services?.telemetry("chat_sent_attachment_opened", [:])
                model.services?.open(url: url)
            }
            .padding(.top, isFirst ? 8 : 2)
            .transition(.asymmetric(
                insertion: .opacity.combined(with: .scale(scale: 0.92, anchor: message.role == .user ? .bottomTrailing : .bottomLeading)),
                removal: .opacity))
        case .handOff(let entry):
            handOffRow(entry)
                .padding(.top, 8)
                .padding(6)
                .background(RoundedRectangle(cornerRadius: 14).fill(model.focusedEntryID == entry.id ? HomeSpaceTheme.ink.opacity(0.06) : .clear))
                .padding(-6)
                .animation(.easeInOut(duration: 0.4), value: model.focusedEntryID)
        case .typing(let status):
            VStack(alignment: .leading, spacing: 4) {
                HomeSpaceTypingBubble()
                if let status {
                    Text(verbatim: status)
                        .font(.system(size: 10.5))
                        .foregroundStyle(HomeSpaceWindowTheme.tertiaryText)
                        .lineLimit(1)
                        .padding(.leading, 8)
                        .transition(.opacity)
                }
            }
            .padding(.top, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .animation(.easeOut(duration: 0.2), value: status)
            .transition(.opacity.combined(with: .scale(scale: 0.8, anchor: .bottomLeading)))
        case .status(let text, _):
            Text(text)
                .font(.system(size: 10.5))
                .lineLimit(1)
                .foregroundStyle(HomeSpaceTheme.secondary)
                .padding(.leading, 8)
                .padding(.top, 2)
                .frame(maxWidth: .infinity, alignment: .trailing)
                .contentTransition(.opacity)
                .animation(.easeOut(duration: 0.2), value: text)
        case .liveWork(let targetKey, _):
            NotchHeyHelpiiChatLiveWorkCard(steps: model.liveWork?.steps(for: targetKey) ?? [])
        }
    }

    @ViewBuilder private func handOffRow(_ entry: HeyHelpiiChatHandOff) -> some View {
        switch entry.kind {
        case .started, .cameBack:
            NotchHeyHelpiiChatHandOffRow(entry: entry, isNewest: handOffs.isNewestEntryForItsWork(entry), services: model.services, live: model.liveWork, openFullReply: model.openFullReply)
        case .text:
            NotchHeyHelpiiChatTextRow(entry: entry) { model.services?.copyToClipboard($0) }
        case .drawing:
            NotchHeyHelpiiChatDrawingRow(entry: entry, services: model.services, live: model.liveWork)
        }
    }
}


public struct NotchHeyHelpiiChatFullReply: View {
    let entry: HeyHelpiiChatHandOff
    let agentName: String
    let headerRowHeight: CGFloat
    @ObservedObject var composer: NotchChatComposerModel
    let close: () -> Void
    let publishHeight: (CGFloat) -> Void
    let services: NotchChatServices?
    @ViewState private var isCloseHovered = false

    public init(entry: HeyHelpiiChatHandOff, agentName: String, headerRowHeight: CGFloat = 32, composer: NotchChatComposerModel, services: NotchChatServices?, close: @escaping () -> Void, publishHeight: @escaping (CGFloat) -> Void) {
        self.entry = entry
        self.agentName = agentName
        self.headerRowHeight = headerRowHeight
        self.composer = composer
        self.services = services
        self.close = close
        self.publishHeight = publishHeight
    }

    /// Its first heading stays (only the chat's reply block drops it).
    private var markdown: String? { (entry.fullReply ?? entry.replyText).map(ReplyMarkdown.prepared) }

    /// 784 wide for wide text, else 500; the content is 24 narrower.
    static func contentWidth(markdown: String?) -> CGFloat { (NotchExpandedReplySizing.isWide(markdown) ? 784 : 500) - 24 }

    /// The task's title when there is one, else the work's; the work's title leads the line under it only when the two
    /// differ.
    static func titles(_ entry: HeyHelpiiChatHandOff) -> (title: String, subtitle: String) {
        let task = entry.taskTitle
        let prefix = (task != nil && task != entry.title) ? entry.title + "  ·  " : ""
        return (task ?? entry.title, prefix + HandOffRowRules.timeText(entry.createdAt))
    }

    public var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                Spacer(minLength: 0)
                Button(action: close) {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .bold))
                        .frame(width: 26, height: 26)
                        .background(Circle().fill(HomeSpaceTheme.ink.opacity(isCloseHovered ? 0.14 : 0)))
                }
                .buttonStyle(.plain)
                .onHover { isCloseHovered = $0 }
                .help("Back to the chat (esc)")
                .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 12)
            .frame(height: headerRowHeight)
            .padding(.top, 4)
            ScrollView(.vertical) {
                content
                    .background(GeometryReader { proxy in
                        Color.clear
                            .onAppear { publishHeight(proxy.size.height.rounded()) }
                            .onChange(of: proxy.size.height) { _, height in publishHeight(height.rounded()) }
                    })
            }
            VStack(spacing: 0) {
                Rectangle().fill(HomeSpaceTheme.ink.opacity(0.08)).frame(height: 1).padding(.horizontal, -18)
                NotchHeyHelpiiComposer(model: composer)
            }
            .padding(.horizontal, -18)
            .padding(.bottom, -6)
        }
        .padding(.top, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(HelpiiGlassAwareFill(Color.black, glassOpacity: 0))  // The notch's own glass shows under glass.
        .contentShape(Rectangle())
    }

    /// Title, the reply as a document, the files the work made, the sites it read, the turn's footer, then the
    /// follow-ups, 14 apart (the cards and the footer tuck 8 closer).
    var content: some View {
        let titles = Self.titles(entry)
        let followUps = services?.followUps(for: entry) ?? []
        return VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text(titles.title)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(HomeSpaceWindowTheme.primaryText)
                    .lineLimit(2)
                Text(verbatim: titles.subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(HomeSpaceWindowTheme.tertiaryText)
            }
            if let markdown {
                MarkdownViewerInlineDocument(markdown: markdown, baseDirectoryURL: nil)
            }
            if let artifacts = entry.artifactEntries, !artifacts.isEmpty {
                HelpiiFileCardRow(entries: artifacts) { path in
                    services?.telemetry("chat_artifact_opened", ["location": "full_reply", "artifact_kind": HandOffRowRules.artifactKind(path)])
                    services?.openDocument(path: path, threadID: entry.threadID)
                }
                .padding(.top, -8)
            }
            if let sites = entry.sitesRead, !sites.isEmpty {
                NotchHeyHelpiiChatSitesReadChip(hosts: sites, live: nil) { services?.open(url: $0) }
            }
            HomeSpaceCoworkTurnFooter(durationText: nil, finishedAt: entry.createdAt, copyText: entry.fullReply ?? entry.replyText ?? "")
                .padding(.top, -8)
            if !followUps.isEmpty {
                FlexWrapHStackLayout(horizontalSpacing: 6, verticalSpacing: 6) {
                    ForEach(Array(followUps.enumerated()), id: \.element) { index, text in
                        NotchHeyHelpiiChatFollowUpPill(text: text) {
                            services?.telemetry("chat_follow_up_suggestion", ["follow_up_index": "\(index)"])
                            services?.submitFollowUp(entry: entry, text: text, attachments: [], note: NotchChatProvisional.followUpSuggestionNote)
                        }
                    }
                }
            }
        }
        .frame(width: Self.contentWidth(markdown: markdown), alignment: .leading)
        .padding(.horizontal, 12)
        .padding(.top, 8)
        .padding(.bottom, 20)
        .frame(maxWidth: .infinity, alignment: .center)
    }
}

/// Document viewer shell. The renderer belongs to ViewersKit and comes in as `content`. The host passes that entry's
/// composer.
public struct NotchDocumentViewer<Content: View>: View {
    public static var mountDelay: TimeInterval { 0.38 }

    let path: String
    let composer: NotchChatComposerModel?
    let services: NotchChatServices?
    let close: () -> Void
    @ViewBuilder let content: (URL) -> Content
    @ViewState private var mayMountDocument = false

    public init(path: String, composer: NotchChatComposerModel?, services: NotchChatServices?, close: @escaping () -> Void, @ViewBuilder content: @escaping (URL) -> Content) {
        self.path = path
        self.composer = composer
        self.services = services
        self.close = close
        self.content = content
    }

    private var url: URL { URL(fileURLWithPath: path).standardized }

    public var body: some View {
        VStack(spacing: 0) {
            NotchDocumentViewerHeaderRow(url: url, services: services, close: close)
            Group {
                if mayMountDocument { content(url).id(path) } else { Color.clear }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(HomeSpaceTheme.card)
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.white.opacity(0.08), lineWidth: 1))
            .padding(.horizontal, 4)
            .padding(.top, 6)
            .padding(.bottom, 4)
            if let composer { NotchHeyHelpiiComposer(model: composer) }
        }
        .task {
            try? await Task.sleep(nanoseconds: UInt64(Self.mountDelay * 1_000_000_000))
            mayMountDocument = true
        }
    }
}

struct NotchDocumentViewerHeaderRow: View {
    let url: URL
    let services: NotchChatServices?
    let close: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Button { services?.open(url: url) } label: {
                HStack(spacing: 7) {
                    Image(systemName: "doc.text")
                        .font(.system(size: 9.5))
                        .frame(width: 18, height: 18)
                        .background(RoundedRectangle(cornerRadius: 5).fill(Color.white.opacity(0.08)))
                    Text(url.lastPathComponent).font(.system(size: 12.5)).lineLimit(1).truncationMode(.middle)
                    Text(url.deletingLastPathComponent().lastPathComponent).font(.system(size: 11.5)).foregroundStyle(HomeSpaceTheme.secondary).lineLimit(1)
                }
                .frame(maxWidth: 270, alignment: .leading)
            }
            .buttonStyle(.plain)
            Spacer(minLength: 0)
            iconButton("arrow.up.forward.app", help: "Open in its app") {
                services?.telemetry("document_open_in_app", [:])
                services?.open(url: url)
            }
            iconButton("folder", help: "Show in Finder") { services?.revealInFinder(url: url) }
            iconButton("xmark", help: "Close (esc)", action: close).keyboardShortcut(.cancelAction)
        }
    }

    private func iconButton(_ symbol: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 11, weight: .semibold)).frame(width: 26, height: 26)
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

/// The fade above the composer: messages sink into black as they reach it. It keeps its height either way, so the
/// composer does not move.
struct NotchHeyHelpiiComposerFade: View {
    static let height: CGFloat = 38
    @ObservedObject private var glass = HelpiiGlass.shared

    static func opacity(glassIsActive: Bool) -> Double { glassIsActive ? 0 : 1 }

    var body: some View {
        LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom)
            .frame(height: Self.height)
            .opacity(Self.opacity(glassIsActive: glass.isActive))
            .allowsHitTesting(false)
    }
}
