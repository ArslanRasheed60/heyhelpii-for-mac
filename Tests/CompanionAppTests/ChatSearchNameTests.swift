import Foundation
import AppCore
import Testing
@testable import CompanionApp

@Suite struct ChatSearchNameTests {
    /// Earlier chats the model searches name the app's own lines as HeyHelpii's.
    @Test func chatSearchNamesTheAppsOwnLinesHeyHelpii() {
        let record = ConversationRecord(title: "Trip", messages: [
            ConversationMessage(role: .user, text: "plan the lisbon trip"),
            ConversationMessage(role: .assistant, text: "The lisbon trip is planned for May."),
        ])
        let hits = CompanionRecall.search("lisbon trip", in: [record], excluding: nil)
        #expect(Set(hits.map(\.role)) == ["user", "heyhelpii"])
    }
}
