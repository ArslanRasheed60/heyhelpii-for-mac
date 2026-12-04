import AppKit
import Testing

@testable import SurfacesApp

@MainActor @Suite struct SkillCardIconTests {
    @Test func theSkillsAppIsFoundByBundleIdentifier() {
        #expect(NotchLearningPrompt.appIcon(bundleIdentifier: "com.apple.finder") != nil)
        #expect(NotchLearningPrompt.appIcon(bundleIdentifier: "com.example.no-such-app-12345") == nil)
        #expect(NotchLearningPrompt.appIcon(bundleIdentifier: nil) == nil)
        #expect(NotchLearningPrompt.ownAppIcon.size == NSSize(width: 64, height: 64))
    }
}
