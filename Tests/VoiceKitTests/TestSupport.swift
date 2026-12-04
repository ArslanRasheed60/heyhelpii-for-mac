import AVFoundation
import Foundation
import Testing

@testable import VoiceKit

func expectClose(
    _ actual: Double?, _ expected: Double, tolerance: Double = 0.000_001, _ label: String = "",
    sourceLocation: SourceLocation = #_sourceLocation
) {
    guard let actual else {
        Issue.record("\(label): nil, expected \(expected)", sourceLocation: sourceLocation)
        return
    }
    #expect(abs(actual - expected) <= tolerance, "\(label): got \(actual), expected \(expected)", sourceLocation: sourceLocation)
}

/// `frames` samples of a constant value, as PCM16 little-endian. A value of `amplitude` gives rms `amplitude`.
func constantPCM16(frames: Int, amplitude: Double) -> Data {
    let sample = Int16((amplitude * 32768).rounded())
    var data = Data(capacity: frames * 2)
    for _ in 0..<frames {
        withUnsafeBytes(of: sample.littleEndian) { data.append(contentsOf: $0) }
    }
    return data
}

/// 100 ms at a constant level from the amplitude that gives it.
func chunk(level: Double, frames: Int = 2400) -> Data {
    constantPCM16(frames: frames, amplitude: level / VoiceAudioMath.levelGain)
}

func words(_ count: Int) -> String {
    Array(repeating: "word", count: count).joined(separator: " ")
}

final class TelemetryRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var storedLogs: [String] = []
    private var storedEvents: [(String, [String: String])] = []

    var logs: [String] {
        lock.lock()
        defer { lock.unlock() }
        return storedLogs
    }

    var eventNames: [String] {
        lock.lock()
        defer { lock.unlock() }
        return storedEvents.map(\.0)
    }

    var telemetry: VoiceTelemetry {
        VoiceTelemetry(
            log: { [self] message in
                lock.lock()
                storedLogs.append(message)
                lock.unlock()
            },
            event: { [self] name, properties in
                lock.lock()
                storedEvents.append((name, properties))
                lock.unlock()
            })
    }
}

let inlineHop: VoiceMainHop = { work in
    MainActor.assumeIsolated { work() }
}

// MARK: Microphone

final class FakeMicBackend: MicrophoneCaptureBackend, @unchecked Sendable {
    var onPCM16: (@Sendable (Data) -> Void)?
    var onRuntimeError: (@Sendable (String) -> Void)?
    var device = MicrophoneDevice(id: "usb-1", name: "USB Mic", transport: "usb ")
    var devices: [MicrophoneDevice] = []
    var startFails = false
    var starts: [String?] = []
    var stops = 0

    func start(deviceOverrideID: String?) throws -> MicrophoneDevice? {
        starts.append(deviceOverrideID)
        if startFails { throw MicrophoneCaptureError.noDevice }
        if let deviceOverrideID, let pinned = devices.first(where: { $0.id == deviceOverrideID }) {
            device = pinned
        }
        return device
    }

    func stop() { stops += 1 }
    func availableDevices() -> [MicrophoneDevice] { devices }
    func deliver(_ data: Data) { onPCM16?(data) }
}

final class ManualTimer: VoiceRepeatingTimer {
    var tick: (@Sendable () -> Void)?
    var seconds: TimeInterval?
    var stopped = false

    func start(every seconds: TimeInterval, _ tick: @escaping @Sendable () -> Void) {
        self.seconds = seconds
        self.tick = tick
        stopped = false
    }

    func stop() {
        stopped = true
        tick = nil
    }
}

// MARK: Ears

@MainActor
final class FakeEars: SpeechEars {
    var onPartial: ((String) -> Void)?
    var appended: [Data] = []
    var result = EarsResult(transcript: "")
    var started = false
    var finished = false
    var cancelled = false
    var startThrows = false
    var onFinish: (() -> Void)?

    func start() throws {
        if startThrows { throw AppleSpeechEarsError.noRecognizer }
        started = true
    }

    func append(pcm16 data: Data) { appended.append(data) }

    func finish() async -> EarsResult {
        finished = true
        onFinish?()
        return result
    }

    func cancel() { cancelled = true }
}

/// Records the sleeps and moves the clock, so a sequence's timing can be asserted with no waiting. On the main actor, like
/// the sequences it stands under, so a hook may deliver microphone chunks inline.
@MainActor
final class RecordingSleeper: VoiceSleeper {
    let clock: ManualVoiceClock
    private(set) var sleeps: [TimeInterval] = []
    var onSleep: ((TimeInterval) -> Void)?

    nonisolated init(clock: ManualVoiceClock) {
        self.clock = clock
    }

    func sleep(seconds: TimeInterval) async {
        sleeps.append(seconds)
        clock.advance(seconds)
        onSleep?(seconds)
    }
}

// MARK: Playback

/// Holds scheduled buffers until the test plays them, the way a speaker would. Completions go through the engine's hop.
@MainActor
final class FakePlaybackBackend: VoicePlaybackBackend {
    var isRunning = false
    var onConfigurationChange: (@Sendable () -> Void)?
    var startOutcomes: [PlaybackEngineStartOutcome] = []
    var startCount = 0
    var scheduled: [(frames: Int, completion: @Sendable () -> Void)] = []
    var stopCount = 0
    var rates: [(rate: Double, bypassed: Bool)] = []

    func start(completion: @escaping @MainActor (PlaybackEngineStartOutcome) -> Void) {
        startCount += 1
        let outcome = startOutcomes.isEmpty ? PlaybackEngineStartOutcome.running : startOutcomes.removeFirst()
        if case .running = outcome { isRunning = true }
        if case .runningWithoutIOCycle = outcome { isRunning = true }
        completion(outcome)
    }

    func schedule(samples: [Float], completion: @escaping @Sendable () -> Void) {
        scheduled.append((samples.count, completion))
    }

    func stopPlayer() {
        stopCount += 1
        // Stopping a node calls its completions. A real node does; the generation check must ignore them.
        let pending = scheduled
        scheduled = []
        pending.forEach { $0.completion() }
    }

    func setRate(_ rate: Double, bypassed: Bool) {
        rates.append((rate, bypassed))
    }

    /// The speaker finished the oldest buffer.
    func playNext() {
        guard !scheduled.isEmpty else { return }
        scheduled.removeFirst().completion()
    }

    func playAll() {
        while !scheduled.isEmpty { playNext() }
    }

    var scheduledFrames: [Int] { scheduled.map(\.frames) }
}

// MARK: Synthesis

@MainActor
final class FakeSynthesizer: LineSynthesizer {
    var requests: [LineSynthesisRequest] = []
    var sinks: [@MainActor (LineSynthesisEvent) -> Void] = []
    var stopCount = 0

    func synthesize(_ request: LineSynthesisRequest, events: @escaping @MainActor (LineSynthesisEvent) -> Void) {
        requests.append(request)
        sinks.append(events)
    }

    func stop() { stopCount += 1 }

    func send(_ event: LineSynthesisEvent) {
        sinks.last?(event)
    }

    /// Delivers a line's whole audio at once, as `write` does faster than real time.
    func deliverLine(seconds: Double) {
        send(.audio(VoiceAudioMath.silence(seconds: seconds)))
        send(.finished)
    }
}

// MARK: Mouth rig

@MainActor
struct MouthRig {
    let clock: ManualVoiceClock
    let scheduler: ManualVoiceScheduler
    let backend: FakePlaybackBackend
    let engine: VoicePlaybackEngine
    let writer: FakeSynthesizer
    let speaker: FakeSynthesizer
    let telemetry: TelemetryRecorder
    let mouth: VoiceMouth

    init(speed: Double = 1) {
        clock = ManualVoiceClock()
        scheduler = ManualVoiceScheduler(clock: clock)
        backend = FakePlaybackBackend()
        telemetry = TelemetryRecorder()
        engine = VoicePlaybackEngine(backend: backend, scheduler: scheduler, telemetry: telemetry.telemetry, hop: inlineHop)
        writer = FakeSynthesizer()
        speaker = FakeSynthesizer()
        mouth = VoiceMouth(
            sink: engine, writer: writer, speaker: speaker, clock: clock, scheduler: scheduler, speechSpeed: speed,
            telemetry: telemetry.telemetry)
    }
}

// MARK: Audio buffers

func floatBuffer(sampleRate: Double, frames: Int, value: Float = 0.25) -> AVAudioPCMBuffer {
    let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1)!
    let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames))!
    buffer.frameLength = AVAudioFrameCount(frames)
    for index in 0..<frames { buffer.floatChannelData![0][index] = value }
    return buffer
}
