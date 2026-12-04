import AppKit
import Foundation
import NotchCore
import SystemContext

/// The capture exclusion registry: one `WindowCapturePolicy` for the app, with the closure shapes each package asks
/// for. Every feature registers its panels here at creation and never sets `sharingType` itself.
@MainActor
public final class CaptureRegistry {
    public let policy: WindowCapturePolicy

    public init(policy: WindowCapturePolicy) {
        self.policy = policy
    }

    /// `NSApp.windows` behind the re-apply. Only the shell calls this.
    public static func live() -> CaptureRegistry {
        CaptureRegistry(policy: .forAppWindows())
    }

    public func register(_ window: CapturePolicyWindow, as panel: WindowCapturePolicy.Panel) {
        policy.assign(window, role: panel.role)
    }

    public func register(_ window: CapturePolicyWindow, role: WindowCapturePolicy.Role) {
        policy.assign(window, role: role)
    }

    /// NotchUI: `HelpiiWindowCaptureRole` has the same three cases and raw values as the policy's role.
    public func register(_ window: CapturePolicyWindow, notchRole: HelpiiWindowCaptureRole) {
        guard let role = WindowCapturePolicy.Role(rawValue: notchRole.rawValue) else { return }
        policy.assign(window, role: role)
    }

    /// Role 1. `CursorLayers` `onRegister`, DrawingHost's `registerCaptureExcluded`.
    public var excludeFromOwnCapture: (NSWindow) -> Void {
        { [weak self] window in
            MainActor.assumeIsolated { self?.policy.assign(window, role: .cursorChromeHiddenFromOwnCapture) }
        }
    }

    /// OnboardingKit `capturePolicy`: a role number, or nil to clear. Clearing is role 0, which is in neither set.
    public var onboardingCapturePolicy: (NSWindow, Int?) -> Void {
        { [weak self] window, role in
            MainActor.assumeIsolated {
                self?.policy.assign(window, role: role.flatMap(WindowCapturePolicy.Role.init(rawValue:)) ?? .ambientChrome)
            }
        }
    }

    public var showInRecordings: Bool { policy.showInRecordings }

    public func setShowInRecordings(_ value: Bool) {
        policy.setShowInRecordings(value)
    }

    /// For `CompanionScreenCaptureService`.
    public var ownCaptureExclusionIDs: Set<UInt32> {
        policy.ownCaptureExclusionIDs
    }
}
