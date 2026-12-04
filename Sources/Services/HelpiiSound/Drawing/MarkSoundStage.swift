import Foundation

public struct SoundPoint: Sendable, Equatable {
    public var x: Double
    public var y: Double

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }
}

/// One pen stroke the painter laid down for a mark, in canvas units on the drawing clock.
public struct PaintedPenStroke: Sendable, Equatable {
    public var points: [SoundPoint]
    public var beginTime: TimeInterval
    public var duration: TimeInterval
    public var timing: UnitBezierTiming

    public init(points: [SoundPoint], beginTime: TimeInterval, duration: TimeInterval, timing: UnitBezierTiming) {
        self.points = points
        self.beginTime = beginTime
        self.duration = duration
        self.timing = timing
    }

    public var polylineLength: Double {
        zip(points, points.dropFirst()).reduce(0) { $0 + hypot($1.1.x - $1.0.x, $1.1.y - $1.0.y) }
    }
}

/// The painter's report for one mark: when its layers run and its pen strokes.
public struct PaintedMarkTiming: Sendable, Equatable {
    public var markIndex: Int
    public var beginTime: TimeInterval
    public var endTime: TimeInterval
    public var strokes: [PaintedPenStroke]

    public init(markIndex: Int, beginTime: TimeInterval, endTime: TimeInterval, strokes: [PaintedPenStroke]) {
        self.markIndex = markIndex
        self.beginTime = beginTime
        self.endTime = endTime
        self.strokes = strokes
    }
}

public struct PendingMarkSound: Sendable, Equatable {
    public var sound: MarkSound
    public var fallbackBeginTime: TimeInterval
    public var fallbackDuration: TimeInterval
}

/// Turns received mark sounds into timed items, on the renderer's side. Holds nothing but pure state.
public struct MarkSoundStage: Sendable {
    /// A pen stroke needs this much duration to qualify, and the mixer skips anything shorter.
    public static let minimumStrokeDuration = 0.02
    /// Ink shorter than this gets no fallback stroke.
    public static let minimumFallbackDuration = 0.1
    /// Gain of an event before the filter replaces it with the table gain.
    public static let placeholderGain: Float = 1

    public private(set) var pending: [Int: PendingMarkSound] = [:]

    public init() {}

    public mutating func receive(markIndex: Int, message: MarkSoundMessage, clockNow: TimeInterval) {
        pending[markIndex] = PendingMarkSound(
            sound: message.sound,
            fallbackBeginTime: clockNow + message.delay,
            fallbackDuration: message.duration
        )
    }

    /// Items for marks the painter painted, consuming their pending entries. `hostOffset` is the host clock
    /// minus the drawing clock. Output is unfiltered.
    public mutating func itemsForPaintedMarks(_ marks: [PaintedMarkTiming], pointsPerUnit: Double, hostOffset: TimeInterval) -> [DrawingSoundItem] {
        var items: [DrawingSoundItem] = []
        for mark in marks {
            guard let entry = pending.removeValue(forKey: mark.markIndex) else { continue }
            if let texture = entry.sound.texture {
                let qualifying = mark.strokes.filter { $0.points.count >= 2 && $0.duration > Self.minimumStrokeDuration }
                items += qualifying.map { stroke in
                    .stroke(DrawingSoundStrokeItem(
                        texture: texture,
                        beginTime: stroke.beginTime + hostOffset,
                        duration: stroke.duration,
                        lengthInPoints: stroke.polylineLength * pointsPerUnit,
                        timing: stroke.timing
                    ))
                }
                let span = mark.endTime - mark.beginTime
                if qualifying.isEmpty, span > Self.minimumFallbackDuration {
                    items.append(.stroke(.fallback(texture: texture, beginTime: mark.beginTime + hostOffset, duration: span)))
                }
            }
            items += entry.sound.events.map { event in
                eventItem(event, begin: mark.beginTime, end: mark.endTime, hostOffset: hostOffset)
            }
        }
        return items
    }

    /// Items for every mark left pending, which empties the map. Runs after each bridge call once render ops are
    /// drained, for marks that painted nothing. Output is unfiltered. Marks go in index order so the result is
    /// deterministic.
    public mutating func itemsForUnpaintedMarks(hostOffset: TimeInterval) -> [DrawingSoundItem] {
        var items: [DrawingSoundItem] = []
        for index in pending.keys.sorted() {
            guard let entry = pending[index] else { continue }
            let begin = entry.fallbackBeginTime
            if let texture = entry.sound.texture, entry.fallbackDuration > Self.minimumFallbackDuration {
                items.append(.stroke(.fallback(texture: texture, beginTime: begin + hostOffset, duration: entry.fallbackDuration)))
            }
            items += entry.sound.events.map { event in
                eventItem(event, begin: begin, end: begin + entry.fallbackDuration, hostOffset: hostOffset)
            }
        }
        pending = [:]
        return items
    }

    public mutating func reset() {
        pending = [:]
    }

    private func eventItem(_ event: MarkSoundEvent, begin: TimeInterval, end: TimeInterval, hostOffset: TimeInterval) -> DrawingSoundItem {
        .event(DrawingSoundEventItem(
            soundID: event.id,
            beginTime: (event.fromEnd ? end : begin) + event.at + hostOffset,
            gain: Self.placeholderGain
        ))
    }
}
