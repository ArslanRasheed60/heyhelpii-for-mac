import Foundation
import HomeWindowKit
import SettingsKit
import Testing
@testable import WorkApp

@MainActor @Suite struct SettingsSectionMappingTests {
    /// The window keeps its own copy of the sections. A page missing from it can't be opened: picking it falls back to Account.
    @Test func everySettingsPageHasItsWindowTwin() {
        for section in SettingsSection.allCases {
            #expect(HomeSpaceSettingsSection(rawValue: section.rawValue) != nil, "\(section) can't be selected in the window")
        }
    }

    @Test func openingAPIKeysAndModelsSelectsThem() {
        let h = WorkHarness(); defer { h.cleanUp() }
        h.work.home.openSettings(section: .apiKeys)
        #expect(h.work.home.model.settingsSection == .apiKeys)
        h.work.home.openSettings(section: .models)
        #expect(h.work.home.model.settingsSection == .models)
    }
}
