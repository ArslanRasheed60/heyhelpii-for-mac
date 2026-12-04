import CoreGraphics
import NotchCore
import Testing
@testable import NotchUI

/// The notch is glass only once it opens below the camera housing, and only while glass is on.
@Suite struct NotchGlassTests {
    @Test func glassOnlyWhenOpenBelowTheHousing() {
        // Open panel on a notched Mac.
        #expect(NotchRootView.usesGlass(isActive: true, isFloatingSliver: false, presentation: .liveEvent(.agentTask), height: 120, hw: 38))
        // The resting notch and the status wings sit at the housing's height: black.
        #expect(!NotchRootView.usesGlass(isActive: true, isFloatingSliver: false, presentation: .idle, height: 39, hw: 38))
        #expect(!NotchRootView.usesGlass(isActive: true, isFloatingSliver: false, presentation: .liveEvent(.activityThinking), height: 38, hw: 38))
        // The sliver on a screen with no notch, and the pinned intro, keep their own bodies.
        #expect(!NotchRootView.usesGlass(isActive: true, isFloatingSliver: true, presentation: .idle, height: 8, hw: 0))
        #expect(!NotchRootView.usesGlass(isActive: true, isFloatingSliver: false, presentation: .onboardingPinned, height: 300, hw: 38))
        // A veil, never nothing: white text stays readable over a bright page, and the panel takes its own scrolls.
        #expect(NotchRootView.bodyFillOpacity(isFloatingSliver: false, usesGlass: true) == NotchRootView.glassVeilOpacity)
        #expect(NotchRootView.glassVeilOpacity >= 0.4 && NotchRootView.glassVeilOpacity < 0.7)
        #expect(NotchRootView.bodyFillOpacity(isFloatingSliver: false, usesGlass: false) == 1)
        #expect(NotchRootView.bodyFillOpacity(isFloatingSliver: true, usesGlass: false) == 0.22)
        // The glass layer itself stays put while glass is on, so nothing is swapped mid-animation.
        #expect(NotchRootView.hasGlassLayer(isActive: true, isFloatingSliver: false))
        #expect(!NotchRootView.hasGlassLayer(isActive: true, isFloatingSliver: true))
        #expect(!NotchRootView.hasGlassLayer(isActive: false, isFloatingSliver: false))
        // Glass switched off, or an older Mac: always black.
        #expect(!NotchRootView.usesGlass(isActive: false, isFloatingSliver: false, presentation: .liveEvent(.agentTask), height: 120, hw: 38))
    }
}
