import HelpiiModel
import Testing

@testable import CompanionApp

/// The reply stream's web search becomes the `searching` status and its result clears it.
@MainActor @Suite struct WebSearchStreamStatusTests {
    @Test func aServerWebSearchMapsToSearching() {
        #expect(CompanionFeature.streamStatus(for: .serverToolStarted(id: "s1", name: "web_search")) == "searching")
        #expect(CompanionFeature.streamStatus(for: .serverToolFinished(toolUseID: "s1", type: "web_search_tool_result", isError: false)) == "")
        #expect(CompanionFeature.streamStatus(for: .serverToolStarted(id: "s2", name: "web_fetch")) == nil)
        #expect(CompanionFeature.streamStatus(for: .textDelta("hi")) == nil)
    }
}
