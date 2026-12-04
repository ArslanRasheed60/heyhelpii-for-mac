import Foundation

/// The page has no plan, meter or sign-in.
public struct AccountUsageLine: Identifiable, Equatable, Sendable {
    public var label: String
    public var value: String

    public var id: String { label }

    public init(label: String, value: String) {
        self.label = label
        self.value = value
    }
}

public enum AccountCopy {
    public static let notReadyTitle = "Set up a model"
    public static let notReadyBody = "Add an API key to start."
    public static let addKey = "Add API key"
    public static let removeKey = "Remove API key"
    public static let eraseTitle = "Erase all local data"
    public static let quit = "Quit HeyHelpii"
}

@MainActor
public protocol AccountSettingsServices: AnyObject {
    var isProviderReady: Bool { get }
    var displayName: String { get }
    func usageLines() -> [AccountUsageLine]
    func openProviderSetup()
    func removeAPIKey()
    func presentLocalErase()
    func quit()
}

@MainActor
public final class AccountSettingsModel: ObservableObject {
    @Published public private(set) var isProviderReady: Bool
    @Published public private(set) var usageLines: [AccountUsageLine]

    public let services: AccountSettingsServices

    public init(services: AccountSettingsServices) {
        self.services = services
        isProviderReady = services.isProviderReady
        usageLines = services.usageLines()
    }

    /// `HomeSpaceAccountAvatarDisc` initial.
    public var avatarInitial: String { services.displayName.first.map { String($0).uppercased() } ?? "" }

    public func refresh() {
        isProviderReady = services.isProviderReady
        usageLines = services.usageLines()
    }

    public func removeAPIKey() {
        services.removeAPIKey()
        refresh()
    }
}
