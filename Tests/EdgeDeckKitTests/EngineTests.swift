import CoreGraphics
import Foundation
import Testing
@testable import EdgeDeckKit

@MainActor
@Suite struct PointerMachineTests {
    @Test func opensWhenPeekShows() {
        let rig = Rig()
        rig.tick()
        #expect(rig.model.isOpen)
        #expect(rig.model.deckFocusIndex == 2) // last index
        #expect(rig.animator.motions.first == .spring(response: 0.32, damping: 0.86))
        #expect(rig.work.log.contains("roster") && rig.work.log.contains("fileIndex"))
        #expect(rig.engine.railOpenedAtPointer == rig.pointer)
    }

    @Test func doesNotOpenWithoutPeekOrWindows() {
        let rig = Rig()
        rig.notch.isLiveEventAgentPeek = false
        rig.tick()
        #expect(!rig.model.isOpen)
        rig.notch.isLiveEventAgentPeek = true
        rig.model.isNotchExpanded = false
        rig.tick()
        #expect(!rig.model.isOpen)
        let empty = Rig(count: 0)
        empty.tick()
        #expect(!empty.model.isOpen)
    }

    @Test func invisiblePanelDoesNothing() {
        let rig = Rig()
        rig.engine.evaluate(pointer: .zero, isPanelVisible: false)
        #expect(!rig.model.isOpen)
    }

    @Test func statusTickEveryTwentySeconds() {
        let rig = Rig()
        rig.tick()
        #expect(rig.model.statusTick == 0)
        rig.time += 19.9
        rig.tick()
        #expect(rig.model.statusTick == 0)
        rig.time += 0.2
        rig.tick()
        #expect(rig.model.statusTick == 1)
    }

    @Test func instantCloseWhenNotOnHome() {
        let rig = Rig()
        rig.tick()
        rig.notch.isTabHome = false
        rig.tick()
        #expect(!rig.model.isOpen && rig.model.closesInstantly)
        #expect(rig.animator.motions.last == .disabled)
    }

    @Test func graceIsPointThreeWithNothingHovered() {
        let rig = Rig()
        rig.notch.isTabHome = true
        rig.tick()
        rig.notch.isLiveEventAgentPeek = false
        rig.frames(rail: CGRect(x: 300, y: 40, width: 900, height: 240))
        var wakes: [TimeInterval] = []
        rig.engine.onWake = { wakes.append($0) }
        rig.tick(Rig.away)
        #expect(rig.model.isOpen)
        #expect(rig.engine.leftAt == 1000)
        #expect(wakes == [1000 + 0.30 + 0.001])
        rig.time += 0.29
        rig.tick()
        #expect(rig.model.isOpen)
        rig.time += 0.02
        rig.tick()
        #expect(!rig.model.isOpen && !rig.model.closesInstantly)
        #expect(rig.animator.motions.last == .spring(response: 0.3, damping: 0.92))
    }

    @Test func graceIsLongerWhenHovered() {
        let rig = Rig()
        rig.tick()
        rig.notch.isLiveEventAgentPeek = false
        rig.engine.focusWindow(key: "helpii:a2", reason: "test")
        rig.frames(card: CGRect(x: 500, y: 40, width: 300, height: 200))
        rig.tick(Rig.away)
        rig.time += 0.44
        rig.tick()
        #expect(rig.model.isOpen)
        rig.time += 0.02
        rig.tick()
        #expect(!rig.model.isOpen)
    }

    @Test func returningResetsGrace() {
        let rig = Rig()
        rig.tick()
        rig.notch.isLiveEventAgentPeek = false
        rig.frames()
        rig.tick(Rig.away)
        #expect(rig.engine.leftAt != nil)
        rig.tick(CGPoint(x: 600, y: 100))
        #expect(rig.engine.leftAt == nil)
    }

    @Test func keepAliveZones() {
        let rig = Rig()
        rig.tick()
        rig.notch.isLiveEventAgentPeek = false
        rig.frames()
        // Rail expanded by 10.
        rig.tick(CGPoint(x: 295, y: 100))
        #expect(rig.engine.leftAt == nil)
        // Top strip.
        rig.tick(CGPoint(x: 5, y: 2))
        #expect(rig.engine.leftAt == nil)
        // Notch expanded by 6: surface y 0...37, x 656...856.
        rig.frames(rail: .null)
        let topStripHeight = TopArcLayout.topY(rig.model.topArcMetrics!)
        #expect(topStripHeight == 43)
        rig.tick(CGPoint(x: 5, y: 44))
        #expect(rig.engine.leftAt != nil)
        rig.tick(CGPoint(x: 700, y: 42.5)) // inside notch + 6 by y 43, and the strip ends at 43
        #expect(rig.engine.leftAt == nil)
    }

    @Test func hoveredCardKeepZoneIsEighteen() {
        let rig = Rig()
        rig.tick()
        rig.notch.isLiveEventAgentPeek = false
        rig.engine.focusWindow(key: "job:j1", reason: "t")
        rig.frames(card: CGRect(x: 500, y: 300, width: 100, height: 100), rail: .null)
        rig.tick(CGPoint(x: 490, y: 350))
        #expect(rig.engine.leftAt == nil)
        rig.tick(CGPoint(x: 483, y: 350))
        #expect(rig.engine.leftAt == nil)
        rig.tick(CGPoint(x: 481, y: 350))
        #expect(rig.engine.leftAt != nil)
    }

    @Test func heldNotchShrinksHoveredInsteadOfClosing() {
        let rig = Rig()
        rig.tick()
        rig.notch.isHeldOpen = true
        rig.frames(rail: .null)
        rig.engine.focusWindow(key: "job:j1", reason: "t")
        rig.tick(Rig.away)
        rig.time += 0.46
        rig.tick()
        #expect(rig.model.isOpen)
        #expect(rig.model.hoveredSlug == nil)
        rig.time += 10
        rig.tick()
        #expect(rig.model.isOpen) // nothing hovered and held: keep alive
        #expect(rig.engine.leftAt == nil)
    }

    @Test func stationaryPointerDoesNotFocusUntilItMoves() {
        let rig = Rig()
        let start = CGPoint(x: 100, y: 500)
        rig.pointer = start
        rig.tick()
        rig.frames(faces: ["job:j1": CGRect(x: 90, y: 490, width: 100, height: 100)])
        rig.tick()
        #expect(rig.model.hoveredSlug == nil)
        rig.tick(CGPoint(x: 107, y: 500)) // within 8 pt
        #expect(rig.model.hoveredSlug == nil)
        rig.tick(CGPoint(x: 110, y: 500)) // beyond 8 pt
        #expect(rig.engine.railOpenedAtPointer == nil)
        #expect(rig.model.hoveredSlug == "job:j1")
        #expect(rig.model.shownJobRailKey == "job:j1")
    }

    @Test func focusLoadsHelpiiAndNoopWhenSame() {
        let rig = Rig()
        rig.tick()
        rig.engine.focusWindow(key: "helpii:a0", reason: "t")
        #expect(rig.model.shownHelpiiSlug == "a0")
        #expect(rig.work.log.contains("load:a0") && rig.work.log.contains("interact:helpii:a0"))
        let count = rig.work.log.count
        rig.engine.focusWindow(key: "helpii:a0", reason: "t")
        #expect(rig.work.log.count == count)
    }

    @Test func composingHoldsFocus() {
        let rig = Rig()
        rig.tick()
        rig.engine.focusWindow(key: "helpii:a0", reason: "t")
        rig.model.composingSlug = "helpii:a0"
        rig.notch.isTabHome = false
        rig.tick(Rig.away)
        #expect(rig.model.isOpen) // step 5 returns before step 8
    }

    @Test func tourForcesClickThrough() {
        let rig = Rig()
        rig.model.isTourShowcase = true
        rig.frames(rail: CGRect(x: 0, y: 0, width: 2000, height: 2000))
        rig.tick()
        #expect(rig.model.isOpen)
        #expect(rig.engine.ignoresMouseEvents)
        #expect(rig.analytics.last("open")?["reason"] == "tour_showcase")
    }

    @Test func soundWarmUpZoneAndInterval() {
        let rig = Rig()
        rig.notch.isLiveEventAgentPeek = false
        // Surface 656...856 x 0...37, grown by 60 and 30.
        rig.tick(CGPoint(x: 600, y: 60))
        #expect(rig.sound.prepares == 1)
        rig.time += 4
        rig.tick()
        #expect(rig.sound.prepares == 1)
        rig.time += 2
        rig.tick()
        #expect(rig.sound.prepares == 2)
        rig.time += 6
        rig.tick(CGPoint(x: 590, y: 60))
        #expect(rig.sound.prepares == 2)
        rig.soundsOn = false
        rig.time += 6
        rig.tick(CGPoint(x: 600, y: 60))
        #expect(rig.sound.prepares == 2)
    }

    @Test func restoreKeyDroppedWhenPeekEnds() {
        let rig = Rig()
        rig.tick()
        rig.notch.isTabHome = false
        rig.engine.focusWindow(key: "job:j1", reason: "t")
        rig.engine.notchTabChanged(name: "Chat")
        #expect(rig.engine.deckFocusKeyToRestore == "job:j1")
        #expect(!rig.model.isOpen && rig.model.closesInstantly)
        rig.notch.isLiveEventAgentPeek = false
        rig.tick()
        #expect(rig.engine.deckFocusKeyToRestore == nil)
    }

    @Test func restoreKeyRefocusesOnNextOpen() {
        let rig = Rig()
        rig.tick()
        rig.notch.isTabHome = false
        rig.engine.focusWindow(key: "job:j1", reason: "t")
        rig.engine.notchTabChanged(name: "Chat")
        rig.notch.isTabHome = true
        rig.tick()
        #expect(rig.model.isOpen && rig.model.deckFocusIndex == 1)
    }
}

@MainActor
@Suite struct HitTestTests {
    @Test func rules() {
        let rig = Rig()
        // Closed: the notch surface passes clicks through to the notch, handle unused.
        #expect(!rig.engine.hitTest(CGPoint(x: 700, y: 10)))
        #expect(!rig.engine.hitTest(CGPoint(x: 100, y: 500)))
        rig.tick()
        rig.frames(card: CGRect(x: 500, y: 100, width: 100, height: 100), rail: CGRect(x: 200, y: 300, width: 100, height: 100), faces: ["job:j1": CGRect(x: 690, y: 5, width: 20, height: 20)])
        // Rail expanded by 4.
        #expect(rig.engine.hitTest(CGPoint(x: 197, y: 350)))
        #expect(!rig.engine.hitTest(CGPoint(x: 195, y: 350)))
        // A face inside the notch still hits (through the face branch). The rest of the notch goes through to its buttons.
        #expect(rig.engine.hitTest(CGPoint(x: 700, y: 10)))
        #expect(!rig.engine.hitTest(CGPoint(x: 660, y: 10)))
        // Card +2 only when hovered.
        #expect(!rig.engine.hitTest(CGPoint(x: 499, y: 150)))
        rig.engine.focusWindow(key: "job:j1", reason: "t")
        #expect(rig.engine.hitTest(CGPoint(x: 499, y: 150)))
    }

    @Test func tickTogglesIgnoresMouse() {
        let rig = Rig()
        var changes: [Bool] = []
        rig.engine.onIgnoresMouseChanged = { changes.append($0) }
        rig.tick(CGPoint(x: 700, y: 10))
        #expect(changes.isEmpty) // The notch surface stays click-through.
        rig.frames(card: CGRect(x: 500, y: 100, width: 100, height: 100), rail: CGRect(x: 200, y: 300, width: 100, height: 100), faces: [:])
        rig.tick(CGPoint(x: 250, y: 350))
        #expect(changes == [false])
        rig.tick(Rig.away)
        #expect(changes == [false, true])
    }

    @Test func tuckedClosedHasNoHandleHit() {
        let rig = Rig()
        var geometry = HelpiiEdgeShelfGeometry()
        geometry.handleFrame = CGRect(x: 100, y: 100, width: 10, height: 10)
        rig.engine.setGeometry(geometry)
        #expect(rig.engine.hitTest(CGPoint(x: 97, y: 105)))
        rig.engine.setTucked(true)
        #expect(!rig.engine.hitTest(CGPoint(x: 97, y: 105)))
        #expect(rig.animator.motions.last == .spring(response: 0.34, damping: 0.9))
    }
}

@MainActor
@Suite struct NavigationTests {
    private func opened(_ count: Int = 5) -> Rig {
        let rig = Rig(count: count)
        rig.tick()
        rig.model.deckFocusIndex = 2
        rig.frames()
        return rig
    }

    @Test func arrowSteps() {
        let rig = opened()
        #expect(rig.engine.handleArrowKey(step: 1))
        #expect(rig.model.deckFocusIndex == 3)
        #expect(rig.model.hoveredSlug == rig.model.items[3].key)
        let turned = rig.analytics.last("deck_turned")
        #expect(turned?["via"] == "arrow_key" && turned?["direction"] == "right" && turned?["steps"] == "1" && turned?["window_count"] == "5" && turned?["window_kind"] == "job")
    }

    @Test func arrowAtEdgeStillConsumed() {
        let rig = opened()
        rig.model.deckFocusIndex = 4
        let events = rig.analytics.events.count
        #expect(rig.engine.handleArrowKey(step: 1))
        #expect(rig.model.deckFocusIndex == 4)
        #expect(rig.analytics.events.count == events)
    }

    @Test func arrowRefusedOutsideConditions() {
        let few = opened(1)
        #expect(!few.engine.handleArrowKey(step: 1))
        let notPeek = opened()
        notPeek.notch.isLiveEventAgentPeek = false
        #expect(!notPeek.engine.handleArrowKey(step: 1))
        let fallback = opened()
        fallback.model.topArcMetrics = .fallback
        #expect(!fallback.engine.handleArrowKey(step: 1))
    }

    @Test func keyMapping() {
        #expect(EdgeDeckArrowKey.step(keyCode: 124, hasBlockingModifier: false) == 1)
        #expect(EdgeDeckArrowKey.step(keyCode: 123, hasBlockingModifier: false) == -1)
        #expect(EdgeDeckArrowKey.step(keyCode: 124, hasBlockingModifier: true) == nil)
        #expect(EdgeDeckArrowKey.step(keyCode: 125, hasBlockingModifier: false) == nil)
    }

    @Test func decisionBoundPassesThroughWhenLate() {
        #expect(EdgeDeckArrowKey.decisionWait == 0.04)
        let late = EdgeDeckArrowKey.consume(step: 1, postToMain: { _ in }) { _ in true }
        #expect(!late)
        let answered = EdgeDeckArrowKey.consume(step: 1, postToMain: { $0() }) { $0 == 1 }
        #expect(answered)
    }

    @Test func scrollPreciseThreshold() {
        let rig = opened()
        let on = CGPoint(x: 600, y: 100)
        #expect(rig.engine.handleScroll(.init(deltaY: -25, hasPreciseDeltas: true, hasBegan: true, hasPhase: true), pointer: on))
        #expect(rig.model.deckFocusIndex == 2)
        #expect(rig.engine.handleScroll(.init(deltaY: -1, hasPreciseDeltas: true, hasPhase: true), pointer: on))
        #expect(rig.model.deckFocusIndex == 3) // negative steps +1
        // One step per gesture.
        #expect(rig.engine.handleScroll(.init(deltaY: -40, hasPreciseDeltas: true, hasPhase: true), pointer: on))
        #expect(rig.model.deckFocusIndex == 3)
        // New gesture.
        #expect(rig.engine.handleScroll(.init(deltaY: 30, hasPreciseDeltas: true, hasBegan: true, hasPhase: true), pointer: on))
        #expect(rig.model.deckFocusIndex == 2) // positive steps -1
    }

    @Test func wheelMultiplierAndRepeat() {
        let rig = opened()
        let on = CGPoint(x: 600, y: 100)
        #expect(rig.engine.handleScroll(.init(deltaY: -2), pointer: on))
        #expect(rig.model.deckFocusIndex == 2)
        #expect(rig.engine.handleScroll(.init(deltaY: -1), pointer: on))
        #expect(rig.model.deckFocusIndex == 3)
        #expect(rig.engine.handleScroll(.init(deltaY: -3), pointer: on))
        #expect(rig.model.deckFocusIndex == 4) // phase-less can repeat
    }

    @Test func largerAxisWins() {
        let rig = opened()
        _ = rig.engine.handleScroll(.init(deltaX: 30, deltaY: -5, hasPreciseDeltas: true, hasBegan: true, hasPhase: true), pointer: CGPoint(x: 600, y: 100))
        #expect(rig.model.deckFocusIndex == 1)
    }

    @Test func scrollPassesOffFanAndWhileComposing() {
        let rig = opened()
        #expect(!rig.engine.handleScroll(.init(deltaY: -30, hasPreciseDeltas: true), pointer: Rig.away))
        rig.model.composingSlug = "x"
        #expect(!rig.engine.handleScroll(.init(deltaY: -30, hasPreciseDeltas: true), pointer: CGPoint(x: 600, y: 100)))
    }

    @Test func momentumConsumedWithoutStep() {
        let rig = opened()
        #expect(rig.engine.handleScroll(.init(deltaY: -300, hasPreciseDeltas: true, isMomentum: true), pointer: CGPoint(x: 600, y: 100)))
        #expect(rig.model.deckFocusIndex == 2)
    }

    @Test func turnShrinksHoveredAndRecordsPointer() {
        let rig = opened()
        rig.engine.focusWindow(key: rig.model.items[1].key, reason: "t")
        rig.pointer = CGPoint(x: 42, y: 42)
        rig.engine.turnDeck(to: 3, via: "x")
        #expect(rig.model.isOpen)
        #expect(rig.model.hoveredSlug == rig.model.items[3].key)
        #expect(rig.engine.railOpenedAtPointer == CGPoint(x: 42, y: 42))
    }

    @Test func sideClickClampsAndIgnoresFrontWhenNothingHovered() {
        let rig = opened()
        rig.engine.showDeckWindow(index: 2, via: "side_window_click")
        #expect(rig.model.hoveredSlug == nil)
        rig.engine.showDeckWindow(index: 99, via: "more_pill")
        #expect(rig.model.deckFocusIndex == 4)
        // Front and hovered: turning to it again is allowed but stays there.
        rig.engine.showDeckWindow(index: 4, via: "more_pill")
        #expect(rig.model.deckFocusIndex == 4)
    }

    @Test func gelPopRateLimitAndParameters() {
        let rig = Rig()
        rig.tick() // "rail" sound
        #expect(rig.sound.clips.count == 1)
        #expect(rig.sound.clips[0].0 == "gel-pop" && rig.sound.clips[0].1 == 0.03 && rig.sound.clips[0].2 == 0.2)
        rig.engine.focusWindow(key: "job:j1", reason: "t") // within 0.12 s
        #expect(rig.sound.clips.count == 1)
        rig.time += 0.13
        rig.engine.focusWindow(key: "helpii:a0", reason: "t")
        #expect(rig.sound.clips.count == 2)
    }

    @Test func noSoundWhenDisabled() {
        let rig = Rig()
        rig.soundsOn = false
        rig.tick()
        #expect(rig.sound.clips.isEmpty)
    }
}

@MainActor
@Suite struct RemovalTests {
    @Test func neighbourIsNextThenPrevious() {
        let rig = Rig()
        #expect(rig.engine.neighbor(of: "helpii:a0") == "job:j1")
        #expect(rig.engine.neighbor(of: "helpii:a2") == "job:j1")
        let one = Rig(count: 1)
        #expect(one.engine.neighbor(of: "helpii:a0") == nil)
    }

    @Test func removingFocusesNeighbourAndStampsClosed() {
        let rig = Rig()
        rig.tick()
        rig.engine.focusWindow(key: "helpii:a0", reason: "t")
        rig.pins.addToDocked("a0")
        rig.engine.removeFromDock(key: "helpii:a0")
        #expect(rig.work.log.contains("stop:a0"))
        #expect(!rig.pins.docked.contains("a0"))
        #expect(rig.model.closedFromDockAt["a0"] == Date(timeIntervalSinceReferenceDate: 1000))
        #expect(rig.model.hoveredSlug == "job:j1")
        #expect(rig.animator.motions.contains(.spring(response: 0.38, damping: 0.86)))
    }

    @Test func removingLastClosesAnimated() {
        let rig = Rig(count: 1)
        rig.tick()
        rig.time += 4
        rig.engine.removeFromDock(key: "helpii:a0")
        #expect(!rig.model.isOpen && !rig.model.closesInstantly)
        #expect(rig.analytics.last("closed")?["reason"] == "last_window_removed")
    }

    @Test func pinnedRedButtonOnlyMarksAndCloses() {
        let rig = Rig()
        rig.tick()
        rig.pins.togglePin("a0", playsSound: false, isDockOpen: true)
        rig.engine.removeFromDock(key: "helpii:a0")
        #expect(rig.work.log.contains("handled:helpii:a0"))
        #expect(!rig.work.log.contains("stop:a0"))
        #expect(!rig.model.isOpen && rig.model.closesInstantly)
    }

    /// From the Home sidebar: the dock's removal with no close and no neighbour focus.
    @Test func moveToEarlierRemovesWithoutClosingTheArc() {
        let rig = Rig()
        rig.tick()
        rig.engine.focusWindow(key: "helpii:a0", reason: "t")
        rig.pins.addToDocked("a0")
        rig.engine.moveToEarlier(key: "helpii:a0")
        #expect(rig.work.log.contains("stop:a0"))
        #expect(!rig.pins.docked.contains("a0"))
        #expect(rig.model.closedFromDockAt["a0"] == Date(timeIntervalSinceReferenceDate: 1000))
        #expect(rig.model.hoveredSlug == nil)
        #expect(rig.model.isOpen)
        #expect(!rig.model.items.contains { $0.key == "helpii:a0" })
        rig.engine.moveToEarlier(key: "job:j1")
        #expect(rig.work.log.contains("dismiss:j1"))
        #expect(rig.analytics.last("removed_from_dock") == nil)
    }

    /// A pinned Helpii stays; jobs always move; other keys never.
    @Test func moveToEarlierRefusesPinnedHelpiis() {
        let rig = Rig()
        rig.pins.togglePin("a0", playsSound: false, isDockOpen: false)
        #expect(!rig.engine.isMovableToEarlier(key: "helpii:a0"))
        #expect(rig.engine.isMovableToEarlier(key: "helpii:a2"))
        #expect(rig.engine.isMovableToEarlier(key: "job:j1"))
        #expect(!rig.engine.isMovableToEarlier(key: "heyhelpii:main"))
        rig.engine.moveToEarlier(key: "helpii:a0")
        #expect(!rig.work.log.contains("stop:a0"))
        #expect(rig.model.closedFromDockAt["a0"] == nil)
    }

    @Test func removingJobDismissesIt() {
        let rig = Rig()
        rig.tick()
        rig.engine.removeFromDock(key: "job:j1")
        #expect(rig.work.log.contains("dismiss:j1"))
    }

    @Test func redButtonMarksHovered() {
        let rig = Rig()
        rig.tick()
        rig.engine.focusWindow(key: "job:j1", reason: "t")
        rig.engine.closeCard()
        #expect(rig.work.log.contains("handled:job:j1"))
        #expect(!rig.model.isOpen && rig.model.closesInstantly)
    }

    @Test func openJobClosesInstantlyFirst() {
        let rig = Rig()
        rig.tick()
        rig.engine.openJob(key: "job:j1")
        #expect(!rig.model.isOpen && rig.model.closesInstantly)
        #expect(rig.work.log.last == "chat:j1")
        #expect(rig.analytics.last("opened_in_chat") != nil)
    }

    @Test func dismissClosesOnlyWhenHovered() {
        let rig = Rig()
        rig.tick()
        rig.engine.dismissJob(key: "job:j1")
        #expect(rig.model.isOpen)
        #expect(rig.analytics.last("dismissed") != nil)
        let hovered = Rig()
        hovered.tick()
        hovered.engine.focusWindow(key: "job:j1", reason: "t")
        hovered.engine.dismissJob(key: "job:j1")
        #expect(!hovered.model.isOpen)
    }

    @Test func hoveringDoesNotMarkSeen() {
        let rig = Rig()
        rig.tick()
        rig.engine.focusWindow(key: "job:j1", reason: "t")
        #expect(!rig.work.log.contains("handled:job:j1"))
        #expect(!rig.work.log.contains("dismiss:j1"))
    }

    @Test func autoPresentGuards() {
        let rig = Rig()
        rig.tick()
        #expect(rig.engine.autoPresent(key: "job:j1", pointer: Rig.away))
        #expect(rig.engine.isAutoPresentedWindowAwaitingVisit)
        #expect(rig.model.hoveredSlug == "job:j1")
        rig.model.isTabTucked = true
        #expect(!rig.engine.autoPresent(key: "helpii:a0", pointer: Rig.away))
        rig.model.isTabTucked = false
        rig.model.composingSlug = "x"
        #expect(!rig.engine.autoPresent(key: "helpii:a0", pointer: Rig.away))
        #expect(!rig.engine.autoPresent(key: "missing", pointer: Rig.away))
    }

    @Test func awaitingVisitStaysClickThroughUntilReached() {
        let rig = Rig()
        rig.tick()
        rig.frames(card: CGRect(x: 500, y: 300, width: 100, height: 100))
        _ = rig.engine.autoPresent(key: "job:j1", pointer: Rig.away)
        rig.tick(Rig.away)
        #expect(rig.engine.ignoresMouseEvents && rig.engine.isAutoPresentedWindowAwaitingVisit)
        rig.tick(CGPoint(x: 550, y: 350))
        #expect(!rig.engine.isAutoPresentedWindowAwaitingVisit && !rig.engine.ignoresMouseEvents)
    }
}

@MainActor
@Suite struct ReasonTests {
    @Test func slugs() {
        #expect(ShelfReason.slug(ShelfReason.notchOpenOnHome) == "notch_home")
        #expect(ShelfReason.slug("notch tab → Chat") == "notch_tab_chat")
        #expect(ShelfReason.slug(ShelfReason.deckTurned) == "window")
        #expect(ShelfReason.slug(ShelfReason.besideRemoved) == "window")
        #expect(ShelfReason.slug(ShelfReason.pointerLeft) == "pointer_left")
        #expect(ShelfReason.slug("panel hidden: dock stopped") == "panel_hidden_dock_stopped")
        #expect(ShelfReason.slug("panel hidden: dock turned off") == "panel_hidden_dock_off")
        #expect(ShelfReason.slug("panel hidden: odd") == "panel_hidden")
        #expect(ShelfReason.slug(ShelfReason.topEdgeTucked) == "top_edge_while_tucked")
        #expect(ShelfReason.slug("anything else") == "other")
    }

    @Test func gatePriority() {
        #expect(EdgeShelfGate.hideReason(isRunning: false, isSetupDone: false, areVisualsSuppressed: true) == "dock stopped")
        #expect(EdgeShelfGate.hideReason(isRunning: true, isDockEnabled: false, isSetupDone: false, areVisualsSuppressed: true) == "dock turned off")
        #expect(EdgeShelfGate.hideReason(isRunning: true, isSetupDone: false, areVisualsSuppressed: true) == "dock hidden (setup unfinished or signed out)")
        #expect(EdgeShelfGate.hideReason(isRunning: true, isSetupDone: true, areVisualsSuppressed: true) == "HeyHelpii visuals are hidden")
        #expect(EdgeShelfGate.hideReason(isRunning: true, isSetupDone: true, areVisualsSuppressed: false) == nil)
    }

    @Test func closeAnalyticsOnlyAfterThreeSeconds() {
        let rig = Rig()
        rig.tick()
        rig.time += 2.9
        rig.engine.close(keepArcOpen: false, animated: true, reason: ShelfReason.pointerLeft)
        #expect(rig.analytics.last("closed") == nil)
        rig.tick()
        rig.time += 3.04
        rig.engine.close(keepArcOpen: false, animated: true, reason: ShelfReason.pointerLeft)
        let closed = rig.analytics.last("closed")
        #expect(closed?["open_seconds"] == "3.0")
        #expect(closed?["reason"] == "pointer_left" && closed?["opened_reason"] == "notch_home" && closed?["window_count"] == "3")
    }

    @Test func staleGraceDoesNotReCloseAReopenedArc() {
        let rig = Rig()
        rig.tick()
        rig.time += 2.9
        rig.engine.close(keepArcOpen: false, animated: true, reason: ShelfReason.pointerLeft)
        rig.tick()
        #expect(rig.model.isOpen)
    }

    @Test func keepArcOpenLeavesItOpenAndNotifiesOnFlag() {
        let rig = Rig()
        rig.tick()
        rig.engine.focusWindow(key: "job:j1", reason: "t")
        rig.engine.close(keepArcOpen: true, animated: true, reason: ShelfReason.shrankBack, notifyNotch: true)
        #expect(rig.model.isOpen && rig.model.hoveredSlug == nil)
        #expect(rig.notch.closes == [ShelfReason.shrankBack])
    }

    @Test func panelHiddenClearsState() {
        let rig = Rig()
        rig.tick()
        rig.engine.focusWindow(key: "job:j1", reason: "t")
        rig.model.composingSlug = "x"
        rig.engine.panelHidden(reason: "dock stopped")
        #expect(!rig.model.isOpen && rig.model.hoveredSlug == nil && rig.model.composingSlug == nil)
    }
}

@Suite struct GeometryParsingTests {
    @Test func framesByName() {
        let geometry = HelpiiEdgeShelfGeometry(frames: [
            "rail": CGRect(x: 1, y: 1, width: 1, height: 1),
            "card:job:x": CGRect(x: 2, y: 2, width: 2, height: 2),
            "face:helpii:s": CGRect(x: 3, y: 3, width: 3, height: 3),
            "more:up": CGRect(x: 4, y: 4, width: 4, height: 4),
        ])
        #expect(geometry.railFrame.minX == 1)
        #expect(geometry.cardFrame.minX == 2)
        #expect(geometry.faceFrames["helpii:s"]?.minX == 3)
        #expect(geometry.moreFrames.count == 1)
        #expect(geometry.faceKey(at: CGPoint(x: 4, y: 4)) == "helpii:s")
    }
}
