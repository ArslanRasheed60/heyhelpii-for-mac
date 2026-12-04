import AVFoundation
import AudioToolbox
import CoreAudio
import DictationKit
import Foundation

public enum DictationMicrophoneError: LocalizedError {
    case deviceUnavailable(OSStatus)
    case noInput
    case formatUnsupported

    public var errorDescription: String? {
        switch self {
        case .deviceUnavailable(let status): "Could not use the selected microphone (\(status))."
        case .noInput: "The microphone has no available audio input."
        case .formatUnsupported: "The microphone's audio format is not supported."
        }
    }
}

/// `AVAudioEngine` capture converted to mono 16-bit PCM at 16 kHz.
public final class SystemDictationMicrophone: DictationMicrophone {
    private let selectedDevice: () -> AudioDeviceID?
    private let capture = Capture()

    public init(selectedDevice: @escaping () -> AudioDeviceID? = { nil }) {
        self.selectedDevice = selectedDevice
    }

    public func start(
        onFrame: @escaping @MainActor (DictationAudioFrame) -> Void,
        onRunning: @escaping @MainActor () -> Void,
        onFailure: @escaping @MainActor (any Error) -> Void
    ) {
        capture.start(device: selectedDevice(), onFrame: onFrame, onRunning: onRunning, onFailure: onFailure)
    }

    public func stop() {
        capture.stop()
    }

    /// Engine start can take a while, so it happens off the main thread, and key events keep their timing.
    private final class Capture: @unchecked Sendable {
        private let queue = DispatchQueue(label: "com.devfamz.helpii.dictation.microphone", qos: .userInitiated)
        private var engine: AVAudioEngine?

        func start(
            device: AudioDeviceID?,
            onFrame: @escaping @MainActor (DictationAudioFrame) -> Void,
            onRunning: @escaping @MainActor () -> Void,
            onFailure: @escaping @MainActor (any Error) -> Void
        ) {
            queue.async { [self] in
                do {
                    stopEngine()
                    try startEngine(device: device, onFrame: onFrame)
                    onMain { onRunning() }
                } catch {
                    stopEngine()
                    onMain { onFailure(error) }
                }
            }
        }

        func stop() {
            queue.async { [self] in
                stopEngine()
            }
        }

        private func startEngine(device: AudioDeviceID?, onFrame: @escaping @MainActor (DictationAudioFrame) -> Void) throws {
            let engine = AVAudioEngine()
            let input = engine.inputNode
            if var device, let unit = input.audioUnit {
                let status = AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, &device, UInt32(MemoryLayout<AudioDeviceID>.size))
                guard status == noErr else { throw DictationMicrophoneError.deviceUnavailable(status) }
            }
            let format = input.outputFormat(forBus: 0)
            guard format.sampleRate > 0, format.channelCount > 0 else { throw DictationMicrophoneError.noInput }
            guard let target = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: Double(DictationAudioFrame.sampleRate), channels: 1, interleaved: true),
                  let converter = AVAudioConverter(from: format, to: target) else {
                throw DictationMicrophoneError.formatUnsupported
            }
            converter.downmix = true
            input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
                guard let data = Self.convert(buffer, with: converter, to: target), !data.isEmpty else { return }
                let frame = DictationAudioFrame(pcm16: data)
                onMain { onFrame(frame) }
            }
            engine.prepare()
            self.engine = engine
            try engine.start()
        }

        private func stopEngine() {
            guard let engine else { return }
            engine.stop()
            engine.inputNode.removeTap(onBus: 0)
            self.engine = nil
        }

        private static func convert(_ buffer: AVAudioPCMBuffer, with converter: AVAudioConverter, to target: AVAudioFormat) -> Data? {
            let ratio = target.sampleRate / buffer.format.sampleRate
            let capacity = AVAudioFrameCount((Double(buffer.frameLength) * ratio).rounded(.up)) + 16
            guard let output = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity) else { return nil }
            var consumed = false
            var conversionError: NSError?
            let status = converter.convert(to: output, error: &conversionError) { _, inputStatus in
                if consumed {
                    inputStatus.pointee = .noDataNow
                    return nil
                }
                consumed = true
                inputStatus.pointee = .haveData
                return buffer
            }
            guard status != .error, conversionError == nil, let samples = output.int16ChannelData else { return nil }
            return Data(bytes: samples[0], count: Int(output.frameLength) * MemoryLayout<Int16>.size)
        }
    }
}

private func onMain(_ work: @escaping @MainActor () -> Void) {
    DispatchQueue.main.async {
        MainActor.assumeIsolated { work() }
    }
}
