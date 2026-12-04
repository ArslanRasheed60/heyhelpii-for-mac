import Foundation
import Combine
import CoreGraphics

public enum MicrophoneAuthorization: Sendable { case notDetermined, authorized, other }
public enum MicrophoneTestStatusColor: String, Sendable {
    case secondary = "#9093A0"
    case accent = "#2563eb"
    case warning = "#FFB224"
}

public enum MicrophoneTestError: Error, Equatable {
    case noAudioCaptureDeviceAvailable, cannotAddAudioDeviceInput, cannotAddAudioDataOutput
}

/// Own AVCaptureSession at lpcm 24 kHz float32 mono. Live: `LiveMicrophoneTestBackend`.
public protocol MicrophoneTestBackend: AnyObject {
    var authorization: MicrophoneAuthorization { get }
    func requestAccess(_ completion: @escaping @MainActor (Bool) -> Void)
    /// Configures and runs on the capture queue; failure hops to main.
    func startCapture(onLevel: @escaping @Sendable (CGFloat) -> Void, onFailure: @escaping @MainActor (Error) -> Void)
    func stopCapture()
}

public enum MicrophoneMeter {
    public static let gain = 10.2
    public static let decay: CGFloat = 0.68
    public static let heardThreshold: CGFloat = 0.045
    public static let throttleSeconds = 0.06
    public static let noSignalSeconds = 2.2

    /// `min(1, max(0, rms × 10.2))`; zero frames are ignored.
    public static func level(samples: [Float]) -> CGFloat? {
        guard !samples.isEmpty else { return nil }
        let sum = samples.reduce(0.0) { $0 + Double($1) * Double($1) }
        return CGFloat(min(1, max(0, (sum / Double(samples.count)).squareRoot() * gain)))
    }
}

@MainActor
public final class MicrophoneTestController: ObservableObject {
    public enum Copy {
        public static let idle = "Tap to test selected input"
        public static let waiting = "Waiting for mic access"
        public static let permissionOff = "Mic access is turned off"
        public static let listening = "Listening..."
        public static let receiving = "Receiving audio"
        public static let noSignal = "HeyHelpii can't hear you. Try different microphone."
        public static let failed = "The mic test didn't start"
    }

    @Published public private(set) var isTesting = false
    @Published public private(set) var inputLevel: CGFloat = 0
    @Published public private(set) var statusText = Copy.idle
    @Published public private(set) var statusColor = MicrophoneTestStatusColor.secondary

    private let backend: MicrophoneTestBackend
    private let scheduler: MainScheduling
    private let clock: SystemClock
    private var noSignalWork: ScheduledWork?
    private var hasHeardAudio = false
    private var lastLevelUpdateDate = Date.distantPast

    public init(backend: MicrophoneTestBackend, scheduler: MainScheduling, clock: SystemClock) {
        self.backend = backend
        self.scheduler = scheduler
        self.clock = clock
    }

    public func toggle() { isTesting ? stop() : start() }

    public func start() {
        guard !isTesting else { return }
        switch backend.authorization {
        case .notDetermined:
            setStatus(Copy.waiting, .secondary)
            backend.requestAccess { [weak self] granted in
                granted ? self?.begin() : self?.permissionOff()
            }
        case .authorized: begin()
        case .other: permissionOff()
        }
    }

    private func permissionOff() {
        isTesting = false
        setStatus(Copy.permissionOff, .warning)
    }

    private func begin() {
        noSignalWork?.cancel()
        hasHeardAudio = false
        inputLevel = 0
        isTesting = true
        setStatus(Copy.listening, .secondary)
        noSignalWork = scheduler.schedule(after: MicrophoneMeter.noSignalSeconds) { [weak self] in self?.noSignalFired() }
        backend.startCapture(
            onLevel: { [weak self] level in Task { @MainActor in self?.receive(level: level) } },
            onFailure: { [weak self] _ in
                // The no-signal item is not cancelled here; it is guarded by isTesting.
                self?.isTesting = false
                self?.setStatus(Copy.failed, .warning)
            })
    }

    /// Applies the 0.06 s throttle, then the meter update.
    public func receive(level: CGFloat) {
        let now = clock.now()
        guard now.timeIntervalSince(lastLevelUpdateDate) >= MicrophoneMeter.throttleSeconds else { return }
        lastLevelUpdateDate = now
        guard isTesting else { return }
        let shown = max(level, inputLevel * MicrophoneMeter.decay)
        inputLevel = min(1, max(0, shown))
        if shown >= MicrophoneMeter.heardThreshold {
            hasHeardAudio = true
            setStatus(Copy.receiving, .accent)
        }
    }

    private func noSignalFired() {
        guard isTesting, !hasHeardAudio else { return }
        setStatus(Copy.noSignal, .warning)
    }

    public func stop() {
        noSignalWork?.cancel()
        noSignalWork = nil
        hasHeardAudio = false
        isTesting = false
        inputLevel = 0
        setStatus(Copy.idle, .secondary)
        backend.stopCapture()
    }

    private func setStatus(_ text: String, _ color: MicrophoneTestStatusColor) {
        statusText = text
        statusColor = color
    }
}
