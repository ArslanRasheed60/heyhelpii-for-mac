import CursorMotionKit
import Foundation
import TakeoverKit
import Testing
@testable import CompanionApp

/// A cursor colour beyond the first four once made the next voice press read past a four-entry list and stop the app.
@MainActor @Suite struct DriveAccentTests {
    @Test func everyCursorColourHasADriveColour() {
        for choice in OverlayCursorColorChoice.allCases {
            let color = CompanionFeature.driveColor(forChoiceIndex: choice.rawValue)
            let expected = choice.sRGB
            #expect(abs(color.red - expected.red) < 0.002 && abs(color.green - expected.green) < 0.002 && abs(color.blue - expected.blue) < 0.002)
        }
        #expect(OverlayCursorColorChoice.allCases.count > ScreenAnnotationManager.cursorColors.count)
    }

    @Test func theFirstFourKeepTheirFixedValuesAndAnUnknownIndexIsTheDefault() {
        for index in ScreenAnnotationManager.cursorColors.indices {
            #expect(CompanionFeature.driveColor(forChoiceIndex: index) == ScreenAnnotationManager.cursorColors[index])
        }
        let fallback = OverlayCursorColorChoice.fallback.sRGB
        for index in [-1, 10, 99] {
            let color = CompanionFeature.driveColor(forChoiceIndex: index)
            #expect(color.red == fallback.red && color.green == fallback.green && color.blue == fallback.blue)
        }
    }

    @Test func aNewerColourSavedInSettingsGivesItsOwnAccent() {
        let rig = CompanionRig(replies: [])
        defer { rig.cleanUp() }
        rig.environment.defaults.set(OverlayCursorColorChoice.purple.hex, forKey: OverlayCursorColorChoice.userDefaultsKey)
        #expect(rig.composition.cursorColorChoiceIndex == OverlayCursorColorChoice.purple.rawValue)
        let accent = rig.composition.driveAccent
        #expect(abs(accent.red - 0.5569) < 0.002 && abs(accent.blue - 0.9686) < 0.002)
    }
}
