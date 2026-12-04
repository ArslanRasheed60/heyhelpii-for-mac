import AVFoundation
import Foundation

public struct LineSynthesisRequest: Sendable, Equatable {
    public var text: String
    public var voiceIdentifier: String?
    /// Only the `speak` fallback uses this: `write` output is stretched locally by the player.
    public var speedMultiplier: Double
    /// The languages the person picked (Settings › Voice), sent with each line when there are any.
    public var languages: [String]

    /// The speed the service itself generates the line at: the chosen speed for an OpenAI voice, else 1.
    public var serviceSpeed: Double

    public init(text: String, voiceIdentifier: String? = nil, speedMultiplier: Double = 1, languages: [String] = [], serviceSpeed: Double = 1) {
        self.text = text
        self.voiceIdentifier = voiceIdentifier
        self.speedMultiplier = speedMultiplier
        self.languages = languages
        self.serviceSpeed = serviceSpeed
    }
}

public enum LineSynthesisEvent: Sendable, Equatable {
    /// PCM16 mono 24 kHz, faster than real time.
    case audio(Data)
    /// A word is coming up, for captions and transcript progress: UTF-16 range in the line.
    case word(location: Int, length: Int)
    case finished
    case failed(String)
    /// The `speak` fallback: the system started talking by itself.
    case externalPlaybackBegan
    /// The `speak` fallback: it finished, and this is how long it took.
    case finishedExternally(seconds: Double)
}

/// Renders one line. `write` for normal lines, `speak` as the fallback. Events arrive on the main actor.
@MainActor
public protocol LineSynthesizer: AnyObject {
    func synthesize(_ request: LineSynthesisRequest, events: @escaping @MainActor (LineSynthesisEvent) -> Void)
    func stop()
}

/// `AVSpeechSynthesizer.write`, converted to PCM16 mono 24 kHz. Output varies by OS version;
/// a line that produces no audio at all reports `failed`, and the mouth moves to the `speak` fallback.
@MainActor
public final class WritingLineSynthesizer: LineSynthesizer {
    private let synthesizer = AVSpeechSynthesizer()
    private var generation = 0

    public init() {}

    public func synthesize(_ request: LineSynthesisRequest, events: @escaping @MainActor (LineSynthesisEvent) -> Void) {
        generation += 1
        let current = generation
        let utterance = AVSpeechUtterance(string: request.text)
        // A chosen Mac voice as it is; with none, the best installed voice for the spoken language.
        utterance.voice = MacVoiceResolver.shared.voice(for: request)
        // The synthesizer's callbacks arrive serially on its own queue, so its converter needs no lock.
        let renderer = LineRenderer()
        let send: @Sendable (LineSynthesisEvent) -> Void = { [weak self] event in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, self.generation == current else { return }
                    events(event)
                }
            }
        }
        synthesizer.write(
            utterance,
            toBufferCallback: { buffer in
                guard let pcm = buffer as? AVAudioPCMBuffer else { return }
                renderer.receive(pcm, send: send)
            },
            toMarkerCallback: { markers in
                for marker in markers where marker.mark == .word {
                    send(.word(location: marker.textRange.location, length: marker.textRange.length))
                }
            })
    }

    public func stop() {
        generation += 1
        synthesizer.stopSpeaking(at: .immediate)
    }
}

/// One line's conversion state. A zero-length buffer ends the line.
private final class LineRenderer: @unchecked Sendable {
    private let converter = FormatKeyedAudioConverter()
    private var producedAudio = false

    func receive(_ buffer: AVAudioPCMBuffer, send: @Sendable (LineSynthesisEvent) -> Void) {
        guard buffer.frameLength > 0 else {
            if let tail = converter.finish(), !tail.isEmpty {
                producedAudio = true
                send(.audio(tail))
            }
            send(producedAudio ? .finished : .failed("the system voice produced no audio"))
            return
        }
        if let data = converter.convert(buffer), !data.isEmpty {
            producedAudio = true
            send(.audio(data))
        }
    }
}

/// The fallback: `speak` plus delegate callbacks. `didStart` is playback began, the length is measured at `didFinish`,
/// and `preUtteranceDelay` carries the 0.35 s gap.
@MainActor
public final class SpeakingLineSynthesizer: NSObject, LineSynthesizer, AVSpeechSynthesizerDelegate {
    private let synthesizer = AVSpeechSynthesizer()
    private let clock: any VoiceClock
    private var events: (@MainActor (LineSynthesisEvent) -> Void)?
    private var active: AVSpeechUtterance?
    private var startedAt: TimeInterval?
    private var hasSpokenBefore = false

    public init(clock: any VoiceClock = SystemVoiceClock()) {
        self.clock = clock
        super.init()
        synthesizer.delegate = self
    }

    /// The system's rate scale for a multiplier: its default rate times the multiplier, within its bounds.
    public static func systemRate(forMultiplier multiplier: Double) -> Float {
        min(
            AVSpeechUtteranceMaximumSpeechRate,
            max(AVSpeechUtteranceMinimumSpeechRate, AVSpeechUtteranceDefaultSpeechRate * Float(multiplier)))
    }

    public func synthesize(_ request: LineSynthesisRequest, events: @escaping @MainActor (LineSynthesisEvent) -> Void) {
        self.events = events
        let utterance = AVSpeechUtterance(string: request.text)
        // A chosen Mac voice as it is; with none, the best installed voice for the spoken language.
        utterance.voice = MacVoiceResolver.shared.voice(for: request)
        utterance.rate = Self.systemRate(forMultiplier: request.speedMultiplier)
        if hasSpokenBefore { utterance.preUtteranceDelay = VoiceMouth.lineGapSeconds }
        hasSpokenBefore = true
        active = utterance
        synthesizer.speak(utterance)
    }

    public func stop() {
        active = nil
        events = nil
        synthesizer.stopSpeaking(at: .immediate)
    }

    private func deliver(_ event: LineSynthesisEvent, for utterance: AVSpeechUtterance) {
        guard active === utterance else { return }
        events?(event)
    }

    nonisolated public func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didStart utterance: AVSpeechUtterance) {
        let box = UtteranceBox(utterance)
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                self.startedAt = self.clock.now()
                self.deliver(.externalPlaybackBegan, for: box.utterance)
            }
        }
    }

    nonisolated public func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        let box = UtteranceBox(utterance)
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                let seconds = self.startedAt.map { self.clock.now() - $0 } ?? 0
                self.deliver(.finishedExternally(seconds: seconds), for: box.utterance)
            }
        }
    }

    nonisolated public func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        let box = UtteranceBox(utterance)
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                self.deliver(.finishedExternally(seconds: 0), for: box.utterance)
            }
        }
    }

    nonisolated public func speechSynthesizer(
        _ synthesizer: AVSpeechSynthesizer, willSpeakRangeOfSpeechString characterRange: NSRange,
        utterance: AVSpeechUtterance
    ) {
        let box = UtteranceBox(utterance)
        let location = characterRange.location
        let length = characterRange.length
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                self.deliver(.word(location: location, length: length), for: box.utterance)
            }
        }
    }
}

private struct UtteranceBox: @unchecked Sendable {
    let utterance: AVSpeechUtterance
    init(_ utterance: AVSpeechUtterance) { self.utterance = utterance }
}

/// A line rendered ahead of time, replayed with no synthesis wait: the local form of the prepared interview opener.
/// Only the buffer limit is known.
public struct PreparedSpeech: Sendable, Equatable {
    public static let byteLimit = 8_000_000

    public private(set) var chunks: [Data] = []
    public private(set) var byteCount = 0
    public private(set) var overflowed = false
    public let text: String

    public init(text: String) {
        self.text = text
    }

    /// `false` once the limit is passed: the buffer stops growing and the line must be spoken normally.
    @discardableResult
    public mutating func append(_ chunk: Data) -> Bool {
        guard byteCount + chunk.count <= Self.byteLimit else {
            overflowed = true
            return false
        }
        chunks.append(chunk)
        byteCount += chunk.count
        return true
    }
}
