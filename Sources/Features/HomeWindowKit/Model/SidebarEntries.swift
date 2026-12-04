import HelpiiDesign
import Foundation

public enum HelpiiStickyHeaderState: Int, CaseIterable, Sendable {
    case queued, working, needsYou, failed, stopped, new, done, idle, pinning, suggested

    /// Row tag copy.
    public var sidebarTag: String? {
        switch self {
        case .working: "working"
        case .queued: "queued"
        case .needsYou: "you"
        case .failed: "oops"
        case .new: "new"
        default: nil
        }
    }

    /// Header subtitle.
    public var statusLabel: String? {
        switch self {
        case .queued: "Queued"
        case .working: "Working"
        case .needsYou: "Needs you"
        case .failed: "Didn't finish"
        case .stopped: "Interrupted"
        case .new, .done: "Ready to view"
        case .pinning: "Pinning"
        case .suggested: "Ready to start"
        case .idle: nil
        }
    }

    public var belongsInWorking: Bool {
        switch self {
        case .queued, .working, .needsYou, .pinning: true
        default: false
        }
    }
}

/// Order, default and fills from.
public enum HelpiiPaperStock: String, CaseIterable, Sendable {
    case sky, butter, mint, periwinkle, peach, blush, kraft, cream

    public var fillHex: String {
        switch self {
        case .sky: "#D7E5FF"
        case .butter: "#FEEEC7"
        case .mint: "#D3F0DC"
        case .periwinkle: "#E3DEFF"
        case .peach: "#FFDDC9"
        case .blush: "#FFC7E1"
        case .kraft: "#EEE3CF"
        case .cream: "#F3E9CC"
        }
    }

    public var fill: HelpiiColorValue { HelpiiColorValue(hex: fillHex) }

    public var inkHex: String {
        switch self {
        case .sky: "#1B3A8C"
        case .butter: "#5A3A00"
        case .mint: "#1D5A33"
        case .periwinkle: "#2B3990"
        case .peach: "#8A3B0F"
        case .blush: "#7A1F35"
        case .kraft: "#5A3D16"
        case .cream: "#2D5BE3"
        }
    }

    public var ink: HelpiiColorValue { HelpiiColorValue(hex: inkHex) }
}

public enum HelpiiHandoffGlyph: String, CaseIterable, Sendable {
    case drive, macStep, yourTurn, heyHelpii
}

/// Active beats inactive, then newer beats older.
public struct HelpiiEdgeDockRecency: Comparable, Sendable {
    public var isActive: Bool
    public var date: Date

    public init(isActive: Bool, date: Date) {
        self.isActive = isActive
        self.date = date
    }

    public static func < (lhs: Self, rhs: Self) -> Bool {
        if lhs.isActive != rhs.isActive { return rhs.isActive }
        return lhs.date < rhs.date
    }
}

public struct HeyHelpiiWindowSidebarEntry: Identifiable, Equatable, Sendable {
    public var key: String
    public var name: String
    public var state: HelpiiStickyHeaderState
    public var recency: HelpiiEdgeDockRecency
    public var stock: HelpiiPaperStock
    public var symbolName: String
    public var glyph: HelpiiHandoffGlyph?
    /// A Helpii pinned to the dock. A pinned one has no `xmark`.
    public var isPinned: Bool
    /// The row's newest result came from a routine run: its dot reads "New scheduled message".
    public var isRoutineMessage: Bool

    public var id: String { key }

    public init(
        key: String,
        name: String,
        state: HelpiiStickyHeaderState,
        recency: HelpiiEdgeDockRecency,
        stock: HelpiiPaperStock = .cream,
        symbolName: String,
        glyph: HelpiiHandoffGlyph? = nil,
        isPinned: Bool = false,
        isRoutineMessage: Bool = false
    ) {
        self.key = key
        self.name = name
        self.state = state
        self.recency = recency
        self.stock = stock
        self.symbolName = symbolName
        self.glyph = glyph
        self.isPinned = isPinned
        self.isRoutineMessage = isRoutineMessage
    }

    /// The dot in front of the row's tag (`HomeSpaceSidebarUnreadDot`).
    public var unreadDot: HomeSpaceSidebarUnreadDotState? {
        HomeSpaceSidebarUnreadDotState.forRow(state: state, isRoutineMessage: isRoutineMessage)
    }

    /// Other keys (the main thread) never show the `xmark` here.
    public var isMovableToEarlier: Bool {
        switch HeyHelpiiWindowKey(rawValue: key) {
        case .job: true
        case .helpii: !isPinned
        default: false
        }
    }

    public static let helpiiSymbol = "sparkles"
    public static let jobSymbol = "checklist"
    public static let mainSymbol = "bubble.left.and.bubble.right.fill"

    /// Fixed first row of the sidebar.
    public static func main(state: HelpiiStickyHeaderState = .idle, now: Date = .distantPast) -> Self {
        Self(
            key: HeyHelpiiWindowKey.mainRaw,
            name: "HeyHelpii",
            state: state,
            recency: HelpiiEdgeDockRecency(isActive: true, date: now),
            stock: .sky,
            symbolName: mainSymbol,
            glyph: .heyHelpii
        )
    }
}

public struct HeyHelpiiWindowSidebarEntries: Equatable, Sendable {
    public var working: [HeyHelpiiWindowSidebarEntry]
    public var recents: [HeyHelpiiWindowSidebarEntry]
    public var earlier: [HeyHelpiiWindowSidebarEntry]

    /// Bucketing and sort of. The app supplies it.
    public init(entries: [HeyHelpiiWindowSidebarEntry], recentKeys: Set<String>) {
        // Buckets Helpiis and jobs only.
        let sorted = entries
            .filter { HeyHelpiiWindowKey(rawValue: $0.key).map { $0 != .main && $0 != .settings } ?? true }
            .sorted { $0.recency > $1.recency }
        working = sorted.filter { $0.state.belongsInWorking }
        recents = sorted.filter { !$0.state.belongsInWorking && recentKeys.contains($0.key) }
        earlier = sorted.filter { !$0.state.belongsInWorking && !recentKeys.contains($0.key) }
    }
}

public enum HeyHelpiiWindowRowMath {
    /// Fold of unicode scalars from 7, `(h * 31 + v) & 0xffff`.
    public static func seed(forKey key: String) -> Int {
        key.unicodeScalars.reduce(7) { ($0 * 31 + Int($1.value)) & 0xffff }
    }

    public static func jitter(seed: Int) -> Double { Double(seed % 7) - 3 }

    public static func glyphRotationDegrees(seed: Int, isHovered: Bool, isSelected: Bool) -> Double {
        isHovered && !isSelected ? jitter(seed: seed) * -1.4 : 0
    }

    public static func rowRotationDegrees(isSelected: Bool) -> Double { isSelected ? -0.7 : 0 }

    public static func glyphScale(isHovered: Bool, isSelected: Bool) -> Double { isHovered && !isSelected ? 1.08 : 1 }
}
