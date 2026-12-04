import AppKit
import HelpiiDesign
import SwiftUI
import ViewersKit

/// Same geometry for main, helpii and job threads.
struct HeyHelpiiWindowColumnHeader: View {
    /// " · Gmail, Slack" after a Helpii's role.
    static func appsText(_ names: [String]) -> String? {
        names.isEmpty ? nil : "· " + names.joined(separator: ", ")
    }

    var key: String
    var title: String
    var subtitle: String
    var subtitleColor: Color = WindowInk.secondary
    var symbolName: String
    var glyph: HelpiiHandoffGlyph?
    /// A job's kind, before the subtitle.
    var kindSymbolName: String? = nil
    /// A Helpii's used apps, after the subtitle.
    var dataSourceNames: [String] = []
    var sidebarShown: Bool
    /// The agent of this chat is at work: its face shows it.
    var isBusy = false
    var changeLook: ((String) -> Void)? = nil
    var archive: ((String) -> Void)? = nil
    var pin: ((String) -> Void)? = nil
    var isPinned = false

    var body: some View {
        HStack(spacing: 10) {
            WindowAgentAvatar(
                key: key, name: title, symbolName: symbolName, glyph: glyph, size: 22, isWorking: isBusy, changeLook: changeLook, archive: archive, pin: pin,
                isPinned: isPinned)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(WindowInk.primary)
                    .lineLimit(1)
                HStack(spacing: 4) {
                    if let kindSymbolName {
                        Image(systemName: kindSymbolName)
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(WindowInk.secondary)
                    }
                    Text(subtitle)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(subtitleColor)
                        .lineLimit(1)
                    if let apps = Self.appsText(dataSourceNames) {
                        Text(apps)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(WindowInk.secondary)
                            .lineLimit(1)
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.leading, HeyHelpiiWindowGeometry.titleLeading(sidebarShown: sidebarShown))
        .padding(.trailing, 12)
        .frame(height: HeyHelpiiWindowMetrics.columnHeaderHeight)
        .frame(maxWidth: .infinity)
        .background(HeyHelpiiWindowDragArea())
        .overlay(alignment: .bottom) { WindowHairline() }
    }
}

struct HeyHelpiiWindowConversation: View {
    var thread: HeyHelpiiWindowThreadContent
    @ObservedObject var model: HeyHelpiiWindowModel
    @ObservedObject var viewModel: HeyHelpiiWindowViewModel
    var actions: HeyHelpiiWindowActions
    var analytics: HeyHelpiiWindowAnalytics

    @ViewState private var composerHeight: CGFloat = 60

    var body: some View {
        VStack(spacing: 0) {
            HeyHelpiiWindowColumnHeader(
                key: thread.key,
                title: thread.title,
                subtitle: thread.subtitle,
                symbolName: thread.symbolName,
                glyph: thread.glyph,
                kindSymbolName: thread.kindSymbolName,
                dataSourceNames: thread.dataSourceNames,
                sidebarShown: model.isSidebarShown,
                isBusy: thread.isBusy,
                changeLook: { [actions] in actions.changeLook(slug: $0) },
                archive: { [actions] in actions.archiveHelpii(slug: $0) },
                pin: { [actions] in actions.togglePin(slug: $0) },
                isPinned: thread.isPinned
            )
            ZStack(alignment: .bottom) {
                HeyHelpiiWindowTranscript(
                    rows: rows,
                    didFinishLoading: thread.didFinishLoading,
                    bottomRoom: composerHeight,
                    now: viewModel.now,
                    calendar: viewModel.calendar,
                    openDocument: { path, threadID in
                        openDocument(path, threadID: threadID)
                    },
                    openThread: { key in model.select(key) },
                    baseDirectoryPath: thread.baseDirectoryPath,
                    analytics: analytics
                )
                if HeyHelpiiWindowFirstAsks.shows(thread, pendingCount: model.pendingSent(forKey: thread.key, now: viewModel.now()).count) {
                    HeyHelpiiWindowFirstAsksList(asks: thread.firstAsks, pick: pickFirstAsk)
                        .padding(.bottom, composerHeight + 12)
                        .transition(.opacity)
                }
                HeyHelpiiWindowComposer(
                    thread: thread,
                    model: model,
                    talkKeyLabel: viewModel.talkKeyLabel,
                    now: viewModel.now,
                    actions: actions,
                    analytics: analytics
                )
                .background(GeometryReader { proxy in
                    Color.clear.preference(key: ComposerHeightKey.self, value: proxy.size.height)
                })
            }
            .onPreferenceChange(ComposerHeightKey.self) { composerHeight = $0 }
        }
    }

    private var rows: [HeyHelpiiWindowRow] {
        let live: (id: UUID, turn: HeyHelpiiWindowTurn)? = {
            guard let turn = thread.liveTurn, let id = thread.liveTurnID else { return nil }
            return (id, turn)
        }()
        return HeyHelpiiWindowThreadRows.build(
            stored: thread.turns,
            live: live,
            pending: model.pendingSent(forKey: thread.key, now: viewModel.now()),
            handOffs: thread.handOffs,
            acknowledgedSteers: thread.acknowledgedSteers,
            fileChanges: thread.fileChanges
        )
    }

    /// As the composer's send (`Composer.send`), with the request's text.
    private func pickFirstAsk(_ ask: String) {
        guard let plan = HeyHelpiiWindowSendPlan(rawText: ask, files: [], target: thread.sendTarget, input: .typed) else { return }
        let date = viewModel.now()
        model.appendPendingSent(HeyHelpiiWindowPendingSent(text: plan.text, files: [], sentAt: date), forKey: thread.key, now: date)
        analytics.record(action: HeyHelpiiWindowAnalyticsAction.messageSent, properties: ["has_files": "false"])
        actions.send(plan, key: thread.key)
    }

    private func openDocument(_ path: String, threadID: String?) {
        withAnimation(HeyHelpiiWindowAnimation.columns) {
            model.requestOpenDocument(path: path, threadID: threadID)
        }
    }
}

private struct ComposerHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

/// Reply rows hold 0.9 of the column.
struct HeyHelpiiWindowLeadingFractionLayout: Layout {
    var fraction: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 0
        let inner = ProposedViewSize(width: width * fraction, height: proposal.height)
        let height = subviews.map { $0.sizeThatFits(inner).height }.max() ?? 0
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let inner = ProposedViewSize(width: bounds.width * fraction, height: bounds.height)
        for subview in subviews {
            subview.place(at: bounds.origin, anchor: .topLeading, proposal: inner)
        }
    }
}

struct HeyHelpiiWindowTranscript: View {
    static let bottomID = "heyHelpiiWindowBottom"

    var rows: [HeyHelpiiWindowRow]
    var didFinishLoading: Bool
    var bottomRoom: CGFloat
    var now: () -> Date
    var calendar: Calendar
    var openDocument: (String, String?) -> Void
    var openThread: (String) -> Void = { _ in }
    var baseDirectoryPath: String?
    var analytics: HeyHelpiiWindowAnalytics

    @ViewState private var shownRowCount = HeyHelpiiWindowThreadRows.initialShownRowCount
    @ViewState private var isAwayFromBottom = false
    /// `__scrollToBottomRequestID`: each new value jumps to the newest row.
    @ViewState private var scrollToBottomRequestID = 0
    /// A new value plays the sent ring on the jump button (`HomeSpaceScrollToBottomButton.sentPulseID`).
    @ViewState private var sentPulseID: UUID?

    enum SendEffect: Equatable { case jumpToNewest, ringOnTheJumpButton }

    /// What the person's own send does to the transcript. At the bottom it follows the new row. Scrolled up, the view
    /// stays where they are reading and the jump button's ring confirms the send.
    static func sendEffect(isAwayFromBottom: Bool) -> SendEffect {
        isAwayFromBottom ? .ringOnTheJumpButton : .jumpToNewest
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical) {
                VStack(spacing: 0) {
                    content
                        .frame(maxWidth: HeyHelpiiWindowMetrics.transcriptMaxWidth, alignment: .leading)
                        .padding(.horizontal, 24)
                        .padding(.top, 18)
                        .frame(maxWidth: .infinity)
                    Color.clear
                        .frame(height: bottomRoom)
                        .id(Self.bottomID)
                        .onAppear { isAwayFromBottom = false }
                        .onDisappear { isAwayFromBottom = true }
                }
            }
            .scrollIndicators(.automatic)
            .modifier(HeyHelpiiWindowFollowsNewestWhileAtBottom())
            .modifier(BottomFadeModifier(bottomInset: bottomRoom))
            .overlay(alignment: .bottomTrailing) {
                if isAwayFromBottom {
                    HomeSpaceScrollToBottomButton(sentPulseID: sentPulseID) {
                        analytics.record(action: HeyHelpiiWindowAnalyticsAction.chatScrollToBottom, properties: [:])
                        withAnimation(.easeInOut(duration: 0.35)) {
                            proxy.scrollTo(Self.bottomID, anchor: .bottom)
                        }
                    }
                    .padding(.trailing, 18)
                    .padding(.bottom, bottomRoom + 8)
                    .transition(.opacity.combined(with: .scale(scale: 0.8)))
                }
            }
            .animation(.easeOut(duration: 0.18), value: isAwayFromBottom)
            .onChange(of: rows.count) { _, _ in
                if !isAwayFromBottom {
                    if #unavailable(macOS 15) { proxy.scrollTo(Self.bottomID, anchor: .bottom) }
                }
            }
            // A chat opens on its newest row (seen live: the window opened at the top of its last 40 rows). The person's own send
            // jumps there when they are at the bottom; scrolled up, it rings the jump button instead.
            .onAppear { scrollToBottomRequestID += 1 }
            .onChange(of: HeyHelpiiWindowThreadRows.lastSentRowID(rows)) { old, new in
                guard new != nil, new != old else { return }
                switch Self.sendEffect(isAwayFromBottom: isAwayFromBottom) {
                case .jumpToNewest: scrollToBottomRequestID += 1
                case .ringOnTheJumpButton: sentPulseID = UUID()
                }
            }
            .onChange(of: isAwayFromBottom) { _, away in
                // Back at the bottom the pulse is spent: the next time the button shows it is plain.
                if !away { sentPulseID = nil }
            }
            .onChange(of: scrollToBottomRequestID) { previous, _ in
                // Programmatic jump `withAnimation(easeInOut 0.35)`; the first one, on open, lands without animation.
                DispatchQueue.main.async {
                    if previous == 0 {
                        proxy.scrollTo(Self.bottomID, anchor: .bottom)
                    } else {
                        withAnimation(.easeInOut(duration: 0.35)) { proxy.scrollTo(Self.bottomID, anchor: .bottom) }
                    }
                }
            }
        }
    }

    private var content: some View {
        let visible = HeyHelpiiWindowThreadRows.visibleRows(rows, shownRowCount: shownRowCount)
        return LazyVStack(alignment: .leading, spacing: 10) {
            if HeyHelpiiWindowThreadRows.hasEarlierRows(rows, shownRowCount: shownRowCount) {
                earlierChip
            }
            if rows.isEmpty, didFinishLoading {
                Text(HeyHelpiiWindowCopy.emptyThread)
                    .font(.system(size: 12))
                    .foregroundStyle(WindowInk.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 40)
            }
            ForEach(visible) { row in
                HeyHelpiiWindowRowView(
                    row: row,
                    now: now,
                    calendar: calendar,
                    openDocument: openDocument,
                    openThread: openThread,
                    baseDirectoryPath: baseDirectoryPath,
                    analytics: analytics
                )
                .equatable()
            }
        }
    }

    private var earlierChip: some View {
        Button {
            analytics.record(action: HeyHelpiiWindowAnalyticsAction.chatEarlier, properties: [:])
            shownRowCount += HeyHelpiiWindowThreadRows.earlierStep
        } label: {
            Text(HeyHelpiiWindowCopy.earlierMessages)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(WindowInk.secondary)
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
                .background(Capsule().fill(WindowInk.primary.opacity(0.07)))
        }
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity)
        .padding(.bottom, 4)
    }
}

/// `defaultScrollAnchor(.bottom, for: .sizeChanges)` from macOS 15; older systems follow by `scrollTo`.
struct HeyHelpiiWindowFollowsNewestWhileAtBottom: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 15, *) {
            content.defaultScrollAnchor(.bottom, for: .sizeChanges)
        } else {
            content
        }
    }
}

struct BottomFade: View {
    var bottomInset: CGFloat

    var body: some View {
        VStack(spacing: 0) {
            LinearGradient(
                colors: [HomeSpaceWindowTheme.mainCardSurface.opacity(0), HomeSpaceWindowTheme.mainCardSurface],
                startPoint: .top,
                endPoint: .bottom
            )
            .frame(height: 38)
            HomeSpaceWindowTheme.mainCardSurface.frame(height: bottomInset)
        }
        .allowsHitTesting(false)
    }
}

/// The black look paints `BottomFade` over the messages. Under glass there is no solid colour to paint, so the messages
/// themselves fade out over the same 38 points and are hidden under the composer.
struct BottomFadeModifier: ViewModifier {
    var bottomInset: CGFloat
    @ObservedObject private var glass = HelpiiGlass.shared

    func body(content: Content) -> some View {
        if glass.isActive {
            content.mask {
                VStack(spacing: 0) {
                    Color.black
                    LinearGradient(colors: [.black, .black.opacity(0)], startPoint: .top, endPoint: .bottom).frame(height: 38)
                    Color.clear.frame(height: bottomInset)
                }
            }
        } else {
            content.overlay(alignment: .bottom) { BottomFade(bottomInset: bottomInset) }
        }
    }
}

/// Equatable on the row so the lazy stack diffs stably.
struct HeyHelpiiWindowRowView: View, Equatable {
    @Environment(\.heyHelpiiWindowTurnCost) private var turnCost
    var row: HeyHelpiiWindowRow
    var now: () -> Date
    var calendar: Calendar
    var openDocument: (String, String?) -> Void
    var openThread: (String) -> Void = { _ in }
    var baseDirectoryPath: String?
    var analytics: HeyHelpiiWindowAnalytics

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool { lhs.row == rhs.row && lhs.baseDirectoryPath == rhs.baseDirectoryPath }

    var body: some View {
        switch row.kind {
        case .dateSeparator(let date):
            let parts = HeyHelpiiWindowFormat.dateSeparator(date, now: now(), calendar: calendar)
            (Text(parts.day).fontWeight(.medium) + Text(parts.time))
                .font(.system(size: 11))
                .foregroundStyle(WindowInk.secondary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
        case .sent(let text):
            HStack(spacing: 0) {
                Spacer(minLength: 60)
                HomeSpaceMessageBubble(text: text, isOutgoing: true)
            }
            .padding(.vertical, 6)
        case .sentFiles(let files):
            HStack(spacing: 8) {
                Spacer(minLength: 60)
                ForEach(files, id: \.self) { path in
                    Button {
                        analytics.record(action: HeyHelpiiWindowAnalyticsAction.sentAttachmentOpened, properties: [:])
                        openDocument(path, nil)
                    } label: {
                        AttachmentThumbnail(path: path)
                    }
                    .buttonStyle(.plain)
                    .help((path as NSString).lastPathComponent)
                }
            }
        case .reply(let text):
            // The inline markdown document, stored and live replies alike, in a leading 0.9 column, full width,
            // leading; no padding of its own.
            HeyHelpiiWindowLeadingFractionLayout(fraction: 0.9) {
                MarkdownViewerInlineDocument(markdown: text, baseDirectoryURL: baseDirectoryPath.map { URL(fileURLWithPath: $0) })
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        case .files(let files, let threadID):
            // The vertical 4 is the file row's.
            HelpiiFileCardRow(entries: files) { openDocument($0, threadID) }
                .padding(.vertical, 4)
        case .footer(let duration, let finishedAt, let copyText):
            HomeSpaceCoworkTurnFooter(
                durationText: duration.map(HeyHelpiiWindowFormat.duration),
                finishedAt: finishedAt,
                copyText: copyText,
                calendar: calendar,
                debugCostText: turnCost(copyText),
                onCopy: { analytics.record(action: HeyHelpiiWindowAnalyticsAction.copyReply, properties: [:]) }
            )
        case .note(let text):
            Label(text, systemImage: "exclamationmark.circle")
                .font(.system(size: 12))
                .foregroundStyle(WindowInk.secondary)
        case .typing:
            HomeSpaceTypingBubble()
        case .tapback:
            HeyHelpiiWindowTapbackBadge()
        case .fileChanges(let changes):
            HeyHelpiiWindowFileChangeList(changes: changes) { openDocument($0, nil) }
        case .handOff(let handOff):
            HeyHelpiiWindowHandOffRow(handOff: handOff, openThread: openThread, analytics: analytics)
        }
    }
}

/// A bubble shows its tail unless told otherwise, and a tail adds 7 pt under the text.
public struct HomeSpaceMessageBubble: View {
    static let sentStops: [(hex: String, location: CGFloat)] = [
        ("#EDF4FF", 0), ("#D6E7FF", 0.18), ("#A2C7FF", 0.5), ("#99CBF8", 0.8), ("#A2D2F7", 1),
    ]
    static let cornerRadius: CGFloat = 17
    static let tailDrop: CGFloat = 7
    static let sentStrokeHexes = ["#221898", "#626262"]
    static let sentStrokeWidth: CGFloat = 1.3

    var text: String
    var isOutgoing: Bool
    var showsTail = true
    var lineLimit: Int? = nil

    /// The Suggestions page's "No thanks." bubble uses it too.
    public init(text: String, isOutgoing: Bool, showsTail: Bool = true, lineLimit: Int? = nil) {
        self.text = text
        self.isOutgoing = isOutgoing
        self.showsTail = showsTail
        self.lineLimit = lineLimit
    }

    public var body: some View {
        Text(linkified)
            .font(.system(size: 13))
            .foregroundStyle(isOutgoing ? Color.black.opacity(0.86) : WindowInk.primary)
            .tint(HomeSpaceWindowTheme.link)
            .lineSpacing(2)
            .lineLimit(lineLimit)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .textSelection(.enabled)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .padding(.bottom, showsTail ? Self.tailDrop : 0)
            .background(bubble)
    }

    @ViewBuilder
    private var bubble: some View {
        if isOutgoing {
            HomeSpaceSentBubbleBackground(showsTail: showsTail)
        } else if showsTail {
            MascotSpeechBubbleShape(cornerRadius: Self.cornerRadius, tailDrop: Self.tailDrop).fill(HomeSpaceWindowTheme.receivedBubble)
        } else {
            RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous).fill(HomeSpaceWindowTheme.receivedBubble)
        }
    }

    /// Links through `NSDataDetector` when the text has `://` or `www.`, single underline.
    private var linkified: AttributedString {
        var attributed = AttributedString(text)
        guard text.contains("://") || text.contains("www."),
              let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return attributed }
        for match in detector.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            guard let url = match.url, let range = Range(match.range, in: text),
                  let lower = AttributedString.Index(range.lowerBound, within: attributed),
                  let upper = AttributedString.Index(range.upperBound, within: attributed) else { continue }
            attributed[lower..<upper].link = url
            attributed[lower..<upper].underlineStyle = .single
        }
        return attributed
    }
}

private struct HeyHelpiiWindowTurnCostKey: EnvironmentKey {
    static let defaultValue: @MainActor @Sendable (String) -> String? = { _ in nil }
}

public extension EnvironmentValues {
    /// The app's debug cost line for a finished turn, by its reply text. None by default.
    var heyHelpiiWindowTurnCost: @MainActor @Sendable (String) -> String? {
        get { self[HeyHelpiiWindowTurnCostKey.self] }
        set { self[HeyHelpiiWindowTurnCostKey.self] = newValue }
    }
}


/// A new `sentPulseID` plays the sent ring: a white ring sweeps round the button while it swells, then fades.
/// HeyHelpii's window passes one when the person sends while scrolled up.
struct HomeSpaceScrollToBottomButton: View {
    static let diameter: CGFloat = 34
    static let ringSweepSeconds = 0.8
    static let ringHoldMilliseconds = 600
    static let ringFadeSeconds = 0.5
    static let breathResponse = 0.3
    static let breathDamping = 0.55
    static let breathingScale: CGFloat = 1.12
    static let hoverScale: CGFloat = 1.06
    static let rimOpacity = 0.16
    static let hoverRimOpacity = 0.35

    var sentPulseID: UUID? = nil
    var action: () -> Void

    @ViewState private var isHovered = false
    @ViewState private var sentRingProgress: CGFloat = 0
    @ViewState private var sentRingOpacity: Double = 0
    @ViewState private var isBreathingForSentMessage = false
    @ViewState private var sentAcknowledgementTask: Task<Void, Never>?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static func scale(isBreathing: Bool, isHovered: Bool) -> CGFloat {
        isBreathing ? breathingScale : (isHovered ? hoverScale : 1)
    }

    var body: some View {
        Button(action: action) {
            Image(systemName: "arrow.down")
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: Self.diameter, height: Self.diameter)
                .background(Circle().fill(Color(white: 0.17)))
                .overlay(Circle().stroke(Color.white.opacity(isHovered ? Self.hoverRimOpacity : Self.rimOpacity), lineWidth: 1))
                .overlay {
                    Circle()
                        .trim(from: 0, to: sentRingProgress)
                        .stroke(Color.white, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
                        .rotationEffect(.degrees(-90))
                        .padding(-2.5)
                        .opacity(sentRingOpacity)
                        .allowsHitTesting(false)
                }
                .shadow(color: .black.opacity(0.35), radius: 8, y: 3)
                .scaleEffect(Self.scale(isBreathing: isBreathingForSentMessage, isHovered: isHovered))
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .animation(.easeOut(duration: 0.15), value: isHovered)
        .onChange(of: sentPulseID) { _, new in
            if new != nil { playSentAcknowledgement() }
        }
        .onAppear {
            // A button that comes on screen with a pulse already set (the send is what scrolled the newest row away) plays it.
            if sentPulseID != nil { playSentAcknowledgement() }
        }
        .onDisappear { sentAcknowledgementTask?.cancel() }
        .help(HeyHelpiiWindowCopy.jumpToNewest)
    }

    private func playSentAcknowledgement() {
        sentAcknowledgementTask?.cancel()
        var reset = Transaction()
        reset.disablesAnimations = true
        withTransaction(reset) {
            sentRingProgress = reduceMotion ? 1 : 0
            sentRingOpacity = 1
            isBreathingForSentMessage = false
        }
        if !reduceMotion {
            withAnimation(.easeInOut(duration: Self.ringSweepSeconds)) { sentRingProgress = 1 }
            withAnimation(.spring(response: Self.breathResponse, dampingFraction: Self.breathDamping, blendDuration: 0)) { isBreathingForSentMessage = true }
        }
        sentAcknowledgementTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(Self.ringHoldMilliseconds))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: Self.ringFadeSeconds)) {
                sentRingOpacity = 0
                isBreathingForSentMessage = false
            }
        }
    }
}

/// A hand-off in the window's main thread: header (avatar glyph, name, stamp) that opens the agent's chat, the task,
/// and the reply. Layout follows the notch row; window colours are approximate.
struct HeyHelpiiWindowHandOffRow: View {
    var handOff: HeyHelpiiWindowHandOff
    var openThread: (String) -> Void
    var analytics: HeyHelpiiWindowAnalytics

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                guard let key = handOff.workKey else { return }
                analytics.record(action: "window_chat_event_opened", properties: [:])
                openThread(key)
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: handOff.workKey?.hasPrefix("helpii:") == true ? "person.fill" : "briefcase.fill")
                        .font(.system(size: 10))
                        .foregroundStyle(WindowInk.secondary)
                        .frame(width: 22, height: 22)
                        .background(Circle().fill(WindowInk.secondary.opacity(0.15)))
                    Text(handOff.name)
                        .font(.system(size: 11.5, weight: .semibold))
                        .lineLimit(1)
                        .layoutPriority(1)
                    if let stamp = handOff.stamp {
                        Text(stamp)
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(handOff.isWorking ? Color.accentColor : WindowInk.secondary)
                    }
                    if handOff.isWorking { ProgressView().controlSize(.mini) }
                }
            }
            .buttonStyle(.plain)
            .help("Open \(handOff.name)'s chat")
            if let task = handOff.task, !task.isEmpty {
                Text(task)
                    .font(.system(size: 12))
                    .foregroundStyle(WindowInk.secondary)
                    .lineLimit(2)
            }
            if let reply = handOff.reply, !reply.isEmpty {
                Text(reply)
                    .font(.system(size: 13))
                    .textSelection(.enabled)
                    .lineLimit(12)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12).fill(WindowInk.secondary.opacity(0.08)))
    }
}

/// It takes no clicks and is hidden from VoiceOver.
struct HomeSpaceSentBubbleBackground: View {
    var showsTail: Bool

    private var fill: LinearGradient {
        LinearGradient(stops: HomeSpaceMessageBubble.sentStops.map { .init(color: Color(hex: $0.hex), location: $0.location) }, startPoint: .top, endPoint: .bottom)
    }

    private var stroke: LinearGradient {
        LinearGradient(colors: HomeSpaceMessageBubble.sentStrokeHexes.map { Color(hex: $0) }, startPoint: .top, endPoint: .bottom)
    }

    private func painted<S: Shape>(_ shape: S) -> some View {
        shape.fill(fill).overlay(shape.stroke(stroke, style: StrokeStyle(lineWidth: HomeSpaceMessageBubble.sentStrokeWidth, miterLimit: 10)))
    }

    var body: some View {
        Group {
            if showsTail {
                painted(MascotSpeechBubbleShape(cornerRadius: HomeSpaceMessageBubble.cornerRadius, tailDrop: HomeSpaceMessageBubble.tailDrop))
                    .scaleEffect(x: -1, y: 1)
            } else {
                painted(RoundedRectangle(cornerRadius: HomeSpaceMessageBubble.cornerRadius, style: .continuous))
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

struct HeyHelpiiWindowTapbackBadge: View {
    var body: some View {
        HStack(spacing: 0) {
            Spacer(minLength: 0)
            Image(systemName: "hand.thumbsup.fill")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(Color.white)
                .frame(width: 22, height: 22)
                .background(Circle().fill(Color.accentColor))
                .overlay(Circle().stroke(Color.white, lineWidth: 1.5))
                .accessibilityLabel("Thumbs up")
        }
        .padding(.top, -12)
        .padding(.trailing, 6)
    }
}

/// Here it sits under the turn, label then file name, each opening on click (a deleted one does not).
struct HeyHelpiiWindowFileChangeList: View {
    var changes: [HeyHelpiiWindowFileChange]
    var open: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            ForEach(changes) { change in
                HStack(spacing: 8) {
                    Text(change.label)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(WindowInk.secondary)
                        .frame(width: 56, alignment: .leading)
                    if change.isDeleted {
                        Text((change.path as NSString).lastPathComponent)
                            .font(.system(size: 12))
                            .strikethrough()
                            .foregroundStyle(WindowInk.secondary)
                            .lineLimit(1)
                    } else {
                        Button((change.path as NSString).lastPathComponent) { open(change.path) }
                            .buttonStyle(.plain)
                            .font(.system(size: 12))
                            .foregroundStyle(WindowInk.primary)
                            .lineLimit(1)
                            .help(change.path)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 4)
    }
}
