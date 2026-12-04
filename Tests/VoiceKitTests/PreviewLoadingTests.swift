import Foundation
import Testing

@testable import VoiceKit

@MainActor
private final class HeldRenderer: VoicePreviewRendering {
    var waiting: CheckedContinuation<Void, Never>?

    func renderPreview(text: String, voiceID: String) async throws -> Data {
        await withCheckedContinuation { waiting = $0 }
        return Data("RIFF....WAVE".utf8)
    }
}

@MainActor @Suite struct PreviewLoadingTests {
    @Test func theVoiceIsListedWhileItsSampleIsMade() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("previews-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let renderer = HeldRenderer()
        let store = VoicePreviewStore(folder: folder, renderer: renderer)
        var seen: [Set<String>] = []
        store.onLoadingKeysChanged = { [weak store] _ in seen.append(store?.loadingVoiceIDs ?? []) }
        let making = Task { try await store.preview(voiceID: "gemini:Kore", language: "en", text: "Hi") }
        for _ in 0..<10 { await Task.yield() }
        #expect(store.loadingVoiceIDs == ["gemini:Kore"])
        renderer.waiting?.resume()
        _ = try await making.value
        #expect(store.loadingVoiceIDs.isEmpty)
        #expect(seen == [["gemini:Kore"], []])
    }
}
