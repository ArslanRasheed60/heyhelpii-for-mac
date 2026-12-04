import AppKit
import Foundation
import SwiftUI
@testable import SettingsKit

@MainActor
func fittingSize<V: View>(_ view: V, width: CGFloat = 640) -> CGSize {
    _ = NSApplication.shared
    let host = NSHostingView(rootView: view.frame(width: width))
    host.frame = NSRect(x: 0, y: 0, width: width, height: 800)
    host.layoutSubtreeIfNeeded()
    return host.fittingSize
}

@MainActor
final class FakeGeneral: GeneralSettingsServices {
    var isRegularActivationPolicy = true
    var policySets: [Bool] = []
    var sharing: [Bool] = []
    var bugReports = 0
    var canReplayWelcomeTour = true
    var replays = 0
    var launchesAtLogin = false
    var refusesLogin = false
    func setLaunchesAtLogin(_ enabled: Bool) { if !refusesLogin { launchesAtLogin = enabled } }
    func setRegularActivationPolicy(_ regular: Bool) { policySets.append(regular); isRegularActivationPolicy = regular }
    func updateWindowSharing(showInScreenRecordings: Bool) { sharing.append(showInScreenRecordings) }
    func saveBugReport() { bugReports += 1 }
    func startWelcomeTourReplay() { replays += 1 }
}

@MainActor
final class FakeVoice: VoiceSettingsServices {
    var previews: [(String, Double)] = []
    var rates: [Double] = []
    var stops = 0
    var prefetched: [String] = []
    func previewVoice(id: String, speed: Double) { previews.append((id, speed)) }
    func setPreviewRate(_ rate: Double) { rates.append(rate) }
    func stopPreview() { stops += 1 }
    func prefetchPreviews(for voiceIDs: [String]) { prefetched = voiceIDs }
}

@MainActor
final class FakeMicrophone: MicrophoneSettingsServices {
    var devices: [MicrophoneDeviceOption] = []
    var changed: [String] = []
    var update: (@MainActor (MicrophoneTestStatus, Double) -> Void)?
    var stops = 0
    func deviceOptions() -> [MicrophoneDeviceOption] { devices }
    func selectionDidChange(to id: String) { changed.append(id) }
    func startTest(deviceID: String, update: @escaping @MainActor (MicrophoneTestStatus, Double) -> Void) { self.update = update }
    func stopTest() { stops += 1 }
}

@MainActor
final class FakeCursor: CursorSettingsServices {
    var isCursorDocked = false
    var refuseDocking = false
    var colors: [String] = []
    func setCursorDocked(_ docked: Bool) { if !refuseDocking { isCursorDocked = docked } }
    func cursorColorDidChange(hex: String) { colors.append(hex) }
}

@MainActor
final class FakeAgents: AgentsSettingsServices {
    var chosen: String?
    var lastConfiguration: AgentFolderPanelConfiguration?
    var changes: [String?] = []
    var opened: [URL] = []
    func chooseFolder(_ configuration: AgentFolderPanelConfiguration) async -> String? { lastConfiguration = configuration; return chosen }
    func agentFolderDidChange(to path: String?) { changes.append(path) }
    func open(_ url: URL) { opened.append(url) }
}

struct FakeProbe: AgentPermissionProbing {
    var data: [String: AgentPermissionStatus] = [:]
    var automation: [String: AgentPermissionStatus] = [:]
    var slowBundleIDs: Set<String> = []
    func dataStatus(id: String) async -> AgentPermissionStatus { data[id] ?? .notDetermined }
    func automationStatus(bundleID: String) async -> AgentPermissionStatus {
        if slowBundleIDs.contains(bundleID) { try? await Task.sleep(nanoseconds: 2_000_000_000); return .granted }
        return automation[bundleID] ?? .notDetermined
    }
}

@MainActor
final class FakeAccount: AccountSettingsServices {
    var isProviderReady = true
    var displayName = "arslan"
    var removed = 0
    func usageLines() -> [AccountUsageLine] { [AccountUsageLine(label: "Chats", value: "3")] }
    func openProviderSetup() {}
    func removeAPIKey() { removed += 1; isProviderReady = false }
    func presentLocalErase() {}
    func quit() {}
}

final class FakeEraseFileSystem: LocalEraseFileSystem, @unchecked Sendable {
    var present: Set<URL>
    var trashFails: Set<URL> = []
    var removeFails: Set<URL> = []
    var log: [String] = []

    init(present: Set<URL>) {
        self.present = present
    }

    func exists(_ url: URL) -> Bool { present.contains(url) }
    func trash(_ url: URL) throws {
        if trashFails.contains(url) { throw CocoaError(.fileWriteNoPermission) }
        log.append("trash \(url.lastPathComponent)")
        present.remove(url)
    }
    func remove(_ url: URL) throws {
        if removeFails.contains(url) { throw CocoaError(.fileWriteNoPermission) }
        log.append("remove \(url.lastPathComponent)")
        present.remove(url)
    }
}

@MainActor
final class FakeEraser: LocalErasing {
    var calls = 0
    var error: Error?
    func eraseEverything() async throws {
        calls += 1
        if let error { throw error }
    }
}

let sampleLanguages = [
    SettingsLanguage(code: "fr", name: "French", subtitle: "Français"),
    SettingsLanguage(code: "en", name: "English", subtitle: "English"),
    SettingsLanguage(code: "de", name: "german", subtitle: "Deutsch"),
    SettingsLanguage(code: "es", name: "Spanish", subtitle: "Español"),
    SettingsLanguage(code: "it", name: "Italian", subtitle: "Italiano"),
    SettingsLanguage(code: "ja", name: "Japanese", subtitle: "日本語"),
]

let sampleVoiceSections = [
    VoiceTileSection(title: "VOICES", caption: "System", voices: [
        VoiceTileOption(id: "a", displayName: "Ava", subtitle: "Warm", iconSystemName: "leaf.fill", iconRed: 0.4, iconGreen: 0.7, iconBlue: 0.5),
        VoiceTileOption(id: "b", displayName: "Bo", subtitle: "Calm", iconSystemName: "moon.fill", iconRed: 0.5, iconGreen: 0.5, iconBlue: 0.9),
    ]),
]
