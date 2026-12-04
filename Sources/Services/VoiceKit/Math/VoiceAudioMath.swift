import Foundation

public enum VoiceAudioMath {
    public static let sampleRate = 24_000.0
    public static let bytesPerFrame = 2
    public static let bytesPerSecond = 48_000.0
    public static let captureChunkBytes = 4_800

    // MARK: Level

    public static let levelGain = 10.2
    public static let levelDecay = 0.72

    public static func level(rms: Double) -> Double {
        min(1, max(0, rms * levelGain))
    }

    /// `clamp(sqrt(mean((s/32768)²)) × 10.2, 0, 1)` over one chunk of little-endian signed 16-bit samples. `nil` when
    /// there is nothing to measure or the result is not finite, which means no update.
    public static func level(pcm16 chunk: Data) -> Double? {
        let frames = chunk.count / bytesPerFrame
        guard frames > 0 else { return nil }
        var sum = 0.0
        chunk.withUnsafeBytes { raw in
            for index in 0..<frames {
                let sample = Int16(littleEndian: raw.loadUnaligned(fromByteOffset: index * bytesPerFrame, as: Int16.self))
                let scaled = Double(sample) / 32768
                sum += scaled * scaled
            }
        }
        let rms = (sum / Double(frames)).squareRoot()
        guard rms.isFinite else { return nil }
        return level(rms: rms)
    }

    /// The value the meter shows: `max(level, previous × 0.72)`.
    public static func decayedLevel(_ level: Double, previous: Double) -> Double {
        max(level, previous * levelDecay)
    }

    public static func seconds(forChunkBytes bytes: Int) -> Double {
        Double(bytes / bytesPerFrame) / sampleRate
    }

    // MARK: Line length

    /// `bytes / 48000`, divided by the rate for a locally time-stretched line.
    public static func lineAudioSeconds(bytes: Int, localRate: Double? = nil) -> Double {
        let seconds = Double(bytes) / bytesPerSecond
        guard let localRate, localRate > 0 else { return seconds }
        return seconds / localRate
    }

    public static func wordCount(_ text: String) -> Int {
        text.split(whereSeparator: \.isWhitespace).count
    }

    public static func lineEstimateSeconds(words: Int) -> Double {
        min(6, max(1.6, 0.8 + 0.28 * Double(words)))
    }

    public static func lineEstimateSeconds(_ text: String) -> Double {
        lineEstimateSeconds(words: wordCount(text))
    }

    public static func textOnlyCaptionSeconds(words: Int) -> Double {
        min(max(0.6, 0.24 * Double(words)), 0.8 * lineEstimateSeconds(words: words))
    }

    public static func textOnlyCaptionSeconds(_ text: String) -> Double {
        textOnlyCaptionSeconds(words: wordCount(text))
    }

    public static func voiceCaptionSeconds(characters: Int, speed: Double) -> Double {
        max(0.8, Double(characters) / (max(0.5, speed) * 14.5))
    }

    public static func voiceCaptionSeconds(_ text: String, speed: Double) -> Double {
        voiceCaptionSeconds(characters: text.count, speed: speed)
    }

    // MARK: Truncation

    /// `frames × 1000 / 24000`, floored at zero.
    public static func playedMilliseconds(playedFrames: Int64) -> Int {
        Int(max(0, playedFrames) * 1000 / Int64(sampleRate))
    }

    public static func receivedMilliseconds(bytes: Int) -> Int {
        bytes / 48
    }

    /// Where a cut answer stopped, in the line's own audio: only when `0 < played < received`.
    public static func truncationEndMilliseconds(playedFrames: Int64, receivedBytes: Int) -> Int? {
        let played = playedMilliseconds(playedFrames: playedFrames)
        guard played > 0, played < receivedMilliseconds(bytes: receivedBytes) else { return nil }
        return played
    }

    // MARK: Line gap

    public static let lineGapBytes = 16_800  // 0.35 s of silence between queued lines
    public static let failedLineSilenceSeconds = 0.3

    public static func silence(seconds: Double) -> Data {
        Data(count: Int(seconds * sampleRate) * bytesPerFrame)
    }

    /// `sample × 3.0517578e-05`, the factor the player uses.
    public static func floatSamples(pcm16 data: Data) -> [Float] {
        let frames = data.count / bytesPerFrame
        return data.withUnsafeBytes { raw in
            (0..<frames).map { index in
                Float(Int16(littleEndian: raw.loadUnaligned(fromByteOffset: index * bytesPerFrame, as: Int16.self)))
                    * 3.0517578e-05
            }
        }
    }

    /// Rounded and clipped float to PCM16 little-endian, for synthesizer buffers that arrive as float.
    public static func pcm16(floatSamples samples: UnsafeBufferPointer<Float>) -> Data {
        var data = Data(count: samples.count * bytesPerFrame)
        data.withUnsafeMutableBytes { raw in
            for (index, sample) in samples.enumerated() {
                let scaled = (Double(sample) * 32768).rounded()
                let clipped = Int16(max(-32768, min(32767, scaled.isFinite ? scaled : 0)))
                raw.storeBytes(of: clipped.littleEndian, toByteOffset: index * bytesPerFrame, as: Int16.self)
            }
        }
        return data
    }
}

/// Local playback rate.
public enum VoicePlaybackRate {
    public static let minimum = 0.5
    public static let maximum = 2.0
    public static let bypassTolerance = 0.01

    public static func clamped(_ rate: Double) -> Double {
        min(maximum, max(minimum, rate))
    }

    public static func isBypassed(_ rate: Double) -> Bool {
        abs(rate - 1) < bypassTolerance
    }
}

/// The meter value on the press path: decays between chunks and resets at press end.
public struct VoiceLevelModel: Sendable, Equatable {
    public private(set) var level = 0.0

    public init() {}

    public mutating func update(_ newLevel: Double) {
        level = VoiceAudioMath.decayedLevel(newLevel, previous: level)
    }

    public mutating func reset() {
        level = 0
    }
}
