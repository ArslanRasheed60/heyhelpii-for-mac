import Foundation
import AppCore
import Testing

@testable import SurfacesApp

/// The notch chat shows an assistant message without pointing tags; the person's own words are untouched.
@MainActor @Suite struct NotchChatDisplayTextTests {
    @Test func assistantMessagesLoseTheirPointingTags() {
        let reply = NotchCoordinator.chatMessage(ConversationMessage(role: .assistant, text: "Open Settings. [TARGET:40,12,18:Settings]\n(called point_at)"))
        #expect(reply?.content == "Open Settings.")
        let mine = NotchCoordinator.chatMessage(ConversationMessage(role: .user, text: "what does [CLICK] mean?"))
        #expect(mine?.content == "what does [CLICK] mean?")
        #expect(NotchCoordinator.chatMessage(ConversationMessage(role: .tool, text: "x")) == nil)
    }
}
