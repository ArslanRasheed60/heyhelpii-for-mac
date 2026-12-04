@preconcurrency import AVFoundation
import HelpiiSound

/// The audio under a drawing video: the voice plus the sounds the drawing scheduled while recording.
public struct DrawingSoundtrackBuilder: Sendable {
    public static let sampleRate = 48_000.0

    /// Offline mix of captured sounds, on the sounds' own host clock. Provided by `HelpiiSound`.
    public typealias SoundRenderer = @Sendable (_ items: [DrawingSoundItem], _ startTime: TimeInterval, _ duration: TimeInterval) -> [Float]

    private let renderSounds: SoundRenderer
    private let temporaryDirectory: URL
    private let log: LessonLog

    public init(
        renderSounds: @escaping SoundRenderer,
        temporaryDirectory: URL = FileManager.default.temporaryDirectory,
        log: @escaping LessonLog = LessonLogging.system
    ) {
        self.renderSounds = renderSounds
        self.temporaryDirectory = temporaryDirectory
        self.log = log
    }

    /// The default renderer: `DrawingSoundOfflineMix` over the app's clip files.
    public static func clipRenderer(clipSource: any DrawingClipSource = BundleDrawingClipSource()) -> SoundRenderer {
        { items, startTime, duration in
            let bank = DrawingClipBank(fileNames: clipSource.clipFileNames(), load: clipSource.samples(forFileName:))
            var random = SystemRandomNumberGenerator()
            return DrawingSoundOfflineMix.render(items: items, startTime: startTime, duration: duration, bank: bank, using: &random)
        }
    }

    public static func temporaryURL(in directory: URL, id: UUID = UUID()) -> URL {
        directory.appendingPathComponent("helpii-drawing-sound-\(id.uuidString).caf")
    }

    /// nil when neither voice nor sounds contributed, or when the file can't be written. Both leave the video silent.
    public func build(sounds: [DrawingSoundItem], startTime: TimeInterval, duration: Double, narrationURL: URL?) -> URL? {
        var mix = [Float](repeating: 0, count: max(0, Int(duration * Self.sampleRate)))
        var contributed = false

        if let narrationURL, FileManager.default.fileExists(atPath: narrationURL.path),
           let voice = Self.readMono(url: narrationURL) {
            Self.add(voice, into: &mix)
            contributed = true
        }
        if !sounds.isEmpty {
            Self.add(renderSounds(sounds, startTime, duration), into: &mix)
            contributed = true
        }
        guard contributed else { return nil }

        do {
            return try write(mix)
        } catch {
            log("drawing video: soundtrack not written: \(error)")
            return nil
        }
    }

    public static func add(_ source: [Float], into mix: inout [Float]) {
        for index in 0..<min(source.count, mix.count) {
            mix[index] += source[index]
        }
    }

    /// The file as 48 kHz mono float, whatever it was recorded at.
    public static func readMono(url: URL) -> [Float]? {
        guard let file = try? AVAudioFile(forReading: url),
              let target = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1),
              let input = readWhole(file)
        else { return nil }
        if file.processingFormat == target {
            return samples(of: input)
        }
        guard let converter = AVAudioConverter(from: file.processingFormat, to: target) else { return nil }
        let ratio = sampleRate / file.processingFormat.sampleRate
        let capacity = AVAudioFrameCount((Double(input.frameLength) * ratio).rounded(.up)) + 1024
        guard let output = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity) else { return nil }
        let source = LessonAudioBufferBox(buffer: input)
        let delivered = LessonFlag()
        var conversionError: NSError?
        let status = converter.convert(to: output, error: &conversionError) { _, inputStatus in
            if delivered.isSet {
                inputStatus.pointee = .endOfStream
                return nil
            }
            delivered.set()
            inputStatus.pointee = .haveData
            return source.buffer
        }
        guard status != .error else { return nil }
        return samples(of: output)
    }

    /// One `read` can stop short of the end of the file, so this keeps going until the file is used up.
    private static func readWhole(_ file: AVAudioFile) -> AVAudioPCMBuffer? {
        let capacity = AVAudioFrameCount(file.length)
        guard let whole = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: capacity),
              let part = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: capacity),
              let wholeChannels = whole.floatChannelData,
              let partChannels = part.floatChannelData
        else { return nil }
        let channelCount = Int(file.processingFormat.channelCount)
        while file.framePosition < file.length {
            guard (try? file.read(into: part)) != nil, part.frameLength > 0 else { break }
            let offset = Int(whole.frameLength)
            for channel in 0..<channelCount {
                (wholeChannels[channel] + offset).update(from: partChannels[channel], count: Int(part.frameLength))
            }
            whole.frameLength += part.frameLength
        }
        return whole
    }

    private static func samples(of buffer: AVAudioPCMBuffer) -> [Float]? {
        guard let channel = buffer.floatChannelData?[0] else { return nil }
        return Array(UnsafeBufferPointer(start: channel, count: Int(buffer.frameLength)))
    }

    /// Clamped to ±1 into a standard-format buffer, written with the format's own settings.
    private func write(_ mix: [Float]) throws -> URL {
        guard let format = AVAudioFormat(standardFormatWithSampleRate: Self.sampleRate, channels: 1),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(mix.count)),
              let channel = buffer.floatChannelData?[0]
        else { throw DrawingVideoError.writerFailed }
        buffer.frameLength = AVAudioFrameCount(mix.count)
        for (index, sample) in mix.enumerated() {
            channel[index] = max(-1, min(1, sample))
        }
        let url = Self.temporaryURL(in: temporaryDirectory)
        let file = try AVAudioFile(forWriting: url, settings: format.settings)
        try file.write(from: buffer)
        return url
    }
}

private struct LessonAudioBufferBox: @unchecked Sendable {
    let buffer: AVAudioPCMBuffer
}

private final class LessonFlag: @unchecked Sendable {
    private(set) var isSet = false

    func set() {
        isSet = true
    }
}
