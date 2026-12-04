import AppKit
import AVFoundation
import Foundation
import AppCore
import SystemContext

/// Report a bug. Nothing is sent.
@MainActor
enum ShellBugReport {
    static func run(environment: AppContext, voiceState: String, lastTranscript: String?) {
        let id = UUID().uuidString.lowercased()
        let support = environment.paths.support
        let settings = DiagnosticsDocument.settingsSection(defaults: environment.defaults)
        let permissions = PermissionStatus(
            accessibility: AXIsProcessTrusted(), screenRecording: CGPreflightScreenCaptureAccess(),
            microphone: AVCaptureDevice.authorizationStatus(for: .audio) == .authorized, screenContent: CGPreflightScreenCaptureAccess())
        let displays = NSScreen.screens.map { "\(Int($0.frame.width))x\(Int($0.frame.height))@\($0.backingScaleFactor)" }
        let bundlePath = Bundle.main.bundlePath
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.0.0"
        Task.detached(priority: .utility) {
            let flow = BugReportFlow(
                runner: LiveLogRunner(), fallback: LiveFallbackLogReader(), writer: DiagnosticsBundleWriter(applicationSupport: support),
                bundlePath: bundlePath, now: Date.init)
            let output = try? flow.run(id: id) { id in
                document(
                    id: id, version: version, settings: settings, permissions: permissions, displays: displays, bundlePath: bundlePath,
                    voiceState: voiceState, lastTranscript: lastTranscript)
            }
            guard let output else { return }
            await MainActor.run { NSWorkspace.shared.activateFileViewerSelecting([output.directory]) }
        }
    }

    nonisolated static func document(
        id: String, version: String, settings: [String: String], permissions: PermissionStatus, displays: [String], bundlePath: String,
        voiceState: String, lastTranscript: String?
    ) -> DiagnosticsDocument {
        let info = ProcessInfo.processInfo
        let system = DiagnosticsDocument.SystemInfo(
            macOSVersion: info.operatingSystemVersionString, hardwareModel: LiveSystemInfo.sysctlString("hw.model") ?? "unknown",
            cpuBrand: LiveSystemInfo.sysctlString("machdep.cpu.brand_string"), architecture: "arm64", physicalMemoryBytes: info.physicalMemory,
            activeProcessorCount: info.activeProcessorCount, systemUptimeSeconds: info.systemUptime, localeIdentifier: Locale.current.identifier,
            timeZoneIdentifier: TimeZone.current.identifier, laptopLidClosed: LiveSystemInfo.laptopLidClosed(), defaultInputTransport: "unknown",
            defaultOutputTransport: "unknown")
        let state = DiagnosticsDocument.AppStateSection(
            voiceState: voiceState, lastTranscript: lastTranscript, currentStatusLabel: nil, activeAgentTaskCount: 0, runningAgentTaskCount: 0,
            savedAgentThreadCount: 0, selectedAgentThreadID: nil, permissionFlowViewState: "unknown",
            manualUpdateCheckState: "none", updateReadyToInstall: false, isCursorDetached: false, lastRecordingStartSource: "unknown",
            unreadAgentNotificationCount: 0, inFlightFollowUpCount: 0, transcriptionProvider: "local",
            selectedMicrophone: "default", activeMicrophone: "default", activeOutputDevice: "default", isAlwaysOnVoiceModeEnabled: false)
        return DiagnosticsDocument(
            reportIdentifier: id, generatedAt: Date(), app: .init(version: version, buildLabel: nil), system: system,
            runtimeConfig: .init(agentModel: "user's key", agentReasoningEffort: "default", bundledCodexVersion: nil),
            installLocation: .init(bundlePath: bundlePath, home: NSHomeDirectory()), displays: displays, permissions: .init(permissions),
            appState: state, settings: settings, recentErrors: [])
    }
}
