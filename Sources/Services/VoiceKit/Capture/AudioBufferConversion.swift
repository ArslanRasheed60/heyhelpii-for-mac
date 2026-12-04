import AVFoundation
import CoreMedia
import Foundation

/// Everything voice audio is converted to: PCM16 mono 24 kHz.
public enum VoiceAudioFormat {
    public static func pcm16() -> AVAudioFormat {
        AVAudioFormat(
            commonFormat: .pcmFormatInt16, sampleRate: VoiceAudioMath.sampleRate, channels: 1, interleaved: true)!
    }

    public static func float32() -> AVAudioFormat {
        AVAudioFormat(standardFormatWithSampleRate: VoiceAudioMath.sampleRate, channels: 1)!
    }
}

/// `HelpiiFormatKeyedAudioConverter`: rebuilds its `AVAudioConverter` when the source format changes, with output
/// capacity scaled by the rate ratio plus 32 frames. Not thread safe; each owner keeps it on one queue.
public final class FormatKeyedAudioConverter {
    private let target: AVAudioFormat
    private var converter: AVAudioConverter?
    private var sourceFormat: AVAudioFormat?

    public init(target: AVAudioFormat = VoiceAudioFormat.pcm16()) {
        self.target = target
    }

    public static func outputCapacity(frames: AVAudioFrameCount, sourceRate: Double, targetRate: Double) -> AVAudioFrameCount {
        AVAudioFrameCount((Double(frames) * targetRate / max(1, sourceRate)).rounded(.up)) + 32
    }

    /// `nil` when nothing came out, or the format cannot be converted.
    public func convert(_ buffer: AVAudioPCMBuffer) -> Data? {
        guard buffer.frameLength > 0, let converter = converter(for: buffer.format) else { return nil }
        let capacity = Self.outputCapacity(
            frames: buffer.frameLength, sourceRate: buffer.format.sampleRate, targetRate: target.sampleRate)
        guard let output = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity) else { return nil }
        var supplied = false
        var failure: NSError?
        let status = converter.convert(to: output, error: &failure) { _, outStatus in
            guard !supplied else {
                outStatus.pointee = .noDataNow
                return nil
            }
            supplied = true
            outStatus.pointee = .haveData
            return buffer
        }
        guard status != .error, failure == nil else { return nil }
        return Self.bytes(of: output)
    }

    /// What the resampler still holds at the end of a stream. A synthesized line calls this once.
    public func finish() -> Data? {
        guard let converter, let output = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: 4_096) else { return nil }
        var failure: NSError?
        let status = converter.convert(to: output, error: &failure) { _, outStatus in
            outStatus.pointee = .endOfStream
            return nil
        }
        converter.reset()
        guard status != .error, failure == nil else { return nil }
        return Self.bytes(of: output)
    }

    public func reset() {
        converter?.reset()
    }

    private func converter(for format: AVAudioFormat) -> AVAudioConverter? {
        if let converter, let sourceFormat, sourceFormat.isEqual(format) { return converter }
        sourceFormat = format
        converter = AVAudioConverter(from: format, to: target)
        return converter
    }

    private static func bytes(of buffer: AVAudioPCMBuffer) -> Data? {
        guard buffer.frameLength > 0, let channel = buffer.int16ChannelData?[0] else { return nil }
        return Data(bytes: channel, count: Int(buffer.frameLength) * VoiceAudioMath.bytesPerFrame)
    }
}

/// Reads a capture sample buffer into a PCM buffer. Pure Core Media, so tests can build their own sample buffers.
public enum CaptureSampleBufferReader {
    public static func pcmBuffer(from sampleBuffer: CMSampleBuffer) -> AVAudioPCMBuffer? {
        guard let description = CMSampleBufferGetFormatDescription(sampleBuffer) else { return nil }
        let format = AVAudioFormat(cmAudioFormatDescription: description)
        let frames = AVAudioFrameCount(CMSampleBufferGetNumSamples(sampleBuffer))
        guard frames > 0, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames) else { return nil }
        buffer.frameLength = frames
        let status = CMSampleBufferCopyPCMDataIntoAudioBufferList(
            sampleBuffer, at: 0, frameCount: Int32(frames), into: buffer.mutableAudioBufferList)
        return status == noErr ? buffer : nil
    }
}

/// A PCM16 chunk as a buffer the recognizer and the player accept.
public enum VoicePCMBuffers {
    public static func float32Buffer(pcm16 data: Data) -> AVAudioPCMBuffer? {
        let samples = VoiceAudioMath.floatSamples(pcm16: data)
        guard !samples.isEmpty,
            let buffer = AVAudioPCMBuffer(
                pcmFormat: VoiceAudioFormat.float32(), frameCapacity: AVAudioFrameCount(samples.count)),
            let channel = buffer.floatChannelData?[0]
        else { return nil }
        samples.withUnsafeBufferPointer { channel.update(from: $0.baseAddress!, count: samples.count) }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        return buffer
    }
}
