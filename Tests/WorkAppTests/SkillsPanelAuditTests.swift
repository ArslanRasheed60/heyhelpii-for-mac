import SkillsKit
import Foundation
import Testing

@testable import WorkApp

@MainActor @Suite struct SkillsPanelAuditTests {
    @Test func theCreatePanelCopyGuidesAndDropsTheHostedRoute() {
        let placeholder = WorkCreateSkillModel.placeholder(appName: "App")
        #expect(placeholder.hasPrefix("e.g. "))
        #expect(placeholder.contains("App reads them"))
        #expect(!WorkCreateSkillModel.confirmLine(appName: "App").contains("logo"))
        #expect(!WorkCreateSkillModel.progressLine(appName: "App").contains("logo"))
    }

    @Test func theGlyphKeyframes() {
        #expect(WorkSkillGlyph.scaleKeyframes(growing: true).map(\.value) == [0.86, 1.12, 1.04, 1.0])
        #expect(WorkSkillGlyph.scaleKeyframes(growing: false).map(\.duration) == [0.04, 0.12, 0.12, 0.22])
    }
}
