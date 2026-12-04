import Foundation

public struct RunningAppInfo: Equatable, Sendable {
    public var bundleIdentifier: String?
    public var localizedName: String?
    /// Executable URL's last path component without extension.
    public var executableName: String?
    public var processIdentifier: Int32
    public var isActive: Bool
    public init(bundleIdentifier: String?, localizedName: String? = nil, executableName: String? = nil,
                processIdentifier: Int32 = 0, isActive: Bool = false) {
        self.bundleIdentifier = bundleIdentifier
        self.localizedName = localizedName
        self.executableName = executableName
        self.processIdentifier = processIdentifier
        self.isActive = isActive
    }
}

public enum SecureCommerceMatcher {
    public static let prefixes = ["com.apple.appstore", "com.apple.appstoreagent", "com.apple.appstoredaemon",
                                  "com.apple.commerce", "com.apple.commercekit", "com.apple.storeagent",
                                  "com.apple.storekit", "com.apple.storeuid"]
    public static func matches(bundleIdentifier: String?) -> Bool {
        guard let id = bundleIdentifier?.lowercased() else { return false }
        return prefixes.contains { id.hasPrefix($0) }
    }
}

public enum ScreenshotToolMatcher {
    public static let bundleIdentifiers: Set<String> = ["com.apple.screencaptureui", "com.apple.screenshot", "com.apple.screenshot.launcher"]
    public static let names: Set<String> = ["screencaptureui", "screenshot"]

    /// A present bundle id is the whole answer; the name is not consulted.
    public static func isTool(_ app: RunningAppInfo) -> Bool {
        if let id = app.bundleIdentifier { return bundleIdentifiers.contains(id.lowercased()) }
        if let name = app.localizedName?.lowercased(), names.contains(name) { return true }
        if let name = app.executableName?.lowercased(), names.contains(name) { return true }
        return false
    }

    /// `app` resolves an owner pid to a running application.
    public static func isToolWindow(_ window: WindowListEntry, app: (Int32) -> RunningAppInfo?) -> Bool {
        guard window.isVisibleByAlpha, let bounds = window.bounds, bounds.width >= 4, bounds.height >= 4,
              bounds.width * bounds.height >= 64 else { return false }
        if let owner = window.ownerName?.lowercased(), names.contains(owner) { return true }
        if let pid = window.ownerPID, let running = app(pid) { return isTool(running) }
        return false
    }

    /// Cmd+Shift+4 or 5 seen by the Escape tap: key codes 21, 23, no Option, no Fn, autorepeat 0. Cmd+Shift+3 has no entry.
    public static func isScreenshotShortcut(keyCode: Int, command: Bool, shift: Bool, option: Bool,
                                            function: Bool, isAutorepeat: Bool) -> Bool {
        (keyCode == 21 || keyCode == 23) && command && shift && !option && !function && !isAutorepeat
    }
}

/// Teardown, in order. Shared with secure commerce mode.
public enum CompatibilityTeardownStep: Equatable, CaseIterable, Sendable {
    case postDismissPanel
    case cancelTransientHide
    case clearStreamCursorBubble
    case hideResponseCards
    case clearSpatialGuidance
    case hideHandoffVoiceStop
    case hideHandoff
    case hideFollowUpRegionOverlay
    case stopLaunchFlights
    case hideOverlay
    case markOverlayHidden

    /// The log string says `system_capture_compatibility` even when commerce mode called it.
    public static let spatialGuidanceClearReason = "overlay_hide:system_capture_compatibility"
}

/// Everything the modes read and do in the app. The app implements this over its overlay, shortcut and media owners.
@MainActor
public protocol CompatibilityHost: AnyObject {
    var isOverlayVisible: Bool { get set }
    var overlayHasWindows: Bool { get }
    var hasAccessibilityPermission: Bool { get }
    var isOnboarded: Bool { get }
    var allPermissionsGranted: Bool { get }
    var isHelpiiCursorEnabled: Bool { get }
    var isShowInScreenRecordingsEnabled: Bool { get }

    func perform(_ step: CompatibilityTeardownStep)
    /// Stop the global shortcut monitor and remove the Escape tap.
    func stopInputMonitors()
    /// Start the global shortcut monitor and create the Escape tap if absent. Idempotent.
    func startInputMonitors()
    /// `hasShownOverlayBefore = true`, show on all screens.
    func showOverlayOnAllScreens()
    func restoreHandoff()
    func reapplyCapturePolicyToAllWindows()
    func setCapturePolicyGlobal(_ showInRecordings: Bool)
    func startWindowPickerWatch()
    func noteDrawingStaleWatch()

    var showOnboardingVideo: Bool { get }
    var hasIntroVideoPlayer: Bool { get }
    /// `timeControlStatus` playing or waiting, or rate above 0.
    var isIntroVideoPlayingOrWaiting: Bool { get }
    func pauseIntroVideo()
    func playIntroVideo()
    func tearDownIntroVideo()
}

public protocol ScreenshotEnvironment: Sendable {
    func onScreenWindows() -> [WindowListEntry]?
    func runningApplication(pid: Int32) -> RunningAppInfo?
    func runningApplications() -> [RunningAppInfo]
    var frontmostProcessIdentifier: Int32? { get }
    var frontmostApplication: RunningAppInfo? { get }
}

public struct WorkspaceHandlers {
    public var activated: @MainActor (RunningAppInfo?) -> Void
    public var launched: @MainActor (RunningAppInfo?) -> Void
    public var terminated: @MainActor (RunningAppInfo?) -> Void
    public init(activated: @escaping @MainActor (RunningAppInfo?) -> Void,
                launched: @escaping @MainActor (RunningAppInfo?) -> Void = { _ in },
                terminated: @escaping @MainActor (RunningAppInfo?) -> Void = { _ in }) {
        self.activated = activated
        self.launched = launched
        self.terminated = terminated
    }
}

@MainActor
public protocol WorkspaceEventSource: AnyObject {
    /// Returned token removes the observers when passed to `removeObservers`.
    func addObservers(_ handlers: WorkspaceHandlers) -> AnyObject
    func removeObservers(_ token: AnyObject)
}
