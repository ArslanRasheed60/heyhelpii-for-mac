import Foundation

/// What one press asks of the transcriber. The warm-reuse test compares all three.
public struct EarsRequest: Sendable, Equatable {
    public var language: String?
    public var keyterms: [String]
    public var usage: String?
    /// The languages they speak (Settings › Voice).
    public var languages: [String]

    public init(language: String? = nil, keyterms: [String] = [], usage: String? = nil, languages: [String] = []) {
        self.language = language
        self.keyterms = keyterms
        self.usage = usage
        self.languages = languages
    }
}

public struct EarsResult: Sendable, Equatable {
    public var transcript: String
    public var failed: Bool
    public var message: String?

    public init(transcript: String, failed: Bool = false, message: String? = nil) {
        self.transcript = transcript
        self.failed = failed
        self.message = message
    }
}

/// One press's transcriber. `AppleSpeechEars` is the real one.
@MainActor
public protocol SpeechEars: AnyObject {
    var onPartial: ((String) -> Void)? { get set }
    func start() throws
    func append(pcm16 data: Data)
    /// Ends the audio and waits for the final text, however it arrives.
    func finish() async -> EarsResult
    func cancel()
}

/// Speech Recognition permission for the ears. It is asked at the first press, and with the microphone in the
/// permission flow.
public enum SpeechAuthorizationStatus: Sendable, Equatable {
    case notDetermined
    case authorized
    case refused
}

@MainActor public protocol SpeechAuthorizing: AnyObject {
    var status: SpeechAuthorizationStatus { get }
    func request()
}

/// For a machine whose ears need no permission. `live` replaces it.
@MainActor public final class NoSpeechAuthorizationNeeded: SpeechAuthorizing {
    public init() {}
    public var status: SpeechAuthorizationStatus { .authorized }
    public func request() {}
}

public protocol EarsFallback: Sendable {
    func transcribe(wav: Data, language: String?) async throws -> String
}

/// There is no socket here; this keeps the same decision for whatever the app considers worth keeping ready.
public struct WarmEarsState: Sendable, Equatable {
    public static let warmSeconds = 120.0

    public private(set) var request: EarsRequest?
    public private(set) var expiresAt: TimeInterval?

    public init() {}

    public mutating func rewarm(for request: EarsRequest, now: TimeInterval) {
        self.request = request
        expiresAt = now + Self.warmSeconds
    }

    public func canReuse(for request: EarsRequest, now: TimeInterval) -> Bool {
        guard let expiresAt, now < expiresAt else { return false }
        return self.request == request
    }

    /// The Mac woke.
    public mutating func invalidate() {
        request = nil
        expiresAt = nil
    }
}

/// One listener kept ready under `WarmEarsState`'s rule: kept after a heard press, handed back for the next press with
/// the same request within 120 s, dropped on wake. Deepgram's socket is never kept.
@MainActor
public final class WarmListenerHolder<Listener: AnyObject> {
    private var state = WarmEarsState()
    private var listener: Listener?

    public init() {}

    public func take(for request: EarsRequest, now: TimeInterval) -> Listener? {
        state.canReuse(for: request, now: now) ? listener : nil
    }

    public func keep(_ listener: Listener, for request: EarsRequest, now: TimeInterval) {
        self.listener = listener
        state.rewarm(for: request, now: now)
    }

    public func invalidate() {
        state.invalidate()
        listener = nil
    }
}

/// The Apple provider's delivery rules, with no framework in the way.
public struct AppleSpeechSession: Sendable, Equatable {
    public static let finalFallbackSeconds = 1.8

    public enum Effect: Sendable, Equatable {
        case update(String)
        case deliver(String)
        case fail(String)
        case armFinalFallback(TimeInterval)
    }

    public private(set) var latestText = ""
    public private(set) var hasEnded = false
    public private(set) var hasDelivered = false

    public init() {}

    public mutating func result(text: String, isFinal: Bool) -> [Effect] {
        guard !hasDelivered else { return [] }
        latestText = text
        guard isFinal else { return [.update(text)] }
        hasDelivered = true
        return [.update(text), .deliver(text)]
    }

    public mutating func endAudio() -> [Effect] {
        guard !hasEnded else { return [] }
        hasEnded = true
        return hasDelivered ? [] : [.armFinalFallback(Self.finalFallbackSeconds)]
    }

    public mutating func finalFallbackFired() -> [Effect] {
        guard !hasDelivered else { return [] }
        hasDelivered = true
        return [.deliver(latestText)]
    }

    /// The recognizer heard no speech. That is an empty result, not a broken transcriber: the silence check runs and
    /// the person hears "I didn't catch that".. Same codes as DictationKit's `AppleSpeechSetup.isNoSpeech`.
    public mutating func noSpeech() -> [Effect] {
        guard !hasDelivered else { return [] }
        hasDelivered = true
        return [.deliver(latestText)]
    }

    public static func isNoSpeech(domain: String, code: Int) -> Bool {
        domain == "kAFAssistantErrorDomain" && [203, 1110].contains(code)
    }

    /// After the end with text present, the text stands. Otherwise it is an error.
    public mutating func error(_ message: String) -> [Effect] {
        guard !hasDelivered else { return [] }
        hasDelivered = true
        if hasEnded && !latestText.isEmpty { return [.deliver(latestText)] }
        return [.fail(message)]
    }
}

/// The selected language or current locale, then `en-US`; must be available; prefers on-device.
public struct AppleRecognizerCandidate: Sendable, Equatable {
    public var isAvailable: Bool
    public var supportsOnDevice: Bool

    public init(isAvailable: Bool, supportsOnDevice: Bool) {
        self.isAvailable = isAvailable
        self.supportsOnDevice = supportsOnDevice
    }

    /// The index to use, or `nil` meaning "speech recognition isn't available on this mac."
    public static func pick(_ candidates: [AppleRecognizerCandidate]) -> Int? {
        candidates.firstIndex { $0.isAvailable && $0.supportsOnDevice }
            ?? candidates.firstIndex { $0.isAvailable }
    }
}

/// Kept only for its package tests.
public enum EarsLanguagePick {
    /// None selected means the current locale.
    public static func language(selectedCodes: [String], currentLanguageCode: String?) -> String? {
        guard let first = selectedCodes.first else { return nil }
        if let currentLanguageCode, selectedCodes.contains(where: { $0.hasPrefix(currentLanguageCode) }) {
            return selectedCodes.first { $0.hasPrefix(currentLanguageCode) }
        }
        return first
    }
}

/// A canonical 44-byte WAV header around mono 16-bit PCM.
public enum VoiceWAV {
    public static func file(pcm16 data: Data, sampleRate: Int = Int(VoiceAudioMath.sampleRate)) -> Data {
        var file = Data(capacity: 44 + data.count)
        func ascii(_ text: String) { file.append(contentsOf: Array(text.utf8)) }
        func u32(_ value: UInt32) { withUnsafeBytes(of: value.littleEndian) { file.append(contentsOf: $0) } }
        func u16(_ value: UInt16) { withUnsafeBytes(of: value.littleEndian) { file.append(contentsOf: $0) } }
        ascii("RIFF")
        u32(UInt32(36 + data.count))
        ascii("WAVE")
        ascii("fmt ")
        u32(16)
        u16(1)
        u16(1)
        u32(UInt32(sampleRate))
        u32(UInt32(sampleRate * 2))
        u16(2)
        u16(16)
        ascii("data")
        u32(UInt32(data.count))
        file.append(data)
        return file
    }
}
