import NotchCore
import SwiftUI

/// Surface content other features own, read when drawing. Added by this feature, connected by the shell. A nil result draws nothing.
/// Drive comes from Companion's `DriveNotchState`; Home, Settings, document and morning from Work's packages.
@MainActor
public protocol SurfacesContentProviding: AnyObject {
    func driveSurface(isConsent: Bool, hardwareNotchTopInset: CGFloat) -> AnyView?
    func morningSurface(hardwareNotchTopInset: CGFloat) -> AnyView?
    func peekHome() -> AnyView?
    func peekSettings(sectionIndex: Binding<Int>) -> AnyView?
    func documentContent(url: URL) -> AnyView?
    func updateCard(railKey: String, kind: HelpiiNotchUpdateKind, hardwareNotchTopInset: CGFloat) -> AnyView?
    func agentFace(seed: String, title: String) -> AnyView?
    /// The stored portraits, so a Helpii looks the same in the notch as in Home.
    func applyPortraits(_ view: AnyView) -> AnyView
}

public extension SurfacesContentProviding {
    func driveSurface(isConsent: Bool, hardwareNotchTopInset: CGFloat) -> AnyView? { nil }
    func morningSurface(hardwareNotchTopInset: CGFloat) -> AnyView? { nil }
    func peekHome() -> AnyView? { nil }
    func peekSettings(sectionIndex: Binding<Int>) -> AnyView? { nil }
    func documentContent(url: URL) -> AnyView? { nil }
    func updateCard(railKey: String, kind: HelpiiNotchUpdateKind, hardwareNotchTopInset: CGFloat) -> AnyView? { nil }
    func agentFace(seed: String, title: String) -> AnyView? { nil }
    func applyPortraits(_ view: AnyView) -> AnyView { view }
}
