import CoreGraphics
import Foundation
import Testing
@testable import NotchCore

@Suite("Geometry")
struct GeometryTests {
    @Test func hardwareNotchIsSafeAreaTopAboveOne() {
        var screen = externalScreen()
        screen.safeAreaTop = 1
        #expect(!screen.hasHardwareNotch)
        screen.safeAreaTop = 1.5
        #expect(screen.hasHardwareNotch)
        screen.safeAreaTop = 0
        #expect(!screen.hasHardwareNotch)
    }

    @Test func closedSizeTable() {
        #expect(NotchGeometry.closedSize(for: nil) == CGSize(width: 60, height: 8))
        #expect(NotchGeometry.closedSize(for: externalScreen()) == CGSize(width: 60, height: 8))
        // gap 185: ceil(185) + 1 + 20 = 206; ceil(32) + 1 = 33.
        #expect(NotchGeometry.closedSize(for: notchedScreen()) == CGSize(width: 206, height: 33))

        var fractional = notchedScreen()
        fractional.safeAreaTop = 31.5
        fractional.auxiliaryTopRightArea?.origin.x += 0.5 // gap 185.5
        #expect(NotchGeometry.closedSize(for: fractional) == CGSize(width: 207, height: 33))

        var noAux = notchedScreen()
        noAux.auxiliaryTopLeftArea = nil
        #expect(NotchGeometry.closedSize(for: noAux) == CGSize(width: 240, height: 33))

        var exactly80 = notchedScreen()
        exactly80.auxiliaryTopLeftArea = CGRect(x: 0, y: 950, width: 100, height: 32)
        exactly80.auxiliaryTopRightArea = CGRect(x: 180, y: 950, width: 100, height: 32)
        #expect(NotchGeometry.closedSize(for: exactly80).width == 240)
        exactly80.auxiliaryTopRightArea?.origin.x = 180.5
        #expect(NotchGeometry.closedSize(for: exactly80).width == 102) // ceil(80.5) + 1 + 20
    }

    @Test func barHeightGrowsASliverIntoA32TallStrip() {
        #expect(NotchGeometry.barHeight(closedHeight: 8) == 32)
        #expect(NotchGeometry.barHeight(closedHeight: 19.9) == 32)
        #expect(NotchGeometry.barHeight(closedHeight: 20) == 20)
        #expect(NotchGeometry.barHeight(closedHeight: 33) == 33)
    }

    @Test func contentScaleOnlyForStreamModeWithoutNotch() {
        #expect(NotchGeometry.contentScale(for: externalScreen(), streamMode: true) == 1.5)
        #expect(NotchGeometry.contentScale(for: externalScreen(), streamMode: false) == 1)
        #expect(NotchGeometry.contentScale(for: notchedScreen(), streamMode: true) == 1)
        #expect(NotchGeometry.contentScale(for: nil, streamMode: true) == 1.5)
    }

    @Test func hardwareTopInset() {
        #expect(NotchGeometry.hardwareTopInset(for: notchedScreen()) == 32)
        #expect(NotchGeometry.hardwareTopInset(for: externalScreen()) == 0)
        #expect(NotchGeometry.hardwareTopInset(for: nil) == 0)
    }

    @Test func primaryNotchScreenChain() {
        let notched = notchedScreen(id: 7)
        let external = externalScreen(id: 8)
        #expect(NotchScreenSet(screens: [external, notched], mainDisplayIdentifier: 8).primaryNotchScreen == notched)

        var virtual = notched
        virtual.isScreenDevice = false
        // Not a real screen device, so main wins, and then the first screen.
        #expect(NotchScreenSet(screens: [virtual, external], mainDisplayIdentifier: 8).primaryNotchScreen == external)
        #expect(NotchScreenSet(screens: [virtual, external], mainDisplayIdentifier: nil).primaryNotchScreen == virtual)
        #expect(NotchScreenSet(screens: []).primaryNotchScreen == nil)
    }

    @Test func expansionScreenChain() {
        let set = NotchScreenSet(screens: [notchedScreen(id: 1), externalScreen(id: 2)], mainDisplayIdentifier: 2)
        #expect(set.expansionScreen(containing: CGPoint(x: 2000, y: 100))?.displayIdentifier == 2)
        #expect(set.expansionScreen(containing: CGPoint(x: 100, y: 100))?.displayIdentifier == 1)
        // Off every screen: primary.
        #expect(set.expansionScreen(containing: CGPoint(x: -500, y: -500))?.displayIdentifier == 1)
    }

    @Test func envelopeMatchesObservedBoundsOn1512x982() {
        let envelope = NotchGeometry.envelopeFrame(for: notchedScreen(), contentScale: 1)
        #expect(envelope == CGRect(x: 346, y: 82, width: 820, height: 900))
    }

    @Test func envelopeScaleAndClamps() {
        let scaled = NotchGeometry.envelopeFrame(for: externalScreen(), contentScale: 1.5)
        // 820·1.5 = 1230; min(1350, max(120, 1000)) = 1000.
        #expect(scaled.width == 1230)
        #expect(scaled.height == 1000)
        #expect(scaled.minX == pt(1512 + 960 - 615))
        #expect(scaled.maxY == 1080)

        let tiny = NotchScreenDescription(displayIdentifier: 3, frame: CGRect(x: 0, y: 0, width: 800, height: 150))
        #expect(NotchGeometry.envelopeFrame(for: tiny, contentScale: 1).height == 120)
    }

    @Test func visibleFrameFloatsOnlyAClosedSyntheticNotch() {
        let external = externalScreen()
        let sliver = NotchGeometry.visibleFrame(
            visibleSize: CGSize(width: 60, height: 8),
            presentation: .idle,
            screen: external,
            contentScale: 1
        )
        #expect(sliver == CGRect(x: 1512 + 960 - 30, y: 1080 - 8 - 4, width: 60, height: 8))

        let scaled = NotchGeometry.visibleFrame(
            visibleSize: CGSize(width: 60, height: 8),
            presentation: .idle,
            screen: external,
            contentScale: 1.5
        )
        #expect(scaled == CGRect(x: 1512 + 960 - 45, y: 1080 - 12 - 6, width: 90, height: 12))

        let open = NotchGeometry.visibleFrame(
            visibleSize: CGSize(width: 366, height: 32),
            presentation: .liveEvent(.activitySpeaking),
            screen: external,
            contentScale: 1
        )
        #expect(open.maxY == 1080)

        let notched = NotchGeometry.visibleFrame(
            visibleSize: CGSize(width: 206, height: 33),
            presentation: .idle,
            screen: notchedScreen(),
            contentScale: 1
        )
        #expect(notched == CGRect(x: 653, y: 949, width: 206, height: 33))
    }

    @Test func floatingSliverNeedsIdleAndNoNotch() {
        #expect(NotchGeometry.isFloatingSliver(presentation: .idle, screen: externalScreen()))
        #expect(!NotchGeometry.isFloatingSliver(presentation: .idle, screen: notchedScreen()))
        #expect(!NotchGeometry.isFloatingSliver(presentation: .textInput, screen: externalScreen()))
    }

    @Test func frameToleranceIsHalfAPointInclusive() {
        let a = CGRect(x: 10, y: 10, width: 100, height: 100)
        #expect(NotchGeometry.framesMatch(a, CGRect(x: 10.5, y: 9.5, width: 100.5, height: 99.5)))
        #expect(!NotchGeometry.framesMatch(a, CGRect(x: 10.51, y: 10, width: 100, height: 100)))
        #expect(!NotchGeometry.framesMatch(a, CGRect(x: 10, y: 10, width: 100, height: 99.4)))
    }

    @Test func envelopeUpdatePath() {
        let envelope = CGRect(x: 346, y: 82, width: 820, height: 900)
        #expect(!NotchGeometry.envelopeNeedsUpdate(newEnvelope: envelope, storedEnvelope: envelope, currentPanelFrame: envelope))
        #expect(!NotchGeometry.envelopeNeedsUpdate(newEnvelope: envelope, storedEnvelope: envelope, currentPanelFrame: envelope.offsetBy(dx: 0.5, dy: 0)))
        #expect(NotchGeometry.envelopeNeedsUpdate(newEnvelope: envelope, storedEnvelope: envelope, currentPanelFrame: envelope.offsetBy(dx: 0.6, dy: 0)))
        #expect(NotchGeometry.envelopeNeedsUpdate(newEnvelope: envelope, storedEnvelope: envelope.offsetBy(dx: 1, dy: 0), currentPanelFrame: envelope))
        #expect(NotchGeometry.envelopeNeedsUpdate(newEnvelope: envelope, storedEnvelope: nil, currentPanelFrame: envelope))
    }

    @Test func silhouetteRectIsOriginDeltasWithNoFlip() {
        let rect = NotchGeometry.silhouetteRectInHostBounds(
            hitFrame: CGRect(x: 653, y: 949, width: 206, height: 33),
            envelope: CGRect(x: 346, y: 82, width: 820, height: 900)
        )
        #expect(rect == CGRect(x: 307, y: 867, width: 206, height: 33))
    }

    /// Measured 186, 346, 516 and 800 are bodies of frames 206, 366, 536 and 820.
    @Test func framesIncludeTwentyPointsOfShoulders() {
        #expect(NotchGeometry.bodyWidth(frameWidth: 206) == 186)
        #expect(NotchGeometry.bodyWidth(frameWidth: 366) == 346)
        #expect(NotchGeometry.bodyWidth(frameWidth: 536) == 516)
        #expect(NotchGeometry.bodyWidth(frameWidth: 820) == 800)
    }
}

@Suite("Preferences")
struct PreferencesTests {
    @Test func keyNamesAreKeptExactly() {
        #expect(NotchPreferencesKey.streamMode.rawValue == "HelpiiStreamMode")
        #expect(NotchPreferencesKey.showAgentLabelsInActivityStrip.rawValue == "HelpiiShowAgentLabelsInActivityStrip")
        #expect(NotchPreferencesKey.skillPinnedNotchStateEnabled.rawValue == "HelpiiSkillPinnedNotchStateEnabled")
        #expect(NotchPreferencesKey.libraryModeEnabled.rawValue == "HelpiiLibraryModeEnabled")
        #expect(NotchPreferencesKey.morningSuggestionsDebugCadence.rawValue == "helpii.morningSuggestions.debugCadence.v1")
        #expect(NotchPreferencesKey.allCases.count == 16)
    }

    @Test func unsetKeysAreFalse() {
        let preferences = NotchPreferences(lookup: { _ in false })
        #expect(preferences == NotchPreferences())
        #expect(!preferences.showAgentLabels)
    }

    @Test func lookupUsesTheStoredNames() {
        let preferences = NotchPreferences(lookup: { $0 == "HelpiiSkillPinnedNotchStateEnabled" })
        #expect(preferences.skillPinnedStateEnabled)
        #expect(!preferences.streamMode)
    }

    @Test func notificationNames() {
        #expect(NotchNotificationName.showPanel == "helpiiShowPanel")
        #expect(NotchNotificationName.dismissPanel == "helpiiDismissPanel")
        #expect(NotchNotificationName.visibleSurfacesDidChange == "helpiiNotchVisibleSurfacesDidChange")
        #expect(NotchNotificationName.fullscreenHostDisplayChanged == "helpiiFullscreenHostDisplayChanged")
    }
}
