import SwiftUI
import Testing
@testable import HomeWindowKit

@Suite @MainActor struct TurnCostEnvironmentTests {
    @Test func noCostByDefaultAndTheAppsClosureIsRead() {
        var values = EnvironmentValues()
        #expect(values.heyHelpiiWindowTurnCost("reply") == nil)
        values.heyHelpiiWindowTurnCost = { $0 == "reply" ? "billed $0.01" : nil }
        #expect(values.heyHelpiiWindowTurnCost("reply") == "billed $0.01")
        #expect(values.heyHelpiiWindowTurnCost("other") == nil)
    }
}
