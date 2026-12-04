import CoreGraphics
import Foundation

/// A source of small grayscale samples of a screen around a point. Returns nil when none can be taken.
@MainActor
public protocol ScreenSettleSampling: AnyObject {
    /// Opens sampling near `point` (AppKit global). nil or a throw means no sampling is possible.
    func openSampler(around point: CGPoint) async throws -> (any ScreenSettleSampler)?
}

@MainActor
public protocol ScreenSettleSampler: AnyObject {
    func nextSample() async -> [UInt8]?
}

/// Waits for the screen to stop changing after a batch: two quiet samples in a row, and either a change was seen or 1.5
/// s passed; never past 4.0 s.
@MainActor
public final class ScreenSettleWaiter {
    public nonisolated static let firstSamplePause: TimeInterval = 0.25
    public nonisolated static let samplePause: TimeInterval = 0.15
    public nonisolated static let unchangedGiveUp: TimeInterval = 1.5
    public nonisolated static let cap: TimeInterval = 4.0
    public nonisolated static let changedFractionThreshold = 0.005
    public nonisolated static let byteDifferenceThreshold = 13

    private let sampling: (any ScreenSettleSampling)?
    private let clock: any TakeoverClock

    public init(sampling: (any ScreenSettleSampling)?, clock: any TakeoverClock) {
        self.sampling = sampling
        self.clock = clock
    }

    /// Fraction of bytes that differ by at least 13 levels. Samples that cannot be compared count as fully changed.
    public nonisolated static func changedFraction(_ a: [UInt8], _ b: [UInt8]) -> Double {
        guard a.count == b.count, !a.isEmpty else { return 1 }
        var changed = 0
        for index in a.indices where abs(Int(a[index]) - Int(b[index])) >= byteDifferenceThreshold {
            changed += 1
        }
        return Double(changed) / Double(a.count)
    }

    public func waitForScreenToSettle(around point: CGPoint, minimumDelay: TimeInterval) async {
        let started = clock.now
        let sampler = try? await sampling?.openSampler(around: point)
        guard let sampler, let first = await sampler.nextSample() else {
            try? await clock.sleep(seconds: minimumDelay)
            return
        }
        try? await clock.sleep(seconds: Self.firstSamplePause)

        var previous = first
        var quietSamples = 0
        var changed = false
        while !Task.isCancelled {
            let elapsed = clock.now.timeIntervalSince(started)
            if elapsed >= Self.cap { return }
            guard let sample = await sampler.nextSample() else {
                let remaining = minimumDelay - clock.now.timeIntervalSince(started)
                if remaining > 0 { try? await clock.sleep(seconds: remaining) }
                return
            }
            if Self.changedFraction(first, sample) > Self.changedFractionThreshold { changed = true }
            quietSamples = Self.changedFraction(previous, sample) > Self.changedFractionThreshold ? 0 : quietSamples + 1
            previous = sample
            if quietSamples > 1, changed || elapsed >= Self.unchangedGiveUp { return }
            try? await clock.sleep(seconds: Self.samplePause)
        }
    }
}
