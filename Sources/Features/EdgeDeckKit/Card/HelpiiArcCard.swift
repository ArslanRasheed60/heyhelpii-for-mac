import AppKit
import SwiftUI
import HelpiiDesign
import CursorLayers
import JobsKit

/// `HelpiiArcCard`: frame and body.
public struct HelpiiArcCard: View {
    public static let innerSize = CGSize(width: 480, height: 300)
    public static let padding: CGFloat = 7

    /// A quiet answer's bar reads "Checked".
    public static func titleOverride(for content: HelpiiArcCardContent) -> String? {
        content.face == .answer && content.answer?.quiet == true ? ArcCopy.checked : nil
    }

    /// The fanned files cover the right of the answer and note faces, whose content gives up 132 for them.
    public static func showsFileStack(_ content: HelpiiArcCardContent, hasNote: Bool) -> Bool {
        !content.files.isEmpty && (content.face == .answer || hasNote)
    }
    public static let fileStackTrailingInset: CGFloat = 132

    /// (inner 10, outer 17) by default; an explicit outer r gives inner max(0, r - 7).
    public static func radii(outer: CGFloat? = nil) -> (inner: CGFloat, outer: CGFloat) {
        guard let outer else { return (10, 17) }
        return (max(0, outer - padding), outer)
    }

    let content: HelpiiArcCardContent
    let isLive: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let showsCover: Bool
    let isPinned: Bool
    let actions: ArcCardActions
    let onClose: () -> Void
    @Environment(\.arcCardNoteFace) private var noteFace

    public init(content: HelpiiArcCardContent, isLive: Bool, showsCover: Bool, isPinned: Bool = false, actions: ArcCardActions = ArcCardActions(), onClose: @escaping () -> Void = {}) {
        self.content = content
        self.isLive = isLive
        self.showsCover = showsCover
        self.isPinned = isPinned
        self.actions = actions
        self.onClose = onClose
    }

    public var body: some View {
        let radii = Self.radii()
        ZStack {
            // The paper is the ground of every face.
            HelpiiColorValue(hex: content.paper.fillHex).color
            let note = Self.showsNote(face: content.face) ? noteFace.view(content) : nil
            let showsStack = Self.showsFileStack(content, hasNote: note != nil)
            VStack(spacing: 0) {
                HelpiiStickyScreenTitleBar(
                    state: content.state,
                    paper: content.paper,
                    name: content.title,
                    titleOverride: Self.titleOverride(for: content),
                    closeHelp: ArcCopy.removeHelp(isLive: content.taskIsRunning),
                    onClose: onClose,
                    onExpand: actions.expand
                )
                .fixedSize(horizontal: false, vertical: true)
                // Taller content stays between the bar and the footer. Unbounded, it pushed both off the card's edges.
                body(note: note)
                    .padding(.trailing, showsStack ? Self.fileStackTrailingInset : 0)
                    .frame(maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .top)
                    .clipped()
                    .overlay(alignment: .trailing) {
                        if showsStack { HelpiiStickyFileCardStack(entries: content.files, onOpen: actions.openFile, onArrived: actions.fileCardsArrived) }
                    }
                    .animation(.easeOut(duration: 0.18), value: content.state)
                    .animation(.spring(response: 0.4, dampingFraction: 0.82, blendDuration: 0), value: content.face)
                HelpiiCardFooter(content: content, actions: actions)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .scaleEffect(showsCover ? 0.97 : 1)
            if showsCover {
                // The cover lifts in and away; a fade under reduce motion.
                HelpiiArcCover(state: content.state, title: content.title, paper: content.paper, plan: content.plan)
                    .transition(reduceMotion ? .opacity : HelpiiArcCoverLift.transition)
            }
        }
        .foregroundStyle(HelpiiColorValue(hex: content.paper.textInkHex).color)
        .frame(width: Self.innerSize.width, height: Self.innerSize.height)
        .clipShape(RoundedRectangle(cornerRadius: radii.inner, style: .continuous))
        .padding(Self.padding)
        .frame(width: TopArcLayout.cardSize.width, height: TopArcLayout.cardSize.height)
        .onAppear { if isLive { actions.liveAppeared() } }
        // The cover's coming and going.
        .animation(reduceMotion ? .easeOut(duration: 0.18) : .spring(response: 0.4, dampingFraction: 0.82, blendDuration: 0), value: showsCover)
        .background(
            RoundedRectangle(cornerRadius: radii.outer, style: .continuous)
                .fill(LinearGradient(colors: [Color(white: 0.16), Color(white: 0.08)], startPoint: .top, endPoint: .bottom))
                .overlay(RoundedRectangle(cornerRadius: radii.outer, style: .continuous).stroke(Color.white.opacity(0.16), lineWidth: 1))
                .shadow(color: .black.opacity(0.35), radius: 20, y: 10)
        )
    }
}

/// How the app hands a card its note. Here the note comes through the environment, like the thumbnails.
public struct ArcCardNoteFace {
    public var view: (HelpiiArcCardContent) -> AnyView?
    public init(view: @escaping (HelpiiArcCardContent) -> AnyView?) { self.view = view }
}

private struct ArcCardNoteFaceKey: EnvironmentKey {
    static let defaultValue = ArcCardNoteFace { _ in nil }
}

public extension EnvironmentValues {
    var arcCardNoteFace: ArcCardNoteFace {
        get { self[ArcCardNoteFaceKey.self] }
        set { self[ArcCardNoteFaceKey.self] = newValue }
    }
}

extension HelpiiArcCard {
    /// `HelpiiInkTopOfNote` is built in this file.
    static func showsNote(face: HelpiiArcCardContent.Face) -> Bool { face != .answer && face != .pinning }

    @ViewBuilder
    private func body(note: AnyView?) -> some View {
        if let note {
            note
        } else {
            ArcCardBody(content: content, actions: actions)
        }
    }
}

public struct HelpiiStickyScreenTitleBar: View {
    public static let height: CGFloat = 34
    public static let buttonDiameter: CGFloat = 16

    let state: HelpiiStickyHeaderState
    let paper: ArcCardPaper
    let name: String
    var titleOverride: String?
    let closeHelp: String
    let onClose: () -> Void
    let onExpand: () -> Void

    public var body: some View {
        ZStack {
            HelpiiColorValue(hex: "#F0F0F0").color
            LinearGradient(
                colors: [HelpiiColorValue(hex: "#D6D5D7").color, HelpiiColorValue(hex: "#F0F0F0").color, HelpiiColorValue(hex: "#D6D5D7").color],
                startPoint: .leading,
                endPoint: .trailing
            )
            HelpiiColorValue(hex: paper.softHex).color.opacity(0.62)
            HStack(spacing: 6) {
                Text(titleOverride ?? name)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(Color.black.opacity(0.75))
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .padding(.horizontal, 62)
            .animation(.easeOut(duration: 0.2), value: titleOverride ?? name)
            .allowsHitTesting(false)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(state.coverLabel), \(titleOverride ?? name)")
            HStack(spacing: 6) {
                HelpiiWindowTrafficButton(kind: .close, showsGlyph: true, help: closeHelp, diameter: Self.buttonDiameter, action: onClose)
                HelpiiWindowTrafficButton(kind: .fullScreen, showsGlyph: true, help: ArcCopy.expandHelp, diameter: Self.buttonDiameter, action: onExpand)
                Spacer()
            }
            .padding(.horizontal, 10)
        }
        .frame(height: Self.height)
        .overlay(alignment: .bottom) {
            Rectangle().fill(Color.black.opacity(0.08)).frame(height: 1)
        }
    }
}

public struct HelpiiArcCover: View {
    let state: HelpiiStickyHeaderState
    let title: String
    var paper: ArcCardPaper = .cream
    var plan: HelpiiArcPlan?

    public init(state: HelpiiStickyHeaderState, title: String, paper: ArcCardPaper = .cream, plan: HelpiiArcPlan? = nil) {
        self.state = state
        self.title = title
        self.paper = paper
        self.plan = plan
    }

    static func showsBar(state: HelpiiStickyHeaderState) -> Bool { state == .queued || state == .working }

    /// Done and idle covers set their title at full ink.
    public static func titleOpacity(state: HelpiiStickyHeaderState) -> Double {
        state == .done || state == .idle ? 1 : 0.85
    }

    private var ink: Color { HelpiiColorValue(hex: paper.textInkHex).color }

    public var body: some View {
        ZStack {
            // The text stays at full strength.
            HelpiiColorValue(hex: paper.fillHex).color.opacity(0.95)
            ViewThatFits(in: .vertical) {
                let table = ArcTextFit.coverTable(for: state)
                ForEach(table.indices, id: \.self) { index in
                    coverText(table[index])
                }
            }
            .padding(.horizontal, 30)
            .padding(.vertical, 20)
        }
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(state.coverLabel), \(title)")
    }

    private func coverText(_ fit: ArcTextFit.Cover) -> some View {
        VStack(spacing: 8) {
            HStack(spacing: 10) {
                if let symbol = state.coverSymbol { Image(systemName: symbol).font(.system(size: fit.state, weight: .bold)) }
                Text(state.coverLabel).font(.system(size: fit.state, weight: .heavy))
            }
            .foregroundStyle(ink)
            Text(title)
                .font(.system(size: fit.title, weight: .heavy, design: .rounded))
                .foregroundStyle(ink.opacity(Self.titleOpacity(state: state)))
                .multilineTextAlignment(.center)
                .minimumScaleFactor(0.6)
                .frame(maxWidth: 340)
                .padding(8)
            if Self.showsBar(state: state) {
                // The large bar, at most 340 wide, 8 below the title.
                HelpiiArcProgressBar(plan: plan, isLarge: true, showsLabel: true, ink: ink)
                    .frame(maxWidth: 340)
                    .padding(.top, 8)
            }
        }
    }
}

/// Body faces.
struct ArcCardBody: View {
    let content: HelpiiArcCardContent
    let actions: ArcCardActions
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var ink: Color { HelpiiColorValue(hex: content.paper.textInkHex).color }

    private var liveKind: HelpiiLiveLineGlyph.Kind { content.liveLineKind.flatMap(HelpiiLiveLineGlyph.Kind.init(rawValue:)) ?? .thinking }

    /// `HelpiiLiveLineView` with the sites' and apps' icons after the text.
    @ViewBuilder private func liveLine(_ text: String, fontSize: CGFloat) -> some View {
        let icons = content.liveLineIcons.map { icon -> HelpiiLiveLineIcon in
            switch icon {
            case .site(let host): return .site(host: host)
            case .app(let toolkit, let name): return .app(toolkit: toolkit, name: name)
            }
        }
        if icons.isEmpty {
            HelpiiLiveLineView(kind: liveKind, text: text, ink: ink, fontSize: fontSize)
        } else {
            HelpiiLiveLineView(kind: liveKind, text: text, ink: ink, fontSize: fontSize, iconsKey: content.liveLineIcons.hashValue ^ content.liveLineMoreIcons) {
                HelpiiLiveLineIconStack(icons: icons, more: content.liveLineMoreIcons, size: fontSize + 2.5, ink: ink)
            }
        }
    }

    var body: some View {
        ViewThatFits(in: .vertical) {
            face
            ScrollView(.vertical, showsIndicators: false) { face }
        }
    }

    private var face: some View {
        Group {
            switch content.face {
            case .pinning:
                special(title: content.title, detail: ArcCopy.pinning, detailOpacity: 0.6)
            case .empty:
                Text(ArcCopy.nothingRunning)
                    .font(.system(size: 19, weight: .medium))
                    .foregroundStyle(ink.opacity(0.55))
                    .lineLimit(2)
            case .answer:
                if let answer = content.answer {
                    HelpiiResultCardFace(title: content.title, answer: answer, whenLine: content.whenLine, paper: content.paper, onChoose: actions.chooseAnswer, onCopyDraft: actions.copyDraft, onOpenDone: actions.openDoneLink)
                }
            case .working:
                workingFace
            case .summary:
                summaryFace
            }
        }
        .padding(.horizontal, 26)
        .padding(.top, 20)
        .padding(.bottom, 10)
    }

    private func special(title: String, detail: String, detailOpacity: Double) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.system(size: 26, weight: .bold))
                .foregroundStyle(ink)
                .lineLimit(2)
                .minimumScaleFactor(0.75)
            Text(detail)
                .font(.system(size: 20, weight: .medium))
                .foregroundStyle(ink.opacity(detailOpacity))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The title at 26 bold rounded, then with a plan the rows, else a spinner beside the live line at 18 or the step
    /// line at 19 medium, 0.65. The bar and the stop button are in the footer.
    private var workingFace: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(content.title)
                .font(.system(size: 26, weight: .bold, design: .rounded))
                .foregroundStyle(ink)
                .lineLimit(2)
                .minimumScaleFactor(0.75)
            if let plan = content.plan, !plan.steps.isEmpty {
                // The rows tick through `HelpiiPlanCascade`.
                HelpiiPlanCascade(plan: plan) { shown in
                    let current = shown.currentIndex
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(Array(shown.visibleRange), id: \.self) { index in
                            HelpiiArcPlanStepRow(step: shown.steps[index], isNow: index == current, ink: ink)
                            if index == current, let live = content.liveLine {
                                // `HelpiiLiveLineView` at 14.5.
                                liveLine(live, fontSize: 14.5)
                                    .padding(.leading, 31)
                                    .padding(.top, -4)
                            }
                        }
                    }
                }
            } else if content.currentStepLine == nil, let live = content.liveLine {
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    liveLine(live, fontSize: 18)
                        .layoutPriority(1)
                }
            } else {
                Text(content.currentStepLine ?? ArcCopy.gettingStarted)
                    .font(.system(size: 19, weight: .medium))
                    .foregroundStyle(ink.opacity(0.65))
                    .lineLimit(2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var summaryFace: some View {
        ViewThatFits(in: .vertical) {
            ForEach(ArcTextFit.body.indices, id: \.self) { index in
                let fit = ArcTextFit.body[index]
                VStack(alignment: .leading, spacing: fit.spacing) {
                    Text(content.title)
                        .font(.system(size: fit.title, weight: .bold))
                        .foregroundStyle(ink)
                    if let latest = content.latestLabel {
                        Text(latest).font(.system(size: 12, weight: .semibold)).foregroundStyle(ink.opacity(0.55)).lineLimit(1)
                    }
                    if let summary = content.summary {
                        Text(summary).font(.system(size: fit.body)).foregroundStyle(ink.opacity(0.72))
                    }
                    if !content.files.isEmpty { ArcFileRow(files: content.files, ink: ink, open: actions.openFile) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}

/// `HelpiiArcProgressBar`: track 16 large, 9 compact, 12 otherwise; label 21, 11, 14; large stacks the label under the
/// track ("N of M steps", 0.6), otherwise beside it ("N/M", 0.55); the count is the done steps; no or an empty plan is
/// indeterminate, with "Working" only when the label shows.
public struct HelpiiArcProgressBar: View {
    let plan: HelpiiArcPlan?
    var isLarge = false
    var showsLabel = true
    var isCompact = false
    var ink: Color = HelpiiColorValue(hex: ArcCardPaper.cream.textInkHex).color

    public static func fraction(done: Int, total: Int) -> Double {
        total > 0 ? min(1, max(0, Double(done) / Double(total))) : 0
    }

    static func trackHeight(isLarge: Bool, isCompact: Bool) -> CGFloat { isLarge ? 16 : (isCompact ? 9 : 12) }
    static func labelSize(isLarge: Bool, isCompact: Bool) -> CGFloat { isLarge ? 21 : (isCompact ? 11 : 14) }

    /// The one label: large "N of M steps", otherwise "N/M"; "Working" with no plan; nil when the label is off.
    static func label(plan: HelpiiArcPlan?, isLarge: Bool, showsLabel: Bool) -> String? {
        guard showsLabel else { return nil }
        guard let plan, !plan.steps.isEmpty else { return "Working" }
        return isLarge ? ArcCopy.stepsLabel(done: plan.doneCount, total: plan.steps.count) : ArcCopy.compactSteps(done: plan.doneCount, total: plan.steps.count)
    }

    public var body: some View {
        let height = Self.trackHeight(isLarge: isLarge, isCompact: isCompact)
        let determinate = plan.map { !$0.steps.isEmpty } ?? false
        let track = HelpiiArcGelTrack(
            segmentCount: determinate ? plan!.steps.count : 1, doneCount: determinate ? plan!.doneCount : 0, currentIndex: determinate ? plan!.currentIndex : nil,
            height: height, isIndeterminate: !determinate)
        let label = Self.label(plan: plan, isLarge: isLarge, showsLabel: showsLabel).map {
            Text($0).font(.system(size: Self.labelSize(isLarge: isLarge, isCompact: isCompact), weight: .semibold, design: .rounded).monospacedDigit())
        }
        Group {
            if isLarge {
                VStack(alignment: .center, spacing: 10) {
                    track
                    label?.foregroundStyle(ink.opacity(0.6))
                }
            } else {
                HStack(spacing: isCompact ? 9 : 12) {
                    track
                    label?.foregroundStyle(ink.opacity(0.55))
                }
            }
        }
        .animation(.spring(response: 0.5, dampingFraction: 0.85, blendDuration: 0), value: plan)
    }
}

/// Loops are `CoreAnimationPingPongLoop`, static under reduce motion.
struct HelpiiArcGelTrack: View {
    let segmentCount: Int
    let doneCount: Int
    let currentIndex: Int?
    let height: CGFloat
    let isIndeterminate: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static func currentIndex(in plan: HelpiiArcPlan) -> Int? { plan.currentIndex }

    static func indeterminateTracks(width: CGFloat) -> [CoreAnimationPingPongTrack] {
        [CoreAnimationPingPongTrack(.translationX, from: 0, to: 0.7 * width, half: 1.4)]
    }

    static let currentSegmentTracks = [CoreAnimationPingPongTrack(.opacity, from: 0.25, to: 0.45, half: 1.1)]

    /// Reduce motion centers the static indeterminate fill.
    static func indeterminateOffset(width: CGFloat, reduceMotion: Bool) -> CGFloat { reduceMotion ? 0.35 * width : 0 }

    static func segmentX(_ index: Int, count: Int, width: CGFloat) -> CGFloat {
        count > 0 ? width * CGFloat(min(max(index, 0), count)) / CGFloat(count) : 0
    }

    /// Only a real, unfinished segment.
    static func liveSegment(count: Int, current: Int?, width: CGFloat) -> (x: CGFloat, end: CGFloat, width: CGFloat)? {
        guard let current, current >= 0, current < count else { return nil }
        let x = segmentX(current, count: count, width: width), end = segmentX(current + 1, count: count, width: width)
        return (x, end, max(0, end - x))
    }

    /// Only when motion is allowed and there is something to sweep.
    static func showsShimmer(reduceMotion: Bool, segmentWidth: CGFloat) -> Bool { !reduceMotion && segmentWidth > 0 }

    private var fill: some View {
        Capsule()
            .fill(LinearGradient(stops: [
                .init(color: .white.opacity(0.7), location: 0),
                .init(color: .white.opacity(0.3), location: 0.18),
                .init(color: .white.opacity(0.5), location: 0.82),
                .init(color: .white.opacity(0.15), location: 1),
            ], startPoint: .top, endPoint: .bottom))
            .background(Capsule().fill(Color(white: 0.45)))
    }

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.07))
                    .overlay(Capsule().stroke(LinearGradient(colors: [.white.opacity(0.12), .white.opacity(0.04)], startPoint: .top, endPoint: .bottom), lineWidth: 1))
                    .shadow(color: .white.opacity(0.8), radius: 0, y: 1)
                if isIndeterminate {
                    CoreAnimationPingPongLoop(size: CGSize(width: 0.3 * width, height: height), tracks: Self.indeterminateTracks(width: width), isStatic: reduceMotion) { fill }
                        .offset(x: Self.indeterminateOffset(width: width, reduceMotion: reduceMotion))
                } else if let segment = Self.liveSegment(count: segmentCount, current: currentIndex, width: width) {
                    CoreAnimationPingPongLoop(size: CGSize(width: segment.width, height: height), tracks: Self.currentSegmentTracks, isStatic: reduceMotion) { fill }
                        .offset(x: segment.x)
                    if Self.showsShimmer(reduceMotion: reduceMotion, segmentWidth: segment.width) {
                        Color.clear
                            .frame(width: segment.end, height: height)
                            .overlay(alignment: .trailing) {
                                CoreAnimationShimmerSweep(peakWhiteOpacity: 0.85, sweepDurationSeconds: 1.3).frame(width: segment.width, height: height)
                            }
                            .clipShape(Capsule())
                            .allowsHitTesting(false)
                    }
                }
                if !isIndeterminate, doneCount >= 1 {
                    fill.frame(width: Self.segmentX(doneCount, count: segmentCount, width: width))
                }
            }
        }
        .frame(height: height)
    }
}

/// Text 0.5 when done, else 0.95 now and 0.7 waiting; semibold now, else medium. Icon box 20.
struct HelpiiArcPlanStepRow: View {
    let step: HelpiiArcPlan.Step
    var isNow = false
    var ink: Color = HelpiiColorValue(hex: ArcCardPaper.cream.textInkHex).color

    static func textOpacity(isDone: Bool, isNow: Bool) -> Double { isDone ? 0.5 : (isNow ? 0.95 : 0.7) }

    var body: some View {
        HStack(spacing: 11) {
            HelpiiPlanTickBox(isDone: step.isDone, isCurrent: isNow, size: 20, cornerRadius: 5, ink: ink, todoIsCircle: false)
            Text(step.text)
                .font(.system(size: 17, weight: isNow ? .semibold : .medium))
                .modifier(HelpiiPlanStrike(isDone: step.isDone, color: ink.opacity(0.35)))
                .foregroundStyle(ink.opacity(Self.textOpacity(isDone: step.isDone, isNow: isNow)))
                .lineLimit(1)
                .truncationMode(.tail)
                .animation(.easeOut(duration: 0.25), value: step.isDone)
        }
    }
}

public struct HelpiiArcStopButton: View {
    let action: () -> Void
    @ViewState private var isHovered = false

    public init(action: @escaping () -> Void) { self.action = action }

    public var body: some View {
        Button(action: action) {
            Image(systemName: "stop.fill").font(.system(size: 10)).foregroundStyle(Color.black)
                .frame(width: 28, height: 28)
                .background(Circle().fill(Color.white.opacity(0.8)))
        }
        .buttonStyle(.plain)
        .help(ArcCopy.stopHelp)
        .onHover { isHovered = $0 }
        .animation(.easeOut(duration: 0.16), value: isHovered)
        .overlay(alignment: .bottomTrailing) {
            if isHovered {
                VStack(alignment: .leading, spacing: 3) {
                    Text(ArcCopy.stopHelp).foregroundStyle(Color.white.opacity(0.95)).font(.system(size: 13, weight: .semibold))
                    Text(ArcCopy.stopBody).font(.system(size: 13)).foregroundStyle(Color.white.opacity(0.68))
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .frame(width: 240, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Color(white: 0.17)))
                .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).stroke(Color.white.opacity(0.12), lineWidth: 1))
                .shadow(color: .black.opacity(0.45), radius: 10, y: 4)
                .offset(y: -(26 + 8))
                .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .bottomTrailing)))
            }
        }
    }
}

struct ArcFileRow: View {
    static let maxChips = 2

    let files: [ArcFile]
    var ink: Color = HelpiiColorValue(hex: ArcCardPaper.cream.textInkHex).color
    let open: (ArcFile) -> Void

    var body: some View {
        HStack(spacing: 8) {
            ForEach(files.prefix(Self.maxChips)) { file in
                Button { open(file) } label: {
                    HStack(spacing: 8) {
                        ArcFileChipIcon(file: file)
                            .frame(width: 26, height: 26)
                            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.black.opacity(0.06)))
                        Text(file.title)
                            .foregroundStyle(Color.black)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .frame(maxWidth: 130, alignment: .leading)
                    }
                    .padding(.vertical, 6)
                    .padding(.horizontal, 12)
                    .frame(height: 38)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Color.black.opacity(0.1), lineWidth: 1))
                    .shadow(color: .black.opacity(0.08), radius: 3, y: 1)
                }
                .buttonStyle(.plain)
            }
            if files.count > Self.maxChips {
                Text("+\(files.count - Self.maxChips)").foregroundStyle(ink.opacity(0.5))
            }
        }
    }
}

/// `HelpiiCardFooter`. `wash` nil shows `HelpiiWindowTitleBarBackground`.
public struct HelpiiCardFooter: View {
    let content: HelpiiArcCardContent
    let actions: ArcCardActions

    private var nextStep: ArcNextStep? {
        guard let answer = content.answer else { return nil }
        return ArcNextStep.choose(
            next: answer.next.map { ($0.label, $0.open) },
            hasDraft: answer.draft != nil,
            isDraftCopied: false,
            hasAsk: answer.ask?.isEmpty == false
        )
    }

    public var body: some View {
        Group {
            if content.isTourPlaceholder {
                HStack(spacing: 6) {
                    Image(systemName: "clock")
                    Text(ArcCopy.tourFooter)
                }
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 18)
                .padding(.vertical, 9)
                .frame(height: 32)
                .background(Capsule().fill(HelpiiColorValue(hex: "#2F7CF6").color))
            } else if let request = content.request {
                requestRow(request)
            } else if content.face == .working {
                HStack(spacing: 12) {
                    HelpiiArcProgressBar(plan: content.plan, isLarge: false, showsLabel: true, ink: HelpiiColorValue(hex: content.paper.textInkHex).color)
                    if content.taskIsRunning { HelpiiArcStopButton(action: actions.stop) }
                }
                .padding(.leading, 22)
                .padding(.trailing, content.taskIsRunning ? 14 : 22)
                .padding(.vertical, content.taskIsRunning ? 8 : 12)
            } else {
                HStack(spacing: 12) {
                    if !actions.holdKeysLabel.isEmpty {
                        ArcHoldFollowUpLabel(state: actions.holdState, voiceFollowUp: actions.voiceFollowUp)
                    }
                    Spacer(minLength: 0)
                    if let step = nextStep {
                        HelpiiGelButton(step.title, systemImageName: step.symbol, isCompact: true) { actions.nextStep(step) }
                    }
                    if content.state == .suggested {
                        HelpiiGelButton(ArcCopy.startNow, systemImageName: "play.fill", isCompact: true, action: actions.startNow)
                    } else if content.jobID != nil {
                        HelpiiGelButton(ArcCopy.fullReport, systemImageName: "doc.text", appearance: .secondaryWhite, isCompact: true, action: actions.fullReport)
                    }
                }
                .padding(.horizontal, 22)
                .padding(.vertical, 12)
            }
        }
        .frame(maxWidth: .infinity)
        .background(HelpiiWindowTitleBarBackground(theme: content.paper.theme))
    }

    /// `HelpiiCardFooterRequestRow`: a 32 accent circle with a 14 bold white glyph, the title at 16.5 semibold in the
    /// card ink and the detail at 14, ink 0.6, then the buttons, 42 in, in a `ViewThatFits`. Spacings 9, 10, 3, 12 and
    /// 8; padding 22 and 12.
    private func requestRow(_ request: HelpiiCardFooterRequest) -> some View {
        let ink = HelpiiColorValue(hex: "#1C1E24").color
        let buttons = request.buttons(isJob: content.jobID != nil)
        return VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: request.symbol)
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(Color.white)
                    .frame(width: 32, height: 32)
                    .background(Circle().fill(HelpiiColorValue(hex: request.accentHex ?? "#D9543D").color.opacity(request.accentOpacity)))
                VStack(alignment: .leading, spacing: 3) {
                    Text(request.title).font(.system(size: 16.5, weight: .semibold)).foregroundStyle(ink).lineLimit(1)
                    // Two lines here.
                    if !request.detail.isEmpty {
                        Text(request.detail).font(.system(size: 14)).foregroundStyle(ink.opacity(0.6)).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            if !buttons.isEmpty {
                HStack(spacing: 12) {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 8) { requestButtons(request, buttons) }
                        VStack(alignment: .leading, spacing: 8) { requestButtons(request, buttons) }
                    }
                    Spacer(minLength: 0)
                }
                .padding(.leading, 42)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(request.detail.isEmpty ? request.title : "\(request.title). \(request.detail)")
    }

    @ViewBuilder
    private func requestButtons(_ request: HelpiiCardFooterRequest, _ buttons: [HelpiiCardFooterRequest.Button]) -> some View {
        ForEach(buttons, id: \.title) { button in
            HelpiiGelButton(button.title, systemImageName: button.symbol, appearance: button.isPrimary ? .primaryBlue : .secondaryWhite, cornerRadius: 100) {
                actions.requestButton(request, button.title)
            }
        }
    }
}

/// `Lift`: at progress p the cover shows at opacity p, 1 + 6 % × (1 − p) its size, 14 × (1 − p) higher and blurred 10 ×
/// (1 − p); a transition from 0 to 1.
struct HelpiiArcCoverLift: ViewModifier {
    let progress: CGFloat

    func body(content: Content) -> some View {
        content
            .opacity(progress)
            .scaleEffect(1 + (1 - progress) * 0.06, anchor: .center)
            .offset(x: 0, y: -(1 - progress) * 14)
            .blur(radius: (1 - progress) * 10, opaque: false)
    }

    static var transition: AnyTransition { .modifier(active: HelpiiArcCoverLift(progress: 0), identity: HelpiiArcCoverLift(progress: 1)) }
}
