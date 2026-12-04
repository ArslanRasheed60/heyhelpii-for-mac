import Foundation
import Testing
import VoiceKit

@testable import CompanionApp

/// Makes a sample for most voices and fails for the ones it is told to, as a provider does when its key is wrong. A
/// held voice waits until the test lets it go, so a newer request can overtake it.
@MainActor private final class PickyPreviewRenderer: VoicePreviewRendering {
    var failing: Set<String> = []
    var held: Set<String> = []
    private var waiting: [CheckedContinuation<Void, Never>] = []
    var isWaiting: Bool { !waiting.isEmpty }

    func release() {
        let all = waiting
        waiting = []
        all.forEach { $0.resume() }
    }

    func renderPreview(text: String, voiceID: String) async throws -> Data {
        if held.contains(voiceID) { await withCheckedContinuation { waiting.append($0) } }
        if failing.contains(voiceID) { throw VoicePreviewError.notMade }
        return Data("RIFF....".utf8)
    }
}

/// The voice page is told when a sample could not be made. Nothing here plays sound or asks a provider.
@MainActor @Suite struct VoicePreviewFailureTests {
    @MainActor private final class Rig {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("preview-failure-\(UUID().uuidString)", isDirectory: true)
        let renderer = PickyPreviewRenderer()
        let player = FakePreviewPlayer()
        let voice: CompanionVoiceSettings
        var failed: [String] = []

        init() {
            voice = CompanionVoiceSettings(store: VoicePreviewStore(folder: folder, renderer: renderer), player: player)
            voice.observePreviewFailure { [weak self] in self?.failed.append($0) }
        }

        func cleanUp() { try? FileManager.default.removeItem(at: folder) }
    }

    @Test func aSampleThatCannotBeMadeIsReportedForItsVoice() async {
        let rig = Rig()
        defer { rig.cleanUp() }
        rig.renderer.failing = ["wrong-key-voice"]
        rig.voice.previewVoice(id: "wrong-key-voice", speed: 1)
        #expect(await waitUntil { rig.failed == ["wrong-key-voice"] })
        #expect(rig.player.played.isEmpty)

        // A sample that is made plays and reports nothing.
        rig.voice.previewVoice(id: "fine-voice", speed: 1)
        #expect(await waitUntil { rig.player.played.count == 1 })
        #expect(rig.failed == ["wrong-key-voice"])
    }

    /// Only the sample still wanted reports: one overtaken by a newer request, or stopped, fails without a word.
    @Test func aSampleThatWasOvertakenOrStoppedReportsNothing() async {
        let rig = Rig()
        defer { rig.cleanUp() }
        rig.renderer.failing = ["slow-voice"]
        rig.renderer.held = ["slow-voice"]
        rig.voice.previewVoice(id: "slow-voice", speed: 1)
        #expect(await waitUntil { rig.renderer.isWaiting })
        rig.voice.previewVoice(id: "fine-voice", speed: 1)
        #expect(await waitUntil { rig.player.played.count == 1 })
        rig.renderer.release()
        try? await Task.sleep(nanoseconds: 50_000_000)
        #expect(rig.failed.isEmpty)

        rig.voice.previewVoice(id: "slow-voice", speed: 1)
        #expect(await waitUntil { rig.renderer.isWaiting })
        rig.voice.stopPreview()
        rig.renderer.release()
        try? await Task.sleep(nanoseconds: 50_000_000)
        #expect(rig.failed.isEmpty)
    }
}
