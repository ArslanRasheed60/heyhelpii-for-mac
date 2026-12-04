import Foundation

/// What comes back to the model, and how long a command may run.
public enum BashOutput {
    /// Output limits: 2,000 lines and 50 KB.
    public static let maxLines = 2_000
    public static let maxBytes = 51_200
    /// Default command timeout and its upper cap, in seconds.
    public static let defaultTimeoutSeconds = 300.0
    public static let maxTimeoutSeconds = 1_200.0
    /// The temp file's prefix (`tempFilePrefix: "pi-bash"`), `<prefix>-<16 hex>.log`.
    public static let tempFilePrefix = "pi-bash"

    /// Timeout: unset, not a number or not above zero is the default; 10,000 or more is taken as milliseconds; then 1 to 1,200 seconds.
    public static func timeoutSeconds(_ requested: Double?) -> Double {
        guard let requested, requested.isFinite, requested > 0 else { return defaultTimeoutSeconds }
        let seconds = requested >= 10_000 ? requested / 1000 : requested
        return min(max(1, seconds), maxTimeoutSeconds)
    }

    /// Lines split on `\n`, a final newline ends the last line rather than starting an empty one.
    static func lines(_ text: String) -> [String] {
        guard !text.isEmpty else { return [] }
        var parts = text.components(separatedBy: "\n")
        if text.hasSuffix("\n") { parts.removeLast() }
        return parts
    }

    public static func formatSize(_ bytes: Int) -> String {
        if bytes < 1024 { return "\(bytes)B" }
        if bytes < 1_048_576 { return String(format: "%.1fKB", Double(bytes) / 1024) }
        return String(format: "%.1fMB", Double(bytes) / 1_048_576)
    }

    public struct Truncation: Equatable, Sendable {
        public enum By: Equatable, Sendable { case lines, bytes }
        public var content: String
        public var truncated: Bool
        public var by: By?
        public var totalLines: Int
        public var outputLines: Int
        public var outputBytes: Int
        public var lastLinePartial: Bool
    }

    /// `truncateTail` (`$j`): the last lines that fit both limits; a single last line longer than the bytes keeps its own end.
    public static func truncateTail(_ text: String, maxLines: Int = maxLines, maxBytes: Int = maxBytes) -> Truncation {
        let all = lines(text)
        let total = text.utf8.count
        guard all.count > maxLines || total > maxBytes else {
            return Truncation(content: text, truncated: false, by: nil, totalLines: all.count, outputLines: all.count, outputBytes: total, lastLinePartial: false)
        }
        var kept: [String] = []
        var bytes = 0
        var by = Truncation.By.lines
        var partial = false
        for line in all.reversed() where kept.count < maxLines {
            let size = line.utf8.count + (kept.isEmpty ? 0 : 1)
            if bytes + size > maxBytes {
                by = .bytes
                if kept.isEmpty {
                    let end = tailBytes(line, maxBytes)
                    kept.insert(end, at: 0)
                    bytes = end.utf8.count
                    partial = true
                }
                break
            }
            kept.insert(line, at: 0)
            bytes += size
        }
        if kept.count >= maxLines && bytes <= maxBytes { by = .lines }
        let content = kept.joined(separator: "\n")
        return Truncation(
            content: content, truncated: true, by: by, totalLines: all.count, outputLines: kept.count, outputBytes: content.utf8.count, lastLinePartial: partial)
    }

    /// The last `limit` bytes of a line, starting on a whole character.
    static func tailBytes(_ line: String, _ limit: Int) -> String {
        let bytes = Array(line.utf8)
        guard bytes.count > limit else { return line }
        var start = bytes.count - limit
        while start < bytes.count, bytes[start] & 0xC0 == 0x80 { start += 1 }
        return String(decoding: bytes[start...], as: UTF8.self)
    }

    /// The text, or `empty` when there is none, with the notice of what was cut and where the whole output is.
    public static func text(_ output: String, fullOutputPath: String?, empty: String = "(no output)") -> String {
        let cut = truncateTail(output)
        var text = cut.content.isEmpty ? empty : cut.content
        guard cut.truncated, let path = fullOutputPath else { return text }
        let first = cut.totalLines - cut.outputLines + 1
        if cut.lastLinePartial {
            let lastLine = lines(output).last?.utf8.count ?? 0
            text += "\n[Showing last \(formatSize(cut.outputBytes)) of line \(cut.totalLines) (line is \(formatSize(lastLine))). Full output: \(path)]"
        } else if cut.by == .lines {
            text += "\n[Showing lines \(first)-\(cut.totalLines) of \(cut.totalLines). Full output: \(path)]"
        } else {
            text += "\n[Showing lines \(first)-\(cut.totalLines) of \(cut.totalLines) (\(formatSize(maxBytes)) limit). Full output: \(path)]"
        }
        return text
    }

    /// The output is kept whole in a file once it passes either limit (`shouldUseTempFile`).
    public static func needsFile(_ output: String) -> Bool {
        output.utf8.count > maxBytes || lines(output).count > maxLines
    }

    /// The output (when there is any) above the line that says how it ended.
    static func joined(_ text: String, _ ending: String) -> String { text.isEmpty ? ending : "\(text)\n\(ending)" }

    public enum Ending: Equatable, Sendable {
        case exited(Int32)
        case timedOut(seconds: Double)
        case aborted
    }

    /// The tool's result: the text for exit 0; otherwise an error whose text ends with how it ended.
    public static func result(output: String, ending: Ending, fullOutputPath: String?) -> (text: String, isError: Bool) {
        switch ending {
        case .exited(0):
            return (text(output, fullOutputPath: fullOutputPath), false)
        case .exited(let code):
            return (joined(text(output, fullOutputPath: fullOutputPath), "Command exited with code \(code)"), true)
        case .timedOut(let seconds):
            let shown = seconds.rounded() == seconds ? String(Int(seconds)) : String(seconds)
            return (joined(text(output, fullOutputPath: fullOutputPath, empty: ""), "Command timed out after \(shown) seconds"), true)
        case .aborted:
            return (joined(text(output, fullOutputPath: fullOutputPath, empty: ""), "Command aborted"), true)
        }
    }

    /// Command environment: the app's own variables (`HELPII_`, `OPENAI_`, `ANTHROPIC_`) left out; `HOME`, `GIT_CEILING_DIRECTORIES` (the folder above the
    /// workspace) and `TZ` set; then the job's own.
    public static func environment(base: [String: String], workspace: URL, home: String, timeZone: String?, extra: [String: String]) -> [String: String] {
        var env = base.filter { key, _ in !["HELPII_", "OPENAI_", "ANTHROPIC_"].contains { key.hasPrefix($0) } }
        env["HOME"] = home
        env["GIT_CEILING_DIRECTORIES"] = workspace.deletingLastPathComponent().path
        if let timeZone { env["TZ"] = timeZone }
        return env.merging(extra) { $1 }
    }
}
