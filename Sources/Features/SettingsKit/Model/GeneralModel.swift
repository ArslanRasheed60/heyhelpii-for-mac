import Foundation

public enum ManualUpdateCheckState: Equatable, Sendable {
    case idle, checking, upToDate, foundUpdate, failed
}

public struct UpdateStatus: Equatable, Sendable {
    public var isReadyToInstall: Bool
    public var availableVersion: String?
    public var manualCheck: ManualUpdateCheckState

    public init(isReadyToInstall: Bool = false, availableVersion: String? = nil, manualCheck: ManualUpdateCheckState = .idle) {
        self.isReadyToInstall = isReadyToInstall
        self.availableVersion = availableVersion
        self.manualCheck = manualCheck
    }
}

/// settings "Updates".
public struct UpdateRowPresentation: Equatable, Sendable {
    public var title: String
    /// A few words on the check or the update found. Nil while there is nothing to say.
    public var subtitle: String?
    /// The running version, as the sidebar footer shows it without the app's name.
    public var versionText: String
    public var buttonTitle: String
    public var isChecking: Bool

    /// `footerText` is the sidebar footer.
    public init(status: UpdateStatus, footerText: String) {
        versionText = footerText.replacingOccurrences(of: "HeyHelpii ", with: "")

        if status.isReadyToInstall {
            title = "Update ready to install"
        } else if status.availableVersion != nil {
            title = "Update available"
        } else {
            title = "App updates"
        }

        if let available = status.availableVersion {
            subtitle = "Version \(available)"
        } else {
            switch status.manualCheck {
            case .upToDate: subtitle = "Up to date"
            case .failed: subtitle = "Couldn't check. Try again later."
            case .idle, .checking, .foundUpdate: subtitle = nil
            }
        }

        isChecking = status.manualCheck == .checking
        if status.isReadyToInstall {
            buttonTitle = "Install & Relaunch"
        } else if status.availableVersion != nil {
            buttonTitle = "Update app"
        } else if isChecking {
            buttonTitle = "Checking…"
        } else {
            buttonTitle = "Check for updates"
        }
    }
}

/// What the General page asks of the app.
@MainActor
public protocol GeneralSettingsServices: AnyObject {
    var isRegularActivationPolicy: Bool { get }
    func setRegularActivationPolicy(_ regular: Bool)
    func updateWindowSharing(showInScreenRecordings: Bool)
    func saveBugReport()
    /// The app decides.
    var canReplayWelcomeTour: Bool { get }
    func startWelcomeTourReplay()
    /// Registered on first launch, with this setting to turn it off.
    var launchesAtLogin: Bool { get }
    func setLaunchesAtLogin(_ enabled: Bool)
}

extension GeneralSettingsServices {
    public var launchesAtLogin: Bool { false }
    public func setLaunchesAtLogin(_ enabled: Bool) {}
}

/// Own-feed updates only exist after stable signing. Nil means the version row has no button.
@MainActor
public protocol UpdateServing: AnyObject {
    var status: UpdateStatus { get }
    func checkForUpdates()
    func installAndRelaunch()
}

@MainActor
public final class GeneralSettingsModel: ObservableObject {
    @Published public private(set) var isDockIconEnabled: Bool
    @Published public private(set) var showsInScreenRecordings: Bool
    @Published public var updateStatus: UpdateStatus
    @Published public private(set) var launchesAtLogin: Bool

    public let footerText: String
    public let updater: UpdateServing?
    private let store: SettingsKeyValueStore
    private let services: GeneralSettingsServices

    public init(store: SettingsKeyValueStore, services: GeneralSettingsServices, footerText: String, updater: UpdateServing? = nil) {
        self.store = store
        self.services = services
        self.footerText = footerText
        self.updater = updater
        isDockIconEnabled = store.bool(forKey: SettingsKey.dockIcon) ?? true
        showsInScreenRecordings = store.bool(forKey: SettingsKey.showInScreenRecordings) ?? SettingsKey.showInScreenRecordingsDefault
        launchesAtLogin = services.launchesAtLogin
        updateStatus = updater?.status ?? UpdateStatus()
    }

    public var updateRow: UpdateRowPresentation {
        UpdateRowPresentation(status: updateStatus, footerText: footerText)
    }

    public func setDockIcon(_ enabled: Bool) {
        guard enabled != isDockIconEnabled else { return }
        isDockIconEnabled = enabled
        store.set(enabled, forKey: SettingsKey.dockIcon)
        if services.isRegularActivationPolicy != enabled {
            services.setRegularActivationPolicy(enabled)
        }
    }

    public func setShowsInScreenRecordings(_ enabled: Bool) {
        showsInScreenRecordings = enabled
        store.set(enabled, forKey: SettingsKey.showInScreenRecordings)
        services.updateWindowSharing(showInScreenRecordings: enabled)
    }

    public var isContentProtected: Bool { !showsInScreenRecordings }

    public func setContentProtection(_ on: Bool) { setShowsInScreenRecordings(!on) }

    /// Reads the service back: a refused change leaves the switch where the system has it.
    public func setLaunchesAtLogin(_ enabled: Bool) {
        services.setLaunchesAtLogin(enabled)
        launchesAtLogin = services.launchesAtLogin
    }

    public func pressUpdateButton() {
        guard let updater else { return }
        if updateStatus.isReadyToInstall {
            updater.installAndRelaunch()
        } else {
            updater.checkForUpdates()
        }
        updateStatus = updater.status
    }

    public func reportBug() { services.saveBugReport() }

    public func replayWelcomeTour() {
        guard services.canReplayWelcomeTour else { return }
        store.remove(forKey: SettingsKey.tutorialCompletedAt)
        services.startWelcomeTourReplay()
    }
}
