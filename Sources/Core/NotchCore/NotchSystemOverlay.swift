import CoreGraphics
import Foundation

/// `frame` is in global AppKit coordinates, comparable with `NSEvent.mouseLocation`.
public struct NotchSystemOverlayWindow: Equatable, Sendable {
    public var frame: CGRect
    public var level: Int
    public var ownerPID: Int32
    public var ownerBundleID: String?
    public var windowNumber: Int?

    public init(frame: CGRect, level: Int, ownerPID: Int32, ownerBundleID: String?, windowNumber: Int?) {
        self.frame = frame
        self.level = level
        self.ownerPID = ownerPID
        self.ownerBundleID = ownerBundleID
        self.windowNumber = windowNumber
    }
}

/// Which `CGWindowListCopyWindowInfo` windows count as system overlays.
public enum NotchSystemOverlayFilter {
    public static let excludedCaptureBundles: Set<String> = [
        "com.apple.screencaptureui",
        "com.apple.screenshot",
        "com.apple.screenshot.launcher",
    ]
    public static let systemUIBundles: Set<String> = [
        "com.apple.spotlight",
        "com.apple.controlcenter",
        "com.apple.systemuiserver",
        "com.apple.notificationcenterui",
    ]
    public static let bandTolerance: CGFloat = 2
    public static let maximumMenuBarWindowHeight: CGFloat = 44
    public static let minimumSystemUISize: CGFloat = 40
    public static let interactiveLevelRange = 24..<102

    public static func isSystemUI(bundleID: String?) -> Bool {
        guard let bundleID else { return false }
        return systemUIBundles.contains(bundleID.lowercased())
    }

    /// Full screen width, `max(statusBar thickness, safe top)` tall, at the screen top.
    public static func topBand(for screen: NotchScreenDescription) -> CGRect {
        let height = max(screen.statusBarThickness, screen.safeAreaTop)
        return CGRect(x: screen.frame.minX, y: screen.frame.maxY - height, width: screen.frame.width, height: height)
    }

    /// Inside the band grown 2 pt.
    static func isInsideBand(_ window: CGRect, band: CGRect) -> Bool {
        band.insetBy(dx: -bandTolerance, dy: -bandTolerance).contains(window)
    }

    /// A menu bar height window hanging from the band's top.
    static func hangsFromBandTop(_ window: CGRect, band: CGRect) -> Bool {
        abs(window.maxY - band.maxY) <= bandTolerance
            && window.height <= maximumMenuBarWindowHeight
            && window.minX >= band.minX - bandTolerance
            && window.maxX <= band.maxX + bandTolerance
    }

    /// Spans the band's full width and overlaps it vertically.
    static func spansBand(_ window: CGRect, band: CGRect) -> Bool {
        window.minX <= band.minX + bandTolerance
            && window.maxX >= band.maxX - bandTolerance
            && window.maxY > band.minY
            && window.minY < band.maxY
    }

    public static func accepts(_ window: NotchSystemOverlayWindow, ownPID: Int32, topBands: [CGRect]) -> Bool {
        if window.ownerPID == ownPID || window.level < 0 { return false }
        if window.frame.width <= 1 || window.frame.height <= 1 { return false }
        if let bundle = window.ownerBundleID?.lowercased(), excludedCaptureBundles.contains(bundle) { return false }
        let inTopBand = topBands.contains {
            isInsideBand(window.frame, band: $0)
                || hangsFromBandTop(window.frame, band: $0)
                || spansBand(window.frame, band: $0)
        }
        if inTopBand { return false }
        if isSystemUI(bundleID: window.ownerBundleID) {
            return window.frame.height > minimumSystemUISize && window.frame.width > minimumSystemUISize
        }
        return interactiveLevelRange.contains(window.level)
    }
}

/// It lets Spotlight, Control Center, notifications and similar UI sit above an expanded notch, and stops the notch
/// reacting while the pointer is inside them.
public struct NotchSystemOverlayCoordinator: Equatable, Sendable {
    public static let defaultLevel = 26
    public static let probeInterval: TimeInterval = 0.15
    public static let engagementHold: TimeInterval = 0.6
    public static let pointerStripGrowth: CGFloat = 60

    public struct Surface: Equatable, Sendable {
        public var visibleFrame: CGRect?
        public var keepsAboveMenuBar: Bool
        public var level: Int

        public init(visibleFrame: CGRect? = nil, keepsAboveMenuBar: Bool = true, level: Int = NotchSystemOverlayCoordinator.defaultLevel) {
            self.visibleFrame = visibleFrame
            self.keepsAboveMenuBar = keepsAboveMenuBar
            self.level = level
        }
    }

    public private(set) var windows: [NotchSystemOverlayWindow] = []
    public private(set) var waitingForPointerReturn = false
    public private(set) var pendingUntil = Date.distantPast
    public private(set) var lastActivatedPID: Int32?
    public private(set) var returnToPID: Int32?
    public private(set) var lastActivationWasSystem = false
    public private(set) var lastActivationPreserved = false
    public private(set) var isEngagedWithOverlay = false
    public private(set) var windowNumbersPresentBeforeEngagement: Set<Int> = []
    public private(set) var surfaces: [NotchDisplayIdentifier: Surface] = [:]
    public private(set) var nextProbeAt = Date.distantPast
    public private(set) var isProbeRunning = false

    public init() {}

    /// Compact strips stay above the menu bar at 26; tall surfaces drop below overlapping system UI.
    public static func level(visibleFrame: CGRect?, keepsAboveMenuBar: Bool, windows: [NotchSystemOverlayWindow]) -> Int {
        guard !keepsAboveMenuBar, let visibleFrame else { return defaultLevel }
        let overlapping = windows.filter { $0.frame.intersects(visibleFrame) }.map(\.level)
        guard let lowest = overlapping.min() else { return defaultLevel }
        return min(defaultLevel, lowest - 1)
    }

    /// `keepsAboveMenuBar = visibleH ≤ max(closedH, 44)`; `visibleH` is before content scale.
    public static func keepsAboveMenuBar(visibleHeight: CGFloat, closedHeight: CGFloat) -> Bool {
        visibleHeight <= max(closedHeight, NotchSystemOverlayFilter.maximumMenuBarWindowHeight)
    }

    public func level(for display: NotchDisplayIdentifier) -> Int? {
        surfaces[display]?.level
    }

    /// Returns the new level when it changed, for `setLevel`.
    @discardableResult
    public mutating func updateSurface(_ display: NotchDisplayIdentifier, visibleFrame: CGRect?, keepsAboveMenuBar: Bool) -> Int? {
        var surface = surfaces[display] ?? Surface()
        surface.visibleFrame = visibleFrame
        surface.keepsAboveMenuBar = keepsAboveMenuBar
        let isNew = surfaces[display] == nil
        let level = Self.level(visibleFrame: visibleFrame, keepsAboveMenuBar: keepsAboveMenuBar, windows: windows)
        let changed = isNew || level != surface.level
        surface.level = level
        surfaces[display] = surface
        return changed ? level : nil
    }

    public mutating func removeSurface(_ display: NotchDisplayIdentifier) {
        surfaces[display] = nil
    }

    public func isEngaged(now: Date) -> Bool {
        if now < pendingUntil { return true }
        guard isEngagedWithOverlay else { return false }
        return windows.contains { window in
            guard let number = window.windowNumber else { return true }
            return !windowNumbersPresentBeforeEngagement.contains(number)
        }
    }

    mutating func engage(now: Date) {
        if !isEngagedWithOverlay {
            windowNumbersPresentBeforeEngagement = Set(windows.compactMap(\.windowNumber))
        }
        isEngagedWithOverlay = true
        pendingUntil = now.addingTimeInterval(Self.engagementHold)
        waitingForPointerReturn = true
    }

    mutating func endEngagement() {
        isEngagedWithOverlay = false
        windowNumbersPresentBeforeEngagement = []
        pendingUntil = .distantPast
        waitingForPointerReturn = false
    }

    /// At most every 0.15 s and one task at a time. True means start a window probe now.
    public mutating func tick(
        now: Date,
        surfaceOpen: Bool,
        force: Bool,
        mouseLocation: CGPoint,
        screens: [NotchScreenDescription]
    ) -> Bool {
        guard !isProbeRunning, force || now > nextProbeAt else { return false }
        nextProbeAt = now.addingTimeInterval(Self.probeInterval)
        let pointerInStrip = screens.contains {
            NotchSystemOverlayFilter.topBand(for: $0)
                .insetBy(dx: 0, dy: -Self.pointerStripGrowth)
                .contains(mouseLocation)
        }
        guard surfaceOpen || pointerInStrip || isEngaged(now: now) else { return false }
        isProbeRunning = true
        return true
    }

    /// After a probe. Returns `(display, level)` for each surface whose level changed.
    public mutating func probeFinished(windows newWindows: [NotchSystemOverlayWindow]) -> [(display: NotchDisplayIdentifier, level: Int)] {
        isProbeRunning = false
        windows = newWindows
        if newWindows.isEmpty {
            isEngagedWithOverlay = false
            windowNumbersPresentBeforeEngagement = []
        } else if isEngagedWithOverlay {
            waitingForPointerReturn = true
        }
        var changes: [(display: NotchDisplayIdentifier, level: Int)] = []
        for (display, surface) in surfaces.sorted(by: { $0.key < $1.key }) {
            let level = Self.level(visibleFrame: surface.visibleFrame, keepsAboveMenuBar: surface.keepsAboveMenuBar, windows: newWindows)
            if level != surface.level {
                surfaces[display]?.level = level
                changes.append((display, level))
            }
        }
        return changes
    }

    /// True means the hover tick must leave hover alone.
    public mutating func pointerGate(hoverFound: Bool, point: CGPoint, now: Date, level: Int) -> Bool {
        let overlayUnderPointer = windows.contains { $0.level >= level && $0.frame.contains(point) }
        if hoverFound, !overlayUnderPointer {
            waitingForPointerReturn = false
            return false
        }
        if overlayUnderPointer { return true }
        return isEngaged(now: now) || waitingForPointerReturn
    }

    /// A global click. True means it landed in an overlay. The host then forces a probe through `tick(force: true)`.
    public mutating func globalClick(at point: CGPoint, now: Date, screens: [NotchScreenDescription]) -> Bool {
        let inTopBand = screens.contains { NotchSystemOverlayFilter.topBand(for: $0).contains(point) }
        if inTopBand {
            engage(now: now)
            return true
        }
        let hits = windows.filter { $0.frame.contains(point) }
        if hits.isEmpty {
            if now < pendingUntil { return true }
            waitingForPointerReturn = false
            return false
        }
        if !isEngagedWithOverlay {
            windowNumbersPresentBeforeEngagement = Set(windows.compactMap(\.windowNumber))
            isEngagedWithOverlay = true
        }
        for number in hits.compactMap(\.windowNumber) {
            windowNumbersPresentBeforeEngagement.remove(number)
        }
        return true
    }

    /// Local mouse down or key down ends an engagement.
    public mutating func localInputEvent(now: Date) {
        if isEngaged(now: now) || waitingForPointerReturn { endEngagement() }
    }

    /// True when the activation should not count as an app switch for the notch.
    public mutating func noteActivation(pid: Int32, bundleID: String?, now: Date) -> Bool {
        guard lastActivatedPID != pid else {
            return lastActivationPreserved || isEngaged(now: now) || waitingForPointerReturn
        }
        let ownsTrackedWindow = windows.contains { $0.ownerPID == pid }
        let isOverlay: Bool
        if NotchSystemOverlayFilter.isSystemUI(bundleID: bundleID) || ownsTrackedWindow {
            isOverlay = true
        } else {
            isOverlay = now < pendingUntil && !lastActivationWasSystem
        }
        let returnsFromOverlay = lastActivationWasSystem && returnToPID == pid
        if isOverlay {
            if !lastActivationWasSystem { returnToPID = lastActivatedPID }
            engage(now: now)
        } else if !returnsFromOverlay {
            waitingForPointerReturn = false
        }
        lastActivatedPID = pid
        lastActivationWasSystem = isOverlay
        lastActivationPreserved = isOverlay || returnsFromOverlay
        return lastActivationPreserved
    }
}
