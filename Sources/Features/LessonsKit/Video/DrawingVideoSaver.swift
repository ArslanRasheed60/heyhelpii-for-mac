@preconcurrency import AVFoundation

/// Puts the finished video in Downloads, with the soundtrack under it when there is one.
public struct DrawingVideoSaver: Sendable {
    private let downloadsDirectory: @Sendable () -> URL?
    private let log: LessonLog

    public init(
        downloadsDirectory: @escaping @Sendable () -> URL? = {
            FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
        },
        log: @escaping LessonLog = LessonLogging.system
    ) {
        self.downloadsDirectory = downloadsDirectory
        self.log = log
    }

    /// The saved file, or nil. The temporary video and soundtrack are removed either way.
    public func save(video: URL, soundtrack: URL?, title: String) async -> URL? {
        defer {
            try? FileManager.default.removeItem(at: video)
            if let soundtrack {
                try? FileManager.default.removeItem(at: soundtrack)
            }
        }
        guard let downloads = downloadsDirectory() else { return nil }
        let name = DrawingVideoFileName.unique(baseName: DrawingVideoFileName.baseName(title: title)) {
            FileManager.default.fileExists(atPath: downloads.appendingPathComponent($0).path)
        }
        let destination = downloads.appendingPathComponent(name)

        if let soundtrack, FileManager.default.fileExists(atPath: soundtrack.path) {
            return await export(video: video, soundtrack: soundtrack, to: destination)
        }
        do {
            try FileManager.default.copyItem(at: video, to: destination)
            return destination
        } catch {
            return nil
        }
    }

    /// Video track over its whole length, audio track as far as both reach.
    private func export(video: URL, soundtrack: URL, to destination: URL) async -> URL? {
        let composition = AVMutableComposition()
        let videoAsset = AVURLAsset(url: video)
        guard let videoTrack = try? await videoAsset.loadTracks(withMediaType: .video).first,
              let videoDuration = try? await videoAsset.load(.duration),
              let compositionVideo = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid),
              (try? compositionVideo.insertTimeRange(CMTimeRange(start: .zero, duration: videoDuration), of: videoTrack, at: .zero)) != nil
        else { return nil }

        do {
            let audioAsset = AVURLAsset(url: soundtrack)
            if let audioTrack = try await audioAsset.loadTracks(withMediaType: .audio).first,
               let compositionAudio = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) {
                let audioDuration = try await audioAsset.load(.duration)
                let range = CMTimeRange(start: .zero, duration: CMTimeMinimum(audioDuration, videoDuration))
                try compositionAudio.insertTimeRange(range, of: audioTrack, at: .zero)
            }
        } catch {
            // The picture still saves.
            log("drawing video: voice track not added: \(error)")
        }

        guard let session = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetHighestQuality) else { return nil }
        session.outputURL = destination
        session.outputFileType = .mp4
        session.shouldOptimizeForNetworkUse = true
        let box = LessonExportSessionBox(session: session)
        await withTaskCancellationHandler {
            await box.session.export()
        } onCancel: {
            box.session.cancelExport()
        }
        return session.status == .completed ? destination : nil
    }
}

/// `ExportSessionBox`: lets the cancellation handler reach the session.
private struct LessonExportSessionBox: @unchecked Sendable {
    let session: AVAssetExportSession
}
