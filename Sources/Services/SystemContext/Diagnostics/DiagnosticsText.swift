import Foundation

public enum DiagnosticsReportID {
    public static func make(uuid: UUID = UUID()) -> String { "helpii-" + uuid.uuidString.lowercased() }
}

/// Applied in order to logs and to the whole state JSON text. Does not touch user speech.
public enum DiagnosticsRedaction {
    private static let rules: [(pattern: String, template: String)] = [
        ("(?i)(access_token|refresh_token|id_token|provider_token)=[A-Za-z0-9._~+/\\-]+", "$1=[redacted]"),
        ("eyJ[A-Za-z0-9_-]{10,}(?:\\.[A-Za-z0-9_-]+){0,2}", "[redacted]"),
        ("(?i)bearer\\s+[A-Za-z0-9._\\-]+", "[redacted]"),
        ("sk-[A-Za-z0-9_-]{16,}", "[redacted]"),
    ]

    public static func redact(_ text: String) -> String {
        rules.reduce(text) { current, rule in
            guard let regex = try? NSRegularExpression(pattern: rule.pattern) else { return current }
            return regex.stringByReplacingMatches(in: current, range: NSRange(current.startIndex..., in: current), withTemplate: rule.template)
        }
    }
}

public enum DiagnosticsLogFormat {
    public static let sizeLimit = 0x300000
    public static let truncationNote = #"{"_note":"older log lines truncated to keep the most recent 3MB"}"#
    public static let lastWindow = "30m"
    public static let timeoutSeconds = 20.0
    public static let fallbackSeconds = 1800.0
    public static let fallbackLineLimit = 1000

    public static func predicate(subsystem: String, bundlePath: String) -> String {
        "subsystem == \"\(subsystem)\" OR (process == \"HeyHelpii\" AND processImagePath BEGINSWITH \"\(bundlePath)\") OR subsystem == \"com.apple.coreaudio\""
    }

    public static func arguments(subsystem: String, bundlePath: String) -> [String] {
        ["show", "--last", lastWindow, "--info", "--debug", "--style", "ndjson",
         "--predicate", predicate(subsystem: subsystem, bundlePath: bundlePath)]
    }

    /// Over the limit: newest whole lines that fit, with the note line prepended. Here it does not.
    public static func capped(_ text: String, limit: Int = sizeLimit) -> String {
        guard text.utf8.count > limit else { return text }
        var kept: [Substring] = []
        var used = 0
        for line in text.split(separator: "\n", omittingEmptySubsequences: false).reversed() {
            let cost = line.utf8.count + 1
            if used + cost > limit { break }
            kept.append(line)
            used += cost
        }
        return ([truncationNote] + kept.reversed().map(String.init)).joined(separator: "\n")
    }

    public static func levelName(_ raw: Int) -> String {
        switch raw {
        case 0: return "undefined"
        case 1: return "debug"
        case 2: return "info"
        case 3: return "notice"
        case 4: return "error"
        case 5: return "fault"
        default: return "unknown"
        }
    }
}

public enum InstallLocation {
    /// Category, first match.
    public static func category(bundlePath path: String, home: String) -> String {
        let home = home.hasSuffix("/") ? String(home.dropLast()) : home
        if isTranslocated(path) { return "translocated" }
        if path.hasPrefix("/Applications/") { return "applications" }
        if path.hasPrefix(home + "/Applications/") { return "user_applications" }
        if path.hasPrefix(home + "/Downloads/") { return "downloads" }
        if path.hasPrefix(home + "/Desktop/") { return "desktop" }
        if path.hasPrefix("/Volumes/") { return "mounted_volume" }
        if path.hasPrefix("/private/var/folders/") || path.hasPrefix("/var/folders/") { return "temporary" }
        return "other"
    }
    public static func isTranslocated(_ path: String) -> Bool { path.contains("/AppTranslocation/") }
}

public enum BuildInfo {
    public static func version(shortVersion: String?) -> String {
        let trimmed = shortVersion?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? "0.0.0" : trimmed
    }

    public static func label(branch: String?, sha: String?) -> String? {
        switch (branch?.isEmpty == false ? branch : nil, sha?.isEmpty == false ? sha : nil) {
        case let (b?, s?): return "\(b) @ \(s)"
        case let (b?, nil): return b
        case let (nil, s?): return "@\(s)"
        case (nil, nil): return nil
        }
    }
}

public enum DisplayDescription {
    public static func text(number: Int, pointWidth: Int, pointHeight: Int, pixelWidth: Int, pixelHeight: Int,
                            scale: Double, isPrimary: Bool, isBuiltIn: Bool) -> String {
        let scaleText = scale == scale.rounded() ? String(Int(scale)) : String(scale)
        return "Display \(number): \(pointWidth)x\(pointHeight) pt, \(pixelWidth)x\(pixelHeight) px, @\(scaleText)x"
            + (isPrimary ? " (primary)" : "") + (isBuiltIn ? " (built-in)" : "")
    }
}

public enum AudioTransportName {
    public static func name(fourCC: UInt32?) -> String {
        switch fourCC {
        case 0x626C746E: return "built_in" // bltn
        case 0x626C7565, 0x626C6561: return "bluetooth" // blue, blea
        case 0x75736220: return "usb" // "usb "
        default: return "unknown"
        }
    }
}

public struct BugReportBody: Equatable, Sendable {
    public var version: String
    public var buildLabel: String?
    public var macOS: String
    public var hardwareModel: String?
    public var cpuBrand: String?
    public var machine: String?
    public var screenCount: Int
    public var triggeredFrom: String
    public var reportID: String

    public init(version: String, buildLabel: String?, macOS: String, hardwareModel: String?, cpuBrand: String?, machine: String?,
                screenCount: Int, triggeredFrom: String, reportID: String) {
        self.version = version
        self.buildLabel = buildLabel
        self.macOS = macOS
        self.hardwareModel = hardwareModel
        self.cpuBrand = cpuBrand
        self.machine = machine
        self.screenCount = screenCount
        self.triggeredFrom = triggeredFrom
        self.reportID = reportID
    }

    /// `mouseScreenIndex` is nil when the mouse is on no screen.
    public static func triggeredFrom(screenCount: Int, mouseScreenIndex: Int?) -> String {
        guard screenCount > 0, let mouseScreenIndex else { return "unknown" }
        return mouseScreenIndex == 0 ? "default screen" : "external screen"
    }

    public var text: String {
        var mac = hardwareModel ?? "Unknown model"
        if let cpuBrand { mac += ", \(cpuBrand)" }
        if let machine { mac += " (\(machine))" }
        var lines = ["Hey team,", "", "<describe the bug or the feature you want>", "", "--", "", "App: HeyHelpii \(version)"]
        if let buildLabel { lines.append("Build: \(buildLabel)") }
        lines += ["macOS: \(macOS)", "Mac: \(mac)", "Number of screens: \(screenCount)",
                  "Triggered from: \(triggeredFrom)", "Report ID: \(reportID)"]
        return lines.joined(separator: "\n")
    }
}

public struct RecentAppError: Codable, Equatable, Sendable {
    public var timestampISO8601: String
    public var stage: String
    public var kind: String
    public var errorMessage: String
    public var errorDomain: String?
    public var errorCode: Int
    public var userFacingMessage: String
}

/// Locked ring of 25, oldest removed. No network. Error text is cut at 500.
public final class RecentErrorLog: @unchecked Sendable {
    public static let capacity = 25
    public static let messageLimit = 500
    private let lock = NSLock()
    private var entries: [RecentAppError] = []
    private let formatter = ISO8601DateFormatter()
    public init() {}

    public func append(date: Date, stage: String, kind: String = "generic", errorMessage: String, errorDomain: String?, errorCode: Int, userFacingMessage: String) {
        lock.lock(); defer { lock.unlock() }
        entries.append(RecentAppError(timestampISO8601: formatter.string(from: date), stage: stage, kind: kind,
                                      errorMessage: String(errorMessage.prefix(Self.messageLimit)),
                                      errorDomain: errorDomain, errorCode: errorCode, userFacingMessage: userFacingMessage))
        if entries.count > Self.capacity { entries.removeFirst(entries.count - Self.capacity) }
    }

    public var snapshot: [RecentAppError] {
        lock.lock(); defer { lock.unlock() }
        return entries
    }

    public func clear() {
        lock.lock(); defer { lock.unlock() }
        entries.removeAll()
    }
}
