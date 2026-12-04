@preconcurrency import AVFoundation
import CoreGraphics
import CoreMedia
import ScreenCaptureKit

/// Records the drawing window's stage while the lesson plays through. Behind a protocol so the download flow can be
/// tested without Screen Recording permission.
public protocol DrawingVideoRecording: AnyObject {
    func start(windowID: UInt32, rect: CGRect, scale: CGFloat) async throws
    func markPlaybackStart()
    func finish(duration: Double) async -> URL?
    func cancel()
}

/// ScreenCaptureKit window capture into `DrawingVideoWriter`.
///
/// Needs the Screen Recording grant, so it runs only in the batched live pass. The writer and geometry it relies on
/// are tested offline; this class itself has not run.
public final class HelpiiDrawingVideoRecorder: NSObject, DrawingVideoRecording, SCStreamDelegate, SCStreamOutput, @unchecked Sendable {
    public static let queueLabel = "HeyHelpii.drawing-video"

    private let queue = DispatchQueue(label: HelpiiDrawingVideoRecorder.queueLabel)
    private let log: LessonLog
    private let temporaryDirectory: URL
    private var stream: SCStream?
    private var writer: DrawingVideoWriter?

    public init(temporaryDirectory: URL = FileManager.default.temporaryDirectory, log: @escaping LessonLog = LessonLogging.system) {
        self.temporaryDirectory = temporaryDirectory
        self.log = log
    }

    public static func temporaryVideoURL(in directory: URL, id: UUID = UUID()) -> URL {
        directory.appendingPathComponent("helpii-drawing-\(id.uuidString).mp4")
    }

    public func start(windowID: UInt32, rect: CGRect, scale: CGFloat) async throws {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let window = content.windows.first(where: { $0.windowID == windowID }) else {
            throw DrawingVideoError.windowNotCapturable
        }
        let geometry = DrawingVideoGeometry(rect: rect, scale: scale)
        let writer = try DrawingVideoWriter(outputURL: Self.temporaryVideoURL(in: temporaryDirectory), geometry: geometry)
        self.writer = writer

        let filter = SCContentFilter(desktopIndependentWindow: window)
        let configuration = SCStreamConfiguration()
        configuration.width = geometry.width
        configuration.height = geometry.height
        configuration.sourceRect = rect
        configuration.minimumFrameInterval = CMTime(value: 1, timescale: DrawingVideoGeometry.framesPerSecond)
        configuration.pixelFormat = kCVPixelFormatType_32BGRA
        configuration.showsCursor = false
        configuration.ignoreShadowsSingleWindow = true
        configuration.queueDepth = DrawingVideoGeometry.queueDepth

        let stream = SCStream(filter: filter, configuration: configuration, delegate: self)
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
        try await stream.startCapture()
        self.stream = stream
    }

    public func markPlaybackStart() {
        let time = CMClockGetTime(CMClockGetHostTimeClock())
        queue.async { [self] in
            writer?.markPlaybackStart(time)
        }
    }

    public func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, let writer, let frame = sampleBuffer.imageBuffer else { return }
        writer.appendFrame(frame, presentationTime: sampleBuffer.presentationTimeStamp, isComplete: Self.isComplete(sampleBuffer))
    }

    private static func isComplete(_ sampleBuffer: CMSampleBuffer) -> Bool {
        guard let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
              let raw = attachments.first?[.status] as? Int,
              let status = SCFrameStatus(rawValue: raw)
        else { return false }
        return status == .complete
    }

    public func stream(_ stream: SCStream, didStopWithError error: Error) {
        log("drawing video: capture ended: \(error)")
    }

    public func finish(duration: Double) async -> URL? {
        try? await stream?.stopCapture()
        stream = nil
        guard let writer else { return nil }
        // The queue is where frames are written, so finishing there can't race a late frame.
        return await withCheckedContinuation { continuation in
            queue.async {
                Task {
                    continuation.resume(returning: await writer.finish(duration: duration))
                }
            }
        }
    }

    public func cancel() {
        let stream = stream
        self.stream = nil
        Task.detached {
            try? await stream?.stopCapture()
        }
        queue.async { [self] in
            writer?.cancel()
            writer = nil
        }
    }
}
