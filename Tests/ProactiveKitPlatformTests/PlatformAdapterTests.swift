import Testing
@testable import ProactiveKitPlatform

@MainActor @Suite struct IdleTimeTests {
    @Test func minimumAgeIncludesKeyboardActivity() {
        #expect(SystemIdleTimeProvider.minimumAge(hidAges: [40, 90, 12], keyboardAge: 3) == 3)
        #expect(SystemIdleTimeProvider.minimumAge(hidAges: [40, 90, 12], keyboardAge: nil) == 12)
    }

    /// Event types 5, 1, 3, 25, 6, 7, 27, 22.
    @Test func eventTypeNumbersMatchTheContract() {
        #expect(SystemIdleTimeProvider.eventTypes.map(\.rawValue) == [5, 1, 3, 25, 6, 7, 27, 22])
    }
}

@MainActor @Suite struct AccessibilityLimitsTests {
    /// Fixed search limits.
    @Test func searchBudgetIsFixed() {
        #expect(AccessibilityFrontmostContextProvider.searchDeadline == 0.15)
        #expect(AccessibilityFrontmostContextProvider.maximumVisitedElements == 2500)
        #expect(AccessibilityFrontmostContextProvider.maximumDepth == 14)
        #expect(AccessibilityFrontmostContextProvider.messagingTimeout == 0.1)
    }
}
