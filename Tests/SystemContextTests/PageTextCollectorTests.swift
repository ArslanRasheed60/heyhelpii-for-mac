import Foundation
import Testing

@testable import SystemContext

private final class Node {
    let role: String
    let value: String?
    let title: String?
    var children: [Node]
    init(_ role: String, value: String? = nil, title: String? = nil, _ children: [Node] = []) {
        self.role = role
        self.value = value
        self.title = title
        self.children = children
    }
}

@Suite struct PageTextCollectorTests {
    private let access = PageTextCollector.Access<Node>(role: { $0.role }, value: { $0.value }, title: { $0.title }, children: { $0.children })

    @Test func headingsAndTextComeInDocumentOrder() {
        let area = Node("AXWebArea", [
            Node("AXHeading", title: "Title", []),
            Node("AXGroup", [Node("AXStaticText", value: "First para."), Node("AXLink", value: "skip me")]),
            Node("AXStaticText", value: "  "),
            Node("AXStaticText", value: "Second para."),
        ])
        let window = Node("AXWindow", [Node("AXToolbar"), Node("AXScrollArea", [area])])
        let found = PageTextCollector.webArea(in: window, access: access)
        #expect(found === area)
        let page = PageTextCollector.collect(from: area, access: access)
        #expect(page.text == "Title\nFirst para.\nSecond para.")
        #expect(!page.truncated)
    }

    @Test func itStopsAtTheLimitsAndAfterOneAndAHalfSeconds() {
        let many = Node("AXWebArea", (0..<4_000).map { Node("AXStaticText", value: "line \($0)") })
        let capped = PageTextCollector.collect(from: many, access: access)
        #expect(capped.truncated)
        #expect(capped.text?.contains("line 2998") == true && capped.text?.contains("line 3000") == false)

        var clock = Date(timeIntervalSince1970: 0)
        let slow = PageTextCollector.collect(from: many, access: PageTextCollector.Access<Node>(
            role: { node in clock.addTimeInterval(0.01); return node.role }, value: { $0.value }, title: { $0.title }, children: { $0.children }),
            now: { clock })
        #expect(slow.truncated)
        #expect((slow.text?.components(separatedBy: "\n").count ?? 0) < 200)
        #expect(PageTextCollector.webArea(in: Node("AXWindow"), access: access) == nil)
    }
}
