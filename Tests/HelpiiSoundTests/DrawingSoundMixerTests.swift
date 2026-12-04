import Foundation
import Testing
@testable import HelpiiSound

private let owner = DrawingSoundOwner(rawValue: 1)
private let sampleTime = 1.0 / 48_000

private func eventVoice(clip: Int = 0, begin: Double = 0, gain: Float = 1, rate: Double = 1, position: Double = 0) -> DrawingVoice {
    DrawingVoice(owner: owner, clip: clip, beginTime: begin, duration: 0, lengthInPoints: 0, timing: .linear, isStroke: false, gain: gain, rate: rate, position: position)
}

private func strokeVoice(clip: Int = 0, begin: Double = 0, duration: Double = 1, pointsPerSecond: Double = 700, gain: Float = 1, position: Double = 0, timing: UnitBezierTiming = .linear) -> DrawingVoice {
    DrawingVoice(owner: owner, clip: clip, beginTime: begin, duration: duration, lengthInPoints: pointsPerSecond * duration, timing: timing, isStroke: true, gain: gain, rate: 1, position: position)
}

/// Adds a voice into a fresh buffer. No master gain: that belongs to the mix state.
private func render(_ voice: inout DrawingVoice, clip: [Float], frames: Int, start: Double = 0) -> [Float] {
    var output = [Float](repeating: 0, count: frames)
    clip.withUnsafeBufferPointer { samples in
        output.withUnsafeMutableBufferPointer { voice.render(clip: samples, into: $0, startTime: start) }
    }
    return output
}

private func mixRender(_ state: inout DrawingMixState, frames: Int, hostTime: Double) -> [Float] {
    var output = [Float](repeating: 99, count: frames)
    output.withUnsafeMutableBufferPointer { state.render(into: $0, hostTime: hostTime) }
    return output
}

@Suite("Pen speed response")
struct PenSpeedResponseTests {
    @Test("Speed table", arguments: [
        (50.0, 0.234, 0.877, 0.351, 0.340, 0.293, 0.211),
        (100, 0.343, 0.894, 0.514, 0.497, 0.429, 0.309),
        (200, 0.502, 0.929, 0.753, 0.728, 0.628, 0.452),
        (350, 0.683, 0.980, 1.025, 0.990, 0.854, 0.615),
        (500, 0.831, 1.031, 1.247, 1.205, 1.039, 0.748),
        (700, 1.000, 1.100, 1.500, 1.450, 1.250, 0.900),
        (840, 1.105, 1.148, 1.658, 1.603, 1.382, 0.995),
        (975, 1.200, 1.148, 1.800, 1.740, 1.500, 1.080),
        (4000, 1.200, 1.148, 1.800, 1.740, 1.500, 1.080),
    ])
    func table(speed: Double, loudness: Double, pitch: Double, felt: Double, pencil: Double, writing: Double, eraser: Double) {
        let response = PenSpeedResponse(pointsPerSecond: speed)
        #expect(isClose(response.loudness, loudness, within: 0.0006))
        #expect(isClose(response.rate, pitch, within: 0.0006))
        for (texture, envelope) in [(DrawingSoundTexture.felt, felt), (.pencil, pencil), (.writing, writing), (.eraser, eraser)] {
            #expect(isClose(Double(texture.gain) * response.loudness, envelope, within: 0.0011))
        }
    }

    @Test("A stationary pen is silent at the lowest pitch")
    func stationary() {
        let response = PenSpeedResponse(pointsPerSecond: 0)
        #expect(response.loudness == 0)
        #expect(response.rate == 0.86)
    }
}

@Suite("Bezier slope")
struct UnitBezierTimingTests {
    @Test("Linear timing has slope 1 inside the stroke", arguments: [0.01, 0.1, 0.25, 0.5, 0.9, 0.99])
    func linear(progress: Double) {
        #expect(isClose(UnitBezierTiming.linear.slope(atProgress: progress), 1, within: 1e-3))
    }

    @Test("At the exact ends of (0,0,1,1) dX/du is 0, so the slope formula gives 0", arguments: [0.0, 1.0])
    func linearEnds(progress: Double) {
        #expect(UnitBezierTiming.linear.slope(atProgress: progress) == 0)
    }

    @Test("Control points on the diagonal are the identity")
    func diagonal() {
        let timing = UnitBezierTiming(x1: 1.0 / 3, y1: 1.0 / 3, x2: 2.0 / 3, y2: 2.0 / 3)
        for progress in stride(from: 0.0, through: 1.0, by: 0.125) {
            #expect(isClose(timing.slope(atProgress: progress), 1, within: 1e-9))
        }
    }

    @Test("A known curve agrees with a numeric derivative", arguments: [0.2, 0.35, 0.5, 0.65, 0.8])
    func knownCurve(progress: Double) {
        let timing = UnitBezierTiming(x1: 0.42, y1: 0, x2: 0.58, y2: 1)
        #expect(isClose(timing.slope(atProgress: progress), numericSlope(timing, at: progress), within: 1e-3))
    }

    @Test("By symmetry the ease-in-out slope at 0.5 is its peak, and the value is known")
    func easeInOutMiddle() {
        // By hand at u = 0.5: dx/du = 3(0.25)(0.42) + 6(0.25)(0.16) + 3(0.25)(0.42) = 0.87, dy/du = 6(0.25)(1) = 1.5.
        let timing = UnitBezierTiming(x1: 0.42, y1: 0, x2: 0.58, y2: 1)
        #expect(isClose(timing.slope(atProgress: 0.5), 1.5 / 0.87, within: 1e-9))
    }

    @Test("Endpoints use the end tangents")
    func endpoints() {
        let timing = UnitBezierTiming(x1: 0.2, y1: 0.6, x2: 0.8, y2: 0.4)
        #expect(isClose(timing.slope(atProgress: 0), 0.6 / 0.2, within: 1e-9))
        #expect(isClose(timing.slope(atProgress: 1), (1 - 0.4) / (1 - 0.8), within: 1e-9))
    }

    @Test("A flat dX/du stops Newton and divides by 0.001")
    func flatX() {
        // x1 = x2 = 0 gives x(u) = u³, so dx/du is 0 at u = 0.
        let timing = UnitBezierTiming(x1: 0, y1: 0.5, x2: 0, y2: 0.5)
        #expect(isClose(timing.slope(atProgress: 0), 3 * 0.5 / 0.001, within: 1e-6))
    }

    @Test("Newton stops where dX/du is under 1e-6, rather than leaping away")
    func newtonStopsEarly() {
        // x(u) = u³, so at u = 1e-4 dX/du is 3e-8. The slope is taken right there.
        let timing = UnitBezierTiming(x1: 0, y1: 0.5, x2: 0, y2: 0.5)
        let u = 1e-4
        let dydu = 3 * (1 - u) * (1 - u) * 0.5 + 3 * u * u * 0.5
        #expect(isClose(timing.slope(atProgress: u), dydu / 0.001, within: 1e-6))
    }

    @Test("Backward motion clamps to 0")
    func negativeSlope() {
        let timing = UnitBezierTiming(x1: 0.5, y1: 1.5, x2: 0.5, y2: -0.5)
        #expect(timing.slope(atProgress: 0.5) == 0)
    }

    private func numericSlope(_ timing: UnitBezierTiming, at progress: Double) -> Double {
        func point(_ u: Double, _ a: Double, _ b: Double) -> Double {
            3 * (1 - u) * (1 - u) * u * a + 3 * (1 - u) * u * u * b + u * u * u
        }
        func solve(_ x: Double) -> Double {
            var low = 0.0, high = 1.0
            for _ in 0..<80 {
                let middle = (low + high) / 2
                if point(middle, timing.x1, timing.x2) < x { low = middle } else { high = middle }
            }
            return (low + high) / 2
        }
        let h = 1e-5
        return (point(solve(progress + h), timing.y1, timing.y2) - point(solve(progress - h), timing.y1, timing.y2)) / (2 * h)
    }
}

@Suite("Voice creation")
struct VoiceCreationTests {
    private let bank = constantBank(["tada", "pen-screen-bed"], length: 1000)

    @Test("Event voice values stay in the expected ranges")
    func eventVoiceValues() throws {
        var random = SeededRandom()
        var gains: [Float] = []
        var rates: [Double] = []
        for _ in 0..<2000 {
            let item = DrawingSoundItem.event(DrawingSoundEventItem(soundID: "tada", beginTime: 5, gain: 0.8))
            let voice = try #require(DrawingVoice.make(for: item, owner: owner, bank: bank, using: &random))
            #expect(!voice.isStroke)
            #expect(voice.beginTime == 5)
            #expect(voice.duration == 0)
            #expect(voice.position == 0)
            #expect(voice.timing == .linear)
            #expect(voice.owner == owner)
            gains.append(voice.gain)
            rates.append(voice.rate)
        }
        #expect(gains.allSatisfy { $0 >= 0.8 * 0.85 - 1e-6 && $0 <= 0.8 + 1e-6 })
        #expect(rates.allSatisfy { $0 >= 0.97 && $0 <= 1.03 })
        // The ranges are used in full, not a part of them.
        #expect(gains.min()! < 0.8 * 0.86 && gains.max()! > 0.8 * 0.99)
        #expect(rates.min()! < 0.975 && rates.max()! > 1.025)
    }

    @Test("Stroke voice starts at a random position with texture gain, rate 1 and envelope 0")
    func strokeVoiceValues() throws {
        var random = SeededRandom()
        var positions: [Double] = []
        for _ in 0..<2000 {
            let item = DrawingSoundItem.stroke(DrawingSoundStrokeItem(texture: .felt, beginTime: 5, duration: 1, lengthInPoints: 300, timing: .linear))
            let voice = try #require(DrawingVoice.make(for: item, owner: owner, bank: bank, using: &random))
            #expect(voice.isStroke)
            #expect(voice.gain == 1.50)
            #expect(voice.rate == 1)
            #expect(voice.envelope == 0)
            #expect(voice.targetEnvelope == 0)
            #expect(voice.lengthInPoints == 300)
            positions.append(voice.position)
        }
        #expect(positions.allSatisfy { $0 >= 0 && $0 < 1000 })
        #expect(positions.min()! < 10 && positions.max()! > 990)
    }

    @Test("A stroke's length is at least 1")
    func strokeLengthFloor() throws {
        var random = SeededRandom()
        let item = DrawingSoundItem.stroke(DrawingSoundStrokeItem(texture: .felt, beginTime: 0, duration: 1, lengthInPoints: 0.25, timing: .linear))
        #expect(try #require(DrawingVoice.make(for: item, owner: owner, bank: bank, using: &random)).lengthInPoints == 1)
    }

    @Test("Nothing to play means no voice")
    func noVoice() {
        var random = SeededRandom()
        let unknown = DrawingSoundItem.event(DrawingSoundEventItem(soundID: "ding", beginTime: 0, gain: 1))
        let noClips = DrawingSoundItem.stroke(.fallback(texture: .eraser, beginTime: 0, duration: 1))
        let tooShort = DrawingSoundItem.stroke(.fallback(texture: .felt, beginTime: 0, duration: 0.02))
        #expect(DrawingVoice.make(for: unknown, owner: owner, bank: bank, using: &random) == nil)
        #expect(DrawingVoice.make(for: noClips, owner: owner, bank: bank, using: &random) == nil)
        #expect(DrawingVoice.make(for: tooShort, owner: owner, bank: bank, using: &random) == nil)
    }

    @Test("Variant pick is uniform across a sound's files")
    func uniformVariants() throws {
        let bank = DrawingClipBank(fileNames: ["build-3d-1.wav", "build-3d-2.wav", "build-3d-3.wav", "build-3d-4.wav"]) { _ in [0, 0] }
        var random = SeededRandom()
        var counts = [Int: Int]()
        for _ in 0..<4000 {
            let item = DrawingSoundItem.event(DrawingSoundEventItem(soundID: "build-3d", beginTime: 0, gain: 1))
            counts[try #require(DrawingVoice.make(for: item, owner: owner, bank: bank, using: &random)).clip, default: 0] += 1
        }
        #expect(counts.count == 4)
        #expect(counts.values.allSatisfy { abs($0 - 1000) < 120 })
    }

    @Test("A stroke just over 0.02 s gets a voice")
    func shortestStroke() {
        var random = SeededRandom()
        let stroke = DrawingSoundItem.stroke(.fallback(texture: .felt, beginTime: 0, duration: 0.021))
        #expect(DrawingVoice.make(for: stroke, owner: owner, bank: bank, using: &random) != nil)
    }

    @Test("An alias voice plays the borrowed clip")
    func aliasVoice() throws {
        let bank = constantBank(["slide"], length: 10)
        var random = SeededRandom()
        let item = DrawingSoundItem.event(DrawingSoundEventItem(soundID: "page-turn", beginTime: 0, gain: 0.55))
        #expect(try #require(DrawingVoice.make(for: item, owner: owner, bank: bank, using: &random)).clip == bank.indexesBySoundID["slide"]?.first)
    }

    @Test("Stroke lateness: skipped once its end has passed")
    func lateStrokes() {
        let stroke = DrawingSoundItem.stroke(.fallback(texture: .felt, beginTime: 10, duration: 2))
        #expect(!DrawingVoice.isTooLate(stroke, now: 11.999))
        #expect(DrawingVoice.isTooLate(stroke, now: 12))
        #expect(DrawingVoice.isTooLate(stroke, now: 13))
    }

    @Test("Event lateness: up to just under 100 ms late still plays")
    func lateEvents() {
        let now = 100.0
        func event(_ begin: Double) -> DrawingSoundItem { .event(DrawingSoundEventItem(soundID: "tada", beginTime: begin, gain: 1)) }
        #expect(!DrawingVoice.isTooLate(event(now + 1), now: now))
        #expect(!DrawingVoice.isTooLate(event(now - 0.099), now: now))
        #expect(DrawingVoice.isTooLate(event(now - 0.1), now: now))
        #expect(DrawingVoice.isTooLate(event(now - 5), now: now))
    }
}

@Suite("Event voice render")
struct EventVoiceRenderTests {
    @Test("Waits for its begin time on the exact sample")
    func beginTime() {
        var voice = eventVoice(begin: 10 * sampleTime + sampleTime / 2)
        let output = render(&voice, clip: [1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1], frames: 13)
        #expect(output[0...10].allSatisfy { $0 == 0 })
        #expect(output[11] == 1)
        #expect(voice.position == 2)
    }

    @Test("Interpolates between samples and applies gain")
    func interpolation() {
        var voice = eventVoice(gain: 0.5, rate: 0.5)
        let output = render(&voice, clip: [0, 1, 0, 0], frames: 4)
        #expect(output == [0, 0.25, 0.5, 0.25])
        #expect(voice.position == 2)
    }

    @Test("Finishes when no next sample exists, and stays quiet")
    func finishesAtEnd() {
        var voice = eventVoice()
        let output = render(&voice, clip: [1, 1, 1], frames: 6)
        #expect(output == [1, 1, 0, 0, 0, 0])
        #expect(voice.isFinished)
    }

    @Test("Stopped at position 0 finishes at once")
    func stopBeforeStarting() {
        var voice = eventVoice()
        voice.isStopping = true
        let output = render(&voice, clip: [Float](repeating: 1, count: 10), frames: 4)
        #expect(output == [0, 0, 0, 0])
        #expect(voice.isFinished)
    }

    @Test("Stopped mid-clip fades over about 1,516 samples (31.6 ms)")
    func stopFade() {
        var voice = eventVoice(position: 1)
        voice.isStopping = true
        let output = render(&voice, clip: [Float](repeating: 1, count: 48_000), frames: 4000)
        #expect(voice.isFinished)
        #expect(voice.gain < 0.0005)
        let sounding = output.prefix { $0 > 0 }.count
        #expect((1514...1518).contains(sounding))
        #expect(isClose(log(0.0005) / log(0.995), 1516, within: 1))
        // Each sample is 0.995 of the last.
        #expect(isClose(output[1] / output[0], 0.995, within: 1e-5))
    }

    @Test("A voice with one sample or none finishes immediately", arguments: [0, 1])
    func tinyClip(count: Int) {
        var voice = eventVoice()
        _ = render(&voice, clip: [Float](repeating: 1, count: count), frames: 4)
        #expect(voice.isFinished)
        var stroke = strokeVoice()
        _ = render(&stroke, clip: [Float](repeating: 1, count: count), frames: 4)
        #expect(stroke.isFinished)
    }
}

@Suite("Stroke voice render")
struct StrokeVoiceRenderTests {
    private let flatClip = [Float](repeating: 1, count: 48_000)

    @Test("Before its begin the voice is silent and does not advance")
    func beforeBegin() {
        var voice = strokeVoice(begin: 1, position: 5)
        let output = render(&voice, clip: flatClip, frames: 64)
        #expect(output.allSatisfy { $0 == 0 })
        #expect(voice.position == 5)
        #expect(voice.targetEnvelope == 0)
        #expect(!voice.isFinished)
    }

    @Test("Target and rate follow speed through the formula", arguments: [
        (350.0, DrawingSoundTexture.felt, 1.025, 0.980),
        (700, .pencil, 1.450, 1.100),
        (100, .writing, 0.429, 0.894),
        (975, .eraser, 1.080, 1.148),
    ])
    func followsSpeed(speed: Double, texture: DrawingSoundTexture, envelope: Double, rate: Double) {
        var voice = strokeVoice(pointsPerSecond: speed, gain: texture.gain)
        _ = render(&voice, clip: flatClip, frames: 1, start: 0.5)
        #expect(isClose(Double(voice.targetEnvelope), envelope, within: 0.0011))
        #expect(isClose(voice.rate, rate, within: 0.0006))
    }

    @Test("Attack coefficient is 0.02 per sample, about 50 samples")
    func attack() {
        var voice = strokeVoice(pointsPerSecond: 700, gain: 1)
        let output = render(&voice, clip: flatClip, frames: 50, start: 0.5)
        #expect(isClose(output[0], 0.02))
        #expect(isClose(output[1], 0.02 + (1 - 0.02) * 0.02))
        let expected = 1 - pow(0.98, 50.0)
        #expect(isClose(Double(voice.envelope), expected, within: 1e-3))
    }

    @Test("Release coefficient is 0.004 per sample, about 250 samples")
    func release() {
        var voice = strokeVoice(duration: 0.001, pointsPerSecond: 700, gain: 1)
        voice.envelope = 1
        voice.isStopping = true
        let output = render(&voice, clip: flatClip, frames: 250)
        #expect(voice.targetEnvelope == 0)
        #expect(isClose(output[0], 0.996))
        #expect(isClose(output[1], 0.996 * 0.996))
        #expect(isClose(Double(voice.envelope), pow(0.996, 250.0), within: 1e-3))
    }

    @Test("Control runs every 32 samples")
    func controlPeriod() {
        // Easing that speeds up over the stroke, so each control step changes the target.
        let timing = UnitBezierTiming(x1: 0.9, y1: 0, x2: 1, y2: 0.5)
        var voice = strokeVoice(duration: 0.05, pointsPerSecond: 700, gain: 1, timing: timing)
        let start = 0.01
        _ = render(&voice, clip: flatClip, frames: 1, start: start)
        #expect(voice.blockSamplesLeft == 31)
        let first = voice.targetEnvelope
        #expect(first > 0)
        _ = render(&voice, clip: flatClip, frames: 31, start: start + sampleTime)
        #expect(voice.targetEnvelope == first)
        #expect(voice.blockSamplesLeft == 0)
        _ = render(&voice, clip: flatClip, frames: 1, start: start + 32 * sampleTime)
        #expect(voice.targetEnvelope > first)
        #expect(voice.blockSamplesLeft == 31)
    }

    @Test("The bed loops without a crossfade")
    func looping() {
        var voice = strokeVoice(pointsPerSecond: 700, gain: 1, position: 3)
        voice.envelope = 1
        let output = render(&voice, clip: [0, 0, 0, 1], frames: 3, start: 0.5)
        // Rate is 1.1 at this speed, so position goes 3, 4.1 wrapped to 0.1, 1.2, then 2.3.
        #expect(output == [1, 0, 0])
        #expect(isClose(voice.rate, 1.1))
        #expect(isClose(voice.position, 3 + 3.3 - 4))
    }

    @Test("Interpolation wraps from the last sample to the first")
    func loopInterpolation() {
        var voice = strokeVoice(pointsPerSecond: 700, gain: 1, position: 3.5)
        voice.envelope = 1
        let output = render(&voice, clip: [0, 0, 0, 1], frames: 1, start: 0.5)
        #expect(isClose(output[0], 0.5))
    }

    @Test("Past its end the bed releases, then finishes at a control step")
    func finishesAfterEnd() {
        var voice = strokeVoice(duration: 0.01, pointsPerSecond: 700, gain: 1)
        _ = render(&voice, clip: flatClip, frames: 480)
        #expect(!voice.isFinished)
        #expect(voice.envelope > 0.9)
        let output = render(&voice, clip: flatClip, frames: 4800, start: 480 * sampleTime)
        #expect(voice.isFinished)
        #expect(voice.envelope < 0.0005)
        #expect(output.last == 0)
    }

    @Test("A silent, stopped voice skips samples and finishes at its next control step")
    func silentStop() {
        var voice = strokeVoice(position: 7)
        voice.isStopping = true
        _ = render(&voice, clip: flatClip, frames: 8)
        #expect(voice.isFinished)
        #expect(voice.position == 7)
    }

    @Test("A very short duration divides by at least 0.001")
    func shortDuration() {
        var voice = strokeVoice(duration: 0, pointsPerSecond: 0, gain: 1)
        voice.lengthInPoints = 1
        _ = render(&voice, clip: flatClip, frames: 1, start: 0.0005)
        // 1 point over 0.001 s is 1000 pt/s, above the loudness ceiling's speed.
        #expect(isClose(Double(voice.targetEnvelope), 1.2, within: 1e-6))
    }
}

@Suite("Mix state")
struct DrawingMixStateTests {
    @Test("Voice cap: at most 48 live voices")
    func voiceCap() {
        var state = DrawingMixState()
        state.admit((0..<60).map { eventVoice(clip: $0, begin: 100) }, now: 100)
        #expect(state.voices.count == 48)
        #expect(state.voices.map(\.clip) == Array(0..<48))
        state.admit([eventVoice(begin: 100)], now: 100)
        #expect(state.voices.count == 48)
    }

    @Test("Finished voices make room before the cap applies")
    func finishedMakeRoom() {
        var state = DrawingMixState()
        state.admit((0..<48).map { _ in eventVoice(clip: 9, begin: 100) }, now: 100)
        state.clips = [[1, 1]]
        _ = mixRender(&state, frames: 1, hostTime: 100)
        #expect(state.voices.allSatisfy { $0.isFinished })
        state.admit([eventVoice(clip: 0, begin: 100)], now: 100)
        #expect(state.voices.count == 1)
    }

    @Test("A voice is stale once begin + max(duration, 4) is more than 1 s past")
    func staleVoices() {
        var state = DrawingMixState()
        state.admit([eventVoice(clip: 1, begin: 0), strokeVoice(clip: 2, begin: 0, duration: 10)], now: 0)
        state.admit([], now: 5)
        #expect(state.voices.count == 2)
        state.admit([], now: 5.001)
        #expect(state.voices.map(\.clip) == [2])
        state.admit([], now: 11)
        #expect(state.voices.map(\.clip) == [2])
        state.admit([], now: 11.001)
        #expect(state.voices.isEmpty)
    }

    @Test("Activity is the latest begin + duration + 2, counting refused voices, and never goes back")
    func lastActive() {
        var state = DrawingMixState()
        state.admit([strokeVoice(begin: 10, duration: 3), eventVoice(begin: 11)], now: 0)
        #expect(state.lastActiveTime == 15)
        state.admit([eventVoice(begin: 1)], now: 0)
        #expect(state.lastActiveTime == 15)
        let full = (0..<48).map { _ in eventVoice(begin: 20) } + [eventVoice(begin: 30)]
        state.admit(full, now: 0)
        #expect(state.voices.allSatisfy { $0.beginTime != 30 })
        #expect(state.lastActiveTime == 32)
    }

    @Test("Stop fades only that owner's voices")
    func stopOwner() {
        var state = DrawingMixState()
        let other = DrawingVoice(owner: DrawingSoundOwner(rawValue: 2), clip: 0, beginTime: 0, duration: 0, lengthInPoints: 0, timing: .linear, isStroke: false, gain: 1, rate: 1, position: 0)
        state.admit([eventVoice(), other], now: 0)
        state.stop(owner: owner)
        #expect(state.voices.map(\.isStopping) == [true, false])
    }

    @Test("Master is 0.9 then clamp to ±1", arguments: [
        (Float(0.5), Float(0.45)),
        (-0.5, -0.45),
        (1, 0.9),
        (1.05, 0.945),
        (2, 1),
        (-2, -1),
    ])
    func master(sample: Float, expected: Float) {
        var state = DrawingMixState()
        state.clips = [[sample, sample, sample]]
        state.admit([eventVoice(begin: 0)], now: 0)
        #expect(isClose(mixRender(&state, frames: 1, hostTime: 0)[0], expected))
    }

    @Test("Voices sum before the master")
    func summing() {
        var state = DrawingMixState()
        state.clips = [[0.4, 0.4, 0.4]]
        state.admit([eventVoice(begin: 0), eventVoice(begin: 0)], now: 0)
        #expect(isClose(mixRender(&state, frames: 1, hostTime: 0)[0], 0.72))
    }

    @Test("Render zeroes the buffer even with no voices")
    func zeroes() {
        var state = DrawingMixState()
        #expect(mixRender(&state, frames: 3, hostTime: 0) == [0, 0, 0])
    }

    @Test("Output latency moves the render time later")
    func latency() {
        var state = DrawingMixState()
        state.clips = [[Float](repeating: 1, count: 100)]
        state.setOutputLatency(0.5)
        state.admit([eventVoice(begin: 10.5)], now: 0)
        #expect(mixRender(&state, frames: 1, hostTime: 10)[0] == 0.9)

        var early = DrawingMixState()
        early.clips = state.clips
        early.setOutputLatency(0.5)
        early.admit([eventVoice(begin: 11)], now: 0)
        #expect(mixRender(&early, frames: 1, hostTime: 10)[0] == 0)
    }

    @Test("Latency is clamped to finite and non-negative", arguments: [(-1.0, 0.0), (.infinity, 0), (.nan, 0), (0.25, 0.25)])
    func latencyClamp(value: Double, expected: Double) {
        var state = DrawingMixState()
        state.setOutputLatency(value)
        #expect(state.outputLatency == expected)
    }

    @Test("A voice whose clip does not exist is finished")
    func missingClip() {
        var state = DrawingMixState()
        state.clips = [[1, 1]]
        state.admit([eventVoice(clip: 5, begin: 0)], now: 0)
        #expect(mixRender(&state, frames: 2, hostTime: 0) == [0, 0])
        #expect(state.voices[0].isFinished)
    }

    @Test("Finished voices are left out of the mix but stay until the next admit")
    func finishedStay() {
        var state = DrawingMixState()
        state.clips = [[1, 1, 1]]
        state.admit([eventVoice(begin: 0)], now: 0)
        _ = mixRender(&state, frames: 4, hostTime: 0)
        #expect(state.voices.count == 1)
        #expect(mixRender(&state, frames: 2, hostTime: 1) == [0, 0])
    }

    @Test("Idle stop needs no voices and more than 20 s since activity")
    func idleStop() {
        var state = DrawingMixState()
        state.lastActiveTime = 100
        let atTwenty = state.shouldStopOutput(now: 120)
        let pastTwenty = state.shouldStopOutput(now: 120.001)
        #expect(!atTwenty)
        #expect(pastTwenty)

        state.admit([eventVoice(begin: 200)], now: 100)
        state.lastActiveTime = 100
        let whileVoiceLives = state.shouldStopOutput(now: 150)
        #expect(!whileVoiceLives)
        // Once that voice goes stale the idle test drops it and stops.
        let afterVoiceExpires = state.shouldStopOutput(now: 206)
        #expect(afterVoiceExpires)
        #expect(state.voices.isEmpty)
    }

    @Test("Recent activity means under 20 s")
    func recentActivity() {
        var state = DrawingMixState()
        state.lastActiveTime = 100
        #expect(state.wasActiveRecently(now: 119.999))
        #expect(!state.wasActiveRecently(now: 120))
    }
}

@Suite("Offline mix")
struct DrawingSoundOfflineMixTests {
    private let bank = DrawingClipBank(fileNames: ["tada-1.wav"]) { _ in [Float](repeating: 1, count: 2000) }

    @Test("Length, begin time and master gain")
    func mix() throws {
        var random = SeededRandom()
        let items: [DrawingSoundItem] = [.event(DrawingSoundEventItem(soundID: "tada", beginTime: 10.01, gain: 1))]
        let samples = DrawingSoundOfflineMix.render(items: items, startTime: 10, duration: 0.06, bank: bank, using: &random)
        #expect(samples.count == 2880)
        // 480 samples of silence, then the 2000-sample clip at gain 0.85...1, master 0.9 and rate 0.97...1.03.
        #expect(samples[0...479].allSatisfy { $0 == 0 })
        #expect(samples[481] >= 0.9 * 0.85 - 1e-5 && samples[481] <= 0.9 + 1e-5)
        #expect(samples[2879] == 0)
    }

    @Test("Each block keeps its place in time: an event inside a later block starts on its sample")
    func laterBlockTiming() {
        var random = SeededRandom()
        let items: [DrawingSoundItem] = [.event(DrawingSoundEventItem(soundID: "tada", beginTime: 0.02, gain: 1))]
        let samples = DrawingSoundOfflineMix.render(items: items, startTime: 0, duration: 0.03, bank: bank, using: &random)
        #expect(samples[0...959].allSatisfy { $0 == 0 })
        #expect(samples[961] > 0)
    }

    @Test("Rendering in 512-sample blocks gives the same result as one pass")
    func blocksDoNotChangeTheResult() throws {
        let ramp = DrawingClipBank(fileNames: ["tada-1.wav"]) { _ in (0..<3000).map { Float($0) / 3000 } }
        let item = DrawingSoundItem.event(DrawingSoundEventItem(soundID: "tada", beginTime: 0, gain: 1))

        var mixRandom = SeededRandom()
        let samples = DrawingSoundOfflineMix.render(items: [item], startTime: 0, duration: 0.05, bank: ramp, using: &mixRandom)

        var voiceRandom = SeededRandom()
        var voice = try #require(DrawingVoice.make(for: item, owner: owner, bank: ramp, using: &voiceRandom))
        let expected = render(&voice, clip: ramp.clips[0], frames: samples.count).map { $0 * 0.9 }
        #expect(samples.count == 2400)
        #expect(zip(samples, expected).allSatisfy { isClose($0, $1, within: 1e-4) })
    }

    @Test("Items already past are not dropped, unlike live scheduling")
    func noLateDrop() {
        var random = SeededRandom()
        let items: [DrawingSoundItem] = [.event(DrawingSoundEventItem(soundID: "tada", beginTime: 5, gain: 1))]
        let samples = DrawingSoundOfflineMix.render(items: items, startTime: 100, duration: 0.01, bank: bank, using: &random)
        #expect(samples[0] > 0)
    }

    @Test("No voice cap offline")
    func noCap() {
        var random = SeededRandom()
        let items = (0..<60).map { _ in DrawingSoundItem.event(DrawingSoundEventItem(soundID: "tada", beginTime: 0, gain: 0.01)) }
        let samples = DrawingSoundOfflineMix.render(items: items, startTime: 0, duration: 0.001, bank: bank, using: &random)
        // 60 voices at gain 0.0085...0.01, master 0.9. 48 voices could not exceed 0.432.
        #expect(samples[0] > 0.432)
    }

    @Test("Zero duration gives an empty buffer")
    func empty() {
        var random = SeededRandom()
        #expect(DrawingSoundOfflineMix.render(items: [], startTime: 0, duration: 0, bank: bank, using: &random).isEmpty)
    }
}
