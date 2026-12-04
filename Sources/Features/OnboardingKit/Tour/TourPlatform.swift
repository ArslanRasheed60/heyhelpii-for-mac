import AppKit
import AVFoundation
import Combine
import CoreAudio
import CoreGraphics

/// Mic level source; `AVCaptureMicLevelSource` is the real one. Requesting access is the permission flow's job.
public protocol MicLevelSource: AnyObject {
    /// Callback may run on any queue with (level, duration), normalized by `MicLevelRule`.
    func start(deviceID: String?, onLevel: @escaping @Sendable (_ level: Double, _ duration: Double) -> Void)
    func stop()
}

@MainActor public final class TutorialMicLevelMonitor: ObservableObject {
    public let levels = PassthroughSubject<Double, Never>()
    @Published public private(set) var hasHeardSustainedLoudInput = false
    @Published public private(set) var netLoudSeconds = 0.0
    private var rule = MicLevelRule()
    private let source: MicLevelSource

    public init(source: MicLevelSource) { self.source = source }

    public func start(deviceID: String?) {
        stop()
        source.start(deviceID: deviceID) { [weak self] level, duration in
            Task { @MainActor [weak self] in self?.ingest(level: level, duration: duration) }
        }
    }

    public func ingest(level: Double, duration: Double) {
        levels.send(rule.ingest(level: level, duration: duration))
        netLoudSeconds = rule.netLoudSeconds
        if rule.hasHeardSustainedLoudInput != hasHeardSustainedLoudInput {
            hasHeardSustainedLoudInput = rule.hasHeardSustainedLoudInput
        }
    }

    public func stop() {
        source.stop()
        rule.reset()
        levels.send(0)
        netLoudSeconds = 0
        hasHeardSustainedLoudInput = false
    }
}

/// Not exercised by tests: starting it needs microphone access.
public final class AVCaptureMicLevelSource: NSObject, MicLevelSource, AVCaptureAudioDataOutputSampleBufferDelegate, @unchecked Sendable {
    private let queue = DispatchQueue(label: "helpii.tutorial.micCheck")
    private var session: AVCaptureSession?
    private var onLevel: (@Sendable (Double, Double) -> Void)?

    public override init() {}

    public func start(deviceID: String?, onLevel: @escaping @Sendable (Double, Double) -> Void) {
        let device = deviceID.flatMap { $0.isEmpty ? nil : AVCaptureDevice(uniqueID: $0) } ?? AVCaptureDevice.default(for: .audio)
        guard let device, AVCaptureDevice.authorizationStatus(for: .audio) == .authorized,
              let input = try? AVCaptureDeviceInput(device: device) else { return }
        let session = AVCaptureSession()
        guard session.canAddInput(input) else { return }
        session.addInput(input)
        let output = AVCaptureAudioDataOutput()
        output.setSampleBufferDelegate(self, queue: queue)
        guard session.canAddOutput(output) else { return }
        session.addOutput(output)
        self.session = session
        self.onLevel = onLevel
        queue.async { session.startRunning() }
    }

    public func stop() {
        let running = session
        session = nil
        onLevel = nil
        queue.async { running?.stopRunning() }
    }

    public func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        let channels = connection.audioChannels
        guard !channels.isEmpty else { return }
        let mean = channels.reduce(0.0) { $0 + Double($1.averagePowerLevel) } / Double(channels.count)
        let duration = MicLevelRule.sampleDuration(CMTimeGetSeconds(CMSampleBufferGetDuration(sampleBuffer)))
        onLevel?(MicLevelRule.normalizedLevel(averagePowerDB: mean), duration)
    }
}

/// Default output device volume. Not exercised by tests.
public enum TutorialSystemVolume {
    private static func address(_ selector: AudioObjectPropertySelector, scope: AudioObjectPropertyScope) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    private static func device() -> AudioDeviceID? {
        var address = address(kAudioHardwarePropertyDefaultOutputDevice, scope: kAudioObjectPropertyScopeGlobal)
        var id = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &id)
        return status == noErr ? id : nil
    }

    public static func read() -> Float? {
        guard let id = device() else { return nil }
        var mute = address(kAudioDevicePropertyMute, scope: kAudioDevicePropertyScopeOutput)
        var muted: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        if AudioObjectGetPropertyData(id, &mute, 0, nil, &size, &muted) == noErr, muted == 1 { return 0 }
        var volumeAddress = address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume, scope: kAudioDevicePropertyScopeOutput)
        var volume: Float32 = 0
        size = UInt32(MemoryLayout<Float32>.size)
        return AudioObjectGetPropertyData(id, &volumeAddress, 0, nil, &size, &volume) == noErr ? volume : nil
    }

    public static func write(_ value: Float) {
        guard let id = device() else { return }
        var volumeAddress = address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume, scope: kAudioDevicePropertyScopeOutput)
        var volume = min(1, max(0, value))
        AudioObjectSetPropertyData(id, &volumeAddress, 0, nil, UInt32(MemoryLayout<Float32>.size), &volume)
        var mute = address(kAudioDevicePropertyMute, scope: kAudioDevicePropertyScopeOutput)
        var off: UInt32 = 0
        AudioObjectSetPropertyData(id, &mute, 0, nil, UInt32(MemoryLayout<UInt32>.size), &off)
    }
}

/// Modifier state for the keycaps. Reads CGEvent flags; asks for nothing.
@MainActor public final class HelpiiModifierFlagsChangeMonitor: ObservableObject {
    @Published public private(set) var state = TutorialModifierKeyState()
    private var global: Any?
    private var local: Any?
    private var timer: Timer?

    public init() {}

    /// Poll interval: 0.5 s with Accessibility, 0.05 s otherwise.
    public nonisolated static func pollInterval(trusted: Bool) -> Double { trusted ? 0.5 : 0.05 }

    public func start() {
        stop()
        refresh()
        local = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            MainActor.assumeIsolated { self?.refresh() }
            return event
        }
        let trusted = AXIsProcessTrusted()
        if trusted {
            global = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged) { [weak self] _ in
                MainActor.assumeIsolated { self?.refresh() }
            }
        }
        let timer = Timer(timeInterval: Self.pollInterval(trusted: trusted), repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    public func stop() {
        if let local { NSEvent.removeMonitor(local) }
        if let global { NSEvent.removeMonitor(global) }
        local = nil
        global = nil
        timer?.invalidate()
        timer = nil
    }

    private func refresh() {
        let next = TutorialModifierKeyState(flags: CGEventSource.flagsState(.combinedSessionState).rawValue)
        if next != state { state = next }
    }
}
