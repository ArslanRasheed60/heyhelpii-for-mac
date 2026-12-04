import SwiftUI
import HelpiiDesign

/// `HelpiiEdgeShelfFramesKey`, in coordinate space `helpii-edge-shelf`.
public struct HelpiiEdgeShelfFramesKey: PreferenceKey {
    public static let defaultValue: [String: CGRect] = [:]
    public static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue()) { _, new in new }
    }
}

public extension ShelfMotion {
    var animation: Animation? {
        switch self {
        case .spring(let response, let damping): .spring(response: response, dampingFraction: damping, blendDuration: 0)
        case .disabled: nil
        }
    }
}

enum DeckAnimation {
    static let frontIndex = Animation.spring(response: 0.36, dampingFraction: 0.86, blendDuration: 0)
    static let metrics = Animation.spring(response: 0.42, dampingFraction: 0.86, blendDuration: 0)
    static let hovered = Animation.spring(response: 0.34, dampingFraction: 0.84, blendDuration: 0)
    static let keys = Animation.spring(response: 0.38, dampingFraction: 0.86, blendDuration: 0)
    static let pills = frontIndex

    static func item(isOpen: Bool, closesInstantly: Bool, rank: Int) -> Animation? {
        if !isOpen, closesInstantly { return nil }
        return Animation.spring(response: 0.42, dampingFraction: 0.84, blendDuration: 0).delay(isOpen ? Double(min(rank, 3)) * 0.04 : 0)
    }
}

struct DeckShrink: ViewModifier {
    var progress: Double
    var anchor: UnitPoint

    func body(content: Content) -> some View {
        content
            .scaleEffect(progress * 0.18 + 0.82, anchor: anchor)
            .offset(y: (1 - progress) * -12)
            .opacity(progress)
    }

    static func anchor(center: CGPoint, panel: CGSize) -> UnitPoint {
        UnitPoint(x: panel.width > 0 ? center.x / panel.width : 0.5, y: panel.height > 0 ? center.y / panel.height : 0.5)
    }
}

public struct HelpiiEdgeDeck: View {
    @ObservedObject var model: HelpiiEdgeShelfModel
    let actions: HelpiiEdgeShelfActions
    let content: (DeckItem) -> HelpiiArcCardContent
    let cardActions: (DeckItem) -> ArcCardActions

    public init(model: HelpiiEdgeShelfModel, actions: HelpiiEdgeShelfActions, content: @escaping (DeckItem) -> HelpiiArcCardContent, cardActions: @escaping (DeckItem) -> ArcCardActions) {
        self.model = model
        self.actions = actions
        self.content = content
        self.cardActions = cardActions
    }

    private var metrics: TopArcScreenMetrics { model.topArcMetrics ?? .fallback }

    public var body: some View {
        let front = model.frontIndex
        let peek = model.peekIndex
        let items = model.items
        ZStack(alignment: .topLeading) {
            railReporter(count: items.count, front: front, peek: peek)
            ForEach(Array(items.enumerated()), id: \.element.key) { index, item in
                if TopArcLayout.isRendered(index: index, front: front, hovered: peek) {
                    deckItem(item, index: index, front: front, peek: peek)
                }
            }
            ForEach(TopArcLayout.overflowPills(count: items.count, front: front, hovered: peek, metrics: metrics), id: \.side) { pill in
                HelpiiEdgeDeckMoreButton(side: pill.side, count: pill.count) {
                    actions.showDeckWindow(pill.targetIndex, "more_pill")
                }
                .background(frameReporter(pill.frameName))
                .position(pill.center)
                .opacity(model.isOpen ? 1 : 0)
                .zIndex(200)
                .animation(model.closesInstantly && !model.isOpen ? nil : DeckAnimation.pills, value: model.isOpen)
            }
        }
        .frame(width: metrics.panelSize.width, height: metrics.panelSize.height)
        .animation(DeckAnimation.frontIndex, value: front)
        .animation(DeckAnimation.metrics, value: model.topArcMetrics)
        .animation(DeckAnimation.hovered, value: peek)
        .animation(DeckAnimation.keys, value: items.map(\.key))
    }

    private func frameReporter(_ name: String) -> some View {
        GeometryReader { proxy in
            Color.clear.preference(key: HelpiiEdgeShelfFramesKey.self, value: [name: proxy.frame(in: .named("helpii-edge-shelf"))])
        }
    }

    @ViewBuilder
    private func railReporter(count: Int, front: Int, peek: Int?) -> some View {
        let rail = TopArcLayout.railFrame(count: count, front: front, hovered: peek, metrics: metrics)
        if model.isOpen, rail != .zero {
            Color.clear
                .frame(width: rail.width, height: rail.height)
                .preference(key: HelpiiEdgeShelfFramesKey.self, value: ["rail": rail])
                .position(x: rail.midX, y: rail.midY)
                .allowsHitTesting(false)
        }
    }

    @ViewBuilder
    private func deckItem(_ item: DeckItem, index: Int, front: Int, peek: Int?) -> some View {
        let isHovered = peek == index
        let isFront = index == front
        let open = TopArcLayout.placement(index: index, front: front, hovered: peek, metrics: metrics, isOpen: true)
        let placement = model.isOpen ? open : TopArcLayout.placement(index: index, front: front, hovered: peek, metrics: metrics, isOpen: false)
        let faceRect = isHovered ? open.frame : TopArcLayout.exposedFace(index: index, front: front, hovered: peek, metrics: metrics)
        let reportName = (isHovered ? "card:" : "face:") + item.key
        let anchor = DeckShrink.anchor(center: placement.center, panel: metrics.panelSize)

        HelpiiArcCard(
            content: content(item),
            isLive: isHovered && isFront,
            showsCover: !isFront && !isHovered,
            isPinned: item.isPinned,
            actions: cardActions(item),
            onClose: { actions.removeFromDock(item.key) }
        )
        .frame(width: TopArcLayout.cardSize.width, height: TopArcLayout.cardSize.height)
        .allowsHitTesting(isHovered && isFront)
        .overlay {
            if isHovered && !isFront {
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture(count: 1) { actions.showDeckWindow(index, "side_window_click") }
                    .help("Bring to the front")
            }
        }
        .scaleEffect(placement.scale)
        .rotationEffect(.degrees(placement.degrees))
        .opacity(placement.opacity)
        .position(placement.center)
        .zIndex(isHovered ? 100 : placement.z)
        .transition(.asymmetric(
            insertion: .opacity,
            removal: .modifier(active: DeckShrink(progress: 0, anchor: anchor), identity: DeckShrink(progress: 1, anchor: anchor))
        ))
        .animation(DeckAnimation.item(isOpen: model.isOpen, closesInstantly: model.closesInstantly, rank: abs(index - front)), value: model.isOpen)
        .preference(key: HelpiiEdgeShelfFramesKey.self, value: open.opacity > 0 && model.isOpen ? [reportName: faceRect] : [:])
    }
}

public struct HelpiiEdgeDeckMoreButton: View {
    let side: TopArcLayout.OverflowPill.Side
    let count: Int
    let action: () -> Void
    @ViewState private var isHovered = false

    public static func help(_ side: TopArcLayout.OverflowPill.Side) -> String {
        side == .left ? "Show the windows on the left" : "Show the windows on the right"
    }

    public var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: side == .left ? "chevron.left" : "chevron.right")
                    .font(.system(size: 10, weight: .bold))
                Text("\(count) more")
                    .font(.system(size: 12, weight: .semibold).monospacedDigit())
            }
            .foregroundStyle(Color.white.opacity(isHovered ? 1 : 0.86))
            .padding(.horizontal, 12)
            .frame(height: 26)
            .background(
                Capsule().fill(LinearGradient(colors: [Color(white: isHovered ? 0.24 : 0.19), Color(white: 0.10)], startPoint: .top, endPoint: .bottom))
            )
            .overlay(Capsule().stroke(Color.white.opacity(isHovered ? 0.28 : 0.16), lineWidth: 1))
            .shadow(color: .black.opacity(0.35), radius: 8, y: 3)
        }
        .buttonStyle(.plain)
        .scaleEffect(isHovered ? 1.05 : 1)
        .animation(.easeOut(duration: 0.14), value: isHovered)
        .onHover { isHovered = $0 }
        .help(Self.help(side))
    }
}

public struct HelpiiTopArcBackground: View {
    let metrics: TopArcScreenMetrics
    let isOpen: Bool
    let closesInstantly: Bool
    @ObservedObject private var glass = HelpiiGlass.shared

    /// Under glass the shade is much lighter, so the glass notch in front of it has the desktop to show, not black.
    public static let glassShadeOpacity = 0.3

    public static func shadeOpacity(isOpen: Bool, isGlass: Bool) -> Double { isOpen ? (isGlass ? glassShadeOpacity : 1) : 0 }

    public static let radialStops: [(opacity: Double, location: Double)] = [(1, 0), (0.96, 0.38), (0.78, 0.60), (0.42, 0.80), (0.12, 0.92), (0, 1)]

    public static func opacityAnimation(isOpen: Bool, closesInstantly: Bool) -> Animation {
        if isOpen { return .easeInOut(duration: 0.32) }
        return closesInstantly ? .easeOut(duration: 0.2) : .easeInOut(duration: 0.26)
    }

    public var body: some View {
        let height = TopArcLayout.backgroundHeight(metrics)
        let width = metrics.panelSize.width
        // The radial takes the linear as a mask, so the two multiply into one soft falloff.
        ZStack(alignment: .top) {
            Color.black
                .frame(width: width * 2, height: height * 1.5)
                .mask(
                    RadialGradient(
                        stops: Self.radialStops.map { .init(color: Color.black.opacity($0.opacity), location: $0.location) },
                        center: .top,
                        startRadius: 0,
                        endRadius: max(width, height * 1.5)
                    )
                )
        }
        .frame(width: width, height: metrics.panelSize.height, alignment: .top)
        .clipped()
        .mask(alignment: .top) {
            LinearGradient(
                stops: [.init(color: .black, location: 0), .init(color: .black.opacity(0.45), location: 0.5), .init(color: .clear, location: 1)],
                startPoint: .top,
                endPoint: .bottom
            )
            .frame(width: width, height: height + 56)
        }
        .allowsHitTesting(false)
        .opacity(Self.shadeOpacity(isOpen: isOpen, isGlass: glass.isActive))
        .animation(DeckAnimation.metrics, value: metrics)
        .animation(Self.opacityAnimation(isOpen: isOpen, closesInstantly: closesInstantly), value: isOpen)
    }
}

/// Panel content: background behind the deck, and the voice pill over both.
public struct EdgeShelfRootView: View {
    @ObservedObject var model: HelpiiEdgeShelfModel
    let actions: HelpiiEdgeShelfActions
    let content: (DeckItem) -> HelpiiArcCardContent
    let cardActions: (DeckItem) -> ArcCardActions
    let voicePill: () -> AnyView?

    public init(
        model: HelpiiEdgeShelfModel, actions: HelpiiEdgeShelfActions, content: @escaping (DeckItem) -> HelpiiArcCardContent,
        cardActions: @escaping (DeckItem) -> ArcCardActions, voicePill: @escaping () -> AnyView? = { nil }
    ) {
        self.model = model
        self.actions = actions
        self.content = content
        self.cardActions = cardActions
        self.voicePill = voicePill
    }

    /// The pill's top padding: two points under the hardware notch, or 10 on a screen without one.
    public static func voicePillTopPadding(metrics: TopArcScreenMetrics) -> CGFloat {
        metrics.hardwareNotch.map { $0.maxY + 2 } ?? 10
    }

    public var body: some View {
        ZStack(alignment: .topLeading) {
            HelpiiTopArcBackground(metrics: model.topArcMetrics ?? .fallback, isOpen: model.isOpen, closesInstantly: model.closesInstantly)
            HelpiiEdgeDeck(model: model, actions: actions, content: content, cardActions: cardActions)
            if let metrics = model.topArcMetrics, let pill = voicePill() {
                pill
                    .frame(width: metrics.panelSize.width)
                    .padding(.top, Self.voicePillTopPadding(metrics: metrics))
            }
        }
        .coordinateSpace(name: "helpii-edge-shelf")
        .onPreferenceChange(HelpiiEdgeShelfFramesKey.self) { frames in
            MainActor.assumeIsolated { actions.framesChanged(frames) }
        }
    }
}
