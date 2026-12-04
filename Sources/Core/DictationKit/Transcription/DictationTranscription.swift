import Foundation

/// A chunk of microphone audio: mono 16-bit PCM at 16 kHz, the batch client's format. Both local paths share this one
/// format.
public struct DictationAudioFrame: Sendable, Equatable {
    public static let sampleRate = 16_000

    public var pcm16: Data

    public init(pcm16: Data) {
        self.pcm16 = pcm16
    }
}

@MainActor
public protocol DictationMicrophone: AnyObject {
    /// Callbacks arrive on the main actor. `onRunning` fires once capture is live and releases the start cue.
    func start(
        onFrame: @escaping @MainActor (DictationAudioFrame) -> Void,
        onRunning: @escaping @MainActor () -> Void,
        onFailure: @escaping @MainActor (any Error) -> Void
    )
    func stop()
}

/// `DictationStreamedTranscript`, without the hosted usage receipt.
public struct DictationStreamedTranscript: Sendable, Equatable {
    public var transcript: String
    public var audioSeconds: Double
    public var usedWarmConnection: Bool

    public init(transcript: String, audioSeconds: Double, usedWarmConnection: Bool) {
        self.transcript = transcript
        self.audioSeconds = audioSeconds
        self.usedWarmConnection = usedWarmConnection
    }
}

public struct DictationTranscriberEvents {
    public var onResult: @MainActor (DictationStreamedTranscript) -> Void
    public var onError: @MainActor (any Error) -> Void

    public init(onResult: @escaping @MainActor (DictationStreamedTranscript) -> Void, onError: @escaping @MainActor (any Error) -> Void) {
        self.onResult = onResult
        self.onError = onError
    }
}

/// The live recognition path. Same order as `DictationGeminiTranscriber`, on whatever recognizer the app supplies.
@MainActor
public protocol DictationStreamingTranscriber: AnyObject {
    var providerName: String { get }
    /// What has been recognized so far, kept for salvage.
    var partialTranscript: String { get }
    /// Starts fresh: results report `usedWarmConnection` false.
    func start(events: DictationTranscriberEvents)
    /// Adopts a prewarmed instance: results report `usedWarmConnection` true. False means the attach failed.
    func attach(events: DictationTranscriberEvents) -> Bool
    /// Empty buffers are skipped.
    func append(_ frame: DictationAudioFrame)
    func finish()
    func shutdown()
    func prewarm()
}

@MainActor
public protocol DictationTranscriberFactory: AnyObject {
    func makeTranscriber(languageCode: String, knownTerms: [String]) -> any DictationStreamingTranscriber
}

/// What the recognizers and the optional cleanup step know about the target.
public struct DictationClientContext: Sendable, Equatable {
    public static let knownTermsLimit = 50

    public var appName: String
    public var beforeText: String
    public var selectedText: String
    public var afterText: String
    public var singleLine: Bool
    public var siteHost: String?
    public var knownTerms: [String]

    public init(appName: String, beforeText: String = "", selectedText: String = "", afterText: String = "", singleLine: Bool = false, siteHost: String? = nil, knownTerms: [String] = []) {
        self.appName = appName
        self.beforeText = beforeText
        self.selectedText = selectedText
        self.afterText = afterText
        self.singleLine = singleLine
        self.siteHost = siteHost
        self.knownTerms = Array(knownTerms.prefix(Self.knownTermsLimit))
    }
}

/// A rerun over the session's retained audio, used when streaming fails.
public struct DictationBatchRequest: Sendable, Equatable {
    public var wav: Data
    public var audioSeconds: Double
    public var languageCode: String?
    public var context: DictationClientContext

    public init(wav: Data, audioSeconds: Double, languageCode: String?, context: DictationClientContext) {
        self.wav = wav
        self.audioSeconds = audioSeconds
        self.languageCode = languageCode
        self.context = context
    }
}

@MainActor
public protocol DictationBatchRecognizing: AnyObject {
    @discardableResult
    func transcribe(_ request: DictationBatchRequest, completion: @escaping @MainActor (Result<String, any Error>) -> Void) -> (any DictationWorkItem)?
}

/// The shape of the hosted cleanup request.
public struct DictationCleanupRequest: Sendable, Equatable {
    public var transcript: String
    public var audioSeconds: Double
    public var context: DictationClientContext
    public var isFastCleanup: Bool
    public var sttMilliseconds: Int
    public var sttProvider: String

    public init(transcript: String, audioSeconds: Double, context: DictationClientContext, isFastCleanup: Bool = true, sttMilliseconds: Int, sttProvider: String) {
        self.transcript = transcript
        self.audioSeconds = audioSeconds
        self.context = context
        self.isFastCleanup = isFastCleanup
        self.sttMilliseconds = max(0, sttMilliseconds)
        self.sttProvider = sttProvider
    }
}

@MainActor
public protocol DictationTranscriptCleaning: AnyObject {
    func clean(_ request: DictationCleanupRequest, completion: @escaping @MainActor (Result<String, any Error>) -> Void)
}

public struct DictationSessionAudio: Sendable, Equatable {
    public static let byteCap = 0xAFC800  // 360 s, exact
    public static let minimumSeconds = 0.25

    public private(set) var pcm16 = Data()

    public init() {}

    /// The cap only stops further chunks, so the last accepted chunk may pass it.
    public mutating func append(_ frame: DictationAudioFrame) {
        if pcm16.count < Self.byteCap {
            pcm16.append(frame.pcm16)
        }
    }

    public var seconds: Double {
        Double(pcm16.count) / 2 / Double(DictationAudioFrame.sampleRate)
    }

    public var isLongEnoughToTranscribe: Bool {
        seconds >= Self.minimumSeconds
    }

    /// Mono 16-bit RIFF WAV.
    public var wav: Data {
        var data = Data(capacity: pcm16.count + 44)
        func append<T: FixedWidthInteger>(_ value: T) {
            withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
        }
        let rate = UInt32(DictationAudioFrame.sampleRate)
        data.append(contentsOf: Array("RIFF".utf8))
        append(UInt32(pcm16.count + 36))
        data.append(contentsOf: Array("WAVEfmt ".utf8))
        append(UInt32(16))
        append(UInt16(1))
        append(UInt16(1))
        append(rate)
        append(rate * 2)
        append(UInt16(2))
        append(UInt16(16))
        data.append(contentsOf: Array("data".utf8))
        append(UInt32(pcm16.count))
        data.append(pcm16)
        return data
    }
}

/// Holds the audio and runs the fallback recognizer. The local stand-in for `DictationTranscriptionClient`.
@MainActor
public final class DictationBatchClient {
    private let recognizer: any DictationBatchRecognizing
    private let languageCode: String
    private let context: DictationClientContext
    private var audio = DictationSessionAudio()
    private var inFlight: (any DictationWorkItem)?
    private var isCancelled = false

    public init(recognizer: any DictationBatchRecognizing, languageCode: String, context: DictationClientContext) {
        self.recognizer = recognizer
        self.languageCode = languageCode
        self.context = context
    }

    public var knownTerms: [String] { context.knownTerms }
    public var audioSeconds: Double { audio.seconds }

    public func append(_ frame: DictationAudioFrame) {
        audio.append(frame)
    }

    /// Under 0.25 s the final text is empty and no recognizer runs.
    public func finish(completion: @escaping @MainActor (Result<String, any Error>) -> Void) {
        guard !isCancelled else { return }
        guard audio.isLongEnoughToTranscribe else {
            completion(.success(""))
            return
        }
        let request = DictationBatchRequest(
            wav: audio.wav,
            audioSeconds: audio.seconds,
            languageCode: languageCode.isEmpty || languageCode == DictationLanguageCatalog.autoCode ? nil : languageCode,
            context: context
        )
        inFlight = recognizer.transcribe(request) { [weak self] result in
            guard let self, !self.isCancelled else { return }
            completion(result)
        }
    }

    public func cancel() {
        isCancelled = true
        inFlight?.cancel()
        inFlight = nil
    }
}
