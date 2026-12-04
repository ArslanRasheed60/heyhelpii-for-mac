import CoreGraphics
import Foundation

/// What the pure layer needs to know about one `NSScreen`. The app builds these from AppKit; nothing here imports it.
public struct NotchScreenDescription: Equatable, Sendable {
    public var displayIdentifier: NotchDisplayIdentifier
    public var frame: CGRect
    public var safeAreaTop: CGFloat
    public var auxiliaryTopLeftArea: CGRect?
    public var auxiliaryTopRightArea: CGRect?
    public var isScreenDevice: Bool
    /// `NSStatusBar.system.thickness`, used by the overlay top bands.
    public var statusBarThickness: CGFloat

    public init(
        displayIdentifier: NotchDisplayIdentifier,
        frame: CGRect,
        safeAreaTop: CGFloat = 0,
        auxiliaryTopLeftArea: CGRect? = nil,
        auxiliaryTopRightArea: CGRect? = nil,
        isScreenDevice: Bool = true,
        statusBarThickness: CGFloat = 24
    ) {
        self.displayIdentifier = displayIdentifier
        self.frame = frame
        self.safeAreaTop = safeAreaTop
        self.auxiliaryTopLeftArea = auxiliaryTopLeftArea
        self.auxiliaryTopRightArea = auxiliaryTopRightArea
        self.isScreenDevice = isScreenDevice
        self.statusBarThickness = statusBarThickness
    }

    /// The single hardware test used everywhere.
    public var hasHardwareNotch: Bool { safeAreaTop > NotchGeometry.hardwareNotchSafeAreaThreshold }
}

/// `NSScreen.screens` in order, plus `NSScreen.main`.
public struct NotchScreenSet: Equatable, Sendable {
    public var screens: [NotchScreenDescription]
    public var mainDisplayIdentifier: NotchDisplayIdentifier?

    public init(screens: [NotchScreenDescription], mainDisplayIdentifier: NotchDisplayIdentifier? = nil) {
        self.screens = screens
        self.mainDisplayIdentifier = mainDisplayIdentifier
    }

    public func screen(for identifier: NotchDisplayIdentifier) -> NotchScreenDescription? {
        screens.first { $0.displayIdentifier == identifier }
    }

    public var mainScreen: NotchScreenDescription? {
        mainDisplayIdentifier.flatMap(screen(for:))
    }

    /// First real screen with a hardware notch, then `NSScreen.main`, then the first screen.
    public var primaryNotchScreen: NotchScreenDescription? {
        screens.first { $0.isScreenDevice && $0.hasHardwareNotch } ?? mainScreen ?? screens.first
    }

    /// Screen under the pointer, then primary, then main. The "any instance key" fallback lives with the caller, which
    /// owns the instances.
    public func expansionScreen(containing point: CGPoint) -> NotchScreenDescription? {
        screens.first { $0.frame.contains(point) } ?? primaryNotchScreen ?? mainScreen
    }
}

/// All sizes are points before content scale unless a name says otherwise.
public enum NotchGeometry {
    public static let hardwareNotchSafeAreaThreshold: CGFloat = 1
    public static let syntheticClosedSize = CGSize(width: 60, height: 8)
    public static let fallbackHardwareClosedWidth: CGFloat = 240
    public static let minimumAuxiliaryGap: CGFloat = 80
    public static let streamModeContentScale: CGFloat = 1.5
    public static let floatingSliverGap: CGFloat = 4
    public static let envelopeTolerance: CGFloat = 0.5
    /// 10 pt of concave shoulder per side is inside every frame width.
    public static let silhouetteShoulderWidth: CGFloat = 10

    public static func closedSize(for screen: NotchScreenDescription?) -> CGSize {
        guard let screen, screen.hasHardwareNotch else { return syntheticClosedSize }
        let height = ceil(screen.safeAreaTop) + 1
        if let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea {
            let gap = right.minX - left.maxX
            if gap > minimumAuxiliaryGap {
                return CGSize(width: ceil(gap) + 1 + 20, height: height)
            }
        }
        return CGSize(width: fallbackHardwareClosedWidth, height: height)
    }

    /// Used by all strip surfaces, so a sliver grows into a 32 tall strip.
    public static func barHeight(closedHeight: CGFloat) -> CGFloat {
        closedHeight < 20 ? 32 : closedHeight
    }

    /// With `HelpiiStreamMode` read by the caller.
    public static func contentScale(for screen: NotchScreenDescription?, streamMode: Bool) -> CGFloat {
        let hasNotch = screen?.hasHardwareNotch ?? false
        return !hasNotch && streamMode ? streamModeContentScale : 1
    }

    public static func hardwareTopInset(for screen: NotchScreenDescription?) -> CGFloat {
        guard let screen, screen.hasHardwareNotch else { return 0 }
        return screen.safeAreaTop
    }

    public static func envelopeFrame(for screen: NotchScreenDescription, contentScale s: CGFloat) -> CGRect {
        let width = 820 * s
        let height = min(900 * s, max(120, screen.frame.height - 80))
        return CGRect(x: screen.frame.midX - width / 2, y: screen.frame.maxY - height, width: width, height: height)
    }

    /// A closed synthetic notch floats 4 pt below the top edge; any open surface touches the top.
    public static func visibleFrame(
        visibleSize: CGSize,
        presentation: NotchPresentation,
        screen: NotchScreenDescription,
        contentScale s: CGFloat
    ) -> CGRect {
        let width = visibleSize.width * s
        let height = visibleSize.height * s
        let gap = isFloatingSliver(presentation: presentation, screen: screen) ? floatingSliverGap * s : 0
        return CGRect(x: screen.frame.midX - width / 2, y: screen.frame.maxY - height - gap, width: width, height: height)
    }

    public static func isFloatingSliver(presentation: NotchPresentation, screen: NotchScreenDescription?) -> Bool {
        presentation == .idle && !(screen?.hasHardwareNotch ?? false)
    }

    /// True when all four values are within 0.5 pt.
    public static func framesMatch(_ a: CGRect, _ b: CGRect, tolerance: CGFloat = envelopeTolerance) -> Bool {
        abs(a.origin.x - b.origin.x) <= tolerance
            && abs(a.origin.y - b.origin.y) <= tolerance
            && abs(a.size.width - b.size.width) <= tolerance
            && abs(a.size.height - b.size.height) <= tolerance
    }

    public static func envelopeNeedsUpdate(newEnvelope: CGRect, storedEnvelope: CGRect?, currentPanelFrame: CGRect) -> Bool {
        guard let storedEnvelope, newEnvelope == storedEnvelope else { return true }
        return !framesMatch(currentPanelFrame, newEnvelope)
    }

    /// `visibleSilhouetteRectInHostBounds` has the origin deltas and no y flip.
    public static func silhouetteRectInHostBounds(hitFrame: CGRect, envelope: CGRect) -> CGRect {
        CGRect(
            x: hitFrame.origin.x - envelope.origin.x,
            y: hitFrame.origin.y - envelope.origin.y,
            width: hitFrame.width,
            height: hitFrame.height
        )
    }

    /// Width of the drawn body inside a frame of `frameWidth`.
    public static func bodyWidth(frameWidth: CGFloat) -> CGFloat {
        frameWidth - 2 * silhouetteShoulderWidth
    }
}
