import AudioToolbox
import Foundation

/// `narration.caf`: 16-bit signed, packed, mono LPCM.
public enum LessonNarrationFile {
    public static func format(sampleRate: Double) -> AudioStreamBasicDescription {
        AudioStreamBasicDescription(
            mSampleRate: sampleRate,
            mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked,
            mBytesPerPacket: 2,
            mFramesPerPacket: 1,
            mBytesPerFrame: 2,
            mChannelsPerFrame: 1,
            mBitsPerChannel: 16,
            mReserved: 0
        )
    }

    /// An `OSStatus` failure throws an `NSOSStatusErrorDomain` error.
    public static func write(samples: [Int16], sampleRate: Double, to url: URL) throws {
        var description = format(sampleRate: sampleRate)
        var file: AudioFileID?
        try check(AudioFileCreateWithURL(url as CFURL, kAudioFileCAFType, &description, .eraseFile, &file))
        guard let file else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(kAudioFileUnspecifiedError)) }
        defer { AudioFileClose(file) }
        var byteCount = UInt32(samples.count * MemoryLayout<Int16>.size)
        try samples.withUnsafeBytes { bytes in
            guard let base = bytes.baseAddress else { return }
            try check(AudioFileWriteBytes(file, false, 0, &byteCount, base))
        }
    }

    private static func check(_ status: OSStatus) throws {
        guard status == noErr else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
    }
}
