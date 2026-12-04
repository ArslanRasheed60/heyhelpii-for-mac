import AVFoundation
import DictationKit
import Foundation
import Speech

public enum AppleSpeechDictationError: LocalizedError {
    case recognizerUnavailable(languageCode: String)

    public var errorDescription: String? {
        switch self {
        case .recognizerUnavailable: "Speech recognition is unavailable for this language right now."
        }
    }
}

/// Recognizer setup shared by both paths.
enum AppleSpeechSetup {
    static func recognizer(forLanguageCode code: String) -> SFSpeechRecognizer? {
        let supported = SFSpeechRecognizer.supportedLocales().map(\.identifier)
        let preferred = Locale.preferredLanguages + [Locale.current.identifier]
        guard let identifier = DictationRecognizerLocales.identifier(forCode: code, supported: supported, preferred: preferred),
              let recognizer = SFSpeechRecognizer(locale: Locale(identifier: identifier)),
              recognizer.isAvailable else { return nil }
        return recognizer
    }

    static func configure(_ request: SFSpeechRecognitionRequest, recognizer: SFSpeechRecognizer, knownTerms: [String], partialResults: Bool) {
        request.shouldReportPartialResults = partialResults
        request.taskHint = .dictation
        request.addsPunctuation = true
        if recognizer.supportsOnDeviceRecognition {
            request.requiresOnDeviceRecognition = true
        }
        request.contextualStrings = knownTerms
    }

    /// "No speech detected" is an empty result, not a failure.
    static func isNoSpeech(_ error: any Error) -> Bool {
        let error = error as NSError
        return error.domain == "kAFAssistantErrorDomain" && [203, 1110].contains(error.code)
    }

    /// True for every catalog code this Mac can recognize, so the settings page can mark the rest.
    static func hasRecognizer(forLanguageCode code: String) -> Bool {
        DictationRecognizerLocales.identifier(
            forCode: code,
            supported: SFSpeechRecognizer.supportedLocales().map(\.identifier),
            preferred: Locale.preferredLanguages
        ) != nil
    }
}

/// Streaming dictation with Apple's on-device speech recognition.
public final class AppleSpeechDictationTranscriber: DictationStreamingTranscriber {
    /// How long to wait for a final result after the audio ends, then the latest text goes out.
    public static let finalResultWait: TimeInterval = 1.8

    public let providerName = "apple_speech"
    public private(set) var partialTranscript = ""

    private let languageCode: String
    private let knownTerms: [String]
    private var recognizer: SFSpeechRecognizer?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var converter: PCMConverter?
    private var events: DictationTranscriberEvents?
    private var usedWarmConnection = false
    private var isFinishing = false
    private var hasDelivered = false
    private var audioBytes = 0
    private var generation = 0

    public init(languageCode: String, knownTerms: [String]) {
        self.languageCode = languageCode
        self.knownTerms = knownTerms
    }

    public func prewarm() {
        recognizer = AppleSpeechSetup.recognizer(forLanguageCode: languageCode)
    }

    public func start(events: DictationTranscriberEvents) {
        usedWarmConnection = false
        self.events = events
        if !begin() {
            events.onError(AppleSpeechDictationError.recognizerUnavailable(languageCode: languageCode))
        }
    }

    public func attach(events: DictationTranscriberEvents) -> Bool {
        usedWarmConnection = true
        self.events = events
        return begin()
    }

    public func append(_ frame: DictationAudioFrame) {
        guard !frame.pcm16.isEmpty, !isFinishing, let request else { return }
        audioBytes += frame.pcm16.count
        if converter == nil {
            converter = PCMConverter(target: request.nativeAudioFormat)
        }
        if let buffer = converter?.buffer(from: frame.pcm16) {
            request.append(buffer)
        }
    }

    public func finish() {
        guard let request, !isFinishing else { return }
        isFinishing = true
        request.endAudio()
        let current = generation
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.finalResultWait) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.generation == current else { return }
                self.deliver()
            }
        }
    }

    public func shutdown() {
        generation += 1
        task?.cancel()
        task = nil
        request?.endAudio()
        request = nil
        recognizer = nil
        events = nil
    }

    private func begin() -> Bool {
        guard let recognizer = recognizer ?? AppleSpeechSetup.recognizer(forLanguageCode: languageCode) else { return false }
        self.recognizer = recognizer
        let request = SFSpeechAudioBufferRecognitionRequest()
        AppleSpeechSetup.configure(request, recognizer: recognizer, knownTerms: knownTerms, partialResults: true)
        self.request = request
        generation += 1
        let current = generation
        task = recognizer.recognitionTask(with: request) { [weak self] result, error in
            let text = result?.bestTranscription.formattedString
            let isFinal = result?.isFinal ?? false
            let failure = SendableError(error)
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, self.generation == current else { return }
                    self.handle(text: text, isFinal: isFinal, error: failure.error)
                }
            }
        }
        return true
    }

    private func handle(text: String?, isFinal: Bool, error: (any Error)?) {
        if let text { partialTranscript = text }
        if isFinal {
            deliver()
            return
        }
        guard let error else { return }
        if isFinishing, !partialTranscript.isEmpty || AppleSpeechSetup.isNoSpeech(error) {
            deliver()
        } else if !hasDelivered {
            events?.onError(error)
        }
    }

    private func deliver() {
        guard !hasDelivered else { return }
        hasDelivered = true
        let seconds = Double(audioBytes) / 2 / Double(DictationAudioFrame.sampleRate)
        events?.onResult(DictationStreamedTranscript(transcript: partialTranscript, audioSeconds: seconds, usedWarmConnection: usedWarmConnection))
    }
}

public final class AppleSpeechDictationTranscriberFactory: DictationTranscriberFactory {
    public nonisolated init() {}

    public func makeTranscriber(languageCode: String, knownTerms: [String]) -> any DictationStreamingTranscriber {
        AppleSpeechDictationTranscriber(languageCode: languageCode, knownTerms: knownTerms)
    }
}

/// Reruns over the session's WAV after a stream failure, used when streaming fails.
/// The temporary file holds the user's speech, so it is removed as soon as recognition ends.
public final class AppleSpeechBatchRecognizer: DictationBatchRecognizing {
    public nonisolated init() {}

    @discardableResult
    public func transcribe(_ request: DictationBatchRequest, completion: @escaping @MainActor (Result<String, any Error>) -> Void) -> (any DictationWorkItem)? {
        let code = request.languageCode ?? DictationLanguageCatalog.autoCode
        guard let recognizer = AppleSpeechSetup.recognizer(forLanguageCode: code) else {
            completion(.failure(AppleSpeechDictationError.recognizerUnavailable(languageCode: code)))
            return nil
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("dictation-\(UUID().uuidString).wav")
        do {
            try request.wav.write(to: url, options: [.atomic])
        } catch {
            completion(.failure(error))
            return nil
        }
        let speechRequest = SFSpeechURLRecognitionRequest(url: url)
        AppleSpeechSetup.configure(speechRequest, recognizer: recognizer, knownTerms: request.context.knownTerms, partialResults: false)

        let run = BatchRun(url: url, completion: completion)
        run.task = recognizer.recognitionTask(with: speechRequest) { result, error in
            let text = result?.bestTranscription.formattedString
            let isFinal = result?.isFinal ?? false
            let failure = SendableError(error)
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    run.handle(text: text, isFinal: isFinal, error: failure.error)
                }
            }
        }
        return run
    }

    @MainActor
    private final class BatchRun: DictationWorkItem, @unchecked Sendable {
        var task: SFSpeechRecognitionTask?
        private let url: URL
        private let completion: @MainActor (Result<String, any Error>) -> Void
        private var isDone = false

        init(url: URL, completion: @escaping @MainActor (Result<String, any Error>) -> Void) {
            self.url = url
            self.completion = completion
        }

        func handle(text: String?, isFinal: Bool, error: (any Error)?) {
            guard !isDone else { return }
            if isFinal {
                finish(.success(text ?? ""))
            } else if let error {
                finish(AppleSpeechSetup.isNoSpeech(error) ? .success("") : .failure(error))
            }
        }

        private func finish(_ result: Result<String, any Error>) {
            isDone = true
            try? FileManager.default.removeItem(at: url)
            completion(result)
        }

        nonisolated func cancel() {
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard !self.isDone else { return }
                    self.isDone = true
                    self.task?.cancel()
                    try? FileManager.default.removeItem(at: self.url)
                }
            }
        }
    }
}

private struct SendableError: @unchecked Sendable {
    let error: (any Error)?

    init(_ error: (any Error)?) {
        self.error = error
    }
}

/// Mono 16 kHz Int16 frames to the recognizer's native format.
private final class PCMConverter {
    private let source: AVAudioFormat?
    private let target: AVAudioFormat
    private let converter: AVAudioConverter?

    init(target: AVAudioFormat) {
        self.target = target
        source = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: Double(DictationAudioFrame.sampleRate), channels: 1, interleaved: true)
        converter = source.flatMap { $0 == target ? nil : AVAudioConverter(from: $0, to: target) }
    }

    func buffer(from pcm16: Data) -> AVAudioPCMBuffer? {
        guard let source else { return nil }
        let frames = AVAudioFrameCount(pcm16.count / MemoryLayout<Int16>.size)
        guard frames > 0, let input = AVAudioPCMBuffer(pcmFormat: source, frameCapacity: frames), let samples = input.int16ChannelData else { return nil }
        input.frameLength = frames
        pcm16.withUnsafeBytes { bytes in
            if let base = bytes.baseAddress {
                samples[0].update(from: base.assumingMemoryBound(to: Int16.self), count: Int(frames))
            }
        }
        guard let converter else { return input }

        let ratio = target.sampleRate / source.sampleRate
        let capacity = AVAudioFrameCount((Double(frames) * ratio).rounded(.up)) + 16
        guard let output = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity) else { return nil }
        var consumed = false
        var error: NSError?
        let status = converter.convert(to: output, error: &error) { _, inputStatus in
            if consumed {
                inputStatus.pointee = .noDataNow
                return nil
            }
            consumed = true
            inputStatus.pointee = .haveData
            return input
        }
        return status == .error || error != nil ? nil : output
    }
}
