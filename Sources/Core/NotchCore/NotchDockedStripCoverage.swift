import CoreGraphics
import Foundation

/// Would the docked strip cover another app's menu items? The app gathers windows and AX frames; this decides.
public enum NotchDockedStripCoverage {
    /// Browsers never count as covered.
    public static let browserBundleIDs: Set<String> = [
        "com.google.Chrome",
        "com.google.Chrome.beta",
        "com.google.Chrome.dev",
        "com.google.Chrome.canary",
        "com.brave.Browser",
        "com.brave.Browser.beta",
        "com.brave.Browser.nightly",
        "company.thebrowser.Browser",
        "company.thebrowser.BrowserBeta",
        "com.apple.Safari",
        "com.apple.SafariTechnologyPreview",
        "org.mozilla.firefox",
        "org.mozilla.firefoxdeveloperedition",
        "org.mozilla.nightly",
        "com.microsoft.edgemac",
        "com.microsoft.edgemac.Beta",
        "com.microsoft.edgemac.Dev",
        "com.microsoft.edgemac.Canary",
        "com.operasoftware.Opera",
        "com.operasoftware.OperaGX",
        "com.vivaldi.Vivaldi",
        "com.duckduckgo.macos.browser",
        "app.zen-browser.zen",
    ]

    /// Re-probed on activation after these delays.
    public static let reprobeDelays: [TimeInterval] = [1.5, 4, 9, 15]

    /// A window from `CGWindowListCopyWindowInfo`, with `bounds` in CG coordinates (origin top left).
    public struct StatusWindow: Equatable, Sendable {
        public var layer: Int
        public var bounds: CGRect

        public init(layer: Int, bounds: CGRect) {
            self.layer = layer
            self.bounds = bounds
        }
    }

    /// Strip range on the primary screen: `max(240, closedW+112)` centered on `midX`.
    public static func stripRange(primaryScreen: NotchScreenDescription) -> ClosedRange<CGFloat> {
        let width = max(240, NotchGeometry.closedSize(for: primaryScreen).width + 112)
        return (primaryScreen.frame.midX - width / 2)...(primaryScreen.frame.midX + width / 2)
    }

    /// `screenTopInCGCoordinates` is `firstScreenHeight − screen.maxY`; `statusLevel` is `CGWindowLevelForKey(9)`.
    public static func statusWindowCoversStrip(
        _ windows: [StatusWindow],
        statusLevel: Int,
        statusBarThickness: CGFloat,
        screenTopInCGCoordinates top: CGFloat,
        screenFrame: CGRect,
        strip: ClosedRange<CGFloat>
    ) -> Bool {
        windows.contains { window in
            window.layer == statusLevel
                && window.bounds.height <= statusBarThickness + 4
                && window.bounds.minY >= top - 2
                && window.bounds.minY <= top + statusBarThickness + 2
                && overlaps(window.bounds, lower: screenFrame.minX, upper: screenFrame.maxX)
                && overlaps(window.bounds, lower: strip.lowerBound, upper: strip.upperBound)
        }
    }

    /// A nil `frontmostPID` means false. `menuBarItemFrames` is `AXMenuBar` → `AXChildren` frames, nil when any read
    /// failed.
    public static func frontmostMenuCoversStrip(
        frontmostPID: Int32?,
        ownPID: Int32,
        frontmostBundleID: String?,
        menuBarItemFrames: [CGRect]?,
        strip: ClosedRange<CGFloat>
    ) -> Bool {
        guard let frontmostPID, frontmostPID != ownPID else { return false }
        if let frontmostBundleID, browserBundleIDs.contains(frontmostBundleID) { return false }
        return (menuBarItemFrames ?? []).contains { overlaps($0, lower: strip.lowerBound, upper: strip.upperBound) }
    }

    private static func overlaps(_ frame: CGRect, lower: CGFloat, upper: CGFloat) -> Bool {
        lower < frame.maxX && frame.minX < upper
    }
}
