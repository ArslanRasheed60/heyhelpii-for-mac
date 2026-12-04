import Foundation

/// `HelpiiProgramBatch` (the `batch` event, `kind: "batch"`): what one `exec` program has done so far, as one
/// live line. Only two kinds of call inside a program feed it: a web search and a page read (`fetch_url`). Any other
/// call inside a program shows nothing.
public struct HelpiiProgramBatch: Equatable, Sendable {
    public struct Searches: Equatable, Sendable {
        public var count = 0
        public var done = 0
        public var query: String?
    }

    public struct Site: Equatable, Sendable {
        public var host: String
        public var done: Bool

        public init(host: String, done: Bool) {
            self.host = host
            self.done = done
        }
    }

    public var id: String
    public var searches = Searches()
    public var sites: [Site] = []
    /// The last thing the program touched.
    public var latest: String?

    /// At most 24 sites are kept.
    public static let siteLimit = 24

    public init(id: String) { self.id = id }

    public var siteCount: Int { sites.count }
    public var sitesDone: Int { sites.filter(\.done).count }
    public var isEmpty: Bool { searches.count == 0 && sites.isEmpty }

    /// The parts, joined with ` · `: searches, then sites.
    public var text: String {
        var parts: [String] = []
        if searches.count == 1 {
            let query = Self.cleanQuery(searches.query ?? "")
            parts.append(query.isEmpty ? "the web" : query)
        } else if searches.count > 1 {
            parts.append("\(searches.count) searches")
        }
        if siteCount == 1 {
            parts.append(sites[0].host.isEmpty ? "a page" : sites[0].host)
        } else if siteCount > 1 {
            parts.append(sitesDone < siteCount ? "\(sitesDone) of \(siteCount) sites" : "\(siteCount) sites")
        }
        return parts.prefix(2).joined(separator: " · ")
    }

    /// A lone search shows its query, whitespace collapsed, cut to 34 characters with `…`.
    static func cleanQuery(_ query: String) -> String {
        let collapsed = query.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return collapsed.count > 34 ? String(collapsed.prefix(34)) + "…" : collapsed
    }
}

/// Keeps one program's batch as its calls start and end (`runProgram`).
@MainActor
public final class HelpiiProgramBatchTracker {
    public enum Entry: Equatable, Sendable {
        case search(query: String)
        case site(host: String)
    }

    public private(set) var batch: HelpiiProgramBatch

    public init(id: String) { batch = HelpiiProgramBatch(id: id) }

    /// What a call inside a program counts as, or nil when it shows nothing.
    public nonisolated static func entry(name: String, input: JSONValue) -> Entry? {
        switch name {
        case WebSearchFallback.toolName:
            return .search(query: input["query"]?.stringValue ?? "")
        case JobTools.fetchURL.name:
            guard let url = input["url"]?.stringValue, !url.isEmpty else { return nil }
            return .site(host: URL(string: url)?.host.map(Self.displayHost) ?? url)
        default:
            return nil
        }
    }

    nonisolated static func displayHost(_ host: String) -> String { host.hasPrefix("www.") ? String(host.dropFirst(4)) : host }

    /// A call started. Returns false when the batch did not change.
    @discardableResult
    public func started(_ entry: Entry) -> Bool {
        switch entry {
        case .search(let query):
            batch.searches.count += 1
            if !query.isEmpty { batch.searches.query = query }
            batch.latest = query
        case .site(let host):
            guard batch.sites.count < HelpiiProgramBatch.siteLimit else { return false }
            batch.sites.append(.init(host: host, done: false))
            batch.latest = host
        }
        return true
    }

    public func finished(_ entry: Entry) {
        switch entry {
        case .search:
            batch.searches.done = min(batch.searches.count, batch.searches.done + 1)
        case .site(let host):
            if let index = batch.sites.firstIndex(where: { $0.host == host && !$0.done }) { batch.sites[index].done = true }
        }
    }
}

/// Heading rule (`/^\s*\*\*([^*\n]{1,80})\*\*/`): a reasoning part gives a heading only when it opens with bold
/// text of 1 to 80 characters, trimmed. The stream here has no part boundaries, so a part is the text after the last
/// blank line.
public enum ThinkingHeading {
    static let pattern = try! NSRegularExpression(pattern: #"^\s*\*\*([^*\n]{1,80})\*\*"#)

    public static func leading(in part: String) -> String? {
        let range = NSRange(part.startIndex..., in: part)
        guard let match = pattern.firstMatch(in: part, range: range), let found = Range(match.range(at: 1), in: part) else { return nil }
        let heading = part[found].trimmingCharacters(in: .whitespacesAndNewlines)
        return heading.isEmpty ? nil : heading
    }

    public static func currentPart(of text: String) -> String {
        guard let range = text.range(of: "\n\n", options: .backwards) else { return text }
        return String(text[range.upperBound...])
    }
}
