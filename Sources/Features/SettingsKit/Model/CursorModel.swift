import Foundation

public enum CursorColorChoice: String, CaseIterable, Identifiable, Sendable {
    case red, blue, yellow, green
    case purple, pink, orange, teal, indigo, graphite

    public var id: String { rawValue }

    public var hex: String {
        switch self {
        case .red: "#FF4C4C"
        case .blue: "#3380FF"
        case .yellow: "#D4A017"
        case .green: "#26C281"
        case .purple: "#8E5CF7"
        case .pink: "#FF5CA8"
        case .orange: "#FF8A2B"
        case .teal: "#14B8C4"
        case .indigo: "#5856D6"
        case .graphite: "#6E6E73"
        }
    }

    /// Missing or unmatched falls back to blue.
    public static func resolve(hex: String?) -> CursorColorChoice {
        allCases.first { $0.hex.caseInsensitiveCompare(hex ?? "") == .orderedSame } ?? .blue
    }

    public var accessibilityLabel: String { "\(rawValue.capitalized) cursor" }
    public static let accessibilityHint = "Picks the color for the cursor and the app"
}

/// The goodbye and fly-back paths belong to the cursor owner.
@MainActor
public protocol CursorSettingsServices: AnyObject {
    var isCursorDocked: Bool { get }
    func setCursorDocked(_ docked: Bool)
    func cursorColorDidChange(hex: String)
}

@MainActor
public final class CursorSettingsModel: ObservableObject {
    @Published public private(set) var color: CursorColorChoice
    @Published public private(set) var isDocked: Bool

    private let store: SettingsKeyValueStore
    private let services: CursorSettingsServices

    public init(store: SettingsKeyValueStore, services: CursorSettingsServices) {
        self.store = store
        self.services = services
        color = CursorColorChoice.resolve(hex: store.string(forKey: SettingsKey.cursorColorHex))
        isDocked = services.isCursorDocked
    }

    public func select(_ choice: CursorColorChoice) {
        guard choice != color else { return }
        color = choice
        store.set(choice.hex, forKey: SettingsKey.cursorColorHex)
        services.cursorColorDidChange(hex: choice.hex)
    }

    /// The service can refuse, for example mid-flight, so the published value is read back.
    public func setDocked(_ docked: Bool) {
        services.setCursorDocked(docked)
        isDocked = services.isCursorDocked
    }
}
