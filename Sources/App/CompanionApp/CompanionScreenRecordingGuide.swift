import CoreGraphics
import Foundation
import SystemContext

/// The tracker and prober for the Screen Recording pane, composed for Surfaces' guide window. It is fed from the guide's 0.15 s timer and only
/// probes after a window is given, so nothing here runs at launch. system-context, SystemContext INTEGRATION "Guide".
@MainActor public final class CompanionScreenRecordingGuide {
    /// The System Settings window the guide panel follows.
    public struct Window: Equatable, Sendable {
        public var pid: Int32
        public var windowID: UInt32
        public var frame: CGRect
        public init(pid: Int32, windowID: UInt32, frame: CGRect) {
            self.pid = pid
            self.windowID = windowID
            self.frame = frame
        }
        var key: ScreenRecordingGuideBoundaryTracker.Key { .init(pid: pid, windowID: windowID, size: frame.size) }
    }

    private let tracker: ScreenRecordingGuideBoundaryTracker

    public init(prober: any GuideProbing, clock: any SystemClock) {
        tracker = ScreenRecordingGuideBoundaryTracker(prober: prober, clock: clock)
    }

    /// A tick of the guide's timer.
    public func update(window: Window) { tracker.update(key: window.key, frame: window.frame) }
    /// The guide closed or the window went.
    public func reset() { tracker.reset() }
    public func isAwaitingFirstProbe(window: Window) -> Bool { tracker.isAwaitingFirstProbe(key: window.key) }
    public func boundary(window: Window) -> ScreenRecordingGuideBoundary? { tracker.boundary(for: window.key) }

    public func panelOrigin(window: Window, visibleFrame: CGRect, panelSize: CGSize) -> CGPoint {
        ScreenRecordingGuideGeometry.panelOrigin(windowFrame: window.frame, visibleFrame: visibleFrame, panelSize: panelSize, boundary: boundary(window: window))
    }

    public func dragTarget(window: Window, panel: CGRect, style: ScreenRecordingGuideGeometry.GuideStyle) -> CGPoint {
        ScreenRecordingGuideGeometry.dragTarget(panel: panel, windowFrame: window.frame, style: style, boundary: boundary(window: window))
    }
}
