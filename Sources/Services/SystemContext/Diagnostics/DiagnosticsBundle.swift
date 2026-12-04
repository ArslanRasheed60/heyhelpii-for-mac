import Foundation

/// JSON keys equal field names. `plan` is omitted and `lastTranscript` is opt-in.
public struct DiagnosticsDocument: Encodable, Sendable {
    public static let schemaVersion = 4

    public struct AppInfo: Encodable, Sendable {
        public var version: String
        public var buildLabel: String?
        public init(version: String, buildLabel: String?) { self.version = version; self.buildLabel = buildLabel }
    }
    public struct SystemInfo: Encodable, Sendable {
        public var macOSVersion, hardwareModel: String
        public var cpuBrand: String?
        public var architecture: String
        public var physicalMemoryBytes: UInt64
        public var activeProcessorCount: Int
        public var systemUptimeSeconds: Double
        public var localeIdentifier, timeZoneIdentifier: String
        public var laptopLidClosed: Bool?
        public var defaultInputTransport, defaultOutputTransport: String
        public init(macOSVersion: String, hardwareModel: String, cpuBrand: String?, architecture: String, physicalMemoryBytes: UInt64,
                    activeProcessorCount: Int, systemUptimeSeconds: Double, localeIdentifier: String, timeZoneIdentifier: String,
                    laptopLidClosed: Bool?, defaultInputTransport: String, defaultOutputTransport: String) {
            self.macOSVersion = macOSVersion
            self.hardwareModel = hardwareModel
            self.cpuBrand = cpuBrand
            self.architecture = architecture
            self.physicalMemoryBytes = physicalMemoryBytes
            self.activeProcessorCount = activeProcessorCount
            self.systemUptimeSeconds = systemUptimeSeconds
            self.localeIdentifier = localeIdentifier
            self.timeZoneIdentifier = timeZoneIdentifier
            self.laptopLidClosed = laptopLidClosed
            self.defaultInputTransport = defaultInputTransport
            self.defaultOutputTransport = defaultOutputTransport
        }
    }
    public struct RuntimeConfig: Encodable, Sendable {
        public var agentModel, agentReasoningEffort: String
        public var bundledCodexVersion: String?
        public init(agentModel: String, agentReasoningEffort: String, bundledCodexVersion: String?) {
            self.agentModel = agentModel
            self.agentReasoningEffort = agentReasoningEffort
            self.bundledCodexVersion = bundledCodexVersion
        }
    }
    public struct InstallLocationSection: Encodable, Sendable {
        public var bundlePath, category: String
        public var isTranslocated: Bool
        public init(bundlePath: String, home: String) {
            self.bundlePath = bundlePath
            category = InstallLocation.category(bundlePath: bundlePath, home: home)
            isTranslocated = InstallLocation.isTranslocated(bundlePath)
        }
    }
    public struct PermissionStates: Encodable, Sendable {
        public var accessibility, screenRecording, screenContent, microphone: Bool
        public init(_ status: PermissionStatus) {
            accessibility = status.accessibility
            screenRecording = status.screenRecording
            screenContent = status.screenContent
            microphone = status.microphone
        }
    }
    public struct AppStateSection: Encodable, Sendable {
        public var voiceState: String
        public var lastTranscript: String?
        public var currentStatusLabel: String?
        public var activeAgentTaskCount, runningAgentTaskCount, savedAgentThreadCount: Int
        public var selectedAgentThreadID: String?
        public var permissionFlowViewState, manualUpdateCheckState: String
        public var updateReadyToInstall, isCursorDetached: Bool
        public var lastRecordingStartSource: String
        public var unreadAgentNotificationCount, inFlightFollowUpCount: Int
        public var transcriptionProvider, selectedMicrophone, activeMicrophone, activeOutputDevice: String
        public var isAlwaysOnVoiceModeEnabled: Bool
        public init(voiceState: String, lastTranscript: String?, currentStatusLabel: String?, activeAgentTaskCount: Int,
                    runningAgentTaskCount: Int, savedAgentThreadCount: Int, selectedAgentThreadID: String?,
                    permissionFlowViewState: String, manualUpdateCheckState: String,
                    updateReadyToInstall: Bool, isCursorDetached: Bool, lastRecordingStartSource: String,
                    unreadAgentNotificationCount: Int, inFlightFollowUpCount: Int,
                    transcriptionProvider: String, selectedMicrophone: String, activeMicrophone: String,
                    activeOutputDevice: String, isAlwaysOnVoiceModeEnabled: Bool) {
            self.voiceState = voiceState
            self.lastTranscript = lastTranscript
            self.currentStatusLabel = currentStatusLabel
            self.activeAgentTaskCount = activeAgentTaskCount
            self.runningAgentTaskCount = runningAgentTaskCount
            self.savedAgentThreadCount = savedAgentThreadCount
            self.selectedAgentThreadID = selectedAgentThreadID
            self.permissionFlowViewState = permissionFlowViewState
            self.manualUpdateCheckState = manualUpdateCheckState
            self.updateReadyToInstall = updateReadyToInstall
            self.isCursorDetached = isCursorDetached
            self.lastRecordingStartSource = lastRecordingStartSource
            self.unreadAgentNotificationCount = unreadAgentNotificationCount
            self.inFlightFollowUpCount = inFlightFollowUpCount
            self.transcriptionProvider = transcriptionProvider
            self.selectedMicrophone = selectedMicrophone
            self.activeMicrophone = activeMicrophone
            self.activeOutputDevice = activeOutputDevice
            self.isAlwaysOnVoiceModeEnabled = isAlwaysOnVoiceModeEnabled
        }
    }

    public var schemaVersion = DiagnosticsDocument.schemaVersion
    public var reportIdentifier, generatedAtISO8601: String
    public var app: AppInfo
    public var system: SystemInfo
    public var runtimeConfig: RuntimeConfig
    public var installLocation: InstallLocationSection
    public var displays: [String]
    public var permissions: PermissionStates
    public var appState: AppStateSection
    public var settings: [String: String]
    public var recentErrors: [RecentAppError]

    public init(reportIdentifier: String, generatedAt: Date, app: AppInfo, system: SystemInfo, runtimeConfig: RuntimeConfig,
                installLocation: InstallLocationSection, displays: [String], permissions: PermissionStates,
                appState: AppStateSection, settings: [String: String], recentErrors: [RecentAppError]) {
        self.reportIdentifier = reportIdentifier
        generatedAtISO8601 = ISO8601DateFormatter().string(from: generatedAt)
        self.app = app
        self.system = system
        self.runtimeConfig = runtimeConfig
        self.installLocation = installLocation
        self.displays = displays
        self.permissions = permissions
        self.appState = appState
        self.settings = settings
        self.recentErrors = recentErrors
    }

    /// Pretty, sorted, unescaped slashes, then redaction over the whole text.
    public func encodedRedacted() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let text = String(decoding: try encoder.encode(self), as: UTF8.self)
        return Data(DiagnosticsRedaction.redact(text).utf8)
    }

    public static let booleanSettingKeys = ["HelpiiUseLegacyMenuBarPanel", "HelpiiNotchSoundsEnabled", "helpii.cursor.docked.v2",
                                            "HelpiiTransparentPanesEnabled", "agentDiffsDevelopmentPreviewEnabled",
                                            "fullAgentActivityDebugEnabled", "screenShareDemoModeEnabled"]
    public static let stringSettingKeys = ["selectedRealtimeVoiceID"]

    /// Only keys that exist; booleans as text, strings only when non-empty.
    public static func settingsSection(defaults: UserDefaults) -> [String: String] {
        var result: [String: String] = [:]
        for key in booleanSettingKeys where defaults.object(forKey: key) != nil {
            result[key] = defaults.bool(forKey: key) ? "true" : "false"
        }
        for key in stringSettingKeys {
            if let value = defaults.string(forKey: key), !value.isEmpty { result[key] = value }
        }
        return result
    }
}

public enum LogRunResult {
    case launchFailed(Error), timedOut, exited(status: Int32, output: Data)
}

public protocol DiagnosticsLogRunning: Sendable {
    /// `/usr/bin/log` with stderr to null, 20 s timeout, terminate on timeout.
    func run(arguments: [String], timeout: Double) -> LogRunResult
}

public struct FallbackLogEntry: Equatable, Sendable {
    public var date: Date
    public var level: Int
    public var subsystem: String
    public var category: String
    public var message: String
    public init(date: Date, level: Int, subsystem: String, category: String, message: String) {
        self.date = date
        self.level = level
        self.subsystem = subsystem
        self.category = category
        self.message = message
    }
}

public protocol FallbackLogReading: Sendable {
    /// Current-process entries from `since`, oldest first.
    func entries(since: Date) -> [FallbackLogEntry]
}

public enum DiagnosticsLogCapture {
    /// Returns the capped NDJSON text, or nil.
    public static func capture(runner: DiagnosticsLogRunning, subsystem: String, bundlePath: String, log: ContextLog = SystemContextLog.none) -> String? {
        switch runner.run(arguments: DiagnosticsLogFormat.arguments(subsystem: subsystem, bundlePath: bundlePath),
                          timeout: DiagnosticsLogFormat.timeoutSeconds) {
        case .launchFailed(let error):
            log("Diagnostics", "diagnostics: could not start /usr/bin/log: \(error)")
            return nil
        case .timedOut:
            log("Diagnostics", "diagnostics: /usr/bin/log did not finish in time")
            return nil
        case .exited(let status, let output):
            if status != 0 {
                log("Diagnostics", "diagnostics: /usr/bin/log returned status \(status)")
                return nil
            }
            guard !output.isEmpty else { return nil }
            return DiagnosticsLogFormat.capped(String(decoding: output, as: UTF8.self))
        }
    }

    private struct FallbackLogLine: Encodable {
        var timestampISO8601, level, category, message: String
    }

    /// Own subsystem only, newest 1000, each one JSON line.
    public static func fallback(reader: FallbackLogReading, subsystem: String, now: Date) -> String {
        let formatter = ISO8601DateFormatter()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let entries = reader.entries(since: now.addingTimeInterval(-DiagnosticsLogFormat.fallbackSeconds))
            .filter { $0.subsystem == subsystem }.suffix(DiagnosticsLogFormat.fallbackLineLimit)
        return entries.compactMap { entry -> String? in
            let line = FallbackLogLine(timestampISO8601: formatter.string(from: entry.date),
                                       level: DiagnosticsLogFormat.levelName(entry.level),
                                       category: entry.category, message: entry.message)
            return (try? encoder.encode(line)).map { String(decoding: $0, as: UTF8.self) }
        }.joined(separator: "\n")
    }
}

/// Writes `helpii-logs-<id>.ndjson` and `state-<id>.json` to `<root>/Diagnostics/<id>/`.
public struct DiagnosticsBundleWriter {
    public struct Output: Equatable, Sendable {
        public var directory, logsFile, stateFile: URL
    }

    private let applicationSupport: URL
    public init(applicationSupport: URL) { self.applicationSupport = applicationSupport }

    /// `logs` nil writes an empty log file so the bundle's shape is constant.
    public func write(id: String, logs: String?, document: DiagnosticsDocument) throws -> Output {
        let directory = applicationSupport.appendingPathComponent("Diagnostics/\(id)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let logsFile = directory.appendingPathComponent("helpii-logs-\(id).ndjson")
        let stateFile = directory.appendingPathComponent("state-\(id).json")
        try Data(DiagnosticsRedaction.redact(logs ?? "").utf8).write(to: logsFile, options: .atomic)
        try document.encodedRedacted().write(to: stateFile, options: .atomic)
        return Output(directory: directory, logsFile: logsFile, stateFile: stateFile)
    }
}

/// Report a bug. Runs off main in the app; `reveal` opens the folder in Finder.
public struct BugReportFlow {
    public static let settingsSubtitle = "Saves diagnostics to a folder you can share." // Nothing is sent anywhere.
    public var runner: DiagnosticsLogRunning
    public var fallback: FallbackLogReading
    public var writer: DiagnosticsBundleWriter
    public var subsystem = SystemContextLog.subsystem
    public var bundlePath: String
    public var now: () -> Date

    public init(runner: DiagnosticsLogRunning, fallback: FallbackLogReading, writer: DiagnosticsBundleWriter,
                bundlePath: String, now: @escaping () -> Date) {
        self.runner = runner
        self.fallback = fallback
        self.writer = writer
        self.bundlePath = bundlePath
        self.now = now
    }

    public func run(id: String, makeDocument: (String) -> DiagnosticsDocument) throws -> DiagnosticsBundleWriter.Output {
        let logs = DiagnosticsLogCapture.capture(runner: runner, subsystem: subsystem, bundlePath: bundlePath)
            ?? DiagnosticsLogCapture.fallback(reader: fallback, subsystem: subsystem, now: now())
        return try writer.write(id: id, logs: logs, document: makeDocument(id))
    }
}
