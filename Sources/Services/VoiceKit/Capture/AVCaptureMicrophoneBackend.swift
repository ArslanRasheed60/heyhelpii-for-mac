import AVFoundation
import CoreAudio
import Foundation

public enum MicrophoneCaptureError: Error, Equatable {
    case noDevice
    case cannotAddInput
    case cannotAddOutput
}

/// The real capture: one `AVCaptureSession`, one device input and one audio data output set to 24 kHz mono float. The
/// converter brings whatever arrives to PCM16 mono 24 kHz. Compiled and not run by tests: no microphone in tests.
public final class AVCaptureMicrophoneBackend: NSObject, MicrophoneCaptureBackend,
    AVCaptureAudioDataOutputSampleBufferDelegate, @unchecked Sendable
{
    public var onPCM16: (@Sendable (Data) -> Void)?
    public var onRuntimeError: (@Sendable (String) -> Void)?

    private let deliveryQueue = DispatchQueue(label: "com.devfamz.helpii.voice.capture.sampleBufferDelivery")
    private let configurationQueue = DispatchQueue(label: "com.devfamz.helpii.voice.capture.configuration")
    private let preferences: VoicePreferences
    private let converter = FormatKeyedAudioConverter()
    private var session: AVCaptureSession?
    private var runtimeObserver: (any NSObjectProtocol)?

    public init(preferences: VoicePreferences = VoicePreferences()) {
        self.preferences = preferences
    }

    public func availableDevices() -> [MicrophoneDevice] {
        Self.captureDevices().map(Self.device(from:))
    }

    public func start(deviceOverrideID: String?) throws -> MicrophoneDevice? {
        try configurationQueue.sync {
            stopLocked()
            let captureDevices = Self.captureDevices()
            let resolved = Self.resolve(
                override: deviceOverrideID, selected: preferences.selectedMicrophoneID, devices: captureDevices)
            guard let resolved else { throw MicrophoneCaptureError.noDevice }

            let session = AVCaptureSession()
            session.beginConfiguration()
            let input = try AVCaptureDeviceInput(device: resolved)
            guard session.canAddInput(input) else {
                session.commitConfiguration()
                throw MicrophoneCaptureError.cannotAddInput
            }
            session.addInput(input)
            let output = AVCaptureAudioDataOutput()
            output.audioSettings = [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVSampleRateKey: VoiceAudioMath.sampleRate,
                AVNumberOfChannelsKey: 1,
                AVLinearPCMBitDepthKey: 32,
                AVLinearPCMIsFloatKey: true,
                AVLinearPCMIsBigEndianKey: false,
                AVLinearPCMIsNonInterleaved: false,
            ]
            output.setSampleBufferDelegate(self, queue: deliveryQueue)
            guard session.canAddOutput(output) else {
                session.commitConfiguration()
                throw MicrophoneCaptureError.cannotAddOutput
            }
            session.addOutput(output)
            session.commitConfiguration()
            runtimeObserver = NotificationCenter.default.addObserver(
                forName: .AVCaptureSessionRuntimeError, object: session, queue: nil
            ) { [weak self] note in
                let error = note.userInfo?[AVCaptureSessionErrorKey] as? NSError
                self?.onRuntimeError?(error?.localizedDescription ?? "unknown")
            }
            session.startRunning()
            self.session = session
            return Self.device(from: resolved)
        }
    }

    public func stop() {
        configurationQueue.sync { stopLocked() }
    }

    private func stopLocked() {
        if let runtimeObserver { NotificationCenter.default.removeObserver(runtimeObserver) }
        runtimeObserver = nil
        session?.stopRunning()
        session = nil
    }

    public func captureOutput(
        _ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection
    ) {
        guard let buffer = CaptureSampleBufferReader.pcmBuffer(from: sampleBuffer),
            let data = converter.convert(buffer)
        else { return }
        onPCM16?(data)
    }

    // MARK: Devices

    private static func captureDevices() -> [AVCaptureDevice] {
        AVCaptureDevice.DiscoverySession(
            deviceTypes: [.microphone, .external], mediaType: .audio, position: .unspecified
        ).devices
    }

    /// `captureDeviceOverrideID` if present and found, otherwise the app's selected device.
    private static func resolve(override: String?, selected: String?, devices: [AVCaptureDevice]) -> AVCaptureDevice? {
        if let override, let device = devices.first(where: { $0.uniqueID == override }) { return device }
        let pure = devices.map(device(from:))
        let defaultID = AVCaptureDevice.default(for: .audio)?.uniqueID
        guard let resolved = MicrophoneSelection.resolve(selectedID: selected, devices: pure, defaultDeviceID: defaultID)
        else { return nil }
        return devices.first { $0.uniqueID == resolved.id }
    }

    private static func device(from device: AVCaptureDevice) -> MicrophoneDevice {
        MicrophoneDevice(
            id: device.uniqueID, name: device.localizedName, transport: fourCharacterCode(device.transportType))
    }

    private static func fourCharacterCode(_ value: Int32) -> String {
        let unsigned = UInt32(bitPattern: value)
        let bytes = [24, 16, 8, 0].map { UInt8((unsigned >> UInt32($0)) & 0xFF) }
        return String(bytes: bytes, encoding: .ascii) ?? ""
    }
}
