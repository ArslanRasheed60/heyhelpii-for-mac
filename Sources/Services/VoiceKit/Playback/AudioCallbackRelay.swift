import AVFoundation
import Foundation

/// A callback read and fired from whichever thread the audio system chose. Tap blocks and `AVAudioEngineConfigurationChange` do not run on the main
/// thread, so the backends' main-actor state can't be asserted there. The holder is set on main and read here.
final class AudioCallbackRelay<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var callback: (@Sendable (Value) -> Void)?

    var current: (@Sendable (Value) -> Void)? {
        get { lock.withLock { callback } }
        set { lock.withLock { callback = newValue } }
    }

    func fire(_ value: Value) { current?(value) }
}

/// The callback runs on whatever thread posted it; `VoicePlaybackEngine` and the hands-free lane hop by themselves.
final class AudioEngineChangeObserver {
    let relay = AudioCallbackRelay<Void>()
    private var token: (any NSObjectProtocol)?

    func observe(_ engine: AnyObject, center: NotificationCenter = .default) {
        stop(center: center)
        let relay = relay
        token = center.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil) { _ in relay.fire(()) }
    }

    func stop(center: NotificationCenter = .default) {
        if let token { center.removeObserver(token) }
        token = nil
    }
}
