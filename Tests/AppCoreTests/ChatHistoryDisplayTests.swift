import Foundation
import Testing
@testable import AppCore

@Suite struct ChatHistoryDisplayTests {
    @Test func pointingTagsAreNotShown() {
        #expect(ChatHistoryDisplay.text("Click the blue button. [POINT:412,300:Save]") == "Click the blue button.")
        #expect(ChatHistoryDisplay.text("[TARGET:10,20,30:Menu] Open the menu, then [CLICK] it.") == "Open the menu, then  it.")
        #expect(ChatHistoryDisplay.text("Type your name [TYPE: Arslan] here [HOVER:1,2,3:x]") == "Type your name  here")
        #expect(ChatHistoryDisplay.text("[POINT:none]") == "")
        #expect(ChatHistoryDisplay.tagPattern == #"\[(?:POINT|TYPE|TARGET|HOVER|CLICK)[^\]]*\]"#)
    }

    @Test func otherBracketsStay() {
        #expect(ChatHistoryDisplay.text("See [the guide](https://example.com) and item [1].") == "See [the guide](https://example.com) and item [1].")
        #expect(ChatHistoryDisplay.text("- [ ] a task\n- [x] done") == "- [ ] a task\n- [x] done")
        #expect(ChatHistoryDisplay.text("[HIGHLIGHT:1,2] stays, it is not in the history pattern") == "[HIGHLIGHT:1,2] stays, it is not in the history pattern")
        #expect(ChatHistoryDisplay.text("[POINT unterminated") == "[POINT unterminated")
    }

    @Test func aTrailingActionNoteIsTakenOff() {
        let drew = ChatHistoryDisplay.clean("Here is the chart.\n(Drew a bar chart of monthly sales)")
        #expect(drew.text == "Here is the chart.")
        #expect(drew.actionNote == "Drew a bar chart of monthly sales")
        let called = ChatHistoryDisplay.clean("Done.\n  (called web_search, save_memory)  ")
        #expect(called.text == "Done.")
        #expect(called.actionNote == "called web_search, save_memory")
    }

    @Test func onlyTheLastLineAndOnlyThoseTwoNotesCount() {
        #expect(ChatHistoryDisplay.clean("(Drew a map)\nand more").text == "(Drew a map)\nand more")
        #expect(ChatHistoryDisplay.clean("Yes.\n(as you asked)").text == "Yes.\n(as you asked)")
        #expect(ChatHistoryDisplay.clean("Yes.\n(called nothing").text == "Yes.\n(called nothing")
        #expect(ChatHistoryDisplay.clean("plain").actionNote == nil)
    }

    @Test func theTextIsTrimmed() {
        #expect(ChatHistoryDisplay.text("\n  Hello.  \n\n") == "Hello.")
        #expect(ChatHistoryDisplay.text("") == "")
    }
}
