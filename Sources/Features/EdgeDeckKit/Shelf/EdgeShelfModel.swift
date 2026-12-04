import CoreGraphics
import Foundation

@MainActor
public final class HelpiiEdgeShelfModel: ObservableObject {
    @Published public var isOpen = false
    @Published public var closesInstantly = false
    @Published public var isTourShowcase = false
    @Published public var hoveredSlug: String?
    @Published public var shownHelpiiSlug: String?
    @Published public var shownJobRailKey: String?
    @Published public var statusTick = 0
    @Published public var composingSlug: String?
    @Published public var voiceFollowUpSlug: String?
    @Published public var isTabTucked = false
    @Published public var deckFocusIndex: Int?
    @Published public var topArcMetrics: TopArcScreenMetrics?
    @Published public var isNotchExpanded = false
    @Published public var closedFromDockAt: [String: Date] = [:]
    @Published public var items: [DeckItem] = []

    public init() {}

    public var frontIndex: Int { TopArcLayout.frontIndex(focus: deckFocusIndex, count: items.count) }

    /// First item whose key is hovered, only while open.
    public var peekIndex: Int? {
        guard isOpen, let hoveredSlug else { return nil }
        return items.firstIndex { $0.key == hoveredSlug }
    }
}

/// `HelpiiEdgeShelfGeometry`, fed by the deck's frame preferences.
public struct HelpiiEdgeShelfGeometry: Equatable, Sendable {
    public var railFrame: CGRect = .null
    public var handleFrame: CGRect = .null
    public var cardFrame: CGRect = .null
    public var faceFrames: [String: CGRect] = [:]
    public var moreFrames: [CGRect] = []

    public init() {}

    /// Named frames from `HelpiiEdgeShelfFramesKey`.
    public init(frames: [String: CGRect]) {
        for (name, rect) in frames {
            if name == "rail" { railFrame = rect }
            else if name == "handle" { handleFrame = rect }
            else if name.hasPrefix("card:") { cardFrame = rect }
            else if name.hasPrefix("face:") { faceFrames[String(name.dropFirst(5))] = rect }
            else if name.hasPrefix("more:") { moreFrames.append(rect) }
        }
    }

    public func faceKey(at point: CGPoint) -> String? {
        faceFrames.keys.sorted().first { faceFrames[$0]?.contains(point) == true }
    }
}

/// `HelpiiEdgeShelfActions`. Bound by `EdgeShelfEngine.actions`.
public struct HelpiiEdgeShelfActions {
    public var framesChanged: ([String: CGRect]) -> Void
    public var togglePin: (String) -> Void
    public var openJob: (String) -> Void
    public var pinJob: (String) -> Void
    public var dismissJob: (String) -> Void
    public var openHome: () -> Void
    public var closeCard: () -> Void
    public var removeFromDock: (String) -> Void
    public var showDeckWindow: (Int, String) -> Void

    public init(framesChanged: @escaping ([String: CGRect]) -> Void, togglePin: @escaping (String) -> Void, openJob: @escaping (String) -> Void, pinJob: @escaping (String) -> Void, dismissJob: @escaping (String) -> Void, openHome: @escaping () -> Void, closeCard: @escaping () -> Void, removeFromDock: @escaping (String) -> Void, showDeckWindow: @escaping (Int, String) -> Void) {
        self.framesChanged = framesChanged
        self.togglePin = togglePin
        self.openJob = openJob
        self.pinJob = pinJob
        self.dismissJob = dismissJob
        self.openHome = openHome
        self.closeCard = closeCard
        self.removeFromDock = removeFromDock
        self.showDeckWindow = showDeckWindow
    }
}
