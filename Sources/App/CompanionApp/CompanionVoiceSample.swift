import AVFoundation
import Foundation
import VoiceKit

/// Found live: a library voice's published sample is usually an MP3, and the preview store keeps WAV files only, so the
/// sample was dropped and nothing played. A sample that is not a WAV already is decoded on this Mac and returned as
/// 16-bit mono WAV at its own rate. Audio this Mac cannot read gives nil, and the caller goes on as it did with no
/// sample.
enum VoiceSampleWAV {
    static func wav(from data: Data) -> Data? {
        guard !data.isEmpty else { return nil }
        if data.starts(with: Array("RIFF".utf8)) { return data }
        // The system picks its reader from the file's ending, so each common kind is tried in turn.
        for ending in ["mp3", "m4a", "aac", "flac", "caf"] {
            if let wav = decoded(data, ending: ending) { return wav }
        }
        return nil
    }

    private static func decoded(_ data: Data, ending: String) -> Data? {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("voice-sample-\(UUID().uuidString).\(ending)")
        defer { try? FileManager.default.removeItem(at: url) }
        do {
            try data.write(to: url)
            let file = try AVAudioFile(forReading: url)
            let format = file.processingFormat
            guard file.length > 0, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(file.length)) else { return nil }
            try file.read(into: buffer)
            guard let channels = buffer.floatChannelData, buffer.frameLength > 0, format.channelCount > 0 else { return nil }
            let frames = Int(buffer.frameLength)
            let count = Int(format.channelCount)
            var pcm = Data(capacity: frames * 2)
            for frame in 0..<frames {
                var sum: Float = 0
                for channel in 0..<count { sum += channels[channel][frame] }
                let sample = Int16(max(-1, min(1, sum / Float(count))) * Float(Int16.max))
                withUnsafeBytes(of: sample.littleEndian) { pcm.append(contentsOf: $0) }
            }
            return VoiceWAV.file(pcm16: pcm, sampleRate: Int(format.sampleRate))
        } catch {
            return nil
        }
    }
}
