import CoreGraphics
import Foundation

/// Injected time. `sleep` throws `CancellationError` when the task is cancelled.
public protocol GuidanceClock: Sendable {
    var now: Date { get }
    func sleep(seconds: TimeInterval) async throws
}

public struct SystemGuidanceClock: GuidanceClock {
    public init() {}
    public var now: Date { Date() }
    public func sleep(seconds: TimeInterval) async throws {
        try await Task.sleep(nanoseconds: UInt64(max(0, seconds) * 1_000_000_000))
    }
}

/// Screen samples for settling. Sample size and metric belong to the conformer. `around` is the completed click.
/// `begin` makes the wait's one sampler.
public protocol GuidedScreenSampling: Sendable {
    associatedtype Sample: Sendable
    func begin(around point: CGPoint) async throws
    func sample(around point: CGPoint) async throws -> Sample
    func difference(_ a: Sample, _ b: Sample) -> Double
}

public extension GuidedScreenSampling {
    func begin(around point: CGPoint) async throws {}
}

/// No frame came back. Takes the same fallback as an error.
public struct GuidedSampleUnavailable: Error {
    public init() {}
}

public struct GuidedSettleResult: Sendable, Equatable {
    public var samples: Int
    public var changed: Bool
    public var elapsed: TimeInterval
    public var hitCap: Bool
    /// Sampling failed and the fallback delay ran.
    public var fellBack: Bool

    public init(samples: Int, changed: Bool, elapsed: TimeInterval, hitCap: Bool, fellBack: Bool = false) {
        self.samples = samples
        self.changed = changed
        self.elapsed = elapsed
        self.hitCap = hitCap
        self.fellBack = fellBack
    }

    public var logLine: String {
        let ms = Int(elapsed * 1000)
        return hitCap
            ? "🎯 Guided follow-up: screen still changing at the 4.0s cap (\(samples) samples) — capturing anyway"
            : "🎯 Guided follow-up: screen settled after \(ms)ms (\(samples) samples, changed=\(changed))"
    }
}

public protocol GuidedScreenSettling: Sendable {
    func settle(around point: CGPoint, fallbackDelay: TimeInterval) async throws -> GuidedSettleResult
}

/// `fallbackDelay` runs only when sampling fails, and those errors are swallowed: the follow-up goes on.
public struct GuidedScreenSettler<Sampling: GuidedScreenSampling>: GuidedScreenSettling {
    public var sampling: Sampling
    public var clock: any GuidanceClock

    public init(sampling: Sampling, clock: any GuidanceClock) {
        self.sampling = sampling
        self.clock = clock
    }

    public func settle(around point: CGPoint, fallbackDelay: TimeInterval) async throws -> GuidedSettleResult {
        let start = clock.now
        func elapsed() -> TimeInterval { clock.now.timeIntervalSince(start) }
        func fallBack(samples: Int, changed: Bool, remaining: TimeInterval) async -> GuidedSettleResult {
            if remaining > 0 { try? await clock.sleep(seconds: remaining) }
            return GuidedSettleResult(samples: samples, changed: changed, elapsed: elapsed(), hitCap: false, fellBack: true)
        }
        let baseline: Sampling.Sample
        do {
            try await sampling.begin(around: point)
            baseline = try await sampling.sample(around: point)
        } catch {
            return await fallBack(samples: 0, changed: false, remaining: fallbackDelay)
        }
        var quiet = GuidedSettleResult(samples: 0, changed: false, elapsed: 0, hitCap: false, fellBack: true)
        do { try await clock.sleep(seconds: GuidanceConstants.settleFirstPause) } catch {
            quiet.elapsed = elapsed()
            return quiet
        }
        var previous = baseline
        var samples = 0
        var stable = 0
        var changed = false
        while true {
            let now = elapsed()
            guard !Task.isCancelled else {
                quiet.samples = samples
                quiet.elapsed = now
                return quiet
            }
            if now >= GuidanceConstants.settleCap {
                return GuidedSettleResult(samples: samples, changed: changed, elapsed: now, hitCap: true)
            }
            let current: Sampling.Sample
            do {
                current = try await sampling.sample(around: point)
            } catch {
                return await fallBack(samples: samples, changed: changed, remaining: fallbackDelay - max(0, elapsed()))
            }
            samples += 1
            if sampling.difference(baseline, current) > GuidanceConstants.settleChangeThreshold { changed = true }
            stable = sampling.difference(previous, current) > GuidanceConstants.settleChangeThreshold ? 0 : stable + 1
            previous = current
            if stable > GuidanceConstants.settleRequiredStableSamplesAbove,
                changed || now >= GuidanceConstants.settleUnchangedMinimum {
                return GuidedSettleResult(samples: samples, changed: changed, elapsed: now, hitCap: false)
            }
            do { try await clock.sleep(seconds: GuidanceConstants.settleSampleInterval) } catch {
                quiet.samples = samples
                quiet.changed = changed
                quiet.elapsed = elapsed()
                return quiet
            }
        }
    }
}
