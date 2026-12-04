import Foundation
import CoreGraphics
import ImageIO

@MainActor
public protocol SettleSampling: AnyObject {
    func sample() async throws -> GrayFrame?
}

public enum FrameComparison {
    public static let changedFractionThreshold = 0.005
    public static let drawingActedThreshold = 0.03
    public static let thumbnailMaxPixelSize = 192

    /// Fraction of bytes whose gray value moved by at least 13. Different lengths or empty read 1.0.
    public static func diff(_ a: [UInt8], _ b: [UInt8]) -> Double {
        guard a.count == b.count, !a.isEmpty else { return 1.0 }
        var changed = 0
        for index in a.indices where abs(Int(a[index]) - Int(b[index])) >= 13 { changed += 1 }
        return Double(changed) / Double(a.count)
    }

    public static func grayThumbnail(jpeg: Data) -> GrayFrame? {
        guard let source = CGImageSourceCreateWithData(jpeg as CFData, nil) else { return nil }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                        kCGImageSourceThumbnailMaxPixelSize: thumbnailMaxPixelSize]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return grayFrame(from: image)
    }

    /// Draws into an 8-bit DeviceGray bitmap, bytes per row = width, no alpha.
    public static func grayFrame(from image: CGImage) -> GrayFrame? {
        let width = image.width, height = image.height
        guard width > 0, height > 0 else { return nil }
        var bytes = [UInt8](repeating: 0, count: width * height)
        let drawn = bytes.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(),
                                          bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return drawn ? GrayFrame(width: width, height: height, bytes: bytes) : nil
    }

    /// Thresholds: 0.005 for turn screen dedupe, 0.03 for the drawing "acted" test.
    public static func isSameFrame(threshold: Double, jpegA: Data, jpegB: Data) -> Bool {
        guard let a = grayThumbnail(jpeg: jpegA), let b = grayThumbnail(jpeg: jpegB),
              a.width == b.width, a.height == b.height else { return false }
        return diff(a.bytes, b.bytes) <= threshold
    }
}

/// Fallback delays by caller.
public enum SettleFallback {
    public static let takeoverBatch = 0.6
    public static let drawingNoteUserActed = 0.6
    public static let eightHundredCallers = 0.8
    public static let guidedFollowUp = 0.9
}

/// Settle wait: waits until the screen stops changing. Swallows sampler and sleep errors.
@MainActor
public struct ScreenSettleWait {
    public static let capSeconds = 4.0
    public static let minimumWhenUnchanged = 1.5
    public static let firstGapSeconds = 0.25
    public static let intervalSeconds = 0.15
    public static let stableSamples = 2

    public enum Outcome: Equatable, Sendable {
        case samplerUnavailable, cancelled, capReached(samples: Int), sampleFailed, settled(samples: Int, changed: Bool)
    }

    private let clock: SystemClock
    private let log: ContextLog
    public init(clock: SystemClock, log: @escaping ContextLog = SystemContextLog.none) {
        self.clock = clock
        self.log = log
    }

    @discardableResult
    public func wait(fallbackDelay: Double, makeSampler: () async throws -> SettleSampling?) async -> Outcome {
        let start = clock.now()
        guard let sampler = try? await makeSampler(), let baseline = try? await sampler.sample() else {
            try? await clock.sleep(seconds: fallbackDelay)
            return .samplerUnavailable
        }
        do { try await clock.sleep(seconds: Self.firstGapSeconds) } catch { return .cancelled }
        var previous = baseline
        var stable = 0, count = 0, changed = false
        while true {
            if Task.isCancelled { return .cancelled }
            let elapsed = clock.now().timeIntervalSince(start)
            if elapsed >= Self.capSeconds {
                log("Settle", "🎯 Guided follow-up: screen still changing at the 4.0s cap (\(count) samples) — capturing anyway")
                return .capReached(samples: count)
            }
            guard let frame = try? await sampler.sample() else {
                let remaining = fallbackDelay - max(0, clock.now().timeIntervalSince(start))
                if remaining > 0 { try? await clock.sleep(seconds: remaining) }
                return .sampleFailed
            }
            count += 1
            if FrameComparison.diff(baseline.bytes, frame.bytes) > FrameComparison.changedFractionThreshold { changed = true }
            stable = FrameComparison.diff(previous.bytes, frame.bytes) <= FrameComparison.changedFractionThreshold ? stable + 1 : 0
            previous = frame
            if stable >= Self.stableSamples && (changed || elapsed >= Self.minimumWhenUnchanged) {
                log("Settle", "🎯 Guided follow-up: screen settled after \(Int(elapsed * 1000))ms (\(count) samples, changed=\(changed))")
                return .settled(samples: count, changed: changed)
            }
            do { try await clock.sleep(seconds: Self.intervalSeconds) } catch { return .cancelled }
        }
    }
}
