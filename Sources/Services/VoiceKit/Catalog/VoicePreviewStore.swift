import AVFoundation
import Foundation

public enum VoicePreviewError: Error, Equatable {
    case notMade
}

/// Renders a preview to a WAV file's bytes.
@MainActor
public protocol VoicePreviewRendering: AnyObject {
    func renderPreview(text: String, voiceID: String) async throws -> Data
}

/// `VoicePreviewStore` with no Worker: previews are written once with the system voice and cached as WAV. A result that
/// does not start with `RIFF` counts as not made.
@MainActor
public final class VoicePreviewStore {
    private let folder: URL
    private let renderer: any VoicePreviewRendering
    private var prefetchTask: Task<Void, Never>?

    /// Published for spinners.
    public private(set) var loadingKeys = Set<String>()
    public var onLoadingKeysChanged: ((Set<String>) -> Void)?
    /// The voices whose sample is being made, for the tiles' spinner.
    public private(set) var loadingVoiceIDs = Set<String>()

    public init(folder: URL, renderer: any VoicePreviewRendering) {
        self.folder = folder
        self.renderer = renderer
    }

    /// `<voice lowercased>-<language>`, with anything outside `A-Za-z0-9_-` as `_`.
    public static func cacheKey(voiceID: String, language: String) -> String {
        let raw = "\(voiceID.lowercased())-\(language)"
        let allowed = Set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-")
        return String(raw.map { allowed.contains($0) ? $0 : "_" })
    }

    public func cachedURL(voiceID: String, language: String) -> URL {
        folder.appendingPathComponent(Self.cacheKey(voiceID: voiceID, language: language)).appendingPathExtension("wav")
    }

    /// The cached file, or a new one.
    public func preview(voiceID: String, language: String, text: String) async throws -> URL {
        let url = cachedURL(voiceID: voiceID, language: language)
        if FileManager.default.fileExists(atPath: url.path) { return url }
        let key = Self.cacheKey(voiceID: voiceID, language: language)
        loadingKeys.insert(key)
        loadingVoiceIDs.insert(voiceID)
        onLoadingKeysChanged?(loadingKeys)
        defer {
            loadingKeys.remove(key)
            loadingVoiceIDs.remove(voiceID)
            onLoadingKeysChanged?(loadingKeys)
        }
        let data = try await renderer.renderPreview(text: text, voiceID: voiceID)
        guard data.starts(with: Array("RIFF".utf8)) else { throw VoicePreviewError.notMade }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
        return url
    }

    /// Cancels the previous prefetch and makes the missing ones.
    public func prefetch(_ items: [(voiceID: String, language: String, text: String)]) {
        prefetchTask?.cancel()
        prefetchTask = Task { [weak self] in
            for item in items {
                guard !Task.isCancelled, let self else { return }
                _ = try? await self.preview(voiceID: item.voiceID, language: item.language, text: item.text)
            }
        }
    }

    public func waitForPrefetch() async {
        await prefetchTask?.value
    }
}

/// `AVSpeechSynthesizer.write` into a WAV in memory. Compiled and not run by tests: voices vary per machine.
@MainActor
public final class SystemVoicePreviewRenderer: VoicePreviewRendering {
    private let synthesizer = WritingLineSynthesizer()

    public init() {}

    public func renderPreview(text: String, voiceID: String) async throws -> Data {
        try await withCheckedThrowingContinuation { continuation in
            var pcm = Data()
            synthesizer.synthesize(LineSynthesisRequest(text: text, voiceIdentifier: voiceID)) { event in
                switch event {
                case .audio(let data):
                    pcm.append(data)
                case .finished:
                    continuation.resume(returning: VoiceWAV.file(pcm16: pcm))
                case .failed:
                    continuation.resume(throwing: VoicePreviewError.notMade)
                case .word, .externalPlaybackBegan, .finishedExternally:
                    break
                }
            }
        }
    }
}
