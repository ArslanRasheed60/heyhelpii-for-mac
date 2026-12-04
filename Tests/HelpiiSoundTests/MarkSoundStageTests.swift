import Testing
@testable import HelpiiSound

private let easing = UnitBezierTiming(x1: 0.3, y1: 0.1, x2: 0.7, y2: 0.9)

private func penStroke(points: Int = 3, begin: Double = 1, duration: Double = 0.5) -> PaintedPenStroke {
    PaintedPenStroke(points: (0..<points).map { SoundPoint(x: Double($0) * 3, y: Double($0) * 4) }, beginTime: begin, duration: duration, timing: easing)
}

private func message(texture: DrawingSoundTexture? = nil, events: [MarkSoundEvent] = [], delay: Double = 0, duration: Double = 0) -> MarkSoundMessage {
    MarkSoundMessage(sound: MarkSound(texture: texture, events: events), startsIn: (delay: delay, duration: duration))
}

@Suite("Timed items")
struct MarkSoundStageTests {
    @Test("Reception stores the fallback placement on the drawing clock")
    func reception() {
        var stage = MarkSoundStage()
        stage.receive(markIndex: 4, message: message(texture: .felt, delay: 0.25, duration: 0.5), clockNow: 10)
        #expect(stage.pending[4] == PendingMarkSound(sound: MarkSound(texture: .felt), fallbackBeginTime: 10.25, fallbackDuration: 0.5))
    }

    @Test("Each qualifying pen stroke becomes its own item")
    func paintedStrokes() {
        var stage = MarkSoundStage()
        stage.receive(markIndex: 0, message: message(texture: .pencil), clockNow: 0)
        let mark = PaintedMarkTiming(markIndex: 0, beginTime: 1, endTime: 3, strokes: [penStroke(begin: 1), penStroke(points: 2, begin: 2, duration: 0.25)])
        let items = stage.itemsForPaintedMarks([mark], pointsPerUnit: 2, hostOffset: 100)
        #expect(items == [
            .stroke(DrawingSoundStrokeItem(texture: .pencil, beginTime: 101, duration: 0.5, lengthInPoints: 20, timing: easing)),
            .stroke(DrawingSoundStrokeItem(texture: .pencil, beginTime: 102, duration: 0.25, lengthInPoints: 10, timing: easing)),
        ])
        #expect(stage.pending.isEmpty)
    }

    @Test("A pen stroke needs two points and more than 0.02 s", arguments: [(1, 0.5), (0, 0.5), (2, 0.02), (2, 0.0)])
    func unqualifiedStroke(points: Int, duration: Double) {
        var stage = MarkSoundStage()
        stage.receive(markIndex: 0, message: message(texture: .felt), clockNow: 0)
        let mark = PaintedMarkTiming(markIndex: 0, beginTime: 1, endTime: 1.05, strokes: [penStroke(points: points, duration: duration)])
        #expect(stage.itemsForPaintedMarks([mark], pointsPerUnit: 1, hostOffset: 0).isEmpty)
    }

    @Test("A pen stroke just over 0.02 s qualifies")
    func shortestStroke() {
        var stage = MarkSoundStage()
        stage.receive(markIndex: 0, message: message(texture: .felt), clockNow: 0)
        let mark = PaintedMarkTiming(markIndex: 0, beginTime: 1, endTime: 1.05, strokes: [penStroke(points: 2, duration: 0.021)])
        #expect(stage.itemsForPaintedMarks([mark], pointsPerUnit: 1, hostOffset: 0).count == 1)
    }

    @Test("No qualifying stroke and more than 0.1 s of ink: one fallback stroke for the mark")
    func paintedFallback() {
        var stage = MarkSoundStage()
        stage.receive(markIndex: 0, message: message(texture: .writing), clockNow: 0)
        let mark = PaintedMarkTiming(markIndex: 0, beginTime: 1, endTime: 2.5, strokes: [penStroke(points: 1)])
        #expect(stage.itemsForPaintedMarks([mark], pointsPerUnit: 1, hostOffset: 10) == [
            .stroke(.fallback(texture: .writing, beginTime: 11, duration: 1.5)),
        ])
    }

    @Test("Ink of 0.1 s or less gets no fallback")
    func paintedFallbackFloor() {
        var stage = MarkSoundStage()
        stage.receive(markIndex: 0, message: message(texture: .writing), clockNow: 0)
        let mark = PaintedMarkTiming(markIndex: 0, beginTime: 0, endTime: 0.1, strokes: [])
        #expect(stage.itemsForPaintedMarks([mark], pointsPerUnit: 1, hostOffset: 0).isEmpty)
    }

    @Test("Ink just over 0.1 s gets the fallback, painted or not")
    func fallbackFloorFromAbove() {
        var painted = MarkSoundStage()
        painted.receive(markIndex: 0, message: message(texture: .writing), clockNow: 0)
        let mark = PaintedMarkTiming(markIndex: 0, beginTime: 0, endTime: 0.11, strokes: [])
        #expect(painted.itemsForPaintedMarks([mark], pointsPerUnit: 1, hostOffset: 0).count == 1)

        var unpainted = MarkSoundStage()
        unpainted.receive(markIndex: 0, message: message(texture: .writing, duration: 0.11), clockNow: 0)
        #expect(unpainted.itemsForUnpaintedMarks(hostOffset: 0).count == 1)
    }

    @Test("Fallback stroke is a steady 450 points per second, loudness 0.784 and rate 1.014")
    func fallbackShape() {
        let stroke = DrawingSoundStrokeItem.fallback(texture: .felt, beginTime: 7, duration: 2)
        #expect(stroke.lengthInPoints == 900)
        #expect(stroke.timing == .linear)
        let response = PenSpeedResponse(pointsPerSecond: stroke.lengthInPoints * stroke.timing.slope(atProgress: 0.5) / stroke.duration)
        #expect(isClose(response.loudness, 0.784, within: 0.0005))
        #expect(isClose(response.rate, 1.014, within: 0.0005))
    }

    @Test("Painted events are timed from the mark's begin or end, plus offset and host mapping")
    func paintedEvents() {
        var stage = MarkSoundStage()
        let events = [MarkSoundEvent(id: "tape", at: 0.12), MarkSoundEvent(id: "pen-flick", at: -0.04, fromEnd: true)]
        stage.receive(markIndex: 2, message: message(events: events), clockNow: 0)
        let mark = PaintedMarkTiming(markIndex: 2, beginTime: 1, endTime: 3, strokes: [penStroke()])
        let items = stage.itemsForPaintedMarks([mark], pointsPerUnit: 1, hostOffset: 100)
        #expect(items == [
            .event(DrawingSoundEventItem(soundID: "tape", beginTime: 1 + 0.12 + 100, gain: 1)),
            .event(DrawingSoundEventItem(soundID: "pen-flick", beginTime: 3 - 0.04 + 100, gain: 1)),
        ])
    }

    @Test("A mark without a texture yields no strokes, whatever the painter drew")
    func noTextureNoStrokes() {
        var stage = MarkSoundStage()
        stage.receive(markIndex: 0, message: message(events: [MarkSoundEvent(id: "tada")]), clockNow: 0)
        let mark = PaintedMarkTiming(markIndex: 0, beginTime: 0, endTime: 5, strokes: [penStroke()])
        #expect(stage.itemsForPaintedMarks([mark], pointsPerUnit: 1, hostOffset: 0).count == 1)
    }

    @Test("Only pending marks are consumed, and only once")
    func consumption() {
        var stage = MarkSoundStage()
        stage.receive(markIndex: 0, message: message(events: [MarkSoundEvent(id: "tada")]), clockNow: 0)
        stage.receive(markIndex: 1, message: message(events: [MarkSoundEvent(id: "ding")]), clockNow: 0)
        let first = PaintedMarkTiming(markIndex: 0, beginTime: 0, endTime: 1, strokes: [])
        let unknown = PaintedMarkTiming(markIndex: 9, beginTime: 0, endTime: 1, strokes: [penStroke()])
        #expect(stage.itemsForPaintedMarks([first, unknown], pointsPerUnit: 1, hostOffset: 0).count == 1)
        #expect(stage.itemsForPaintedMarks([first], pointsPerUnit: 1, hostOffset: 0).isEmpty)
        #expect(Array(stage.pending.keys) == [1])
    }

    @Test("Unpainted marks use the fallback placement and empty the map")
    func unpainted() {
        var stage = MarkSoundStage()
        let events = [MarkSoundEvent(id: "slide", at: 0.1), MarkSoundEvent(id: "pen-flick", at: -0.04, fromEnd: true)]
        stage.receive(markIndex: 3, message: message(texture: .eraser, events: events, delay: 0.5, duration: 2), clockNow: 10)
        let items = stage.itemsForUnpaintedMarks(hostOffset: 100)
        #expect(items == [
            .stroke(.fallback(texture: .eraser, beginTime: 110.5, duration: 2)),
            .event(DrawingSoundEventItem(soundID: "slide", beginTime: 10.5 + 0.1 + 100, gain: 1)),
            .event(DrawingSoundEventItem(soundID: "pen-flick", beginTime: 12.5 - 0.04 + 100, gain: 1)),
        ])
        #expect(stage.pending.isEmpty)
        #expect(stage.itemsForUnpaintedMarks(hostOffset: 100).isEmpty)
    }

    @Test("Unpainted fallback stroke needs more than 0.1 s and a texture")
    func unpaintedFloor() {
        var stage = MarkSoundStage()
        stage.receive(markIndex: 0, message: message(texture: .felt, duration: 0.1), clockNow: 0)
        stage.receive(markIndex: 1, message: message(events: [MarkSoundEvent(id: "tada")], duration: 5), clockNow: 0)
        #expect(stage.itemsForUnpaintedMarks(hostOffset: 0) == [
            .event(DrawingSoundEventItem(soundID: "tada", beginTime: 0, gain: 1)),
        ])
    }

    @Test("Polyline length is the sum of its segments")
    func polyline() {
        #expect(penStroke(points: 3).polylineLength == 10)
        #expect(penStroke(points: 1).polylineLength == 0)
        #expect(penStroke(points: 0).polylineLength == 0)
    }

    @Test("Reset forgets everything pending")
    func reset() {
        var stage = MarkSoundStage()
        stage.receive(markIndex: 0, message: message(texture: .felt, duration: 1), clockNow: 0)
        stage.reset()
        #expect(stage.pending.isEmpty)
    }
}
