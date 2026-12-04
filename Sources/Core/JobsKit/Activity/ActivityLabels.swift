import Foundation

/// Activity text from tool items.
public enum AgentActivityLabel {
    public static func tool(_ name: String) -> String {
        "Using: " + name.replacingOccurrences(of: "_", with: " ")
    }

    /// The label follows what the tool is working on, when the call says.
    public static func tool(_ name: String, argument: String?) -> String {
        guard let argument = JobText.nonEmpty(argument) else { return tool(name) }
        switch name {
        case "web_search": return webSearch(argument)
        case "fetch_url", "web_fetch": return webPage(argument)
        case "read": return "Reading: \(argument)"
        case "write", "edit": return fileChange([argument])
        default: return tool(name)
        }
    }

    public static func webPage(_ url: String) -> String { "Reading: \(url)" }

    /// The site a web read names.
    public static func siteRead(tool name: String, argument: String?) -> String? {
        guard ["fetch_url", "web_fetch"].contains(name), let argument = JobText.nonEmpty(argument),
              let url = URL(string: argument), let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else { return nil }
        return url.host?.lowercased()
    }
    public static func findInPage(_ pattern: String) -> String { "Finding: \(pattern)" }

    public static func webSearch(_ query: String?) -> String {
        "Search: \(JobText.nonEmpty(query) ?? "the web")"
    }

    public static func fileChange(_ files: [String]) -> String {
        "Editing: " + files.joined(separator: ", ")
    }

    /// Strips a leading `-lc '` or `-lc "` wrapper and its closing quote.
    public static func shellCommand(_ command: String) -> String {
        for (open, close) in [("-lc '", "'"), ("-lc \"", "\"")] {
            if let range = command.range(of: open) {
                var inner = String(command[range.upperBound...])
                if inner.hasSuffix(close) { inner.removeLast() }
                return inner
            }
        }
        return command
    }

    private static let reconnectPatterns = [
        JobText.regex("(?i)(?:reconnecting|retrying|retry)[^\\d]{0,48}(\\d+)\\s*/\\s*(\\d+)"),
        JobText.regex("(?i)attempt\\s+(\\d+)\\s*(?:of|/)\\s*(\\d+)"),
        JobText.regex("(?i)\\((\\d+)\\s*/\\s*(\\d+)\\)"),
    ]

    /// `Reconnecting N/M` from error text, else `Reconnecting...`.
    public static func reconnectNotice(_ detail: String) -> String {
        for regex in reconnectPatterns {
            if let match = regex.firstMatch(in: detail, range: NSRange(detail.startIndex..., in: detail)),
               let first = Range(match.range(at: 1), in: detail), let second = Range(match.range(at: 2), in: detail) {
                return "Reconnecting \(detail[first])/\(detail[second])"
            }
        }
        return JobCopy.reconnecting
    }
}

/// Whether a steer earns a thumbs-up tapback, and when.
public enum SteerTapback {
    public static let chance = 0.6
    public static let delayRange: ClosedRange<TimeInterval> = 1...3
    public static let reaction = "thumbs_up"
    static let stopWords = ["stop", "cancel", "never mind", "nevermind", "wait", "hold on", "pause", "abort", "forget it"]

    /// Questions and stop-like messages never qualify.
    public static func isEligible(_ text: String) -> Bool {
        let trimmed = JobText.trimmed(text)
        if trimmed.isEmpty || trimmed.hasSuffix("?") || trimmed.hasSuffix("？") { return false }
        let lowered = trimmed.lowercased()
        return !stopWords.contains { word in
            lowered == word || lowered.hasPrefix(word + " ") || lowered.hasPrefix(word + ",") || lowered.hasPrefix(word + ".")
        }
    }

    public static func shouldTapback(_ text: String, roll: Double) -> Bool {
        isEligible(text) && roll < chance
    }

    /// `unit` in 0..<1 picks the delay.
    public static func delay(unit: Double) -> TimeInterval {
        delayRange.lowerBound + unit * (delayRange.upperBound - delayRange.lowerBound)
    }
}
