import AVFoundation
import Foundation
import Testing
import VoiceKit
@testable import CompanionApp

/// Found live: a library voice's published sample is compressed audio, and the preview store keeps WAV only.
@Suite struct VoiceSampleWAVTests {
    private func compressedTone(seconds: Double, rate: Double) throws -> Data {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("tone-\(UUID().uuidString).m4a")
        defer { try? FileManager.default.removeItem(at: url) }
        let settings: [String: Any] = [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: rate, AVNumberOfChannelsKey: 2]
        do {
            let file = try AVAudioFile(forWriting: url, settings: settings)
            let format = file.processingFormat
            let frames = AVAudioFrameCount(seconds * rate)
            let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames))
            buffer.frameLength = frames
            let channels = try #require(buffer.floatChannelData)
            for channel in 0..<Int(format.channelCount) {
                for frame in 0..<Int(frames) { channels[channel][frame] = Float(sin(2 * Double.pi * 440 * Double(frame) / rate)) * 0.5 }
            }
            try file.write(from: buffer)
        }
        return try Data(contentsOf: url)
    }

    @Test func aWAVSampleIsKeptAsItIs() {
        let wav = VoiceWAV.file(pcm16: Data(repeating: 1, count: 480))
        #expect(VoiceSampleWAV.wav(from: wav) == wav)
    }

    @Test func aCompressedSampleBecomesAMonoWAVAtItsOwnRate() throws {
        let compressed = try compressedTone(seconds: 0.5, rate: 44_100)
        #expect(!compressed.starts(with: Array("RIFF".utf8)))
        let wav = try #require(VoiceSampleWAV.wav(from: compressed))
        #expect(wav.starts(with: Array("RIFF".utf8)))
        let rate = wav.subdata(in: 24..<28).withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }
        let channels = wav.subdata(in: 22..<24).withUnsafeBytes { $0.loadUnaligned(as: UInt16.self) }
        #expect(UInt32(littleEndian: rate) == 44_100)
        #expect(UInt16(littleEndian: channels) == 1)
        // About half a second of 16-bit mono sound, and not silence.
        let samples = (wav.count - 44) / 2
        #expect(samples > 18_000 && samples < 26_000)
        #expect(wav.dropFirst(44).contains { $0 != 0 })
    }

    @Test func soundThisMacCannotReadGivesNothing() {
        #expect(VoiceSampleWAV.wav(from: Data()) == nil)
        #expect(VoiceSampleWAV.wav(from: Data("not audio at all".utf8)) == nil)
    }
}
