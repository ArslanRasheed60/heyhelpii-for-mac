import AVFoundation
import CoreAudio
import Foundation
import Testing
@testable import HelpiiSound

/// A private temporary directory for one test to `remove()`.
private final class TemporaryBundle {
    let url: URL

    init() throws {
        url = FileManager.default.temporaryDirectory.appendingPathComponent("HelpiiSoundTests-\(UUID().uuidString).bundle")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    func remove() {
        try? FileManager.default.removeItem(at: url)
    }

    func writeWAV(_ name: String, sampleRate: Double, channels: AVAudioChannelCount, samples: [Float]) throws {
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: channels))
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: channels,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsNonInterleaved: false,
        ]
        let file = try AVAudioFile(forWriting: url.appendingPathComponent(name), settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)))
        buffer.frameLength = AVAudioFrameCount(samples.count)
        for channel in 0..<Int(channels) {
            let target = try #require(buffer.floatChannelData)[channel]
            for (index, sample) in samples.enumerated() { target[index] = sample }
        }
        try file.write(from: buffer)
    }

    var bundle: Bundle { Bundle(url: url)! }
}

@Suite("AVFoundation output layer, offline with no audio device")
struct AVAudioEngineDrawingOutputTests {
    @Test("The source node's samples reach the engine's output unchanged at 48 kHz mono")
    func manualRendering() throws {
        let output = AVAudioEngineDrawingOutput(manualRenderingCapacity: 4096)
        let hostTimes = HostTimeRecorder()
        try output.start(render: { buffer, hostTime in
            hostTimes.record(hostTime)
            for index in buffer.indices { buffer[index] = Float(index) / 1024 }
        }, onConfigurationChange: {})
        #expect(output.isRunning)
        let format = try #require(output.sourceFormat)
        #expect(format.sampleRate == 48_000)
        #expect(format.channelCount == 1)
        #expect(format.commonFormat == .pcmFormatFloat32)
        let rendered = try output.renderManually(frameCount: 512)
        output.stop()
        #expect(!output.isRunning)
        #expect(rendered.count == 512)
        for (index, sample) in rendered.enumerated() {
            #expect(isClose(sample, Float(index) / 1024, within: 1e-4))
        }
        #expect(hostTimes.count > 0)
    }

    @Test("The whole player drives the real graph: a scheduled event comes out at gain times master")
    func playerThroughRealGraph() throws {
        let clock = ManualSoundClock()
        let queue = ManualSoundTaskQueue(clock: clock)
        let output = AVAudioEngineDrawingOutput(manualRenderingCapacity: 4096)
        let source = FakeClipSource(["tada-1.wav": [Float](repeating: 1, count: 48_000)])
        let player = DrawingSoundPlayer(output: output, clipSource: source, clock: clock, queue: queue, random: SeededRandom(), log: { _ in })
        player.schedule([.event(DrawingSoundEventItem(soundID: "tada", beginTime: clock.now, gain: 0.5))], owner: DrawingSoundOwner(rawValue: 1))
        queue.drain()
        #expect(output.isRunning)
        let rendered = try output.renderManually(frameCount: 256)
        output.stop()
        // Gain is 0.5 × 0.85…1 and master 0.9. The event sounds from the first sample on the fixed clock.
        #expect(rendered[10] >= 0.5 * 0.85 * 0.9 - 1e-3)
        #expect(rendered[10] <= 0.5 * 0.9 + 1e-3)
    }

    @Test("Restarting a stopped engine reuses its graph")
    func restart() throws {
        let output = AVAudioEngineDrawingOutput(manualRenderingCapacity: 1024)
        try output.start(render: { _, _ in }, onConfigurationChange: {})
        output.stop()
        try output.start(render: { _, _ in }, onConfigurationChange: {})
        #expect(output.isRunning)
        output.stop()
    }

    @Test("Render host time is on the same timebase as the host clock")
    func hostTimebase() {
        let output = AVAudioEngineDrawingOutput()
        #expect(isClose(Double(mach_absolute_time()) * output.hostSecondsPerTick, HostSoundClock().now, within: 0.05))
    }

    @Test("Latency before a graph exists is 0")
    func latencyWithoutGraph() {
        #expect(AVAudioEngineDrawingOutput().presentationLatency == 0)
        #expect(!AVAudioEngineDrawingOutput().isRunning)
    }
}

private final class HostTimeRecorder: @unchecked Sendable {
    private(set) var count = 0

    func record(_ hostTime: TimeInterval?) {
        count += 1
    }
}

@Suite("Clip decoding and bundle sources")
struct DrawingClipDecoderTests {
    @Test("48 kHz mono passes through sample for sample")
    func passthrough() throws {
        let temporary = try TemporaryBundle()
        defer { temporary.remove() }
        let samples: [Float] = (0..<1000).map { Float($0) / 2000 }
        try temporary.writeWAV("tada-1.wav", sampleRate: 48_000, channels: 1, samples: samples)
        let decoded = try #require(DrawingClipDecoder.monoSamples(contentsOf: temporary.url.appendingPathComponent("tada-1.wav")))
        #expect(decoded == samples)
    }

    @Test("Another format converts to 48 kHz mono")
    func conversion() throws {
        let temporary = try TemporaryBundle()
        defer { temporary.remove() }
        try temporary.writeWAV("tada-2.wav", sampleRate: 24_000, channels: 2, samples: [Float](repeating: 0.5, count: 24_000))
        let decoded = try #require(DrawingClipDecoder.monoSamples(contentsOf: temporary.url.appendingPathComponent("tada-2.wav")))
        // One second at the source rate is about 48,000 frames here. A converter may trim its edges a little.
        #expect(abs(decoded.count - 48_000) < 200)
        let middle = decoded[decoded.count / 2]
        #expect(middle > 0.3 && middle < 0.8)
    }

    @Test("Not audio decodes to nil")
    func notAudio() throws {
        let temporary = try TemporaryBundle()
        defer { temporary.remove() }
        let url = temporary.url.appendingPathComponent("tada-3.wav")
        try Data("not audio".utf8).write(to: url)
        #expect(DrawingClipDecoder.monoSamples(contentsOf: url) == nil)
    }

    @Test("A bundle source lists files, and the bank takes only known clips")
    func bundleSource() throws {
        let temporary = try TemporaryBundle()
        defer { temporary.remove() }
        try temporary.writeWAV("tada-1.wav", sampleRate: 48_000, channels: 1, samples: [0.25, 0.5])
        try temporary.writeWAV("tada-2.wav", sampleRate: 48_000, channels: 1, samples: [0.75, 1])
        try temporary.writeWAV("agent-done.wav", sampleRate: 48_000, channels: 1, samples: [0, 0])
        let source = BundleDrawingClipSource(bundle: temporary.bundle)
        #expect(Set(source.clipFileNames()) == ["tada-1.wav", "tada-2.wav", "agent-done.wav"])
        let bank = DrawingClipBank(fileNames: source.clipFileNames(), load: source.samples(forFileName:))
        #expect(bank.clips == [[0.25, 0.5], [0.75, 1]])
        #expect(bank.indexesBySoundID == ["tada": [0, 1]])
    }
}

@Suite("Chime backend")
struct AVFoundationBackendTests {
    @Test("The silent file parses as 0.75 s of audio")
    func silentFileParses() throws {
        let player = try AVAudioPlayer(data: ChimeSilence.warmupWAV)
        #expect(isClose(player.duration, 0.75, within: 1e-3))
        #expect(player.format.sampleRate == 48_000)
        #expect(player.format.channelCount == 1)
    }

    @Test("The chime backend reads bundle resources and wraps them in a player")
    func chimeBackend() throws {
        let temporary = try TemporaryBundle()
        defer { temporary.remove() }
        try temporary.writeWAV("hatching.wav", sampleRate: 48_000, channels: 1, samples: [Float](repeating: 0, count: 4800))
        let backend = AVFoundationChimeBackend(bundle: temporary.bundle)
        let data = try #require(backend.audioData(forResource: "hatching", withExtension: "wav"))
        #expect(backend.audioData(forResource: "skill-up", withExtension: "wav") == nil)
        let player = try #require(backend.makePlayer(data: data))
        #expect(isClose(player.duration, 0.1, within: 1e-3))
        #expect(backend.makePlayer(data: Data("not audio".utf8)) == nil)
    }

    @Test("Reading the default output device's transport agrees with the Bluetooth answer, device or none")
    func defaultDeviceProbe() {
        let transport = DefaultOutputDevice.transportType()
        #expect(AVFoundationChimeBackend().outputIsBluetooth() == (transport.map(DefaultOutputDevice.isBluetooth(transportType:)) ?? false))
    }

    @Test("Only Bluetooth transports count as Bluetooth", arguments: [
        (kAudioDeviceTransportTypeBluetooth, true),
        (kAudioDeviceTransportTypeBluetoothLE, true),
        (kAudioDeviceTransportTypeBuiltIn, false),
        (kAudioDeviceTransportTypeUSB, false),
        (kAudioDeviceTransportTypeHDMI, false),
        (kAudioDeviceTransportTypeAirPlay, false),
        (kAudioDeviceTransportTypeUnknown, false),
    ])
    func bluetoothTransports(transport: UInt32, isBluetooth: Bool) {
        #expect(DefaultOutputDevice.isBluetooth(transportType: transport) == isBluetooth)
    }
}
