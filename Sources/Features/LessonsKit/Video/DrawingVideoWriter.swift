@preconcurrency import AVFoundation
import CoreMedia
import CoreVideo

public enum DrawingVideoError: Error, Equatable {
    case windowNotCapturable
    case writerFailed
}

/// The H.264 file a recording fills: everything `HelpiiDrawingVideoRecorder` does with frames once they arrive. Not
/// thread-safe by itself; the recorder only touches it on its serial queue.
public final class DrawingVideoWriter: @unchecked Sendable {
    public static let endTimescale: CMTimeScale = 600

    public let outputURL: URL
    public let geometry: DrawingVideoGeometry
    public private(set) var hasStartedSession = false
    public private(set) var lastFrameTime = CMTime.invalid

    private let writer: AVAssetWriter
    private let input: AVAssetWriterInput
    private let adaptor: AVAssetWriterInputPixelBufferAdaptor
    private var playbackStart: CMTime?
    private var lastFrame: CVPixelBuffer?

    /// `canAdd` or `startWriting` false throws `writerFailed`.
    public init(outputURL: URL, geometry: DrawingVideoGeometry) throws {
        self.outputURL = outputURL
        self.geometry = geometry
        do {
            writer = try AVAssetWriter(outputURL: outputURL, fileType: .mp4)
        } catch {
            throw DrawingVideoError.writerFailed
        }
        input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: geometry.width,
            AVVideoHeightKey: geometry.height,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: geometry.averageBitRate,
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
            ],
        ])
        input.expectsMediaDataInRealTime = true
        adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: nil)
        guard writer.canAdd(input) else { throw DrawingVideoError.writerFailed }
        writer.add(input)
        guard writer.startWriting() else { throw DrawingVideoError.writerFailed }
    }

    public var hasPlaybackStart: Bool { playbackStart != nil }

    /// Frames before this host time are dropped.
    public func markPlaybackStart(_ time: CMTime) {
        playbackStart = time
    }

    /// Takes one captured frame. Dropped until playback starts, when incomplete, when earlier than the start, or when
    /// not after the last frame. The first frame kept opens the session at zero.
    @discardableResult
    public func appendFrame(_ frame: CVPixelBuffer, presentationTime: CMTime, isComplete: Bool) -> Bool {
        guard let playbackStart, isComplete else { return false }
        let time = CMTimeSubtract(presentationTime, playbackStart)
        guard CMTimeCompare(time, .zero) >= 0 else { return false }
        if !hasStartedSession {
            writer.startSession(atSourceTime: .zero)
            hasStartedSession = true
        }
        guard input.isReadyForMoreMediaData else { return false }
        guard lastFrame == nil || CMTimeCompare(time, lastFrameTime) > 0 else { return false }
        guard adaptor.append(frame, withPresentationTime: time) else { return false }
        lastFrame = frame
        lastFrameTime = time
        return true
    }

    /// Holds the last frame to the end time, so the video is as long as asked even if the picture stopped changing. nil
    /// when nothing was captured or the file didn't complete.
    public func finish(duration: Double) async -> URL? {
        guard hasStartedSession else {
            writer.cancelWriting()
            return nil
        }
        let lastSeconds = lastFrameTime.isValid ? lastFrameTime.seconds : 0
        let end = CMTime(seconds: max(duration, lastSeconds), preferredTimescale: Self.endTimescale)
        if let lastFrame, !lastFrameTime.isValid || CMTimeCompare(end, lastFrameTime) > 0, input.isReadyForMoreMediaData {
            adaptor.append(lastFrame, withPresentationTime: end)
        }
        input.markAsFinished()
        writer.endSession(atSourceTime: end)
        await writer.finishWriting()
        return writer.status == .completed ? outputURL : nil
    }

    /// The partial file goes too.
    public func cancel() {
        writer.cancelWriting()
        try? FileManager.default.removeItem(at: outputURL)
    }
}
