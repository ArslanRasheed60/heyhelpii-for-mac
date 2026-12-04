import Foundation
@testable import HelpiiSound

func isClose(_ a: Double, _ b: Double, within tolerance: Double = 1e-9) -> Bool {
    abs(a - b) <= tolerance
}

func isClose(_ a: Float, _ b: Float, within tolerance: Float = 1e-6) -> Bool {
    abs(a - b) <= tolerance
}

/// SplitMix64, so voice creation is repeatable.
struct SeededRandom: RandomNumberGenerator {
    var state: UInt64

    init(seed: UInt64 = 42) {
        state = seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

final class ManualSoundClock: SoundClock, @unchecked Sendable {
    var now: TimeInterval

    init(now: TimeInterval = 1000) {
        self.now = now
    }
}

/// Runs queue work on the test's own thread, on virtual time.
final class ManualSoundTaskQueue: SoundTaskQueue, @unchecked Sendable {
    private final class Entry: SoundRepeatingTask, @unchecked Sendable {
        var due: TimeInterval
        let sequence: Int
        let every: TimeInterval?
        let work: @Sendable () -> Void
        var isCancelled = false

        init(due: TimeInterval, sequence: Int, every: TimeInterval?, work: @escaping @Sendable () -> Void) {
            self.due = due
            self.sequence = sequence
            self.every = every
            self.work = work
        }

        func cancel() {
            isCancelled = true
        }
    }

    let clock: ManualSoundClock
    private var entries: [Entry] = []
    private var sequence = 0

    init(clock: ManualSoundClock) {
        self.clock = clock
    }

    func async(_ work: @escaping @Sendable () -> Void) {
        add(due: clock.now, every: nil, work)
    }

    func asyncAfter(_ delay: TimeInterval, _ work: @escaping @Sendable () -> Void) {
        add(due: clock.now + delay, every: nil, work)
    }

    func repeating(first: TimeInterval, every: TimeInterval, _ handler: @escaping @Sendable () -> Void) -> any SoundRepeatingTask {
        add(due: clock.now + first, every: every, handler)
    }

    var pendingRepeatingTaskCount: Int {
        entries.filter { $0.every != nil && !$0.isCancelled }.count
    }

    var nextRepeatingDue: TimeInterval? {
        entries.filter { $0.every != nil && !$0.isCancelled }.map(\.due).min()
    }

    /// Runs everything due now, including work that work enqueues for now.
    func drain() {
        advance(by: 0)
    }

    func advance(by seconds: TimeInterval) {
        advance(to: clock.now + seconds)
    }

    func advance(to target: TimeInterval) {
        while let entry = entries.filter({ !$0.isCancelled && $0.due <= target }).min(by: { ($0.due, $0.sequence) < ($1.due, $1.sequence) }) {
            clock.now = max(clock.now, entry.due)
            if let every = entry.every {
                entry.due += every
            } else {
                entries.removeAll { $0 === entry }
            }
            entry.work()
        }
        entries.removeAll(where: \.isCancelled)
        clock.now = max(clock.now, target)
    }

    @discardableResult
    private func add(due: TimeInterval, every: TimeInterval?, _ work: @escaping @Sendable () -> Void) -> Entry {
        sequence += 1
        let entry = Entry(due: due, sequence: sequence, every: every, work: work)
        entries.append(entry)
        return entry
    }
}

final class LogRecorder: @unchecked Sendable {
    var lines: [String] = []

    var log: SoundLog {
        { [self] line in lines.append(line) }
    }
}

// MARK: Drawing fakes

struct TestStartError: LocalizedError {
    var errorDescription: String? { "no device" }
}

final class FakeDrawingOutput: DrawingSoundOutput, @unchecked Sendable {
    var isRunning = false
    var presentationLatency: TimeInterval = 0
    var startCount = 0
    var stopCount = 0
    var startError: Error?
    var render: DrawingSoundRenderBlock?
    var onConfigurationChange: (@Sendable () -> Void)?

    func start(render: @escaping DrawingSoundRenderBlock, onConfigurationChange: @escaping @Sendable () -> Void) throws {
        startCount += 1
        if let startError { throw startError }
        self.render = render
        self.onConfigurationChange = onConfigurationChange
        isRunning = true
    }

    func stop() {
        stopCount += 1
        isRunning = false
    }

    func pull(frames: Int, hostTime: TimeInterval?) -> [Float] {
        var samples = [Float](repeating: 0, count: frames)
        samples.withUnsafeMutableBufferPointer { render?($0, hostTime) }
        return samples
    }
}

final class FakeClipSource: DrawingClipSource, @unchecked Sendable {
    var clips: [String: [Float]]
    var listingCount = 0

    init(_ clips: [String: [Float]]) {
        self.clips = clips
    }

    func clipFileNames() -> [String] {
        listingCount += 1
        return Array(clips.keys)
    }

    func samples(forFileName fileName: String) -> [Float]? {
        clips[fileName]
    }
}

/// A bank with one constant-valued clip per sound id.
func constantBank(_ ids: [String], length: Int = 480_000, value: Float = 0.5) -> DrawingClipBank {
    DrawingClipBank(fileNames: ids.map { "\($0)-1.wav" }) { _ in [Float](repeating: value, count: length) }
}

struct DrawingRig {
    let clock = ManualSoundClock()
    let output = FakeDrawingOutput()
    let source: FakeClipSource
    let logs = LogRecorder()
    let queue: ManualSoundTaskQueue
    let player: DrawingSoundPlayer

    init(clips: [String: [Float]] = [
        "paper-place-1.wav": [Float](repeating: 0.5, count: 48_000),
        "tada-1.wav": [Float](repeating: 0.5, count: 48_000),
        "button-appear-1.wav": [Float](repeating: 0.5, count: 48_000),
        "gel-pop-1.wav": [Float](repeating: 0.5, count: 48_000),
        "pen-screen-bed-1.wav": [Float](repeating: 0.5, count: 48_000),
        "pencil-paper-bed-1.wav": [Float](repeating: 0.5, count: 48_000),
    ]) {
        source = FakeClipSource(clips)
        queue = ManualSoundTaskQueue(clock: clock)
        player = DrawingSoundPlayer(output: output, clipSource: source, clock: clock, queue: queue, random: SeededRandom(), log: logs.log)
    }

    var voices: [DrawingVoice] { player.mixState.voices }
}

// MARK: Chime fakes

final class FakeChimeAudioPlayer: ChimeAudioPlayer {
    let data: Data?
    var volume: Float = 1 {
        didSet { calls.append("volume \(volume)") }
    }
    var currentTime: TimeInterval = 0 {
        didSet { calls.append(currentTime == 0 ? "rewind" : "seek") }
    }
    var duration: TimeInterval
    var isPlaying = false
    var playSucceeds = true
    /// Every call in order, with the volume at `play`.
    var calls: [String] = []
    var playVolumes: [Float] = []

    init(data: Data? = nil, duration: TimeInterval = 1) {
        self.data = data
        self.duration = duration
    }

    func prepareToPlay() -> Bool {
        calls.append("prepare")
        return true
    }

    func play() -> Bool {
        calls.append("play")
        playVolumes.append(volume)
        isPlaying = playSucceeds
        return playSucceeds
    }

    func stop() {
        calls.append("stop")
        isPlaying = false
    }
}

final class FakeChimeBackend: ChimeAudioBackend, @unchecked Sendable {
    var files: [String: Data]
    var isBluetooth = false
    var players: [FakeChimeAudioPlayer] = []
    var playSucceeds = true
    var chimeDuration: TimeInterval = 1

    init(files: [String: Data]) {
        self.files = files
    }

    func audioData(forResource name: String, withExtension fileExtension: String) -> Data? {
        files["\(name).\(fileExtension)"]
    }

    func makePlayer(data: Data) -> (any ChimeAudioPlayer)? {
        let isWarmup = data == ChimeSilence.warmupWAV
        let player = FakeChimeAudioPlayer(data: data, duration: isWarmup ? ChimeSilence.warmupSeconds : chimeDuration)
        player.playSucceeds = playSucceeds
        players.append(player)
        return player
    }

    func outputIsBluetooth() -> Bool {
        isBluetooth
    }

    var warmupPlayers: [FakeChimeAudioPlayer] {
        players.filter { $0.data == ChimeSilence.warmupWAV }
    }

    func player(for fileName: String) -> FakeChimeAudioPlayer? {
        players.first { $0.data == files[fileName] }
    }
}

/// Every chime with a file, each file's bytes being its own name.
func allChimeFiles() -> [String: Data] {
    var files: [String: Data] = [:]
    for chime in Chime.allCases where chime != .helpiiReveal && chime != .integrationPop {
        files[chime.fileName] = Data(chime.fileName.utf8)
    }
    return files
}

final class AtomicFlag: @unchecked Sendable {
    var value = false
}

struct ChimeRig {
    let clock = ManualSoundClock()
    let backend: FakeChimeBackend
    let logs = LogRecorder()
    let queue: ManualSoundTaskQueue
    let rendering = AtomicFlag()
    let player: ChimePlayer

    init(files: [String: Data] = allChimeFiles()) {
        let backend = FakeChimeBackend(files: files)
        self.backend = backend
        queue = ManualSoundTaskQueue(clock: clock)
        let rendering = rendering
        player = ChimePlayer(backend: backend, clock: clock, queue: queue, isOutputDeviceAlreadyRendering: { rendering.value }, log: logs.log)
    }

    func chimePlayer(_ chime: Chime) -> FakeChimeAudioPlayer? {
        backend.player(for: chime.fileName)
    }
}
