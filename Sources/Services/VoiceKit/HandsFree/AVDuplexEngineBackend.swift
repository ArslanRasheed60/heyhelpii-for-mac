import AVFoundation
import Foundation

public enum DuplexEngineError: Error, Equatable {
    case voiceProcessingEnableFailed(String)
    case inputFormatInvalid
    case engineStartFailed(String)
}

/// The echo-cancelled engine for the hands-free lane: voice processing on the input node, the player feeding the mixer
/// at 24 kHz, and an input tap converted to PCM16 chunks. Output scheduling and tails go through `VoicePlaybackEngine`,
/// since this conforms to `VoicePlaybackBackend`. Compiled and not run by tests: no audio hardware in tests.
@MainActor
public final class AVDuplexEngineBackend: VoicePlaybackBackend {
    public static let maximumFramesToRender: AVAudioFrameCount = 4_096
    public static let minimumTapFrames: AVAudioFrameCount = 1_024
    public static let tapSeconds = 0.05

    /// On the posting thread, not main.
    public var onConfigurationChange: (@Sendable () -> Void)? {
        get { changes.relay.current.map { callback in { callback(()) } } }
        set { changes.relay.current = newValue.map { callback in { _ in callback() } } }
    }
    /// PCM16 chunks of at least 4800 bytes, on the tap's thread.
    public var onChunk: (@Sendable (Data) -> Void)? {
        get { chunks.current }
        set { chunks.current = newValue }
    }

    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private let format = VoiceAudioFormat.float32()
    private let changes = AudioEngineChangeObserver()
    private let chunks = AudioCallbackRelay<Data>()

    public init() {}

    public var isRunning: Bool { engine.isRunning }

    /// Attach, enable voice processing, read the input format, connect, tap, start.
    public func bringUp() throws {
        engine.attach(player)
        do {
            try engine.inputNode.setVoiceProcessingEnabled(true)
        } catch {
            throw DuplexEngineError.voiceProcessingEnableFailed(error.localizedDescription)
        }
        let inputFormat = engine.inputNode.outputFormat(forBus: 0)
        guard inputFormat.sampleRate > 0, inputFormat.channelCount > 0 else { throw DuplexEngineError.inputFormatInvalid }
        engine.connect(player, to: engine.mainMixerNode, format: format)
        let frames = max(Self.minimumTapFrames, AVAudioFrameCount(inputFormat.sampleRate * Self.tapSeconds))
        let chunks = chunks
        let processor = DuplexCaptureProcessor { chunk in chunks.fire(chunk) }
        engine.inputNode.installTap(onBus: 0, bufferSize: frames, format: inputFormat) { buffer, _ in
            processor.process(buffer)
        }
        engine.mainMixerNode.auAudioUnit.maximumFramesToRender = Self.maximumFramesToRender
        engine.outputNode.auAudioUnit.maximumFramesToRender = Self.maximumFramesToRender
        changes.observe(engine)
        engine.prepare()
        do {
            try engine.start()
        } catch {
            throw DuplexEngineError.engineStartFailed(error.localizedDescription)
        }
        player.play()
    }

    public func tearDown() {
        changes.stop()
        engine.inputNode.removeTap(onBus: 0)
        player.stop()
        engine.stop()
    }

    public func start(completion: @escaping @MainActor (PlaybackEngineStartOutcome) -> Void) {
        do {
            if !engine.isRunning { try engine.start() }
            player.play()
            completion(.running)
        } catch {
            completion(.startFailed(error.localizedDescription))
        }
    }

    public func schedule(samples: [Float], completion: @escaping @Sendable () -> Void) {
        guard !samples.isEmpty,
            let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)),
            let channel = buffer.floatChannelData?[0]
        else {
            completion()
            return
        }
        samples.withUnsafeBufferPointer { channel.update(from: $0.baseAddress!, count: samples.count) }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        player.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) { _ in completion() }
    }

    public func stopPlayer() {
        player.stop()
        if engine.isRunning { player.play() }
    }

    /// No time-pitch in the duplex graph: the hands-free lane plays at the rate it was rendered.
    public func setRate(_ rate: Double, bypassed: Bool) {}
}

/// Converts the voice-processing tap to PCM16 and chunks it. The tap's thread is its only caller.
private final class DuplexCaptureProcessor: @unchecked Sendable {
    private let converter = FormatKeyedAudioConverter()
    private var chunker = PCM16Chunker()
    private let emit: @Sendable (Data) -> Void

    init(emit: @escaping @Sendable (Data) -> Void) {
        self.emit = emit
    }

    func process(_ buffer: AVAudioPCMBuffer) {
        guard let data = converter.convert(buffer), let chunk = chunker.append(data) else { return }
        emit(chunk)
    }
}
