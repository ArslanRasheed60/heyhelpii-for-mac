@preconcurrency import AVFoundation

/// Offline `AVAudioUnitTimePitch` at the 24 kHz recorder rate: pitch kept, length divided by `rate`.
public struct AVAudioEngineTimeStretcher: LessonTimeStretching {
    public static let maximumFrameCount: AVAudioFrameCount = 0x1000

    public init() {}

    public func stretch(samples: [Int16], rate: Double) -> [Int16]? {
        guard !samples.isEmpty, rate > 0,
              let format = AVAudioFormat(standardFormatWithSampleRate: HelpiiLessonRecorder.sampleRate, channels: 1),
              let input = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)),
              let channel = input.floatChannelData?[0]
        else { return nil }
        input.frameLength = AVAudioFrameCount(samples.count)
        for (index, sample) in samples.enumerated() {
            channel[index] = Float(sample) / 32768
        }

        let engine = AVAudioEngine()
        let player = AVAudioPlayerNode()
        let pitch = AVAudioUnitTimePitch()
        pitch.rate = Float(rate)
        engine.attach(player)
        engine.attach(pitch)
        engine.connect(player, to: pitch, format: format)
        engine.connect(pitch, to: engine.mainMixerNode, format: format)

        do {
            try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: Self.maximumFrameCount)
            try engine.start()
        } catch {
            return nil
        }
        defer {
            player.stop()
            engine.stop()
        }
        player.scheduleBuffer(input, completionHandler: nil)
        player.play()

        // Output runs a little past the ideal length so the unit's latency is flushed, and is then cut to it.
        let target = AVAudioFramePosition((Double(samples.count) / rate).rounded(.up))
        let renderLimit = target + AVAudioFramePosition(HelpiiLessonRecorder.sampleRate)
        guard let block = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: engine.manualRenderingMaximumFrameCount) else { return nil }
        var output: [Int16] = []
        output.reserveCapacity(Int(target))
        while engine.manualRenderingSampleTime < renderLimit, AVAudioFramePosition(output.count) < target {
            let frames = min(block.frameCapacity, AVAudioFrameCount(renderLimit - engine.manualRenderingSampleTime))
            guard let status = try? engine.renderOffline(frames, to: block) else { return nil }
            switch status {
            case .success:
                guard let rendered = block.floatChannelData?[0] else { return nil }
                for index in 0..<Int(block.frameLength) {
                    output.append(Int16(clamping: Int((rendered[index] * 32767).rounded())))
                }
            case .insufficientDataFromInputNode, .cannotDoInCurrentContext:
                continue
            case .error:
                return nil
            @unknown default:
                return nil
            }
        }
        return Array(output.prefix(Int(target)))
    }
}
