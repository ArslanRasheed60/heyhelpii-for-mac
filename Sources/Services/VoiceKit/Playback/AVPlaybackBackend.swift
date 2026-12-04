import AVFoundation
import Foundation

private let enginePollSeconds = 0.02
private let ioDeadlineSeconds = 0.4
private let maximumFramesToRender: AVAudioFrameCount = 4_096

/// The real graph: `AVAudioPlayerNode` → optional `AVAudioUnitTimePitch` → main mixer. Compiled and not run by tests:
/// no speaker in tests.
@MainActor
public final class AVPlaybackBackend: VoicePlaybackBackend {
    /// On the posting thread, not main.
    public var onConfigurationChange: (@Sendable () -> Void)? {
        get { changes.relay.current.map { callback in { callback(()) } } }
        set { changes.relay.current = newValue.map { callback in { _ in callback() } } }
    }

    private let changes = AudioEngineChangeObserver()
    private var engine = AVAudioEngine()
    private var player = AVAudioPlayerNode()
    private var timePitch = AVAudioUnitTimePitch()
    private var currentRate: (rate: Double, bypassed: Bool)?
    private let format = VoiceAudioFormat.float32()
    private let startQueue = DispatchQueue(label: "com.devfamz.helpii.voice.playback.engine-start")
    private var timePitchInserted = false

    public init() {
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: format)
        changes.observe(engine)
    }

    public var isRunning: Bool { engine.isRunning }

    public func start(completion: @escaping @MainActor (PlaybackEngineStartOutcome) -> Void) {
        let engine = UncheckedBox(engine)
        let player = UncheckedBox(player)
        startQueue.async {
            let engine = engine.value
            var outcome = PlaybackEngineStartOutcome.running
            do {
                engine.mainMixerNode.auAudioUnit.maximumFramesToRender = maximumFramesToRender
                engine.outputNode.auAudioUnit.maximumFramesToRender = maximumFramesToRender
                engine.prepare()
                try engine.start()
                player.value.play()
                var waited = 0.0
                while engine.outputNode.lastRenderTime?.isSampleTimeValid != true, waited < ioDeadlineSeconds {
                    Thread.sleep(forTimeInterval: enginePollSeconds)
                    waited += enginePollSeconds
                }
                if engine.outputNode.lastRenderTime?.isSampleTimeValid != true {
                    outcome = .runningWithoutIOCycle
                }
            } catch {
                outcome = .startFailed(error.localizedDescription)
            }
            let result = outcome
            DispatchQueue.main.async { MainActor.assumeIsolated { completion(result) } }
        }
    }

    /// A stalled output: a new engine, so nothing of the old route stays in the graph.
    public func rebuild(completion: @escaping @MainActor (PlaybackEngineStartOutcome) -> Void) {
        let old = UncheckedBox(engine)
        startQueue.async { old.value.stop() }
        engine = AVAudioEngine()
        player = AVAudioPlayerNode()
        timePitch = AVAudioUnitTimePitch()
        timePitchInserted = false
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: format)
        changes.observe(engine)
        if let currentRate { setRate(currentRate.rate, bypassed: currentRate.bypassed) }
        start(completion: completion)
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
        if engine.isRunning, !player.isPlaying { player.play() }
    }

    public func stopPlayer() {
        player.stop()
        if engine.isRunning { player.play() }
    }

    /// Inserts the time-pitch node the first time it is needed.
    public func setRate(_ rate: Double, bypassed: Bool) {
        currentRate = (rate, bypassed)
        if !timePitchInserted {
            guard !bypassed else { return }
            engine.attach(timePitch)
            engine.disconnectNodeOutput(player)
            engine.connect(player, to: timePitch, format: format)
            engine.connect(timePitch, to: engine.mainMixerNode, format: format)
            timePitchInserted = true
        }
        timePitch.rate = Float(rate)
        timePitch.bypass = bypassed
    }
}

private struct UncheckedBox<Value>: @unchecked Sendable {
    let value: Value
    init(_ value: Value) { self.value = value }
}
