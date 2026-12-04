import Foundation

/// How loudness and pitch follow the pen.
public struct PenSpeedResponse: Sendable, Equatable {
    /// Multiplies the texture gain to give the target envelope.
    public let loudness: Double
    public let rate: Double

    public init(pointsPerSecond speed: Double) {
        let s = min(1.6, speed / 700)
        loudness = min(1.2, pow(s, 0.55))
        rate = 0.86 + 0.24 * min(1.2, s)
    }
}

public enum DrawingMixerConstants {
    public static let sampleRate = 48_000.0
    public static let secondsPerSample = 1.0 / 48_000

    // Voices and render.
    public static let maximumVoices = 48
    public static let controlPeriodSamples = 32
    public static let masterGain: Float = 0.9
    public static let attackCoefficient: Float = 0.02
    public static let releaseCoefficient: Float = 0.004
    /// A stopped event's gain falls by this factor each sample.
    public static let stoppedEventDecay: Float = 0.995
    /// Below this a stopping voice counts as silent.
    public static let silenceThreshold: Float = 0.0005
    public static let minimumControlSpan = 0.001

    // Scheduling and lifecycle.
    /// A voice this far past begin + max(duration, 4) is dropped even if it never finished.
    public static let staleVoiceGrace = 1.0
    public static let staleVoiceMinimumLife = 4.0
    /// An event this late is skipped rather than played.
    public static let lateEventTolerance = 0.1
    /// Scheduling keeps the output alive this long past a voice's end.
    public static let activityTail = 2.0
    /// The output stops after this long idle, and a route change restarts it only if active within it.
    public static let idleLimit = 20.0
    public static let idleCheckFirst = 5.0
    public static let idleCheckInterval = 5.0
    /// Offline mixes render in blocks of this size.
    public static let offlineBlockSamples = 512
}

/// One playing clip. A stroke voice loops its bed with an envelope following pen speed; an event voice plays once.
public struct DrawingVoice: Sendable, Equatable {
    public var owner: DrawingSoundOwner
    public var clip: Int
    public var beginTime: TimeInterval
    public var duration: TimeInterval
    public var lengthInPoints: Double
    public var timing: UnitBezierTiming
    public var isStroke: Bool
    public var gain: Float
    public var rate: Double
    public var position: Double
    public var envelope: Float = 0
    public var targetEnvelope: Float = 0
    public var blockSamplesLeft = 0
    public var isStopping = false
    public var isFinished = false

    /// Picks a random variant and the voice's initial values. Returns nil when nothing can sound: an unknown id, a
    /// texture with no clips, or a stroke of 0.02 s or less.
    public static func make(
        for item: DrawingSoundItem,
        owner: DrawingSoundOwner,
        bank: DrawingClipBank,
        using random: inout some RandomNumberGenerator
    ) -> DrawingVoice? {
        switch item {
        case let .event(event):
            guard let clip = bank.variants(forEventSoundID: event.soundID)?.randomElement(using: &random) else { return nil }
            return DrawingVoice(
                owner: owner,
                clip: clip,
                beginTime: event.beginTime,
                duration: 0,
                lengthInPoints: 0,
                timing: .linear,
                isStroke: false,
                gain: event.gain * Float.random(in: 0.85...1, using: &random),
                rate: Double.random(in: 0.97...1.03, using: &random),
                position: 0
            )
        case let .stroke(stroke):
            guard stroke.duration > MarkSoundStage.minimumStrokeDuration,
                  let clip = bank.variants(for: stroke.texture)?.randomElement(using: &random)
            else { return nil }
            return DrawingVoice(
                owner: owner,
                clip: clip,
                beginTime: stroke.beginTime,
                duration: stroke.duration,
                lengthInPoints: max(1, stroke.lengthInPoints),
                timing: stroke.timing,
                isStroke: true,
                gain: stroke.texture.gain,
                rate: 1,
                position: Double.random(in: 0..<Double(max(1, bank.clips[clip].count)), using: &random)
            )
        }
    }

    /// Late items are skipped before any voice is made.
    public static func isTooLate(_ item: DrawingSoundItem, now: TimeInterval) -> Bool {
        switch item {
        case let .event(event): now - DrawingMixerConstants.lateEventTolerance >= event.beginTime
        case let .stroke(stroke): now >= stroke.beginTime + stroke.duration
        }
    }

    func isExpired(now: TimeInterval) -> Bool {
        isFinished || beginTime + max(duration, DrawingMixerConstants.staleVoiceMinimumLife) < now - DrawingMixerConstants.staleVoiceGrace
    }

    /// Adds this voice into `output`, whose first sample plays at `startTime`.
    mutating func render(clip: UnsafeBufferPointer<Float>, into output: UnsafeMutableBufferPointer<Float>, startTime: TimeInterval) {
        guard clip.count > 1 else {
            isFinished = true
            return
        }
        if isStroke {
            renderStroke(clip: clip, into: output, startTime: startTime)
        } else {
            renderEvent(clip: clip, into: output, startTime: startTime)
        }
    }

    private mutating func renderEvent(clip: UnsafeBufferPointer<Float>, into output: UnsafeMutableBufferPointer<Float>, startTime: TimeInterval) {
        for i in output.indices {
            if startTime + Double(i) * DrawingMixerConstants.secondsPerSample < beginTime { continue }
            if isStopping {
                if position <= 0 {
                    isFinished = true
                    return
                }
                gain *= DrawingMixerConstants.stoppedEventDecay
                if gain < DrawingMixerConstants.silenceThreshold {
                    isFinished = true
                    return
                }
            }
            let k = Int(position)
            if k + 1 >= clip.count {
                isFinished = true
                return
            }
            let fraction = Float(position - Double(k))
            output[i] += (clip[k] + (clip[k + 1] - clip[k]) * fraction) * gain
            position += rate
        }
    }

    private mutating func renderStroke(clip: UnsafeBufferPointer<Float>, into output: UnsafeMutableBufferPointer<Float>, startTime: TimeInterval) {
        let count = clip.count
        for i in output.indices {
            if blockSamplesLeft < 1 {
                blockSamplesLeft = DrawingMixerConstants.controlPeriodSamples
                if stepControl(at: startTime + Double(i) * DrawingMixerConstants.secondsPerSample) { return }
            }
            blockSamplesLeft -= 1
            guard targetEnvelope > 0 || envelope > DrawingMixerConstants.silenceThreshold else { continue }
            envelope += (targetEnvelope - envelope) * (envelope < targetEnvelope ? DrawingMixerConstants.attackCoefficient : DrawingMixerConstants.releaseCoefficient)
            let k = Int(position) % count
            let next = (k + 1) % count
            let fraction = Float(position - position.rounded(.down))
            output[i] += (clip[k] + (clip[next] - clip[k]) * fraction) * envelope
            position += rate
            if position >= Double(count) { position -= Double(count) }
        }
    }

    /// Returns true when the voice has finished.
    private mutating func stepControl(at time: TimeInterval) -> Bool {
        let span = max(duration, DrawingMixerConstants.minimumControlSpan)
        let progress = (time - beginTime) / span
        if isStopping || progress > 1 {
            targetEnvelope = 0
            if envelope < DrawingMixerConstants.silenceThreshold {
                isFinished = true
                return true
            }
        } else if progress < 0 {
            targetEnvelope = 0
        } else {
            let response = PenSpeedResponse(pointsPerSecond: lengthInPoints * timing.slope(atProgress: progress) / span)
            targetEnvelope = gain * Float(response.loudness)
            rate = response.rate
        }
        return false
    }
}

/// The state behind the real-time lock: voices, clips, output latency and when the output was last wanted.
public struct DrawingMixState: Sendable, Equatable {
    public private(set) var voices: [DrawingVoice] = []
    public private(set) var outputLatency: TimeInterval = 0
    public var clips: [[Float]] = []
    public var lastActiveTime: TimeInterval = 0

    public init() {}

    /// Drops dead voices, then adds what fits under the cap. Activity counts every new voice, even ones the cap refused.
    public mutating func admit(_ newVoices: [DrawingVoice], now: TimeInterval) {
        voices.removeAll { $0.isExpired(now: now) }
        voices += newVoices.prefix(max(0, DrawingMixerConstants.maximumVoices - voices.count))
        let latest = newVoices.map { $0.beginTime + $0.duration + DrawingMixerConstants.activityTail }.max() ?? now
        lastActiveTime = max(lastActiveTime, latest)
    }

    /// Stopping is a fade the render performs, not a removal.
    public mutating func stop(owner: DrawingSoundOwner) {
        for index in voices.indices where voices[index].owner == owner {
            voices[index].isStopping = true
        }
    }

    public mutating func setOutputLatency(_ latency: TimeInterval) {
        outputLatency = latency.isFinite ? max(0, latency) : 0
    }

    /// The idle timer's test. Live voices keep the output up however old `lastActiveTime` is.
    public mutating func shouldStopOutput(now: TimeInterval) -> Bool {
        voices.removeAll { $0.isExpired(now: now) }
        return voices.isEmpty && now - lastActiveTime > DrawingMixerConstants.idleLimit
    }

    public func wasActiveRecently(now: TimeInterval) -> Bool {
        now - lastActiveTime < DrawingMixerConstants.idleLimit
    }

    /// Fills `output` with the mix of every voice, `hostTime` being the time the render callback reported.
    public mutating func render(into output: UnsafeMutableBufferPointer<Float>, hostTime: TimeInterval) {
        output.update(repeating: 0)
        Self.mix(&voices, clips: clips, into: output, startTime: hostTime + outputLatency)
        Self.applyMasterGain(to: output)
    }

    static func mix(_ voices: inout [DrawingVoice], clips: [[Float]], into output: UnsafeMutableBufferPointer<Float>, startTime: TimeInterval) {
        voices.withUnsafeMutableBufferPointer { voices in
            for index in voices.indices where !voices[index].isFinished {
                let clip = voices[index].clip
                guard clips.indices.contains(clip) else {
                    voices[index].isFinished = true
                    continue
                }
                clips[clip].withUnsafeBufferPointer { samples in
                    voices[index].render(clip: samples, into: output, startTime: startTime)
                }
            }
        }
    }

    static func applyMasterGain(to output: UnsafeMutableBufferPointer<Float>) {
        for i in output.indices {
            output[i] = max(-1, min(1, output[i] * DrawingMixerConstants.masterGain))
        }
    }
}

public enum DrawingSoundOfflineMix {
    /// Mixes items into a new buffer for a soundtrack, with no late-drop rules or voice cap.
    public static func render(
        items: [DrawingSoundItem],
        startTime: TimeInterval,
        duration: TimeInterval,
        bank: DrawingClipBank,
        using random: inout some RandomNumberGenerator
    ) -> [Float] {
        let owner = DrawingSoundOwner(rawValue: 0)
        var voices = items.compactMap { DrawingVoice.make(for: $0, owner: owner, bank: bank, using: &random) }
        var samples = [Float](repeating: 0, count: Int(max(0, duration) * DrawingMixerConstants.sampleRate))
        samples.withUnsafeMutableBufferPointer { output in
            var offset = 0
            while offset < output.count {
                let length = min(DrawingMixerConstants.offlineBlockSamples, output.count - offset)
                let block = UnsafeMutableBufferPointer(rebasing: output[offset..<(offset + length)])
                let blockStart = startTime + Double(offset) / DrawingMixerConstants.sampleRate
                DrawingMixState.mix(&voices, clips: bank.clips, into: block, startTime: blockStart)
                offset += length
            }
            DrawingMixState.applyMasterGain(to: output)
        }
        return samples
    }
}
