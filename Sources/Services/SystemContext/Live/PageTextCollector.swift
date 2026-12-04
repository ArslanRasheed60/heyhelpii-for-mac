import Foundation

/// At most 3,000 nodes, past 60,000 characters or 1.5 s it stops; the result is trimmed and capped like a file's.
/// Generic over the node type so the rules are tested without a browser.
public enum PageTextCollector {
    public static let deadline: TimeInterval = 1.5
    public static let webAreaSearchLimit = 800
    public static let nodeLimit = 3_000
    public static let roles: Set<String> = ["AXStaticText", "AXHeading"]

    public struct Access<Node> {
        public var role: (Node) -> String?
        public var value: (Node) -> String?
        public var title: (Node) -> String?
        public var children: (Node) -> [Node]

        public init(role: @escaping (Node) -> String?, value: @escaping (Node) -> String?, title: @escaping (Node) -> String?, children: @escaping (Node) -> [Node]) {
            self.role = role
            self.value = value
            self.title = title
            self.children = children
        }
    }

    /// The first `AXWebArea` under the window.
    public static func webArea<Node>(in window: Node, access: Access<Node>) -> Node? {
        var queue = [window]
        var visited = 0
        while !queue.isEmpty, visited <= webAreaSearchLimit {
            let node = queue.removeFirst()
            visited += 1
            if access.role(node) == "AXWebArea" { return node }
            queue.append(contentsOf: access.children(node))
        }
        return nil
    }

    /// The page's text and whether it was cut.
    public static func collect<Node>(from webArea: Node, access: Access<Node>, now: () -> Date = Date.init) -> (text: String?, truncated: Bool) {
        let end = now().addingTimeInterval(deadline)
        var stack = [webArea]
        var lines: [String] = []
        var count = 0
        var visited = 0
        var stopped = false
        while let node = stack.popLast() {
            if now() > end || visited > nodeLimit - 1 || count > OpenDocumentText.characterLimit - 1 {
                stopped = true
                break
            }
            visited += 1
            if let role = access.role(node), roles.contains(role) {
                let text = [access.value(node), access.title(node)].lazy.compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .first { !$0.isEmpty }
                if let text {
                    lines.append(text)
                    count += text.count + 1
                }
            }
            stack.append(contentsOf: access.children(node).reversed())
        }
        let capped = OpenDocumentText.cap(lines.joined(separator: "\n"))
        return (capped.text, capped.truncated || (stopped && capped.text != nil))
    }
}
