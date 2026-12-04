import Testing
@testable import HelpiiSound

private func event(_ id: String, at time: Double) -> DrawingSoundItem {
    .event(DrawingSoundEventItem(soundID: id, beginTime: time, gain: 1))
}

private let stroke = DrawingSoundItem.stroke(.fallback(texture: .felt, beginTime: 3, duration: 1))

private func keptIDs(_ items: [DrawingSoundItem]) -> [String] {
    items.compactMap { item in
        if case let .event(event) = item { return event.soundID }
        return nil
    }
}

/// True if a second event passes `gap` seconds after a first one.
private func secondPasses(first: String, second: String, gap: Double) -> Bool {
    var filter = DrawingSoundFilter()
    #expect(filter.apply([event(first, at: 0)], penSoundsEnabled: false).count == 1)
    return filter.apply([event(second, at: gap)], penSoundsEnabled: false).count == 1
}

@Suite("Stream filter and throttle")
struct DrawingSoundFilterTests {
    @Test("Beds are off by default")
    func bedsOff() {
        var filter = DrawingSoundFilter()
        #expect(filter.apply([stroke], penSoundsEnabled: DrawingSoundPreferences(soundsValue: nil, penSoundsValue: nil).penSoundsEnabled).isEmpty)
        #expect(filter.apply([stroke], penSoundsEnabled: true) == [stroke])
    }

    @Test("The six ids are dropped", arguments: DrawingSoundCatalog.droppedStreamEventIDs.sorted())
    func dropped(id: String) {
        var filter = DrawingSoundFilter()
        #expect(filter.apply([event(id, at: 0)], penSoundsEnabled: true).isEmpty)
    }

    @Test("An unknown id is dropped: there is no default gain")
    func unknownID() {
        var filter = DrawingSoundFilter()
        #expect(filter.apply([event("constructor", at: 0)], penSoundsEnabled: true).isEmpty)
    }

    @Test("The 19 ids are kept with their table gain, replacing the placeholder", arguments: DrawingSoundCatalog.streamGains.sorted(by: { $0.key < $1.key }).map { ($0.key, $0.value) })
    func kept(id: String, gain: Float) {
        var filter = DrawingSoundFilter()
        #expect(filter.apply([event(id, at: 5)], penSoundsEnabled: false) == [.event(DrawingSoundEventItem(soundID: id, beginTime: 5, gain: gain))])
    }

    @Test("Same id: 1.99 s drops, 2.00 s keeps", arguments: [(1.99, false), (2.00, true)])
    func perSoundThrottle(gap: Double, passes: Bool) {
        #expect(secondPasses(first: "tada", second: "tada", gap: gap) == passes)
        #expect(secondPasses(first: "paper-place", second: "paper-place", gap: gap) == passes)
    }

    @Test("Across accents: 0.99 s drops, 1.00 s keeps", arguments: [(0.99, false), (1.00, true)])
    func accentThrottle(gap: Double, passes: Bool) {
        #expect(secondPasses(first: "tada", second: "ding", gap: gap) == passes)
    }

    @Test("Across other events: 0.79 s drops, 0.80 s keeps", arguments: [(0.79, false), (0.80, true)])
    func ambientThrottle(gap: Double, passes: Bool) {
        #expect(secondPasses(first: "paper-place", second: "photo-drop", gap: gap) == passes)
    }

    @Test("Accents and other events do not throttle each other")
    func classesIndependent() {
        #expect(secondPasses(first: "tada", second: "paper-place", gap: 0.1))
        #expect(secondPasses(first: "paper-place", second: "tada", gap: 0.1))
    }

    @Test("page-turn throttles as an other event, despite being an sfx name")
    func pageTurnIsAmbient() {
        #expect(secondPasses(first: "tada", second: "page-turn", gap: 0.1))
        #expect(!secondPasses(first: "paper-place", second: "page-turn", gap: 0.1))
    }

    @Test("An event dropped by the per-id rule leaves the accent time alone")
    func droppedPerIDKeepsClassTime() {
        var filter = DrawingSoundFilter()
        _ = filter.apply([event("tada", at: 0)], penSoundsEnabled: false)
        #expect(filter.apply([event("tada", at: 1.5)], penSoundsEnabled: false).isEmpty)
        #expect(filter.lastAccentSoundTime == 0)
        #expect(filter.apply([event("ding", at: 2)], penSoundsEnabled: false).count == 1)
    }

    @Test("An event dropped by the class rule does not start its per-id window")
    func droppedByClassKeepsIDTime() {
        var filter = DrawingSoundFilter()
        _ = filter.apply([event("paper-place", at: 0)], penSoundsEnabled: false)
        #expect(filter.apply([event("photo-drop", at: 0.5)], penSoundsEnabled: false).isEmpty)
        #expect(filter.lastSoundTimeByID["photo-drop"] == nil)
        #expect(filter.apply([event("photo-drop", at: 1)], penSoundsEnabled: false).count == 1)
    }

    @Test("Events throttle in scheduled order, not arrival order")
    func timeOrder() {
        var filter = DrawingSoundFilter()
        let kept = filter.apply([event("paper-place", at: 0.5), event("photo-drop", at: 0)], penSoundsEnabled: false)
        #expect(keptIDs(kept) == ["photo-drop"])
    }

    @Test("Equal times keep input order")
    func ties() {
        var filter = DrawingSoundFilter()
        #expect(keptIDs(filter.apply([event("paper-place", at: 1), event("photo-drop", at: 1)], penSoundsEnabled: false)) == ["paper-place"])
    }

    @Test("The window is two-sided: an event scheduled earlier than the last one still throttles")
    func twoSidedWindow() {
        var filter = DrawingSoundFilter()
        _ = filter.apply([event("paper-place", at: 5)], penSoundsEnabled: false)
        #expect(filter.apply([event("photo-drop", at: 4.5)], penSoundsEnabled: false).isEmpty)
    }

    @Test("The per-id window is two-sided as well")
    func twoSidedPerSoundWindow() {
        var filter = DrawingSoundFilter()
        _ = filter.apply([event("tada", at: 5)], penSoundsEnabled: false)
        #expect(filter.apply([event("tada", at: 3.5)], penSoundsEnabled: false).isEmpty)
        #expect(filter.apply([event("tada", at: 2.9)], penSoundsEnabled: false).count == 1)
    }

    @Test("Output is kept strokes, then kept events in time order")
    func outputOrder() {
        var filter = DrawingSoundFilter()
        let kept = filter.apply([event("tada", at: 9), stroke, event("paper-place", at: 2)], penSoundsEnabled: true)
        #expect(kept.first == stroke)
        #expect(keptIDs(kept) == ["paper-place", "tada"])
    }

    @Test("Reset forgets all throttles")
    func reset() {
        var filter = DrawingSoundFilter()
        _ = filter.apply([event("tada", at: 0), event("paper-place", at: 0)], penSoundsEnabled: false)
        filter.reset()
        #expect(filter == DrawingSoundFilter())
        #expect(filter.lastAccentSoundTime == -.infinity)
        #expect(filter.lastAmbientSoundTime == -.infinity)
        #expect(filter.lastSoundTimeByID.isEmpty)
        #expect(filter.apply([event("tada", at: 0.1)], penSoundsEnabled: false).count == 1)
    }
}
