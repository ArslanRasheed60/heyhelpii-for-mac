import AppKit
import HelpiiDesign
import SwiftUI

struct NotchHeyHelpiiChatHandOffRow: View {
    let entry: HeyHelpiiChatHandOff
    let isNewest: Bool
    let services: NotchChatServices?
    let live: NotchLiveWorkProviding?
    let openFullReply: (HeyHelpiiChatHandOff) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ViewState private var isFolding = false
    @ViewState private var foldPlan: (steps: [NotchLiveWorkStep], doneBefore: Set<Int>)?
    @ViewState private var isHeaderHovered = false
    private static var foldedThisLaunch = Set<String>()
    private var name: String { live?.displayName(for: entry) ?? HeyHelpiiChatHandOffs.defaultAgentName }
    private var steps: [NotchLiveWorkStep] { entry.workKey.flatMap { live?.steps(for: $0) } ?? [] }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            header
            if HandOffRowRules.showsLiveCardBeforeReply(entry, isNewest: isNewest) {
                NotchHeyHelpiiChatLiveWorkCard(steps: steps)
            }
            if entry.kind == .cameBack, isFolding, let foldPlan {
                NotchPlanFoldIntoAnswer(
                    steps: foldPlan.steps, doneBefore: foldPlan.doneBefore,
                    answerLine: PlanFoldTiming.answerLine(answer: entry.answer, fallback: entry.replyText),
                    ink: faceInk, wash: faceWash
                ) {
                    withAnimation(.spring(response: 0.42, dampingFraction: 0.86)) { isFolding = false }
                }
            }
            if let sites = entry.sitesRead, !sites.isEmpty {
                NotchHeyHelpiiChatSitesReadChip(hosts: sites, live: live) { services?.open(url: $0) }
            }
            if !chips.isEmpty {
                FlexWrapHStackLayout(horizontalSpacing: 6, verticalSpacing: 6) {
                    ForEach(Array(chips.enumerated()), id: \.offset) { _, chip in NotchHeyHelpiiChatTapedChip(chip: chip) }
                }
            }
            if let reply = entry.replyText, !reply.isEmpty {
                NotchHeyHelpiiChatReplyBlock(markdown: entry.fullReply ?? reply, preview: reply, hasMore: entry.fullReply != nil) {
                    services?.telemetry("chat_reply_show_more", ["had_more": "\(entry.fullReply != nil)"])
                    openFullReply(entry)
                }
            }
            if let artifacts = entry.artifactEntries, !artifacts.isEmpty {
                // The files the work made, as cards (`HelpiiFileCardRow`), 4 below what comes before.
                HelpiiFileCardRow(entries: artifacts) { path in
                    services?.telemetry("chat_artifact_opened", ["location": "chat", "artifact_kind": HandOffRowRules.artifactKind(path)])
                    services?.openDocument(path: path, threadID: entry.threadID)
                }
                .padding(.top, 4)
            }
            if let followUps = entry.followUps, !followUps.isEmpty {
                NotchHeyHelpiiChatFollowUpPills(followUps: followUps) { index, text in
                    services?.telemetry("chat_follow_up_suggestion", ["follow_up_index": "\(index)"])
                    services?.submitFollowUp(entry: entry, text: text, attachments: [], note: NotchChatProvisional.followUpSuggestionNote)
                }
            }
            if HandOffRowRules.showsLiveCardAfterReply(entry, isNewest: isNewest) {
                NotchHeyHelpiiChatLiveWorkCard(steps: steps)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onAppear(perform: playFoldIfDue)
    }

    private var chips: [NotchHandOffChip] { live?.chips(for: entry) ?? [] }

    /// Once per launch for freshly finished work, the plan ticks its last steps, folds into the answer's line and
    /// leaves (`HelpiiPlanFoldIntoAnswer`); then the row springs closed (0.42, 0.86).
    private func playFoldIfDue() {
        guard HandOffRowRules.claimFold(entry, now: Date(), reduceMotion: reduceMotion, folded: &Self.foldedThisLaunch, hasPlan: !steps.isEmpty) else { return }
        // The plan and which of its steps were already done; the card plays itself and calls back when finished.
        foldPlan = (steps, PlanFoldTiming.doneBefore(steps))
        isFolding = true
    }

    /// The work's paper ink and wash for the fold card; the card's own grey when the work isn't found.
    private var faceInk: Color { live?.faceChip(for: entry, size: HandOffRowRules.faceSize)?.ink.color ?? Color.black }
    private var faceWash: Color { live?.faceChip(for: entry, size: HandOffRowRules.faceSize)?.fill.color ?? Color.white }

    /// A button that opens the work in the Home window (`opensAgentInWindow`), with the name underlined while hovered
    /// and the pointing hand.
    private var header: some View {
        Button { services?.openAgent(for: entry) } label: {
            HStack(alignment: .center, spacing: 8) {
                face
                Text(name)
                    .bold()
                    .underline(isHeaderHovered)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(HomeSpaceWindowTheme.primaryText)
                    .lineLimit(1)
                    .truncationMode(.tail)
                stampGroup.layoutPriority(1)
                Text(verbatim: HandOffRowRules.timeText(entry.createdAt))
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(HomeSpaceWindowTheme.tertiaryText)
                    .lineLimit(1)
                    .fixedSize()
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .modifier(HomeSpaceHoverPointerModifier(isHovered: $isHeaderHovered, isEnabled: true))
        .help("Open \(name)'s chat")
    }

    private var seed: Int { HandOffRowRules.seed(entry.id) }

    /// The work's note chip at 22, taped and turned by the entry's seed; with no job or Helpii found, a grey tile with
    /// a briefcase (a job) or a person.
    @ViewBuilder private var face: some View {
        if let chip = live?.faceChip(for: entry, size: HandOffRowRules.faceSize) {
            NotchHeyHelpiiChatTapedChip(chip: chip, seed: seed)
        } else {
            RoundedRectangle(cornerRadius: (HandOffRowRules.faceSize * 0.26).rounded(), style: .continuous)
                .fill(HomeSpaceWindowTheme.Token.surfaceD58L210.color)
                .overlay {
                    Image(systemName: (entry.jobID?.isEmpty == false) ? "briefcase.fill" : "person.fill")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(HomeSpaceWindowTheme.secondaryText)
                }
                .frame(width: HandOffRowRules.faceSize, height: HandOffRowRules.faceSize)
        }
    }

    /// `[stamp, pencil]` for work sent off, `[repeat, stamp]` for work that came back.
    @ViewBuilder private var stampGroup: some View {
        HStack(alignment: .center, spacing: 6) {
            if let stamp = HandOffStamp.resolve(entry) {
                if entry.kind == .cameBack, entry.isRoutineRun == true {
                    Image(systemName: "repeat")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(HomeSpaceWindowTheme.tertiaryText)
                        .help("A routine run")
                }
                NotchHeyHelpiiChatStamp(word: stamp.word, status: stamp.status, seed: seed)
                if entry.kind == .started, isNewest, live?.isWorking(for: entry) ?? true {
                    Image(systemName: "pencil.and.scribble")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(NotchHeyHelpiiChatStamp.color(.working))
                        .symbolEffect(.pulse, options: .repeating, isActive: !reduceMotion)
                        .help("Working on it")
                }
            }
        }
    }
}


/// `NotchHeyHelpiiChatStamp { status, word, seed }`: the word, uppercased, as a rubber stamp drawn into an image, at
/// 0.92, turned `(seed % 5) − 6` degrees.
public struct NotchHeyHelpiiChatStamp: View {
    let word: String
    let status: HandOffStamp.Status
    let seed: Int

    public init(word: String, status: HandOffStamp.Status, seed: Int) {
        self.word = word
        self.status = status
        self.seed = seed
    }

    public static func colorValue(_ status: HandOffStamp.Status) -> HelpiiColorValue {
        switch status {
        case .needsYou: HelpiiColorValue(hex: "#FFB547")
        case .working: HelpiiColorValue(hex: "#8EC5FF")
        case .ready: HelpiiColorValue(hex: "#5BD08A")
        case .paused: HelpiiColorValue(hex: "#9093A0")
        }
    }

    public static func color(_ status: HandOffStamp.Status) -> Color { colorValue(status).color }

    public static func rotation(seed: Int) -> Double { Double(seed % 5) - 6 }

    public var body: some View {
        Image(nsImage: HelpiiStampRenderer.image(text: word.uppercased(), size: 7.5, color: Self.colorValue(status)))
            .opacity(0.92)
            .rotationEffect(.degrees(Self.rotation(seed: seed)), anchor: .center)
            .accessibilityLabel(word)
    }
}

/// A word stamped in heavy capitals inside a rounded border of the same ink, with flecks of the ink worn away. Drawn at
/// three times its size; the same text, colour and size come from the cache.
public enum HelpiiStampRenderer {
    nonisolated(unsafe) private static var cache: [String: NSImage] = [:]
    private static let lock = NSLock()

    public static func size(textWidth: CGFloat, fontSize: CGFloat) -> CGSize {
        CGSize(width: ceil(textWidth + 16), height: ceil(fontSize + 10))
    }

    /// FNV-1a of the text plus 11, spread, then xorshift64*.
    public struct Flecks: Sendable {
        private var state: UInt64

        public init(text: String) {
            var hash: UInt64 = 0xcbf2_9ce4_8422_2325
            for byte in text.utf8 {
                hash ^= UInt64(byte)
                hash = hash &* 0x0000_0100_0000_01b3
            }
            state = ((hash &+ 11) &* 0x9E37_79B9_7F4A_7C15) | 1
        }

        public mutating func next() -> Double {
            state ^= state >> 12
            state ^= state << 25
            state ^= state >> 27
            let out = state &* 0x2545_F491_4F6C_DD1D
            return Double(out >> 11) / Double(UInt64(1) << 53)
        }
    }

    public static func image(text: String, size fontSize: CGFloat, color: HelpiiColorValue) -> NSImage {
        let key = "\(text)|\(color.hashValue)|\(fontSize)"
        lock.lock()
        if let hit = cache[key] {
            lock.unlock()
            return hit
        }
        lock.unlock()
        let ink = NSColor(srgbRed: color.red, green: color.green, blue: color.blue, alpha: color.opacity)
        let kern = fontSize * 0.09
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: fontSize, weight: .heavy), .foregroundColor: ink, .kern: kern,
        ]
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes))
        let textWidth = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil)) - kern
        let size = Self.size(textWidth: textWidth, fontSize: fontSize)
        let scale: CGFloat = 3
        let image: NSImage
        if let context = CGContext(
            data: nil, width: Int(size.width * scale), height: Int(size.height * scale), bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        {
            context.scaleBy(x: scale, y: scale)
            context.setStrokeColor(ink.cgColor)
            context.setLineWidth(1.7)
            context.addPath(CGPath(roundedRect: CGRect(x: 1, y: 1, width: size.width - 2, height: size.height - 2), cornerWidth: 3.5, cornerHeight: 3.5, transform: nil))
            context.strokePath()
            context.textPosition = CGPoint(x: (size.width - textWidth) / 2, y: (size.height - fontSize * 0.72) / 2)
            CTLineDraw(line, context)
            context.setBlendMode(.clear)
            var flecks = Flecks(text: text)
            for _ in 0..<Int(size.width * size.height / 26) {
                let x = flecks.next() * size.width
                let y = flecks.next() * size.height
                let radius = flecks.next() * 0.42 + 0.18
                let squash = flecks.next() * 0.8 + 0.6
                context.fillEllipse(in: CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2 * squash))
            }
            image = context.makeImage().map { NSImage(cgImage: $0, size: size) } ?? NSImage(size: size)
        } else {
            image = NSImage(size: size)
        }
        lock.lock()
        cache[key] = image
        lock.unlock()
        return image
    }
}

/// HeyHelpii tapes the work's chip onto the row where its result came back.
public struct NotchHeyHelpiiChatTapedChip: View {
    let chip: NotchHandOffChip
    var showsTape = true
    /// The turn's seed; the chip's own when nil. The hand-off header passes the entry's.
    var seed: Int?

    public init(chip: NotchHandOffChip, seed: Int? = nil, showsTape: Bool = true) {
        self.chip = chip
        self.seed = seed
        self.showsTape = showsTape
    }

    /// `(seed % 7) - 3` degrees, exact (Swift's remainder keeps the sign).
    static func rotation(seed: Int) -> Double { Double(seed % 7) - 3 }
    static let tapeOpacity = 0.9
    static let tapeWidthFraction: CGFloat = 0.62
    static let tapeHeightFraction: CGFloat = 0.24
    static let tapeRotation = -32.0
    static let tapeOffsetFraction = CGSize(width: 0.16, height: 0.02)

    public var body: some View {
        NotchNoteChip(chip: chip)
            .rotationEffect(.degrees(Self.rotation(seed: seed ?? chip.seed)))
            .overlay(alignment: .topLeading) {
                Rectangle().fill(chip.fill.color.opacity(Self.tapeOpacity))
                    .frame(width: chip.size * Self.tapeWidthFraction, height: chip.size * Self.tapeHeightFraction)
                    .rotationEffect(.degrees(Self.tapeRotation))
                    .offset(x: chip.size * Self.tapeOffsetFraction.width, y: chip.size * Self.tapeOffsetFraction.height)
                    .shadow(color: .black.opacity(0.25), radius: 0.6, y: 0.4)
                    .opacity(showsTape ? 1 : 0)
                    .allowsHitTesting(false)
            }
            .accessibilityHidden(true)
    }
}

/// `HelpiiNoteChip`, as the Home sidebar draws it.
struct NotchNoteChip: View {
    let chip: NotchHandOffChip

    var body: some View {
        let radius = chip.size * 5 / 24
        ZStack {
            HelpiiSketchRect(radius: radius, seed: chip.seed, jitter: 0.5).fill(chip.fill.color)
            HelpiiSketchRect(radius: radius, seed: chip.seed + 9, jitter: 0.6)
                .stroke(chip.ink.color.opacity(0.55), style: StrokeStyle(lineWidth: 1.1, lineCap: .round, lineJoin: .round))
            Image(systemName: chip.symbolName)
                .font(.system(size: chip.size * 11 / 24, weight: .semibold))
                .foregroundStyle(chip.ink.color)
        }
        .frame(width: chip.size, height: chip.size)
    }
}

/// `NotchHeyHelpiiChatSitesReadChip { hosts, isOpen, isHovered }`: a capsule with the sites' icons stacked (up to 4,
/// then `+N`), "Read <host>" or "Read N sites" and a chevron; a tap opens the list of hosts as pills. The pills only
/// show the sites; they don't open them.
struct NotchHeyHelpiiChatSitesReadChip: View {
    let hosts: [String]
    let live: NotchLiveWorkProviding?
    let open: (URL) -> Void
    @ViewState private var isOpen = false
    @ViewState private var isHovered = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button { withAnimation(.spring(response: 0.3, dampingFraction: 0.86)) { isOpen.toggle() } } label: {
                HStack(alignment: .center, spacing: 6) {
                    HelpiiLiveLineIconStack(
                        icons: hosts.prefix(4).map { .site(host: $0) }, more: max(0, hosts.count - 4), size: 15, ink: HomeSpaceWindowTheme.secondaryText)
                    Text(HandOffRowRules.sitesTitle(hosts))
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(HomeSpaceWindowTheme.secondaryText)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(HomeSpaceWindowTheme.tertiaryText)
                        .rotationEffect(.degrees(isOpen ? 180 : 0), anchor: .center)
                }
                .padding(.leading, 5)
                .padding(.trailing, 9)
                .padding(.vertical, 4)
                .background(Capsule(style: .continuous).fill(HomeSpaceTheme.ink.opacity(isHovered ? 0.12 : 0.07)))
            }
            .buttonStyle(.plain)
            .modifier(HomeSpaceHoverPointerModifier(isHovered: $isHovered, isEnabled: true))
            .accessibilityLabel(HandOffRowRules.sitesTitle(hosts))
            if isOpen {
                FlexWrapHStackLayout(horizontalSpacing: 5, verticalSpacing: 5) {
                    ForEach(hosts, id: \.self) { host in
                        HStack(alignment: .center, spacing: 5) {
                            HomeSpaceLinkFavicon(urlString: "https://\(host)", size: 12) {
                                Image(systemName: "globe").font(.system(size: 9, weight: .semibold)).foregroundStyle(HomeSpaceWindowTheme.tertiaryText)
                            }
                            Text(verbatim: host)
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(HomeSpaceWindowTheme.secondaryText)
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Capsule(style: .continuous).fill(HomeSpaceTheme.ink.opacity(0.05)))
                    }
                }
                .frame(maxWidth: 420, alignment: .leading)
                .transition(.offset(y: -4).combined(with: .opacity))
            }
        }
    }
}

/// Live work card. Paper gradient, steps up to 4.
struct NotchHeyHelpiiChatLiveWorkCard: View {
    let steps: [NotchLiveWorkStep]

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            if steps.isEmpty {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Getting started…").font(.system(size: 12.5, weight: .medium)).foregroundStyle(Color.black.opacity(0.7)).lineLimit(2)
                }
            } else {
                ForEach(steps.prefix(4)) { step in
                    NotchHeyHelpiiChatPlanStepRow(step: step)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(maxWidth: 420, alignment: .leading)
        .background(
            LinearGradient(colors: [Color(red: 0xEC / 255, green: 0xEB / 255, blue: 0xED / 255), Color(red: 0xF7 / 255, green: 0xF7 / 255, blue: 0xF7 / 255)], startPoint: .top, endPoint: .bottom)
                .overlay(Color.white.opacity(0.45))
        )
        .padding(.top, 2)
        .transition(.opacity.combined(with: .scale(scale: 0.97, anchor: .topLeading)))
        .id("chat_live_card")
    }
}

struct NotchHeyHelpiiChatPlanStepRow: View {
    let step: NotchLiveWorkStep

    var body: some View {
        HStack(spacing: 9) {
            Image(systemName: step.isDone ? "checkmark.circle.fill" : "circle")
                .font(.system(size: 11))
                .frame(width: 15, height: 15)
            Text(step.text)
                .font(.system(size: 12.5, weight: step.isCurrent ? .semibold : .medium))
                .lineLimit(1)
        }
        .foregroundStyle(Color.black.opacity(step.isDone ? 0.5 : 0.8))
        .animation(.easeOut(duration: 0.25), value: step)
    }
}

/// `HelpiiPlanFoldIntoAnswer { plan, doneBefore, answer, fallbackLine, ink, wash, onFinished, phase }`: the plan's
/// remaining steps tick one by one, the rows slide up and fade as the answer's line rises in, then the card fades and
/// shrinks to 0.97 from the top and tells the row.
struct NotchPlanFoldIntoAnswer: View {
    let steps: [NotchLiveWorkStep]
    let doneBefore: Set<Int>
    let answerLine: String
    let ink: Color
    let wash: Color
    let onFinished: () -> Void

    @ViewState private var phase: PlanFoldTiming.Phase = .ticking
    @ViewState private var shownDone: Set<Int> = []

    var body: some View {
        Group {
            if phase != .gone {
                VStack(alignment: .leading, spacing: 9) {
                    switch phase {
                    case .ticking:
                        VStack(alignment: .leading, spacing: 9) {
                            ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                                NotchPlanStepRow(text: step.text, isDone: shownDone.contains(index), ink: ink)
                            }
                        }
                        .transition(.offset(y: -6).combined(with: .opacity))
                    case .answer:
                        Text(answerLine)
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(ink.opacity(0.9))
                            .lineLimit(3)
                            .fixedSize(horizontal: false, vertical: true)
                            .transition(.offset(y: 8).combined(with: .opacity))
                    case .gone:
                        EmptyView()
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .padding(.bottom, 7)
                .frame(maxWidth: 420, alignment: .leading)
                .background(
                    ZStack {
                        LinearGradient(
                            colors: [Color(red: 0xEC / 255, green: 0xEB / 255, blue: 0xED / 255), Color(red: 0xF7 / 255, green: 0xF7 / 255, blue: 0xF7 / 255)],
                            startPoint: .top, endPoint: .bottom)
                        wash.opacity(0.45)
                    })
                .clipShape(MascotSpeechBubbleShape(cornerRadius: 17, tailDrop: 7))
                .environment(\.colorScheme, .light)
                .transition(.opacity.combined(with: .scale(scale: 0.97, anchor: .top)))
            }
        }
        .task { await play() }
    }

    private func play() async {
        shownDone = doneBefore
        let order = PlanFoldTiming.cascadeOrder(stepCount: steps.count, doneBefore: doneBefore)
        for (position, index) in order.enumerated() {
            if position > 0 { try? await Task.sleep(nanoseconds: UInt64(PlanFoldTiming.rowStagger * 1_000_000_000)) }
            if Task.isCancelled { return }
            _ = withAnimation(.spring(response: PlanFoldTiming.cascadeSpring.response, dampingFraction: PlanFoldTiming.cascadeSpring.damping)) {
                shownDone.insert(index)
            }
        }
        let rest = PlanFoldTiming.tickingHold(remainingRows: order.count) - Double(max(0, order.count - 1)) * PlanFoldTiming.rowStagger
        try? await Task.sleep(nanoseconds: UInt64(max(0, rest) * 1_000_000_000))
        withAnimation(.spring(response: PlanFoldTiming.toAnswerSpring.response, dampingFraction: PlanFoldTiming.toAnswerSpring.damping)) { phase = .answer }
        try? await Task.sleep(nanoseconds: UInt64(PlanFoldTiming.answerHold * 1_000_000_000))
        withAnimation(.spring(response: PlanFoldTiming.toGoneSpring.response, dampingFraction: PlanFoldTiming.toGoneSpring.damping)) { phase = .gone }
        try? await Task.sleep(nanoseconds: UInt64(PlanFoldTiming.goneHold * 1_000_000_000))
        onFinished()
    }
}

/// The plan step row: the tick box (15, corner 4, a circle while to do), the step 12.5 medium in the ink at 0.5 done or
/// 0.65, one line, struck through once done. The step's "now" flag changes nothing here.
struct NotchPlanStepRow: View {
    let text: String
    let isDone: Bool
    let ink: Color

    var body: some View {
        HStack(alignment: .center, spacing: 9) {
            HelpiiPlanTickBox(isDone: isDone, size: 15, cornerRadius: 4, ink: ink, todoIsCircle: true)
            Text(text)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(ink.opacity(isDone ? 0.5 : 0.65))
                .lineLimit(1)
                .modifier(HelpiiPlanStrike(isDone: isDone, color: ink.opacity(0.3)))
        }
    }
}

struct NotchHeyHelpiiChatReplyBlock: View {
    let markdown: String
    let preview: String
    let hasMore: Bool
    let openFull: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HomeSpaceMessageBubble(text: ReplyMarkdown.previewFlatten(ReplyMarkdown.droppingFirstHeading(preview)), isOutgoing: false, showsTail: true)
                .padding(.bottom, 7)
            if hasMore {
                HStack(spacing: 8) {
                    Button(action: openFull) {
                        HStack(spacing: 4) {
                            Image(systemName: "doc.text")
                            Text("Full report")
                        }
                        .font(.system(size: 13))
                        .padding(.horizontal, 10)
                        .frame(height: 30)
                        .background(Capsule().fill(HomeSpaceTheme.ink.opacity(0.08)))
                    }
                    .buttonStyle(.plain)
                }
                .padding(4)
            }
        }
        .frame(maxWidth: 420, alignment: .leading)
    }
}

struct NotchHeyHelpiiChatFollowUpPills: View {
    let followUps: [String]
    let send: (Int, String) -> Void

    var body: some View {
        FlexWrapHStackLayout(horizontalSpacing: 6, verticalSpacing: 6) {
            ForEach(Array(followUps.enumerated()), id: \.offset) { index, text in
                NotchHeyHelpiiChatFollowUpPill(text: text) { send(index, text) }
            }
        }
    }
}

struct NotchHeyHelpiiChatFollowUpPill: View {
    let text: String
    let action: () -> Void
    @ViewState private var isHovered = false

    var body: some View {
        Button(action: action) {
            Text(text)
                .font(.system(size: 12, weight: .medium))
                .lineLimit(1)
                .padding(.horizontal, 11)
                .frame(height: 24)
                .background(Capsule().fill(HomeSpaceTheme.ink.opacity(isHovered ? 0.12 : 0.06)))
                .overlay(Capsule().stroke(HomeSpaceTheme.ink.opacity(0.12), lineWidth: 1))
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .animation(.easeOut(duration: 0.12), value: isHovered)
        .help("Send \"\(text)\"")
        .accessibilityLabel("Ask: \(text)")
    }
}

struct NotchHeyHelpiiChatTextRow: View {
    let entry: HeyHelpiiChatHandOff
    let copy: (String) -> Void
    @ViewState private var isHovered = false
    @ViewState private var didCopy = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: entry.wasCopied == true ? "doc.on.clipboard" : "character.cursor.ibeam")
                    .font(.system(size: 10.5))
                    .frame(width: 22, height: 22)
                    .background(RoundedRectangle(cornerRadius: 6).fill(HomeSpaceTheme.ink.opacity(0.08)))
                (Text(HandOffRowRules.textRowTitle(wasCopied: entry.wasCopied == true, app: entry.deliveredToApp)) + Text("  ·  ") + Text(entry.createdAt, style: .time))
                    .font(.system(size: 11.5))
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            HStack(alignment: .top, spacing: 10) {
                RoundedRectangle(cornerRadius: 1.5).fill(HomeSpaceTheme.ink.opacity(0.28)).frame(width: 3)
                Text(entry.deliveredText ?? "")
                    .font(.system(size: 13))
                    .foregroundStyle(HomeSpaceTheme.primary.opacity(0.88))
                    .lineSpacing(3)
                    .lineLimit(14)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Button {
                    copy(entry.deliveredText ?? "")
                    didCopy = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { didCopy = false }
                } label: {
                    Image(systemName: didCopy ? "checkmark" : "doc.on.doc").font(.system(size: 10.5)).frame(width: 22, height: 22)
                }
                .buttonStyle(.plain)
                .opacity(isHovered || didCopy ? 1 : 0)
                .help("Copy")
                .accessibilityLabel("Copy the text")
            }
            .padding(.vertical, 2)
            .padding(.trailing, 8)
        }
        .onHover { isHovered = $0 }
    }
}

/// Its menu removes it from the chat only.
struct NotchHeyHelpiiChatDrawingRow: View {
    let entry: HeyHelpiiChatHandOff
    let services: NotchChatServices?
    let live: NotchLiveWorkProviding?

    private var lessonID: String { entry.lessonID ?? "" }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 8) {
                (Text("Drew ").foregroundColor(HomeSpaceWindowTheme.secondaryText)
                    + Text(entry.title).foregroundColor(HomeSpaceWindowTheme.primaryText).bold()
                    + Text(verbatim: "  ·  \(HandOffRowRules.timeText(entry.createdAt))").foregroundColor(HomeSpaceWindowTheme.tertiaryText))
                    .font(.system(size: 11.5))
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            if let screen = live?.drawingScreen(
                for: entry,
                play: { whiteBoard in
                    services?.telemetry("drawing_played", [:])
                    services?.replayDrawing(lessonID: lessonID, onWhiteBoard: whiteBoard)
                },
                remove: {
                    services?.telemetry("chat_drawing_removed", [:])
                    services?.removeHandOff(entry)
                })
            {
                screen
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
