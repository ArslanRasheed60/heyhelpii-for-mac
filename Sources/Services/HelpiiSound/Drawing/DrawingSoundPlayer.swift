import Foundation
import os

public typealias DrawingSoundRenderBlock = @Sendable (_ output: UnsafeMutableBufferPointer<Float>, _ hostTime: TimeInterval?) -> Void

/// The audio device side of the mixer: a 48 kHz mono float stream pulled from a render block.
/// `AVAudioEngineDrawingOutput` is the real one; tests substitute their own and need no audio hardware.
public protocol DrawingSoundOutput: AnyObject, Sendable {
    var isRunning: Bool { get }
    /// Read after a successful start.
    var presentationLatency: TimeInterval { get }
    func start(render: @escaping DrawingSoundRenderBlock, onConfigurationChange: @escaping @Sendable () -> Void) throws
    func stop()
}

/// Where clips come from: a listing, then a decode to 48 kHz mono for each file the catalog wants.
public protocol DrawingClipSource: Sendable {
    func clipFileNames() -> [String]
    func samples(forFileName fileName: String) -> [Float]?
}

private struct ErasedRandomNumberGenerator: RandomNumberGenerator {
    var base: any RandomNumberGenerator

    mutating func next() -> UInt64 {
        base.next()
    }
}

/// The shared real-time mixer. Scheduling runs on a serial queue; voices sit behind a real-time-safe lock so the render
/// callback can take them. API and lifecycle follow.
public final class DrawingSoundPlayer: @unchecked Sendable {
    public static let shared = DrawingSoundPlayer()

    private let output: any DrawingSoundOutput
    private let clipSource: any DrawingClipSource
    private let clock: any SoundClock
    private let queue: any SoundTaskQueue
    private let log: SoundLog
    private let mix = OSAllocatedUnfairLock(initialState: DrawingMixState())

    // Confined to `queue`.
    private var random: ErasedRandomNumberGenerator
    private var bank = DrawingClipBank()
    private var hasLoadedClips = false
    private var idleTask: (any SoundRepeatingTask)?

    public init(
        output: any DrawingSoundOutput = AVAudioEngineDrawingOutput(),
        clipSource: any DrawingClipSource = BundleDrawingClipSource(),
        clock: any SoundClock = HostSoundClock(),
        queue: any SoundTaskQueue = DispatchSoundTaskQueue(label: "com.devfamz.helpii.drawing-sounds"),
        random: any RandomNumberGenerator = SystemRandomNumberGenerator(),
        log: @escaping SoundLog = SoundLogging.system
    ) {
        self.output = output
        self.clipSource = clipSource
        self.clock = clock
        self.queue = queue
        self.random = ErasedRandomNumberGenerator(base: random)
        self.log = log
    }

    /// Loads clips and starts the output ahead of a stream, counting as activity.
    public func preload() {
        queue.async { [self] in
            loadClipsIfNeeded()
            let now = clock.now
            mix.withLock { $0.lastActiveTime = now }
            startOutputIfNeeded()
        }
    }

    public func schedule(_ items: [DrawingSoundItem], owner: DrawingSoundOwner) {
        guard !items.isEmpty else { return }
        queue.async { [self] in
            loadClipsIfNeeded()
            let now = clock.now
            let newVoices = items
                .filter { !DrawingVoice.isTooLate($0, now: now) }
                .compactMap { DrawingVoice.make(for: $0, owner: owner, bank: bank, using: &random) }
            guard !newVoices.isEmpty else { return }
            mix.withLock { $0.admit(newVoices, now: now) }
            startOutputIfNeeded()
        }
    }

    public func stop(owner: DrawingSoundOwner) {
        mix.withLock { $0.stop(owner: owner) }
    }

    /// Plays an app sound that bypasses the stream filter. `preferences` is the caller's gate.
    public func play(_ cue: DrawingSoundCue, owner: DrawingSoundOwner, preferences: DrawingSoundPreferences = DrawingSoundPreferences()) {
        guard preferences.soundsEnabled else { return }
        schedule([.event(DrawingSoundEventItem(soundID: cue.soundID, beginTime: clock.now + cue.delay, gain: cue.gain))], owner: owner)
    }

    /// A copy of the voices and timing state, for inspection only: while a copy lives, the render callback's
    /// next write has to copy the voices too.
    public var mixState: DrawingMixState {
        mix.withLock { $0 }
    }

    private func loadClipsIfNeeded() {
        guard !hasLoadedClips else { return }
        hasLoadedClips = true
        bank = DrawingClipBank(fileNames: clipSource.clipFileNames(), load: clipSource.samples(forFileName:))
        let clips = bank.clips
        mix.withLock { $0.clips = clips }
    }

    private func startOutputIfNeeded() {
        guard !output.isRunning else { return }
        let mix = mix
        let clock = clock
        do {
            try output.start(
                render: { buffer, hostTime in
                    let time = hostTime ?? clock.now
                    mix.withLockUnchecked { $0.render(into: buffer, hostTime: time) }
                },
                onConfigurationChange: { [weak self] in self?.handleConfigurationChange() }
            )
        } catch {
            log("drawing sounds: audio output failed to start (\(error.localizedDescription))")
            return
        }
        let latency = output.presentationLatency
        mix.withLock { $0.setOutputLatency(latency) }
        startIdleCheckIfNeeded()
    }

    private func handleConfigurationChange() {
        queue.async { [self] in
            let now = clock.now
            if mix.withLock({ $0.wasActiveRecently(now: now) }) {
                startOutputIfNeeded()
            }
        }
    }

    private func startIdleCheckIfNeeded() {
        guard idleTask == nil else { return }
        idleTask = queue.repeating(first: DrawingMixerConstants.idleCheckFirst, every: DrawingMixerConstants.idleCheckInterval) { [weak self] in
            self?.checkIdle()
        }
    }

    private func checkIdle() {
        let now = clock.now
        guard mix.withLock({ $0.shouldStopOutput(now: now) }) else { return }
        output.stop()
        idleTask?.cancel()
        idleTask = nil
    }
}
