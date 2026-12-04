import Foundation
import AppKit
import AVFoundation
import CoreAudio

public final class LiveAudioOutputHardware: AudioOutputHardware {
    public init() {}

    private func address(_ selector: AudioObjectPropertySelector, _ element: UInt32) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioDevicePropertyScopeOutput, mElement: element)
    }

    public func defaultOutputDevice() -> UInt32 {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice, mScope: kAudioObjectPropertyScopeGlobal, mElement: 0)
        var device: AudioObjectID = 0
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        return AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device) == noErr ? device : 0
    }

    public func hasMute(device: UInt32, element: UInt32) -> Bool {
        var a = address(kAudioDevicePropertyMute, element)
        return AudioObjectHasProperty(device, &a)
    }

    public func readMute(device: UInt32, element: UInt32) -> Bool? {
        var a = address(kAudioDevicePropertyMute, element)
        guard AudioObjectHasProperty(device, &a) else { return nil }
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(device, &a, 0, nil, &size, &value) == noErr ? value != 0 : nil
    }

    private func isSettable(_ a: inout AudioObjectPropertyAddress, device: UInt32) -> Bool {
        guard AudioObjectHasProperty(device, &a) else { return false }
        var settable: DarwinBoolean = false
        return AudioObjectIsPropertySettable(device, &a, &settable) == noErr && settable.boolValue
    }

    public func writeMute(device: UInt32, element: UInt32, muted: Bool) -> Bool {
        var a = address(kAudioDevicePropertyMute, element)
        guard isSettable(&a, device: device) else { return false }
        var value: UInt32 = muted ? 1 : 0
        return AudioObjectSetPropertyData(device, &a, 0, nil, UInt32(MemoryLayout<UInt32>.size), &value) == noErr
    }

    public func readVolume(device: UInt32, element: UInt32) -> Float? {
        var a = address(kAudioDevicePropertyVolumeScalar, element)
        guard AudioObjectHasProperty(device, &a) else { return nil }
        var value: Float32 = 0
        var size = UInt32(MemoryLayout<Float32>.size)
        return AudioObjectGetPropertyData(device, &a, 0, nil, &size, &value) == noErr ? value : nil
    }

    public func isVolumeSettable(device: UInt32, element: UInt32) -> Bool {
        var a = address(kAudioDevicePropertyVolumeScalar, element)
        return isSettable(&a, device: device)
    }

    public func writeVolume(device: UInt32, element: UInt32, value: Float) -> Bool {
        var a = address(kAudioDevicePropertyVolumeScalar, element)
        var scalar = value
        return AudioObjectSetPropertyData(device, &a, 0, nil, UInt32(MemoryLayout<Float32>.size), &scalar) == noErr
    }

    public func postMuteKey(_ event: MuteKeyEvent) {
        NSEvent.otherEvent(with: .systemDefined, location: .zero, modifierFlags: NSEvent.ModifierFlags(rawValue: event.modifierFlags),
                           timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: 0, context: nil,
                           subtype: Int16(MuteKeyEvent.subtype), data1: event.data1, data2: event.data2)?
            .cgEvent?.post(tap: .cghidEventTap)
    }
}

extension AVCaptureSession: TeardownCaptureSession {
    public var teardownConnections: [AnyObject] { connections }
    public var teardownInputs: [AnyObject] { inputs }
    public var teardownOutputs: [AnyObject] { outputs }
    public func teardownRemoveInput(_ input: AnyObject) { if let input = input as? AVCaptureInput { removeInput(input) } }
    public func teardownRemoveOutput(_ output: AnyObject) { if let output = output as? AVCaptureOutput { removeOutput(output) } }
}

/// `resolveDevice` is VoiceKit's selection.
public final class LiveMicrophoneTestBackend: NSObject, MicrophoneTestBackend, AVCaptureAudioDataOutputSampleBufferDelegate {
    private let session = AVCaptureSession()
    private let captureQueue = DispatchQueue(label: "com.helpii.microphone-settings-test.capture")
    private let sampleQueue = DispatchQueue(label: "com.helpii.microphone-settings-test.samples")
    private let resolveDevice: () -> AVCaptureDevice?
    private var onLevel: (@Sendable (CGFloat) -> Void)?

    public init(resolveDevice: @escaping () -> AVCaptureDevice?) { self.resolveDevice = resolveDevice }

    public var authorization: MicrophoneAuthorization {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .notDetermined: return .notDetermined
        case .authorized: return .authorized
        default: return .other
        }
    }

    public func requestAccess(_ completion: @escaping @MainActor (Bool) -> Void) {
        AVCaptureDevice.requestAccess(for: .audio) { granted in Task { @MainActor in completion(granted) } }
    }

    public func startCapture(onLevel: @escaping @Sendable (CGFloat) -> Void, onFailure: @escaping @MainActor (Error) -> Void) {
        self.onLevel = onLevel
        captureQueue.async { [self] in
            do { try configure() } catch { Task { @MainActor in onFailure(error) } }
        }
    }

    private func configure() throws {
        session.beginConfiguration()
        var committed = false
        defer { if !committed { session.commitConfiguration() } }
        CaptureSessionSafeTeardown.teardown(session)
        guard let device = resolveDevice() else { throw MicrophoneTestError.noAudioCaptureDeviceAvailable }
        let input = try AVCaptureDeviceInput(device: device)
        guard session.canAddInput(input) else { throw MicrophoneTestError.cannotAddAudioDeviceInput }
        session.addInput(input)
        let output = AVCaptureAudioDataOutput()
        output.setSampleBufferDelegate(self, queue: sampleQueue)
        output.audioSettings = [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 24000, AVNumberOfChannelsKey: 1,
                                AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true,
                                AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false]
        guard session.canAddOutput(output) else { throw MicrophoneTestError.cannotAddAudioDataOutput }
        session.addOutput(output)
        session.commitConfiguration()
        committed = true
        session.startRunning()
    }

    public func stopCapture() {
        captureQueue.async { [self] in
            if session.isRunning { session.stopRunning() }
            session.beginConfiguration()
            CaptureSessionSafeTeardown.teardown(session)
            session.commitConfiguration()
        }
    }

    public func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let block = CMSampleBufferGetDataBuffer(sampleBuffer) else { return }
        var length = 0
        var pointer: UnsafeMutablePointer<CChar>?
        guard CMBlockBufferGetDataPointer(block, atOffset: 0, lengthAtOffsetOut: nil, totalLengthOut: &length, dataPointerOut: &pointer) == noErr,
              let pointer else { return }
        let count = length / MemoryLayout<Float>.size
        let samples = pointer.withMemoryRebound(to: Float.self, capacity: count) { Array(UnsafeBufferPointer(start: $0, count: count)) }
        if let level = MicrophoneMeter.level(samples: samples) { onLevel?(level) }
    }
}
