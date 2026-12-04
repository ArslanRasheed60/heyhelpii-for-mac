import AVFoundation

/// `AVAudioPlayer` behind `LessonAudioPlaying`.
public final class AVLessonAudioPlayer: LessonAudioPlaying {
    private let player: AVAudioPlayer

    public init?(url: URL) {
        guard let player = try? AVAudioPlayer(contentsOf: url) else { return nil }
        self.player = player
    }

    public var currentTime: TimeInterval {
        get { player.currentTime }
        set { player.currentTime = newValue }
    }

    @discardableResult
    public func prepareToPlay() -> Bool { player.prepareToPlay() }

    @discardableResult
    public func play() -> Bool { player.play() }

    public func pause() { player.pause() }

    public func stop() { player.stop() }
}
