import Foundation

public enum DisplayChoice: Sendable, Equatable {
    case display(Int)
    case undecided
}

public enum ContinuationDecision: Sendable, Equatable {
    case undecided
    case buildOn
    case startOver
}

/// Reads the head of the program for the two decisions the host takes from it.
public enum FirstStatement {
    /// Whitespace, `;`, line and block comments skipped, then 24 characters with newlines as spaces. An unterminated
    /// comment gives empty.
    public static func head(of code: String) -> String {
        var rest = Substring(code)
        while let first = rest.first {
            if first.isWhitespace || first == ";" {
                rest = rest.dropFirst()
            } else if rest.hasPrefix("//") {
                guard let end = rest.firstIndex(of: "\n") else { return "" }
                rest = rest[rest.index(after: end)...]
            } else if rest.hasPrefix("/*") {
                guard let end = rest.range(of: "*/") else { return "" }
                rest = rest[end.upperBound...]
            } else {
                break
            }
        }
        return String(rest.prefix(24)).replacingOccurrences(of: "\r\n", with: " ").replacingOccurrences(of: "\n", with: " ")
    }

    public static func display(code: String, done: Bool, displayCount: Int) -> DisplayChoice {
        let start = head(of: code)
        let name = "onScreen("
        if start.hasPrefix(name) {
            let tail = start.dropFirst(name.count)
            guard let close = tail.firstIndex(of: ")") else { return done ? .display(0) : .undecided }
            let number = Int(tail[..<close].trimmingCharacters(in: .whitespaces)) ?? 1
            return .display((1...max(1, displayCount)).contains(number) ? number - 1 : 0)
        }
        if !done, name.hasPrefix(start) { return .undecided }
        return .display(0)
    }

    public static func continuation(code: String, done: Bool) -> ContinuationDecision {
        let start = head(of: code)
        let name = "startOver("
        if start.hasPrefix(name) { return .startOver }
        if !done, name.hasPrefix(start) { return .undecided }
        return .buildOn
    }

    /// Two more scans the host keeps for history.
    public static func taskTitle(in code: String) -> String? {
        let pattern = try! NSRegularExpression(pattern: #"\btask\(\s*["'`]([^"'`]{1,120})["'`]"#)
        let range = NSRange(code.startIndex..., in: code)
        guard let match = pattern.firstMatch(in: code, range: range), let title = Range(match.range(at: 1), in: code) else { return nil }
        return String(code[title])
    }

    public static func waitsForUser(_ code: String) -> Bool {
        code.range(of: #"\bwaitForUser\s*\("#, options: .regularExpression) != nil
    }
}
