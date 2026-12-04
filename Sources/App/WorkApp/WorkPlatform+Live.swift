import AppKit
import AVFoundation
import HelpiiSound
import Foundation
import InkNotesKit
import JobsKit
import ProactiveKit
import ProactiveKitPlatform
import SettingsKit
import ViewersKit

@MainActor
public final class LiveWorkChimes: WorkChimes {
    public init() {}

    public func play(_ chime: ProactiveChime, volume: Double) {
        let sound: Chime = chime == .helpiiQuestion ? .helpiiQuestion : .connectionQuestion
        ChimePlayer.shared.play(sound, volume: Float(volume), entry: .b)
    }

    public func playSkill(up: Bool) {
        ChimePlayer.shared.play(up ? .skillUp : .skillDown, volume: 0.85, entry: .b)
    }

    public func playTextSend() { ChimePlayer.shared.play(.textSend, volume: 0.2, entry: .a) }

    public func playJob(_ cue: WorkJobChime) {
        switch cue {
        case .launched: ChimePlayer.shared.play(.launchingAgentMode)
        case .finished: ChimePlayer.shared.play(.jobReportWithChime)
        case .artifactOpened: ChimePlayer.shared.play(.artifactOpened)
        case .stopped: ChimePlayer.shared.play(.userStoppedAgent)
        case .needsYou: ChimePlayer.shared.play(.agentNeedsYou, volume: 0.80, entry: .b)
        case .failed: ChimePlayer.shared.play(.agentFailedOrInterrupted)
        case .steerTapback: ChimePlayer.shared.play(.steerAcknowledged)
        }
    }
}

/// Runs `log show`. Only reached from the user's Report a bug row.
public struct LiveDiagnosticsEnvironment: DiagnosticsEnvironment {
    public init() {}

    public func runLogShow(arguments: [String]) throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: DiagnosticsLogCommand.executable)
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = Pipe()
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(decoding: data, as: UTF8.self)
    }

    public func write(_ contents: String, to url: URL) throws {
        try contents.write(to: url, atomically: true, encoding: .utf8)
    }

    public func createDirectory(_ url: URL) throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }
}

public extension WorkPlatform {
    /// Constructing prompts for nothing. Only the shell calls this.
    static func live(
        sweepRunner: any ProactiveSweepModelRunning, greeting: any MorningGreetingPresenting, appFacts: @escaping () -> ProactiveAppSnapshot,
        idle: any ProactiveIdleTimeProviding, startWelcomeTour: @escaping () -> Void, bundledSkillsFolder: URL? = nil
    ) -> WorkPlatform {
        let erasePanel = LocalErasePanelController()
        let network = RoutineNetworkObserver()
        var platform = WorkPlatform(
            openURL: { NSWorkspace.shared.open($0) },
            revealFile: { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: $0)]) },
            pickFiles: { completion in
                let panel = NSOpenPanel()
                panel.allowsMultipleSelection = true
                panel.canChooseDirectories = false
                panel.canChooseFiles = true
                panel.begin { response in
                    completion(response == .OK ? panel.urls.map(\.path) : [])
                }
            },
            isRegularActivationPolicy: { NSApp.activationPolicy() == .regular },
            setRegularActivationPolicy: { NSApp.setActivationPolicy($0 ? .regular : .accessory) },
            terminate: { NSApp.terminate(nil) },
            presentLocalErase: { erasePanel.present(model: $0) },
            chooseFolder: { await AgentFolderOpenPanel.choose($0) },
            startWelcomeTour: startWelcomeTour,
            permissionProbe: SystemAgentPermissionProbe(),
            diagnostics: LiveDiagnosticsEnvironment(),
            frontmostBrowser: AccessibilityFrontmostBrowser(),
            inkScheduler: InkDispatchTimerScheduler(),
            idle: idle,
            frontmost: AccessibilityFrontmostContextProvider(),
            calendar: EventKitUpcomingCalendarProvider(),
            network: network,
            display: MainDisplayStateProvider(),
            keepAwake: RoutineKeepAwakeAssertion(),
            sweepRunner: sweepRunner,
            greeting: greeting,
            appFacts: appFacts,
            startNetworkObserver: { network.start() },
            chimes: LiveWorkChimes(),
            appVersion: (
                Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0",
                Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0"
            ),
            bundledSkillsFolder: bundledSkillsFolder,
            presentPanels: LiveWorkPanels(),
            remoteImageLoader: URLSessionMarkdownRemoteImageLoader()
        )
        // Fields of `AppStateSnapshot`; all three checks only read. `hasScreenContentPermission` has no reader here.
        platform.diagnosticFacts = {
            [
                "hasAccessibilityPermission": String(AXIsProcessTrusted()),
                "hasScreenRecordingPermission": String(CGPreflightScreenCaptureAccess()),
                "hasMicrophonePermission": String(AVCaptureDevice.authorizationStatus(for: .audio) == .authorized),
                "displayDescriptions": NSScreen.screens.map { "\(Int($0.frame.width))x\(Int($0.frame.height))@\($0.backingScaleFactor)" }.joined(separator: ", "),
            ]
        }
        platform.runAppleScript = SpotifyPlayback.runLive
        platform.openURLReporting = { NSWorkspace.shared.open($0) }
        return platform
    }
}
