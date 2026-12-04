import Testing
@testable import HelpiiSound

private let owner = DrawingSoundOwner(rawValue: 7)

private func event(_ id: String = "tada", at begin: Double, gain: Float = 1) -> DrawingSoundItem {
    .event(DrawingSoundEventItem(soundID: id, beginTime: begin, gain: gain))
}

@Suite("Drawing sound player lifecycle")
struct DrawingSoundPlayerTests {
    @Test("Preload loads clips, starts the output and counts as activity")
    func preload() {
        let rig = DrawingRig()
        rig.output.presentationLatency = 0.25
        rig.player.preload()
        rig.queue.drain()
        #expect(rig.output.startCount == 1)
        #expect(rig.player.mixState.clips.count == 6)
        #expect(rig.player.mixState.lastActiveTime == rig.clock.now)
        #expect(rig.player.mixState.outputLatency == 0.25)
    }

    @Test("Clips load once, sorted, however often they are wanted")
    func clipsLoadOnce() {
        let rig = DrawingRig()
        rig.player.preload()
        rig.player.schedule([event(at: rig.clock.now)], owner: owner)
        rig.queue.drain()
        rig.player.schedule([event(at: rig.clock.now)], owner: owner)
        rig.queue.drain()
        #expect(rig.source.listingCount == 1)
    }

    @Test("Schedule makes voices and starts the output")
    func schedule() {
        let rig = DrawingRig()
        rig.player.schedule([event(at: rig.clock.now + 1, gain: 0.8), .stroke(.fallback(texture: .felt, beginTime: rig.clock.now, duration: 1))], owner: owner)
        rig.queue.drain()
        #expect(rig.voices.count == 2)
        #expect(rig.voices.map(\.isStroke) == [false, true])
        #expect(rig.voices.allSatisfy { $0.owner == owner })
        #expect(rig.output.startCount == 1)
        #expect(rig.player.mixState.lastActiveTime == rig.clock.now + 3)
    }

    @Test("Nothing playable leaves the output alone")
    func nothingPlayable() {
        let rig = DrawingRig()
        rig.player.schedule([], owner: owner)
        rig.player.schedule([event(at: rig.clock.now - 0.1)], owner: owner)
        rig.player.schedule([event("ding", at: rig.clock.now)], owner: owner)
        rig.queue.drain()
        #expect(rig.voices.isEmpty)
        #expect(rig.output.startCount == 0)
    }

    @Test("Items are judged late when the queue gets to them")
    func lateByQueueTime() {
        let rig = DrawingRig()
        rig.player.schedule([event(at: rig.clock.now)], owner: owner)
        rig.clock.now += 0.2
        rig.queue.drain()
        #expect(rig.voices.isEmpty)
    }

    @Test("Stop fades the owner's voices on the render")
    func stopOwner() {
        let rig = DrawingRig()
        rig.player.schedule([event(at: rig.clock.now)], owner: owner)
        rig.queue.drain()
        _ = rig.output.pull(frames: 4, hostTime: rig.clock.now)
        rig.player.stop(owner: owner)
        #expect(rig.voices[0].isStopping)
        let tail = rig.output.pull(frames: 4000, hostTime: rig.clock.now + 4 / 48_000)
        #expect(rig.voices[0].isFinished)
        #expect(tail.last == 0)
    }

    @Test("Render takes the timestamp's host time, or the clock when it has none")
    func renderTime() {
        let rig = DrawingRig()
        let begin = rig.clock.now + 1
        rig.player.schedule([event(at: begin)], owner: owner)
        rig.queue.drain()
        #expect(rig.output.pull(frames: 1, hostTime: nil)[0] == 0)
        #expect(rig.output.pull(frames: 1, hostTime: begin - 0.5)[0] == 0)
        #expect(rig.output.pull(frames: 1, hostTime: begin)[0] > 0)
        rig.clock.now = begin + 0.001
        #expect(rig.output.pull(frames: 1, hostTime: nil)[0] > 0)
    }

    @Test("Start failure logs the expected line, and the next schedule retries")
    func startFailure() {
        let rig = DrawingRig()
        rig.output.startError = TestStartError()
        rig.player.preload()
        rig.queue.drain()
        #expect(rig.logs.lines == ["drawing sounds: audio output failed to start (no device)"])
        #expect(rig.queue.pendingRepeatingTaskCount == 0)
        rig.output.startError = nil
        rig.player.schedule([event(at: rig.clock.now)], owner: owner)
        rig.queue.drain()
        #expect(rig.output.isRunning)
        #expect(rig.queue.pendingRepeatingTaskCount == 1)
    }

    @Test("A running output is not started again")
    func startOnce() {
        let rig = DrawingRig()
        rig.player.preload()
        rig.player.preload()
        rig.player.schedule([event(at: rig.clock.now)], owner: owner)
        rig.queue.drain()
        #expect(rig.output.startCount == 1)
        #expect(rig.queue.pendingRepeatingTaskCount == 1)
    }

    @Test("The idle check first runs after 5 s and repeats every 5 s")
    func idleCadence() {
        let rig = DrawingRig()
        let start = rig.clock.now
        rig.player.preload()
        rig.queue.drain()
        #expect(rig.queue.nextRepeatingDue == start + 5)
        rig.queue.advance(by: 5)
        #expect(rig.queue.nextRepeatingDue == start + 10)
    }

    @Test("The output stops, and the check cancels itself, once idle for more than 20 s")
    func idleStop() {
        let rig = DrawingRig()
        rig.player.preload()
        rig.queue.drain()
        rig.queue.advance(by: 20)
        #expect(rig.output.stopCount == 0)
        rig.queue.advance(by: 5)
        #expect(rig.output.stopCount == 1)
        #expect(!rig.output.isRunning)
        #expect(rig.queue.pendingRepeatingTaskCount == 0)
        rig.queue.advance(by: 60)
        #expect(rig.output.stopCount == 1)
    }

    @Test("Scheduling counts from the voice's end + 2")
    func idleFromActivity() {
        let rig = DrawingRig()
        let begin = rig.clock.now + 30
        rig.player.schedule([.stroke(.fallback(texture: .felt, beginTime: begin, duration: 10))], owner: owner)
        rig.queue.drain()
        #expect(rig.player.mixState.lastActiveTime == begin + 12)
        rig.queue.advance(to: begin + 12 + 20)
        #expect(rig.output.stopCount == 0)
        rig.queue.advance(by: 5)
        #expect(rig.output.stopCount == 1)
    }

    @Test("A stopped output restarts on the next schedule, with a new idle check")
    func restartAfterIdle() {
        let rig = DrawingRig()
        rig.player.preload()
        rig.queue.drain()
        rig.queue.advance(by: 25)
        #expect(!rig.output.isRunning)
        rig.player.schedule([event(at: rig.clock.now)], owner: owner)
        rig.queue.drain()
        #expect(rig.output.isRunning)
        #expect(rig.output.startCount == 2)
        #expect(rig.queue.pendingRepeatingTaskCount == 1)
    }

    @Test("A configuration change restarts the output only if active within 20 s")
    func configurationChange() throws {
        let rig = DrawingRig()
        rig.player.preload()
        rig.queue.drain()
        let change = try #require(rig.output.onConfigurationChange)

        rig.output.isRunning = false
        rig.clock.now += 19.9
        change()
        rig.queue.drain()
        #expect(rig.output.startCount == 2)
        #expect(rig.queue.pendingRepeatingTaskCount == 1)

        rig.output.isRunning = false
        rig.clock.now += 20
        change()
        rig.queue.drain()
        #expect(rig.output.startCount == 2)
    }

    @Test("A cue plays at now + delay with its own gain, past the stream filter")
    func cue() {
        let rig = DrawingRig()
        let now = rig.clock.now
        rig.player.play(.edgeShelfCardOpening, owner: owner, preferences: DrawingSoundPreferences(soundsValue: nil, penSoundsValue: nil))
        rig.queue.drain()
        // gel-pop is dropped on the stream but sounds as a cue.
        #expect(rig.voices.count == 1)
        #expect(rig.voices[0].beginTime == now + 0.03)
        #expect(rig.voices[0].gain >= 0.20 * 0.85 && rig.voices[0].gain <= 0.20)
    }

    @Test("A cue respects the sounds gate")
    func cueGate() {
        let rig = DrawingRig()
        rig.player.play(.tourJobCardShown, owner: owner, preferences: DrawingSoundPreferences(soundsValue: false, penSoundsValue: nil))
        rig.queue.drain()
        #expect(rig.voices.isEmpty)
    }
}

@Suite("Drawing sound director")
struct DrawingSoundDirectorTests {
    private final class Fixture {
        let rig = DrawingRig()
        var preferences = DrawingSoundPreferences(soundsValue: nil, penSoundsValue: nil)
        var drawingNow = 5.0
        var isPaused = false
        var scheduled: [[DrawingSoundItem]] = []
        lazy var director: DrawingSoundDirector = {
            let director = DrawingSoundDirector(
                player: rig.player,
                hostClock: rig.clock,
                preferences: { [unowned self] in preferences },
                drawingClock: { [unowned self] in .init(now: drawingNow, isPaused: isPaused) }
            )
            director.onSoundsScheduled = { [unowned self] in scheduled.append($0) }
            return director
        }()
        /// Host clock minus drawing clock in this fixture.
        var hostOffset: Double { rig.clock.now - drawingNow }
    }

    private let line = MarkSoundInput(kind: "line")
    private let tape = MarkSoundInput(kind: "poly", role: "paper", sound: "tape")
    private let sticky = MarkSoundInput(kind: "poly", role: "paper", sound: "sticky-press")

    @Test("With default preferences a stroke mark is silent: its bed is dropped")
    func defaultStrokeSilent() {
        let f = Fixture()
        f.director.markDrawn(markIndex: 0, mark: line, startsIn: (delay: 0.1, duration: 1))
        f.director.drainUnpaintedMarks()
        f.rig.queue.drain()
        #expect(f.scheduled.isEmpty)
        #expect(f.rig.voices.isEmpty)
        #expect(f.director.pendingMarkCount == 0)
    }

    @Test("With pen sounds on the same mark gets a fallback stroke voice")
    func penSoundsOn() {
        let f = Fixture()
        f.preferences = DrawingSoundPreferences(soundsValue: nil, penSoundsValue: true)
        f.director.markDrawn(markIndex: 0, mark: line, startsIn: (delay: 0.25, duration: 1))
        f.director.drainUnpaintedMarks()
        f.rig.queue.drain()
        #expect(f.scheduled == [[.stroke(.fallback(texture: .felt, beginTime: 5.25 + f.hostOffset, duration: 1))]])
        #expect(f.rig.voices.map(\.isStroke) == [true])
    }

    @Test("Painted marks use the painter's times, mapped to the host clock, with table gains")
    func painted() {
        let f = Fixture()
        f.director.markDrawn(markIndex: 3, mark: sticky, startsIn: (delay: 0.25, duration: 1))
        let timing = PaintedMarkTiming(markIndex: 3, beginTime: 6, endTime: 7, strokes: [])
        f.director.marksPainted([timing], pointsPerUnit: 2)
        f.rig.queue.drain()
        #expect(f.scheduled == [[.event(DrawingSoundEventItem(soundID: "sticky-press", beginTime: 6 + f.hostOffset, gain: 0.50))]])
        #expect(f.director.pendingMarkCount == 0)
    }

    @Test("The bridge's unpainted fallback waits for a drain, then uses the reception placement")
    func unpaintedEvents() {
        let f = Fixture()
        f.director.markDrawn(markIndex: 3, mark: sticky, startsIn: nil)
        #expect(f.director.pendingMarkCount == 1)
        f.director.drainUnpaintedMarks()
        #expect(f.scheduled == [[.event(DrawingSoundEventItem(soundID: "sticky-press", beginTime: 5 + 0.02 + f.hostOffset, gain: 0.50))]])
    }

    @Test("A dropped id never reaches the player")
    func droppedID() {
        let f = Fixture()
        f.director.markDrawn(markIndex: 0, mark: tape, startsIn: (delay: 0, duration: 1))
        f.director.drainUnpaintedMarks()
        #expect(f.scheduled.isEmpty)
    }

    @Test("Reception is ignored with sounds off or the clock paused")
    func receptionGates() {
        let off = Fixture()
        off.preferences = DrawingSoundPreferences(soundsValue: false, penSoundsValue: nil)
        off.director.markDrawn(markIndex: 0, mark: sticky, startsIn: nil)
        #expect(off.director.pendingMarkCount == 0)

        let paused = Fixture()
        paused.isPaused = true
        paused.director.markDrawn(markIndex: 0, mark: sticky, startsIn: nil)
        #expect(paused.director.pendingMarkCount == 0)
    }

    @Test("The unpainted path clears its marks but schedules nothing while paused or off")
    func drainGates() {
        let paused = Fixture()
        paused.director.markDrawn(markIndex: 0, mark: sticky, startsIn: nil)
        paused.isPaused = true
        paused.director.drainUnpaintedMarks()
        #expect(paused.director.pendingMarkCount == 0)
        #expect(paused.scheduled.isEmpty)

        let off = Fixture()
        off.director.markDrawn(markIndex: 0, mark: sticky, startsIn: nil)
        off.preferences = DrawingSoundPreferences(soundsValue: false, penSoundsValue: nil)
        off.director.drainUnpaintedMarks()
        #expect(off.director.pendingMarkCount == 0)
        #expect(off.scheduled.isEmpty)
    }

    @Test("The painted path has no gate of its own")
    func paintedPathUngated() {
        let f = Fixture()
        f.director.markDrawn(markIndex: 0, mark: sticky, startsIn: nil)
        f.isPaused = true
        f.preferences = DrawingSoundPreferences(soundsValue: false, penSoundsValue: nil)
        f.director.marksPainted([PaintedMarkTiming(markIndex: 0, beginTime: 6, endTime: 7, strokes: [])], pointsPerUnit: 1)
        #expect(f.scheduled.count == 1)
    }

    @Test("Throttles span separate marks on one engine")
    func throttleAcrossMarks() {
        let f = Fixture()
        f.director.markDrawn(markIndex: 0, mark: sticky, startsIn: nil)
        f.director.drainUnpaintedMarks()
        f.director.markDrawn(markIndex: 1, mark: sticky, startsIn: (delay: 1.9, duration: 0))
        f.director.drainUnpaintedMarks()
        #expect(f.scheduled.count == 1)
        f.director.markDrawn(markIndex: 2, mark: sticky, startsIn: (delay: 2.1, duration: 0))
        f.director.drainUnpaintedMarks()
        #expect(f.scheduled.count == 2)
    }

    @Test("The JSON path reaches the same stage")
    func jsonPath() {
        let f = Fixture()
        f.director.receive(markIndex: 1, json: #"{"texture":null,"events":[{"id":"tada"}],"delay":1,"dur":0}"#)
        f.director.receive(markIndex: 2, json: "not json")
        #expect(f.director.pendingMarkCount == 1)
        f.director.drainUnpaintedMarks()
        #expect(f.scheduled == [[.event(DrawingSoundEventItem(soundID: "tada", beginTime: 6 + f.hostOffset, gain: 0.80))]])
    }

    @Test("A real button goes through the filter at gain 0.65")
    func realButton() {
        let f = Fixture()
        f.director.realButtonAppeared()
        #expect(f.scheduled == [[.event(DrawingSoundEventItem(soundID: "button-appear", beginTime: f.rig.clock.now, gain: 0.65))]])
        f.rig.clock.now += 1
        f.director.realButtonAppeared()
        #expect(f.scheduled.count == 1)
        f.rig.clock.now += 1
        f.director.realButtonAppeared()
        #expect(f.scheduled.count == 2)
    }

    @Test("A real button is gated like reception")
    func realButtonGate() {
        let paused = Fixture()
        paused.isPaused = true
        paused.director.realButtonAppeared()
        #expect(paused.scheduled.isEmpty)

        let off = Fixture()
        off.preferences = DrawingSoundPreferences(soundsValue: false, penSoundsValue: nil)
        off.director.realButtonAppeared()
        #expect(off.scheduled.isEmpty)
    }

    @Test("Begin stream preloads only with sounds on")
    func beginStream() {
        let on = Fixture()
        on.director.beginStream()
        on.rig.queue.drain()
        #expect(on.rig.output.startCount == 1)

        let off = Fixture()
        off.preferences = DrawingSoundPreferences(soundsValue: false, penSoundsValue: nil)
        off.director.beginStream()
        off.rig.queue.drain()
        #expect(off.rig.output.startCount == 0)
    }

    @Test("Clear forgets pending marks, cards and throttles, and fades this engine's voices")
    func clear() {
        let f = Fixture()
        f.preferences = DrawingSoundPreferences(soundsValue: nil, penSoundsValue: true)
        f.director.markDrawn(markIndex: 0, mark: MarkSoundInput(kind: "rect", role: "paper", box: SoundBox(minX: 0, minY: 0, maxX: 100, maxY: 100)), startsIn: (delay: 0, duration: 1))
        f.director.drainUnpaintedMarks()
        f.rig.queue.drain()
        #expect(f.rig.voices.count == 1)
        f.director.markDrawn(markIndex: 1, mark: sticky, startsIn: (delay: 0, duration: 0))
        f.director.drainUnpaintedMarks()
        f.rig.queue.drain()
        #expect(f.scheduled.count == 2)
        f.director.markDrawn(markIndex: 2, mark: sticky, startsIn: nil)

        f.director.clear()
        #expect(f.director.pendingMarkCount == 0)
        #expect(f.rig.voices.allSatisfy { $0.isStopping })

        // Cards are forgotten, so this is felt rather than pencil.
        f.scheduled = []
        f.director.markDrawn(markIndex: 3, mark: MarkSoundInput(kind: "line", box: SoundBox(minX: 40, minY: 40, maxX: 60, maxY: 60)), startsIn: (delay: 0, duration: 1))
        // Throttles are forgotten, so this plays at once though sticky-press just sounded.
        f.director.markDrawn(markIndex: 4, mark: sticky, startsIn: (delay: 0, duration: 0))
        f.director.drainUnpaintedMarks()
        #expect(f.scheduled == [[
            .stroke(.fallback(texture: .felt, beginTime: 5 + f.hostOffset, duration: 1)),
            .event(DrawingSoundEventItem(soundID: "sticky-press", beginTime: 5 + f.hostOffset, gain: 0.50)),
        ]])
    }

    @Test("Pencil on a card through the whole path")
    func pencilOnCard() {
        let f = Fixture()
        f.preferences = DrawingSoundPreferences(soundsValue: nil, penSoundsValue: true)
        f.director.markDrawn(markIndex: 0, mark: MarkSoundInput(kind: "image", box: SoundBox(minX: 0, minY: 0, maxX: 100, maxY: 100)), startsIn: nil)
        f.director.markDrawn(markIndex: 1, mark: MarkSoundInput(kind: "line", box: SoundBox(minX: 40, minY: 40, maxX: 60, maxY: 60)), startsIn: (delay: 0, duration: 1))
        f.director.drainUnpaintedMarks()
        #expect(f.scheduled == [[.stroke(.fallback(texture: .pencil, beginTime: 5 + f.hostOffset, duration: 1))]])
    }
}
