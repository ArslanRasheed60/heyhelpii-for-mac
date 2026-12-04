import AVFoundation
import Foundation

/// `AVAudioEngine` with one `AVAudioSourceNode`, standard 48 kHz mono, into the main mixer.
public final class AVAudioEngineDrawingOutput: DrawingSoundOutput, @unchecked Sendable {
    let hostSecondsPerTick: Double
    private let manualRenderingCapacity: AVAudioFrameCount?
    private var engine: AVAudioEngine?
    private var sourceNode: AVAudioSourceNode?
    private var configurationObserver: (any NSObjectProtocol)?

    public convenience init() {
        self.init(manualRenderingCapacity: nil)
    }

    /// With a capacity the engine renders offline, on request, touching no audio device.
    init(manualRenderingCapacity: AVAudioFrameCount?) {
        var timebase = mach_timebase_info_data_t()
        mach_timebase_info(&timebase)
        hostSecondsPerTick = Double(timebase.numer) / Double(timebase.denom) / 1_000_000_000
        self.manualRenderingCapacity = manualRenderingCapacity
    }

    deinit {
        if let configurationObserver {
            NotificationCenter.default.removeObserver(configurationObserver)
        }
    }

    public var isRunning: Bool { engine?.isRunning ?? false }

    public var presentationLatency: TimeInterval { engine?.outputNode.presentationLatency ?? 0 }

    public func start(render: @escaping DrawingSoundRenderBlock, onConfigurationChange: @escaping @Sendable () -> Void) throws {
        let engine = try engine ?? makeGraph(render: render, onConfigurationChange: onConfigurationChange)
        try engine.start()
    }

    public func stop() {
        engine?.stop()
    }

    var sourceFormat: AVAudioFormat? { sourceNode?.outputFormat(forBus: 0) }

    /// Pulls frames from a manual-rendering engine.
    func renderManually(frameCount: AVAudioFrameCount) throws -> [Float] {
        guard let engine, let buffer = AVAudioPCMBuffer(pcmFormat: engine.manualRenderingFormat, frameCapacity: frameCount) else { return [] }
        _ = try engine.renderOffline(frameCount, to: buffer)
        guard let channel = buffer.floatChannelData else { return [] }
        return Array(UnsafeBufferPointer(start: channel[0], count: Int(buffer.frameLength)))
    }

    private func makeGraph(render: @escaping DrawingSoundRenderBlock, onConfigurationChange: @escaping @Sendable () -> Void) throws -> AVAudioEngine {
        guard let format = AVAudioFormat(standardFormatWithSampleRate: DrawingMixerConstants.sampleRate, channels: 1) else {
            throw AVAudioEngineDrawingOutputError.unsupportedFormat
        }
        let engine = AVAudioEngine()
        if let manualRenderingCapacity {
            try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: manualRenderingCapacity)
        }
        let secondsPerTick = hostSecondsPerTick
        let node = AVAudioSourceNode(format: format) { _, timestamp, frameCount, bufferList in
            let buffers = UnsafeMutableAudioBufferListPointer(bufferList)
            guard let data = buffers.first?.mData else { return noErr }
            let samples = UnsafeMutableBufferPointer(start: data.assumingMemoryBound(to: Float.self), count: Int(frameCount))
            let isHostTimeValid = timestamp.pointee.mFlags.contains(.hostTimeValid)
            render(samples, isHostTimeValid ? Double(timestamp.pointee.mHostTime) * secondsPerTick : nil)
            return noErr
        }
        engine.attach(node)
        engine.connect(node, to: engine.mainMixerNode, format: format)
        engine.prepare()
        configurationObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange,
            object: engine,
            queue: nil
        ) { _ in
            onConfigurationChange()
        }
        self.engine = engine
        sourceNode = node
        return engine
    }
}

enum AVAudioEngineDrawingOutputError: Error {
    case unsupportedFormat
}

/// Finds clips in a bundle's resources and decodes them to 48 kHz mono floats.
public struct BundleDrawingClipSource: DrawingClipSource {
    private let bundle: Bundle

    public init(bundle: Bundle = .main) {
        self.bundle = bundle
    }

    public func clipFileNames() -> [String] {
        guard let path = bundle.resourceURL?.path else { return [] }
        return (try? FileManager.default.contentsOfDirectory(atPath: path)) ?? []
    }

    public func samples(forFileName fileName: String) -> [Float]? {
        guard let url = bundle.resourceURL?.appendingPathComponent(fileName) else { return nil }
        return DrawingClipDecoder.monoSamples(contentsOf: url)
    }
}

enum DrawingClipDecoder {
    private static let conversionSlackFrames: AVAudioFrameCount = 1024

    static func monoSamples(contentsOf url: URL) -> [Float]? {
        guard let file = try? AVAudioFile(forReading: url),
              let target = AVAudioFormat(standardFormatWithSampleRate: DrawingMixerConstants.sampleRate, channels: 1),
              let source = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)),
              (try? file.read(into: source)) != nil
        else { return nil }
        if file.processingFormat.sampleRate == target.sampleRate, file.processingFormat.channelCount == 1 {
            return copy(source)
        }
        return convert(source, to: target).flatMap(copy)
    }

    private static func convert(_ source: AVAudioPCMBuffer, to target: AVAudioFormat) -> AVAudioPCMBuffer? {
        let ratio = target.sampleRate / source.format.sampleRate
        let capacity = AVAudioFrameCount((Double(source.frameLength) * ratio).rounded(.up)) + conversionSlackFrames
        guard let converter = AVAudioConverter(from: source.format, to: target),
              let result = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity)
        else { return nil }
        var didSupplyInput = false
        var conversionError: NSError?
        let status = converter.convert(to: result, error: &conversionError) { _, inputStatus in
            if didSupplyInput {
                inputStatus.pointee = .endOfStream
                return nil
            }
            didSupplyInput = true
            inputStatus.pointee = .haveData
            return source
        }
        return status == .error ? nil : result
    }

    private static func copy(_ buffer: AVAudioPCMBuffer) -> [Float]? {
        guard let channel = buffer.floatChannelData else { return nil }
        return Array(UnsafeBufferPointer(start: channel[0], count: Int(buffer.frameLength)))
    }
}
