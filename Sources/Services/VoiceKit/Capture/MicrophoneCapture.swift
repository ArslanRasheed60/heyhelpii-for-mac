import Dispatch
import Foundation

/// What `MicrophoneCapture` needs from the system. `AVCaptureMicrophoneBackend` is the real one.
public protocol MicrophoneCaptureBackend: AnyObject {
    /// PCM16 mono 24 kHz, any length, on the backend's delivery queue.
    var onPCM16: (@Sendable (Data) -> Void)? { get set }
    var onRuntimeError: (@Sendable (String) -> Void)? { get set }
    /// Resolves the device (override first, then the app's selection), adds input and output, and starts.
    func start(deviceOverrideID: String?) throws -> MicrophoneDevice?
    func stop()
    func availableDevices() -> [MicrophoneDevice]
}

public protocol VoiceRepeatingTimer: AnyObject {
    func start(every seconds: TimeInterval, _ tick: @escaping @Sendable () -> Void)
    func stop()
}

public final class DispatchVoiceRepeatingTimer: VoiceRepeatingTimer, @unchecked Sendable {
    private let queue: DispatchQueue
    private var timer: (any DispatchSourceTimer)?

    public init(label: String) {
        queue = DispatchQueue(label: label)
    }

    public func start(every seconds: TimeInterval, _ tick: @escaping @Sendable () -> Void) {
        stop()
        let source = DispatchSource.makeTimerSource(queue: queue)
        source.schedule(deadline: .now() + seconds, repeating: seconds)
        source.setEventHandler(handler: tick)
        source.resume()
        timer = source
    }

    public func stop() {
        timer?.cancel()
        timer = nil
    }
}

/// `RealtimeMicrophoneCapture`: chunking, the liveness watchdog, the rebuild ladder and the Bluetooth hold, over an
/// injected backend. Thread safe: the backend delivers on its queue and control arrives from the main actor.
public final class MicrophoneCapture: @unchecked Sendable {
    private let backend: any MicrophoneCaptureBackend
    private let clock: any VoiceClock
    private let timer: any VoiceRepeatingTimer
    private let telemetry: VoiceTelemetry
    private let lock = NSLock()

    private var chunker = PCM16Chunker()
    private var liveness = CaptureLiveness()
    private var deliveriesMuted = false
    private var running = false
    private var currentDevice: MicrophoneDevice?
    private var overrideDeviceID: String?

    /// One chunk of at least 4800 bytes. Called on the delivery queue, in order.
    public var onChunk: (@Sendable (Data) -> Void)?
    /// The third rebuild did not bring audio back. The argument is the device name when known.
    public var onRebuildLadderExhausted: (@Sendable (String?) -> Void)?

    public init(
        backend: any MicrophoneCaptureBackend,
        clock: any VoiceClock = SystemVoiceClock(),
        timer: any VoiceRepeatingTimer = DispatchVoiceRepeatingTimer(label: "com.devfamz.helpii.voice.capture.liveness"),
        telemetry: VoiceTelemetry = .system
    ) {
        self.backend = backend
        self.clock = clock
        self.timer = timer
        self.telemetry = telemetry
        backend.onPCM16 = { [weak self] data in self?.receive(data) }
        backend.onRuntimeError = { [weak self] message in self?.runtimeError(message) }
    }

    public var isRunning: Bool { locked { running } }

    public var device: MicrophoneDevice? { locked { currentDevice } }

    /// Read for the dead-air threshold.
    public var isCapturingFromBluetoothDevice: Bool { locked { currentDevice?.isBluetooth ?? false } }

    public var pinnedDeviceID: String? { locked { overrideDeviceID } }

    public func start(overrideDeviceID override: String? = nil) throws {
        locked {
            if let override { overrideDeviceID = override }
            chunker = PCM16Chunker()
            liveness.beginCapture()
            deliveriesMuted = false
        }
        let pinned = locked { overrideDeviceID }
        do {
            let device = try backend.start(deviceOverrideID: pinned)
            locked {
                currentDevice = device
                running = true
            }
        } catch {
            locked {
                liveness.endCapture()
                running = false
            }
            throw error
        }
        timer.start(every: CaptureLiveness.tickSeconds) { [weak self] in self?.tickLiveness() }
    }

    /// Flushes the tail chunk, then stops.
    public func stop() {
        flushTail()
        locked {
            liveness.endCapture()
            running = false
            deliveriesMuted = false
        }
        timer.stop()
        backend.stop()
    }

    /// Flushes the tail, then keeps the session open without delivering, so a headset keeps its profile.
    public func muteDeliveriesHoldingSession() {
        flushTail()
        locked { deliveriesMuted = true }
        telemetry.log(
            "mic deliveries muted — keeping the Bluetooth capture session open so the headset keeps its current audio profile")
    }

    /// A new press reuses a held session.
    public func resumeDeliveries() {
        locked {
            chunker = PCM16Chunker()
            deliveriesMuted = false
        }
    }

    /// Pins a failover device and moves to it now when capture is running.
    public func pin(deviceID: String?) {
        let shouldRebuild = locked { () -> Bool in
            overrideDeviceID = deviceID
            return running
        }
        if shouldRebuild {
            _ = rebuild(reason: "failover", attempt: 0)
        }
    }

    func tickLiveness() {
        let decision = locked { liveness.tick(now: clock.now()) }
        switch decision {
        case .none:
            break
        case .rebuild(let attempt, let reason):
            _ = rebuild(reason: reason, attempt: attempt)
        case .gaveUp:
            telemetry.event(VoiceAnalyticsEvent.micCaptureRebuildGaveUp, [:])
            let name = locked { currentDevice?.name }
            onRebuildLadderExhausted?(name)
        }
    }

    private func rebuild(reason: String, attempt: Int) -> Bool {
        let pinned = locked { overrideDeviceID }
        backend.stop()
        do {
            let device = try backend.start(deviceOverrideID: pinned)
            locked { currentDevice = device }
            telemetry.event(VoiceAnalyticsEvent.micCaptureRebuild, ["reason": reason, "attempt": String(attempt)])
            return true
        } catch {
            telemetry.event(
                VoiceAnalyticsEvent.micCaptureRebuildFailed,
                ["reason": reason, "attempt": String(attempt), "error": String(describing: error)])
            return false
        }
    }

    private func runtimeError(_ message: String) {
        telemetry.event(VoiceAnalyticsEvent.micCaptureRuntimeError, ["message": message])
    }

    private func receive(_ data: Data) {
        let chunk = locked { () -> Data? in
            liveness.sampleDelivered(at: clock.now())
            guard !deliveriesMuted, running else { return nil }
            return chunker.append(data)
        }
        if let chunk { onChunk?(chunk) }
    }

    private func flushTail() {
        let tail = locked { deliveriesMuted ? nil : chunker.flush() }
        if let tail { onChunk?(tail) }
    }

    private func locked<T>(_ body: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }
}
