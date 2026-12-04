import CoreGraphics
import Foundation

/// Paints the full-screen glow. `AppKitDriveGlowPresenter` is the real one.
@MainActor
public protocol DriveGlowPresenting: AnyObject {
    func present(on screen: DriveScreen, accent: DriveColor, reduceMotion: Bool)
    func setActing(_ acting: Bool)
    func hide(animated: Bool)
}

/// `HelpiiSystemWindowPickerYield`: the window picker or Mission Control is up. Owned by the notch shell.
@MainActor
public protocol SystemPickerYielding: AnyObject {
    var isYielding: Bool { get }
}

/// The drive's visible presence: the glow plus the notch surface. The glow yields to the system picker; the notch
/// surface is always updated.
@MainActor
public final class TakeOverOverlay: TakeOverOverlaying {
    private let notch: DriveNotchState
    private let glow: any DriveGlowPresenting
    private let yield: (any SystemPickerYielding)?
    private let reduceMotion: @MainActor () -> Bool

    public private(set) var notchDriveToken: UUID?

    public init(
        notch: DriveNotchState, glow: any DriveGlowPresenting, yield: (any SystemPickerYielding)?,
        reduceMotion: @escaping @MainActor () -> Bool
    ) {
        self.notch = notch
        self.glow = glow
        self.yield = yield
        self.reduceMotion = reduceMotion
    }

    public func show(on screen: DriveScreen?, accent: DriveColor, status: String) {
        if let token = notchDriveToken {
            notch.endDriving(token: token)
        }
        notchDriveToken = notch.beginDriving(status: status, accent: accent)
        glow.hide(animated: false)
        guard let screen, yield?.isYielding != true else { return }
        glow.present(on: screen, accent: accent, reduceMotion: reduceMotion())
    }

    public func updateStatus(_ status: String) {
        guard let token = notchDriveToken else { return }
        notch.updateStatus(status, token: token)
    }

    public func setActing(_ acting: Bool) {
        if let token = notchDriveToken {
            notch.setActing(acting, token: token)
        }
        glow.setActing(acting)
    }

    public func setWaitingForUserMouse(_ waiting: Bool) {
        guard let token = notchDriveToken else { return }
        notch.setWaitingForUserMouse(waiting, token: token)
    }

    public func hide(animated: Bool) {
        if let token = notchDriveToken {
            notch.endDriving(token: token)
        }
        notchDriveToken = nil
        glow.hide(animated: animated)
    }
}
