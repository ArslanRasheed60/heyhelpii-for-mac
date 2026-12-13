import AppKit
import HelpiiDesign
import NotchCore
import SwiftUI

/// Peek state: the tab machine from NotchCore plus open telemetry. The app owns presentation.
@MainActor
public final class NotchPeekModel: ObservableObject {
    @Published public var tabs: HelpiiNotchTabs
    /// The Home greeting's two numbers: Helpiis and jobs working, and those that need the person.
    @Published public var homeWorkingCount = 0
    @Published public var homeNeedsYouCount = 0
    public private(set) var openedAt: Date?
    public private(set) var openedOnTab = ""

    public var telemetry: (String, [String: String]) -> Void = { _, _ in }

    public init(tabs: HelpiiNotchTabs = .init()) { self.tabs = tabs }

    public func noteOpened(now: Date) {
        openedAt = now
        openedOnTab = tabs.selected.name
    }

    public func noteClosed(now: Date) {
        guard let openedAt else { return }
        self.openedAt = nil
        if let event = NotchPeekRules.closeTelemetry(openedOnTab: openedOnTab, openSeconds: now.timeIntervalSince(openedAt)) {
            telemetry(event.action, ["open_seconds": "\(event.openSeconds)"])
        }
    }

    public func select(_ tab: HelpiiNotchTab) { tabs.select(tab) }
}

/// `NotchHeyHelpiiPeekSurface` shell. Tab bodies are supplied: home and settings are other packages.
public struct NotchHeyHelpiiPeekSurface<Home: View, Chat: View, Settings: View, Document: View, FullReply: View>: View {
    @ObservedObject var model: NotchPeekModel
    var hardwareNotchTopInset: CGFloat
    @ViewBuilder var home: () -> Home
    @ViewBuilder var chat: () -> Chat
    @ViewBuilder var settings: () -> Settings
    @ViewBuilder var document: () -> Document
    @ViewBuilder var fullReply: (String) -> FullReply
    var resizeHandles: AnyView?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject private var glass = HelpiiGlass.shared

    public init(model: NotchPeekModel, hardwareNotchTopInset: CGFloat, resizeHandles: AnyView? = nil,
                @ViewBuilder home: @escaping () -> Home, @ViewBuilder chat: @escaping () -> Chat,
                @ViewBuilder settings: @escaping () -> Settings, @ViewBuilder document: @escaping () -> Document,
                @ViewBuilder fullReply: @escaping (String) -> FullReply) {
        self.model = model
        self.hardwareNotchTopInset = hardwareNotchTopInset
        self.resizeHandles = resizeHandles
        self.home = home
        self.chat = chat
        self.settings = settings
        self.document = document
        self.fullReply = fullReply
    }

    private var top: CGFloat { max(30, hardwareNotchTopInset) }
    private var tabAnimation: Animation { reduceMotion ? .easeOut(duration: 0.18) : .spring(response: 0.32, dampingFraction: 0.88) }
    private var insertion: AnyTransition { reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .top)) }

    /// An open full report is the only thing shown: the tab under it fades out and takes no clicks. Under glass the
    /// report has no backing of its own, so the chat would show through it. The tab stays alive, so its scroll place is
    /// still there when the report closes.
    static func tabOpacity(fullReplyIsOpen: Bool) -> Double { fullReplyIsOpen ? 0 : 1 }

    public var body: some View {
        let fullReplyIsOpen = model.tabs.expandedReplyEntryID != nil
        ZStack(alignment: .top) {
            content
                .padding(.top, top + 8)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .animation(tabAnimation) { $0.opacity(Self.tabOpacity(fullReplyIsOpen: fullReplyIsOpen)) }
                .allowsHitTesting(!fullReplyIsOpen)
                .accessibilityHidden(fullReplyIsOpen)
            if let entryID = model.tabs.expandedReplyEntryID {
                fullReply(entryID)
                    .offset(y: -6)
                    .padding(.bottom, -6)
                    .transition(.opacity.combined(with: .scale(scale: 0.98, anchor: .top)))
            }
            NotchHeyHelpiiPeekHeaderRow(model: model)
                .padding(.horizontal, 12)
                .padding(.top, 4)
                .offset(y: -6)
            resizeHandles
        }
        .background(alignment: .top) {
            // Under glass the notch's own glass is the backing.
            VStack(spacing: 0) {
                Color.black
                LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: 56)
            }
            .padding(.horizontal, -18)
            .padding(.vertical, -6)
            .opacity(glass.isActive ? 0 : 1)
            .allowsHitTesting(false)
        }
        .animation(tabAnimation, value: model.tabs.selected)
        .environment(\.colorScheme, .dark)
    }

    @ViewBuilder private var content: some View {
        switch model.tabs.selected {
        case .home: home().transition(insertion)
        case .chat: chat().transition(insertion)
        case .settings: settings().transition(insertion)
        case .document: document().transition(insertion)
        }
    }
}

struct NotchHeyHelpiiPeekHeaderRow: View {
    @ObservedObject var model: NotchPeekModel

    var body: some View {
        HStack(spacing: 6) {
            NotchHeyHelpiiPeekSwitcher(model: model)
            Spacer(minLength: 0)
        }
    }
}

struct NotchHeyHelpiiPeekSwitcher: View {
    @ObservedObject var model: NotchPeekModel
    @Namespace private var selection

    private let tabs: [HelpiiNotchTab] = [.home, .chat, .settings]

    var body: some View {
        HStack(spacing: 2) {
            ForEach(tabs, id: \.self) { tab in
                NotchHeyHelpiiPeekSwitcherButton(tab: tab, isSelected: model.tabs.selected == tab, namespace: selection) {
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) { model.select(tab) }
                }
            }
        }
        .padding(2)
        .background(Capsule().fill(Color.white.opacity(0.05)))
    }
}

/// The Home tab draws the app's own mark, 16 wide with a 1.35 stroke in the label's colour, and a press on it makes the
/// mark blink.
struct NotchHeyHelpiiPeekSwitcherButton: View {
    static let markWidth: CGFloat = 16
    static let markStrokeWeight: CGFloat = 1.35

    let tab: HelpiiNotchTab
    let isSelected: Bool
    let namespace: Namespace.ID
    let action: () -> Void
    @ViewState private var isHovered = false
    @ViewState private var blinkCount = 0

    /// Only the Home tab counts its presses.
    static func blinkCount(afterPressing tab: HelpiiNotchTab, current: Int) -> Int {
        tab == .home ? current + 1 : current
    }

    /// White at 0.92 when selected, 0.75 under the pointer, else 0.5.
    static func labelOpacity(isSelected: Bool, isHovered: Bool) -> Double {
        isSelected ? 0.92 : (isHovered ? 0.75 : 0.5)
    }

    var body: some View {
        let color = Color.white.opacity(Self.labelOpacity(isSelected: isSelected, isHovered: isHovered))
        Button {
            blinkCount = Self.blinkCount(afterPressing: tab, current: blinkCount)
            action()
        } label: {
            icon(color)
                .foregroundStyle(color)
                .frame(width: 34, height: 24)
                .background {
                    if isSelected {
                        Capsule().fill(Color.white.opacity(0.14)).matchedGeometryEffect(id: "selection", in: namespace)
                    }
                }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help(tab.title)
        .accessibilityLabel(tab.title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    @ViewBuilder
    private func icon(_ color: Color) -> some View {
        if tab == .home {
            HelpiiBrandMarkView(markWidth: Self.markWidth, strokeColor: color, strokeWeight: Self.markStrokeWeight, blinkTrigger: blinkCount)
        } else {
            Image(systemName: tab.symbolName).font(.system(size: 11, weight: .semibold))
        }
    }
}

/// `NotchHeyHelpiiTopFade`: gradient over a 30-segment eased ramp.
public struct NotchHeyHelpiiTopFade: View {
    var height: CGFloat
    public init(height: CGFloat = 56) { self.height = height }

    public static func rampStops(segments: Int = 30, power: Double = NotchChatProvisional.topFadeEasingPower) -> [Gradient.Stop] {
        (0...segments).map { index in
            let t = Double(index) / Double(segments)
            return .init(color: .black.opacity(pow(1 - t, power)), location: t)
        }
    }

    public var body: some View {
        LinearGradient(stops: Self.rampStops(), startPoint: .top, endPoint: .bottom)
            .frame(height: height)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}
