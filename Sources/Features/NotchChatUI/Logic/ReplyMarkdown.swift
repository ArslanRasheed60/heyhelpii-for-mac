import Foundation
import ViewersKit

/// Reply markdown pipeline.
public enum ReplyMarkdown {
    private static let citation = try! NSRegularExpression(pattern: #"\s?\(\[([^\]]{1,80})\]\((https?://[^)\s]+)\)\)"#)
    private static let sourcesHeading = try! NSRegularExpression(pattern: #"(?m)^#{2,6}\s+Sources?\s*$"#)

    /// Inline citations leave the text and become a Sources section, unless one exists.
    public static func movingCitationsToSources(_ text: String) -> String {
        let full = NSRange(text.startIndex..., in: text)
        let matches = citation.matches(in: text, range: full)
        guard !matches.isEmpty else { return text }
        var seenTitles = Set<String>(), seenURLs = Set<String>(), items: [String] = []
        for match in matches {
            let title = String(text[Range(match.range(at: 1), in: text)!])
            let url = String(text[Range(match.range(at: 2), in: text)!])
            if seenTitles.insert(title).inserted, seenURLs.insert(url).inserted { items.append("- [\(title)](\(url))") }
        }
        let stripped = citation.stringByReplacingMatches(in: text, range: full, withTemplate: "")
        let strippedRange = NSRange(stripped.startIndex..., in: stripped)
        if sourcesHeading.firstMatch(in: stripped, range: strippedRange) != nil { return stripped }
        return stripped + "\n\n## Sources\n\n" + items.joined(separator: "\n")
    }

    /// Body keys `title`, `caption`, `type` are read as metadata; other lines become rows.
    public static func convertingChartFences(_ text: String) -> String {
        var output: [String] = []
        var chart: [String]?
        for line in text.components(separatedBy: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if chart == nil, trimmed == "```chart" {
                chart = []
            } else if chart != nil, trimmed == "```" {
                output.append(contentsOf: chartTable(chart ?? []))
                chart = nil
            } else if chart != nil {
                chart?.append(trimmed)
            } else {
                output.append(line)
            }
        }
        if let chart { output.append("```chart"); output.append(contentsOf: chart) }
        return output.joined(separator: "\n")
    }

    private static func chartTable(_ lines: [String]) -> [String] {
        var title: String?, caption: String?, rows: [(String, String)] = []
        for line in lines where !line.isEmpty {
            guard let split = line.firstIndex(where: NotchChatProvisional.chartRowSeparators.contains) else { continue }
            let key = line[..<split].trimmingCharacters(in: .whitespaces)
            let value = line[line.index(after: split)...].trimmingCharacters(in: .whitespaces)
            switch key.lowercased() {
            case "title": title = value
            case "caption": caption = value
            case "type": break
            default: rows.append((key, value))
            }
        }
        var out: [String] = []
        if let title { out += ["**\(title)**", ""] }
        out += rows.isEmpty ? [] : ["| | |", "|---|---|"] + rows.map { "| \($0.0) | \($0.1) |" }
        if let caption { out += ["", caption] }
        return out
    }

    /// The label goes bold.
    public static func convertingAlerts(_ text: String) -> String {
        text.components(separatedBy: "\n").map { line in
            guard line.hasPrefix("> [!"), let close = line.firstIndex(of: "]") else { return line }
            let label = line[line.index(line.startIndex, offsetBy: 4)..<close]
            let rest = line[line.index(after: close)...].trimmingCharacters(in: .whitespaces)
            return "> **\(label)** ·" + (rest.isEmpty ? "" : " \(rest)")
        }.joined(separator: "\n")
    }

    public static func droppingFirstHeading(_ text: String) -> String {
        var lines = text.components(separatedBy: "\n")
        guard let index = lines.firstIndex(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }), lines[index].hasPrefix("#") else { return text }
        lines.remove(at: index)
        return lines.joined(separator: "\n").trimmingCharacters(in: .newlines)
    }

    public static func previewFlatten(_ text: String) -> String {
        var inFence = false
        var out: [String] = []
        for raw in text.components(separatedBy: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("```") || line.hasPrefix("~~~") { inFence.toggle(); continue }
            if inFence { continue }
            if line.hasPrefix("#") {
                let heading = line.drop { $0 == "#" }.trimmingCharacters(in: .whitespaces)
                out.append("**\(heading)**")
            } else if line.hasPrefix("|") {
                if line.contains("---") { continue }
                out.append(line.split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }.joined(separator: " · "))
            } else if line.hasPrefix("- [ ] ") {
                out.append("○ " + line.dropFirst(6))
            } else if line.hasPrefix("- [x] ") || line.hasPrefix("- [X] ") {
                out.append("✓ " + line.dropFirst(6))
            } else if line.hasPrefix("- ") || line.hasPrefix("* ") {
                out.append("• " + line.dropFirst(2))
            } else if line == "---" || line == "***" || line == "___" {
                continue
            } else {
                out.append(raw)
            }
        }
        return out.joined(separator: "\n")
    }

    /// Lines at 52 characters per line; a blank line counts one.
    public static func estimatedLineCount(_ text: String) -> Int {
        text.components(separatedBy: "\n").reduce(0) { total, line in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            return total + (trimmed.isEmpty ? 1 : Int((Double(trimmed.count) / 52).rounded(.up)))
        }
    }

    /// The citation and entity markers come out first, then.
    public static func prepared(_ text: String) -> String {
        convertingAlerts(convertingChartFences(movingCitationsToSources(ModelCitationCleaner.clean(text))))
    }

    public static func inlineAttributed(_ text: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return (try? AttributedString(markdown: text, options: options, baseURL: nil)) ?? AttributedString(text)
    }
}

/// Tool captions and the summary parser.
public struct NotchActionCaption: Equatable, Hashable, Sendable {
    public var symbolName: String
    public var text: String

    public init(symbolName: String, text: String) {
        self.symbolName = symbolName
        self.text = text
    }

    private static let table: [String: (String, String)] = [
        "web_search": ("magnifyingglass", "Searched the web"),
        "recall": ("clock.arrow.circlepath", "Searched past chats"),
        "save_memory": ("bookmark.fill", "Saved to memory"),
        "forget_memory": ("eraser", "Forgot it"),
        "open_url": ("safari", "Opened a page"),
        "play_on_spotify": ("play.circle.fill", "Played it on Spotify"),
        "copy_to_clipboard": ("doc.on.clipboard", "Copied to your clipboard"),
        "insert_text": ("keyboard", "Typed it in"),
        "sessions_spawn": ("paperplane.fill", "Started a background job"),
        "sessions_send": ("arrowshape.turn.up.right.fill", "Sent it to a background job"),
        "sessions_interrupt": ("stop.circle", "Stopped a background job"),
        "sessions_answer_request": ("checkmark.bubble", "Answered a background job"),
        "sessions_yield": ("hourglass", "Waited on a background job"),
        "routines": ("repeat", "Updated your routines"),
        "session_status": ("person.text.rectangle", "Checked on a background job"),
        "helpii_memory": ("person.text.rectangle", "Checked on a background job"),
        "helpii_artifacts": ("doc.on.doc", "Checked a background job's files"),
        "open_artifact": ("doc.text", "Opened a file"),
        "reveal_artifact": ("folder", "Showed a file in Finder"),
        "open_agent_dashboard": ("house", "Opened Home"),
        "shell_exec": ("terminal", "Ran a quick command"),
        "exec_command": ("terminal", "Ran a quick command"),
        "file_list": ("folder", "Looked through your files"),
        "file_read": ("doc.text.magnifyingglass", "Read a file"),
        "capture_screen": ("camera.viewfinder", "Looked at your screen"),
        "google_calendar_find_events": ("calendar", "Checked your calendar"),
        "google_calendar_create_event": ("calendar.badge.plus", "Added it to your calendar"),
        "save_drawing": ("square.and.arrow.down", "Saved the drawing"),
        "send_to_higher_model": ("brain", "Thought it through"),
        "view_image": ("photo", "Looked at an image"),
        "skip_onboarding_interview": ("forward", "Skipped the interview"),
    ]

    public static func forTool(_ name: String) -> NotchActionCaption {
        if let hit = table[name] { return .init(symbolName: hit.0, text: hit.1) }
        return .init(symbolName: "wrench.and.screwdriver", text: "Used \(name.replacingOccurrences(of: "_", with: " "))")
    }

    /// Split by `; `, handling `called a, b` and `sources: …`. `web_search` with sources appends ` (sources: …)`; otherwise a `link` row `Sources: …`.
    public static func parse(summary: String) -> [NotchActionCaption] {
        var tools: [String] = []
        var sources: String?
        for part in summary.components(separatedBy: "; ") {
            let piece = part.trimmingCharacters(in: .whitespaces)
            if piece.hasPrefix("called ") {
                tools += piece.dropFirst(7).components(separatedBy: ", ").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            } else if piece.hasPrefix("sources: ") {
                sources = String(piece.dropFirst(9))
            } else if !piece.isEmpty {
                tools.append(piece)
            }
        }
        var out = tools.map { tool -> NotchActionCaption in
            var caption = forTool(tool)
            if tool == "web_search", let sources { caption.text += " (sources: \(sources))" }
            return caption
        }
        if let sources, !tools.contains("web_search") { out.append(.init(symbolName: "link", text: "Sources: \(sources)")) }
        return out
    }
}
