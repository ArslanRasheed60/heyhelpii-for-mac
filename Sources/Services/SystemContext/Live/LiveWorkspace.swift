import Foundation
import AppKit
import AVFoundation
import ApplicationServices
import CoreGraphics

extension RunningAppInfo {
    init(_ app: NSRunningApplication) {
        self.init(bundleIdentifier: app.bundleIdentifier, localizedName: app.localizedName,
                  executableName: app.executableURL?.deletingPathExtension().lastPathComponent,
                  processIdentifier: app.processIdentifier, isActive: app.isActive)
    }
}

public struct LiveScreenshotEnvironment: ScreenshotEnvironment {
    public init() {}
    public func onScreenWindows() -> [WindowListEntry]? { LiveWindowList.onScreen() }
    public func runningApplication(pid: Int32) -> RunningAppInfo? {
        NSRunningApplication(processIdentifier: pid).map(RunningAppInfo.init)
    }
    public func runningApplications() -> [RunningAppInfo] { NSWorkspace.shared.runningApplications.map(RunningAppInfo.init) }
    public var frontmostProcessIdentifier: Int32? { NSWorkspace.shared.frontmostApplication?.processIdentifier }
    public var frontmostApplication: RunningAppInfo? { NSWorkspace.shared.frontmostApplication.map(RunningAppInfo.init) }
}

@MainActor
public final class LiveWorkspaceEvents: WorkspaceEventSource {
    private final class Token { var observers: [NSObjectProtocol] = [] }
    public init() {}

    public func addObservers(_ handlers: WorkspaceHandlers) -> AnyObject {
        let token = Token()
        let center = NSWorkspace.shared.notificationCenter
        let pairs: [(Notification.Name, @MainActor (RunningAppInfo?) -> Void)] = [
            (NSWorkspace.didActivateApplicationNotification, handlers.activated),
            (NSWorkspace.didLaunchApplicationNotification, handlers.launched),
            (NSWorkspace.didTerminateApplicationNotification, handlers.terminated)]
        for (name, handler) in pairs {
            token.observers.append(center.addObserver(forName: name, object: nil, queue: .main) { note in
                let app = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication).map(RunningAppInfo.init)
                Task { @MainActor in handler(app) }
            })
        }
        return token
    }

    public func removeObservers(_ token: AnyObject) {
        guard let token = token as? Token else { return }
        token.observers.forEach(NSWorkspace.shared.notificationCenter.removeObserver)
    }
}

public enum LiveFaceTime {
    @MainActor public static func processIdentifiers() -> Set<Int32> {
        Set(NSWorkspace.shared.runningApplications
            .filter { $0.bundleIdentifier.map(MeetingWindowRule.faceTimeBundleIdentifiers.contains) ?? false }
            .map(\.processIdentifier))
    }
}

extension NSWindow: CapturePolicyWindow {
    public var captureWindowNumber: Int { windowNumber }
    public var captureSharing: WindowSharing {
        get { sharingType == .none ? .none : .readOnly }
        set { sharingType = newValue == .none ? .none : .readOnly }
    }
}

public extension WindowCapturePolicy {
    static func forAppWindows() -> WindowCapturePolicy { WindowCapturePolicy { NSApp.windows } }
}

public extension MissionControlMonitor {
    /// Start: own windows posting a loss of `.visible` begin a watch. Keep the returned observer.
    func observeOcclusion(center: NotificationCenter = .default) -> NSObjectProtocol {
        center.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: nil, queue: .main) { [weak self] note in
            guard let window = note.object as? NSWindow, !window.occlusionState.contains(.visible) else { return }
            Task { @MainActor in self?.ownWindowLostVisibility() }
        }
    }
}

/// Status reads only; no call here can raise a prompt.
public struct LivePermissionReader: PermissionReading {
    private let store: PermissionSnapshotStore
    public init(store: PermissionSnapshotStore) { self.store = store }
    public func currentStatus() -> PermissionStatus {
        PermissionStatus(accessibility: AXIsProcessTrusted(),
                         screenRecording: CGPreflightScreenCaptureAccess(),
                         microphone: AVCaptureDevice.authorizationStatus(for: .audio) == .authorized,
                         screenContent: store.hasScreenContentPermission)
    }
}

public enum LiveSingleInstance {
    /// `true` means the caller must `NSApp.terminate(nil)` and return.
    public static func anotherInstanceIsRunning() -> Bool {
        SingleInstanceGuard.anotherInstanceIsRunning(bundleIdentifier: Bundle.main.bundleIdentifier,
                                                     ownPID: ProcessInfo.processInfo.processIdentifier) { id in
            NSRunningApplication.runningApplications(withBundleIdentifier: id)
                .map { .init(processIdentifier: $0.processIdentifier, isTerminated: $0.isTerminated) }
        }
    }
}
