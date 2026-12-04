import Foundation

/// The drawing engine's sound duties in one object: classify marks, gate on preferences and the drawing clock, time
/// items to what was painted, filter, and hand them to the shared player. Use one per drawing engine, on that engine's
/// thread.
public final class DrawingSoundDirector {
    public struct DrawingClockState: Sendable, Equatable {
        public var now: TimeInterval
        public var isPaused: Bool

        public init(now: TimeInterval, isPaused: Bool) {
            self.now = now
            self.isPaused = isPaused
        }
    }

    public var onSoundsScheduled: (([DrawingSoundItem]) -> Void)?

    private let player: DrawingSoundPlayer
    private let hostClock: any SoundClock
    private let drawingClock: () -> DrawingClockState
    private let preferences: () -> DrawingSoundPreferences

    private var classifier = MarkSoundClassifier()
    private var stage = MarkSoundStage()
    private var filter = DrawingSoundFilter()

    public init(
        player: DrawingSoundPlayer = .shared,
        hostClock: any SoundClock = HostSoundClock(),
        preferences: @escaping () -> DrawingSoundPreferences = { DrawingSoundPreferences() },
        drawingClock: @escaping () -> DrawingClockState
    ) {
        self.player = player
        self.hostClock = hostClock
        self.preferences = preferences
        self.drawingClock = drawingClock
    }

    public var pendingMarkCount: Int { stage.pending.count }

    public func beginStream() {
        if preferences().soundsEnabled { player.preload() }
    }

    /// A paced mark was painted by the bridge. `startsIn` is the engine's placement, nil if it has none yet. The
    /// JavaScript path can call `receive(markIndex:json:)` instead.
    public func markDrawn(markIndex: Int, mark: MarkSoundInput, startsIn: (delay: TimeInterval, duration: TimeInterval)?) {
        guard let sound = classifier.classify(mark) else { return }
        receive(markIndex: markIndex, message: MarkSoundMessage(sound: sound, startsIn: startsIn))
    }

    public func receive(markIndex: Int, json: String) {
        guard let message = MarkSoundMessage(json: json) else { return }
        receive(markIndex: markIndex, message: message)
    }

    public func receive(markIndex: Int, message: MarkSoundMessage) {
        let clock = drawingClock()
        guard preferences().soundsEnabled, !clock.isPaused else { return }
        stage.receive(markIndex: markIndex, message: message, clockNow: clock.now)
    }

    /// The painter's per-mark report. Only entries that passed the gates at reception are pending.
    public func marksPainted(_ marks: [PaintedMarkTiming], pointsPerUnit: Double) {
        guard !stage.pending.isEmpty else { return }
        let items = stage.itemsForPaintedMarks(marks, pointsPerUnit: pointsPerUnit, hostOffset: hostOffset(drawingClock()))
        scheduleFiltered(items)
    }

    /// Call after every bridge call and timer, once render ops are drained: whatever is still pending painted nothing.
    public func drainUnpaintedMarks() {
        guard !stage.pending.isEmpty else { return }
        let clock = drawingClock()
        let items = stage.itemsForUnpaintedMarks(hostOffset: hostOffset(clock))
        if preferences().soundsEnabled, !clock.isPaused {
            scheduleFiltered(items)
        }
    }

    /// A real action button went up. It goes through the same filter as stream events.
    public func realButtonAppeared() {
        guard preferences().soundsEnabled, !drawingClock().isPaused else { return }
        scheduleFiltered([.event(DrawingSoundEventItem(soundID: "button-appear", beginTime: hostClock.now, gain: MarkSoundStage.placeholderGain))])
    }

    /// Clear: forgets pending marks, cards and throttles, and fades this engine's voices.
    public func clear() {
        classifier.reset()
        stage.reset()
        filter.reset()
        player.stop(owner: DrawingSoundOwner(self))
    }

    private func hostOffset(_ clock: DrawingClockState) -> TimeInterval {
        hostClock.now - clock.now
    }

    private func scheduleFiltered(_ items: [DrawingSoundItem]) {
        let kept = filter.apply(items, penSoundsEnabled: preferences().penSoundsEnabled)
        guard !kept.isEmpty else { return }
        onSoundsScheduled?(kept)
        player.schedule(kept, owner: DrawingSoundOwner(self))
    }
}
