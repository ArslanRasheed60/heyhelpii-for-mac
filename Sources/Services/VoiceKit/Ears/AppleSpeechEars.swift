import AVFoundation
import QuartzCore
import Foundation
import Speech

public enum AppleSpeechEarsError: Error, Equatable {
    case noRecognizer
    case notAuthorized
}

/// The system's Speech Recognition permission. Compiled and not run by tests: it would prompt.
@MainActor public final class LiveSpeechAuthorization: SpeechAuthorizing {
    public init() {}

    public var status: SpeechAuthorizationStatus {
        switch SFSpeechRecognizer.authorizationStatus() {
        case .notDetermined: .notDetermined
        case .authorized: .authorized
        default: .refused
        }
    }

    public func request() {
        SFSpeechRecognizer.requestAuthorization { _ in }
    }
}

/// `SFSpeechRecognizer` as the ears. On-device when supported, partial results, dictation hint, punctuation, and the
/// keyterms as contextual strings. Replaces Gemini Live, an accuracy difference recorded as external. Compiled and not
/// run by tests: recognition needs a permission and a model.
@MainActor
public final class AppleSpeechEars: SpeechEars {
    public var onPartial: ((String) -> Void)?

    /// The recognizer of the last heard press, kept 120 s for the next press with the same request.
    public static let warmRecognizer = WarmListenerHolder<SFSpeechRecognizer>()

    public static func systemDidWake() { warmRecognizer.invalidate() }

    private let request: EarsRequest
    private let scheduler: any VoiceScheduler
    private let now: () -> TimeInterval
    private var recognizer: SFSpeechRecognizer?
    private var session = AppleSpeechSession()
    private var audioRequest: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var fallback: (any VoiceCancellable)?
    private var waiter: CheckedContinuation<EarsResult, Never>?
    private var result: EarsResult?

    public init(request: EarsRequest, scheduler: any VoiceScheduler, now: @escaping () -> TimeInterval = { CACurrentMediaTime() }) {
        self.request = request
        self.scheduler = scheduler
        self.now = now
    }

    public func start() throws {
        guard SFSpeechRecognizer.authorizationStatus() == .authorized else { throw AppleSpeechEarsError.notAuthorized }
        let kept = Self.warmRecognizer.take(for: request, now: now()).flatMap { $0.isAvailable ? $0 : nil }
        guard let recognizer = kept ?? Self.pickRecognizer(language: request.language) else {
            throw AppleSpeechEarsError.noRecognizer
        }
        self.recognizer = recognizer
        let audioRequest = SFSpeechAudioBufferRecognitionRequest()
        audioRequest.shouldReportPartialResults = true
        audioRequest.taskHint = .dictation
        audioRequest.addsPunctuation = true
        audioRequest.requiresOnDeviceRecognition = recognizer.supportsOnDeviceRecognition
        audioRequest.contextualStrings = Array(request.keyterms.prefix(100))
        self.audioRequest = audioRequest
        task = recognizer.recognitionTask(with: audioRequest) { [weak self] result, error in
            let text = result?.bestTranscription.formattedString
            let isFinal = result?.isFinal ?? false
            let message = error?.localizedDescription
            let nsError = error.map { $0 as NSError }
            let isNoSpeech = nsError.map { AppleSpeechSession.isNoSpeech(domain: $0.domain, code: $0.code) } ?? false
            Task { @MainActor [weak self] in
                guard let self else { return }
                if let text { self.apply(self.session.result(text: text, isFinal: isFinal)) }
                if isNoSpeech {
                    self.apply(self.session.noSpeech())
                } else if let message {
                    self.apply(self.session.error(message))
                }
            }
        }
    }

    public func append(pcm16 data: Data) {
        guard let audioRequest, let buffer = VoicePCMBuffers.float32Buffer(pcm16: data) else { return }
        audioRequest.append(buffer)
    }

    public func finish() async -> EarsResult {
        audioRequest?.endAudio()
        apply(session.endAudio())
        if let result { return result }
        return await withCheckedContinuation { continuation in
            if let result {
                continuation.resume(returning: result)
            } else {
                waiter = continuation
            }
        }
    }

    public func cancel() {
        fallback?.cancel()
        fallback = nil
        task?.cancel()
        task = nil
        audioRequest = nil
        complete(EarsResult(transcript: ""))
    }

    private func apply(_ effects: [AppleSpeechSession.Effect]) {
        for effect in effects {
            switch effect {
            case .update(let text):
                onPartial?(text)
            case .deliver(let text):
                // A heard press keeps its recognizer ready for the next one.
                if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, let recognizer {
                    Self.warmRecognizer.keep(recognizer, for: request, now: now())
                }
                complete(EarsResult(transcript: text))
            case .fail(let message):
                complete(EarsResult(transcript: "", failed: true, message: message))
            case .armFinalFallback(let seconds):
                fallback = scheduler.after(seconds) { [weak self] in
                    guard let self else { return }
                    self.apply(self.session.finalFallbackFired())
                }
            }
        }
    }

    private func complete(_ value: EarsResult) {
        guard result == nil else { return }
        result = value
        fallback?.cancel()
        fallback = nil
        let waiter = self.waiter
        self.waiter = nil
        waiter?.resume(returning: value)
    }

    private static func pickRecognizer(language: String?) -> SFSpeechRecognizer? {
        let wanted = [language.flatMap(localeIdentifier(forLanguage:)), Locale.current.identifier, "en-US"].compactMap { $0 }
        let recognizers = wanted.compactMap { SFSpeechRecognizer(locale: Locale(identifier: $0)) }
        let candidates = recognizers.map {
            AppleRecognizerCandidate(isAvailable: $0.isAvailable, supportsOnDevice: $0.supportsOnDeviceRecognition)
        }
        return AppleRecognizerCandidate.pick(candidates).map { recognizers[$0] }
    }

    /// The catalog holds language codes such as `zh-Hans`; a recognizer wants one of its own locales.
    private static func localeIdentifier(forLanguage code: String) -> String? {
        let supported = SFSpeechRecognizer.supportedLocales().map(\.identifier)
        let normalized = code.replacingOccurrences(of: "_", with: "-")
        if let exact = supported.first(where: { $0.replacingOccurrences(of: "_", with: "-") == normalized }) { return exact }
        let base = normalized.split(separator: "-").first.map(String.init) ?? normalized
        return supported.first { $0.hasPrefix(base) }
    }
}

/// Re-recognizes a press's audio from a temporary WAV when the live ears failed. The file is deleted afterwards.
public struct AppleSpeechFileFallback: EarsFallback {
    public init() {}

    public func transcribe(wav: Data, language: String?) async throws -> String {
        guard SFSpeechRecognizer.authorizationStatus() == .authorized else { throw AppleSpeechEarsError.notAuthorized }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".wav")
        try wav.write(to: url, options: .atomic)
        defer { try? FileManager.default.removeItem(at: url) }
        let locale = language.map { Locale(identifier: $0) } ?? Locale.current
        guard let recognizer = SFSpeechRecognizer(locale: locale) ?? SFSpeechRecognizer(locale: Locale(identifier: "en-US")),
            recognizer.isAvailable
        else { throw AppleSpeechEarsError.noRecognizer }
        let request = SFSpeechURLRecognitionRequest(url: url)
        request.shouldReportPartialResults = false
        request.taskHint = .dictation
        request.addsPunctuation = true
        request.requiresOnDeviceRecognition = recognizer.supportsOnDeviceRecognition
        return try await withCheckedThrowingContinuation { continuation in
            var resumed = false
            recognizer.recognitionTask(with: request) { result, error in
                guard !resumed else { return }
                if let error {
                    resumed = true
                    let nsError = error as NSError
                    if AppleSpeechSession.isNoSpeech(domain: nsError.domain, code: nsError.code) {
                        continuation.resume(returning: "")
                    } else {
                        continuation.resume(throwing: error)
                    }
                } else if let result, result.isFinal {
                    resumed = true
                    continuation.resume(returning: result.bestTranscription.formattedString)
                }
            }
        }
    }
}
