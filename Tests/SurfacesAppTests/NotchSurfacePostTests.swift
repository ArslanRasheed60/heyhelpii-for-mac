import CoreGraphics
import Foundation
import NotchCore
import Testing

@testable import SurfacesApp

/// Nothing posted it before.
@MainActor @Suite struct NotchSurfacePostTests {
    @Test func visibleSurfacesArePostedWithTheirFrames() {
        let rig = Harness()
        let frame = CGRect(x: 10, y: 20, width: 300, height: 40)
        var seen: [[CGRect]] = []
        let observer = NotificationCenter.default.addObserver(forName: Notification.Name("helpiiNotchVisibleSurfacesDidChange"), object: nil, queue: nil) { note in
            let rects = note.userInfo?["surfaces"] as? [CGRect]
            MainActor.assumeIsolated { seen.append(rects ?? []) }
        }
        defer { NotificationCenter.default.removeObserver(observer) }
        rig.surfaces.notch.onVisibleSurfaces?([NotchDisplayIdentifier(1): frame])
        #expect(seen == [[frame]])
    }
}

@Suite struct NotchOverlayCandidateTests {
    private let screen = NotchScreenDescription(displayIdentifier: 1, frame: CGRect(x: 0, y: 0, width: 1512, height: 982), safeAreaTop: 37)
    private func window(level: Int, pid: Int32 = 7, bundle: String? = "com.example.app") -> NotchSystemOverlayWindow {
        NotchSystemOverlayWindow(frame: CGRect(x: 300, y: 300, width: 600, height: 500), level: level, ownerPID: pid, ownerBundleID: bundle, windowNumber: 1)
    }

    @MainActor @Test func anOrdinaryAppWindowUnderTheNotchDoesNotLowerIt() {
        let found = NotchCoordinator.overlayCandidates([window(level: 0), window(level: 26, pid: 99)], ownPID: 99, screens: [screen])
        #expect(found.isEmpty)
        let open = CGRect(x: 346, y: 700, width: 820, height: 282)
        #expect(NotchSystemOverlayCoordinator.level(visibleFrame: open, keepsAboveMenuBar: false, windows: found) == 26)
    }

    @MainActor @Test func aSystemOverlayStillLowersIt() {
        let found = NotchCoordinator.overlayCandidates([window(level: 25)], ownPID: 99, screens: [screen])
        #expect(found.count == 1)
        let open = CGRect(x: 346, y: 700, width: 820, height: 282)
        #expect(NotchSystemOverlayCoordinator.level(visibleFrame: open, keepsAboveMenuBar: false, windows: found) == 24)
    }
}

