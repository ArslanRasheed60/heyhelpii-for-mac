import Foundation

/// Local bug report. Logs and a state file are saved and revealed. Nothing is uploaded. The caller decides the state
/// keys and must leave out transcripts and keys.
public enum DiagnosticsLogCommand {
    public static let executable = "/usr/bin/log"
    public static let defaultWindow = "30m"

    public static func predicate(subsystem: String) -> String {
        "subsystem == \"\(subsystem)\" OR subsystem == \"com.apple.coreaudio\""
    }

    public static func arguments(subsystem: String, window: String = defaultWindow) -> [String] {
        ["show", "--last", window, "--info", "--debug", "--style", "ndjson", "--predicate", predicate(subsystem: subsystem)]
    }
}

public enum DiagnosticsRedactor {
    public static let replacement = "[REDACTED]"

    /// Named tokens, JWT shapes, bearer tokens, `sk-` keys. The expressions are this build's own.
    private static let patterns = [
        #"(?i)(access_token|refresh_token|id_token|provider_token)(["']?\s*[:=]\s*["']?)[^"'\s,&}]+"#,
        #"(?i)bearer\s+[A-Za-z0-9._~+/=-]+"#,
        #"eyJ[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+"#,
        #"\bsk-[A-Za-z0-9_-]+"#,
    ]

    public static func redact(_ text: String) -> String {
        var result = text
        for (index, pattern) in patterns.enumerated() {
            let template = index == 0 ? "$1$2\(replacement)" : replacement
            result = result.replacingOccurrences(of: pattern, with: template, options: .regularExpression)
        }
        return result
    }
}

public protocol DiagnosticsEnvironment: Sendable {
    func runLogShow(arguments: [String]) throws -> String
    func write(_ contents: String, to url: URL) throws
    func createDirectory(_ url: URL) throws
}

public struct LocalBugReporter: Sendable {
    public var environment: any DiagnosticsEnvironment
    public var subsystem: String
    public var directory: URL

    public init(environment: any DiagnosticsEnvironment, subsystem: String, directory: URL) {
        self.environment = environment
        self.subsystem = subsystem
        self.directory = directory
    }

    /// Returns the folder to reveal. A log capture failure still leaves the state file, with the error noted.
    public func save(reportID: String, state: [String: String]) throws -> URL {
        let folder = directory.appendingPathComponent("bug-report-\(reportID)", isDirectory: true)
        try environment.createDirectory(folder)

        var fullState = state
        fullState["report_id"] = reportID
        do {
            let logs = try environment.runLogShow(arguments: DiagnosticsLogCommand.arguments(subsystem: subsystem))
            try environment.write(DiagnosticsRedactor.redact(logs), to: folder.appendingPathComponent("helpii-logs-\(reportID).ndjson"))
        } catch {
            fullState["log_capture_error"] = String(describing: error)
        }

        let data = try JSONSerialization.data(withJSONObject: fullState, options: [.prettyPrinted, .sortedKeys])
        try environment.write(DiagnosticsRedactor.redact(String(decoding: data, as: UTF8.self)), to: folder.appendingPathComponent("state-\(reportID).json"))
        return folder
    }
}
