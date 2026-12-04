import CoreGraphics
import Foundation
import Testing
@testable import TakeoverKit

@MainActor
private func makeActuator(pointer: CGPoint = .zero) -> (ScreenActuator, RecordingPoster, VirtualClock) {
    let clock = VirtualClock()
    let poster = RecordingPoster(clock: clock, pointer: pointer)
    return (ScreenActuator(poster: poster, pointer: poster, clock: clock), poster, clock)
}

@Suite("Screen actuator")
struct ActuatorTests {
    @Test func cubicEaseMatchesContractFormula() {
        #expect(cubicEaseInOut(0) == 0)
        #expect(abs(cubicEaseInOut(0.25) - 4 * 0.015625) < 1e-12)
        #expect(cubicEaseInOut(0.5) == 0.5)
        #expect(abs(cubicEaseInOut(0.75) - (1 - 0.125 / 2)) < 1e-12)
        #expect(cubicEaseInOut(1) == 1)
    }

    @Test func moveStepCountIsSixtyPerSecondWithAFloorOfEight() {
        #expect(ScreenActuator.moveSteps(duration: 0.45) == 27)
        #expect(ScreenActuator.moveSteps(duration: 0.3) == 18)
        #expect(ScreenActuator.moveSteps(duration: 0.1) == 8)
    }

    @MainActor @Test func easedMoveUsesCubicSpacingAndDuration() async {
        let (actuator, poster, clock) = makeActuator(pointer: CGPoint(x: 0, y: 100))
        Task { await actuator.move(to: CGPoint(x: 270, y: 100)) }
        await clock.advance(by: 1)
        #expect(poster.records.count == 27)
        guard case .mouse(let type, let first, let button, _, _) = poster.events[0] else {
            Issue.record("expected a mouse event")
            return
        }
        #expect(type == .moved)
        #expect(button == .left)
        let t = 1.0 / 27.0
        #expect(abs(first.x - 270 * (4 * t * t * t)) < 1e-9)
        guard case .mouse(_, let last, _, _, _) = poster.events[26] else { return }
        #expect(abs(last.x - 270) < 1e-9)
        // The per-step pause is duration / steps; the last event posts one step before the end.
        #expect(abs(poster.records[26].time - 0.45 * 26.0 / 27.0) < 1e-6)
    }

    @MainActor @Test func moveWhileHeldIsALeftDrag() async {
        let (actuator, poster, clock) = makeActuator()
        actuator.setMouseHeld(true)
        poster.clear()
        Task { await actuator.move(to: CGPoint(x: 10, y: 0), duration: 0.1) }
        await clock.advance(by: 0.2)
        #expect(poster.events.count == 8)
        for event in poster.events {
            guard case .mouse(let type, _, _, _, _) = event else {
                Issue.record("expected a mouse event")
                continue
            }
            #expect(type == .leftDragged)
        }
    }

    @MainActor @Test func tripleClickHoldsFortyAndGapsSeventyMilliseconds() async {
        let (actuator, poster, clock) = makeActuator()
        let point = CGPoint(x: 5, y: 6)
        Task { await actuator.click(at: point, count: 3) }
        await clock.advance(by: 1)
        #expect(poster.events == [
            .mouse(type: .leftDown, at: point, button: .left, clickState: 1, flags: []),
            .mouse(type: .leftUp, at: point, button: .left, clickState: 1, flags: []),
            .mouse(type: .leftDown, at: point, button: .left, clickState: 2, flags: []),
            .mouse(type: .leftUp, at: point, button: .left, clickState: 2, flags: []),
            .mouse(type: .leftDown, at: point, button: .left, clickState: 3, flags: []),
            .mouse(type: .leftUp, at: point, button: .left, clickState: 3, flags: []),
        ])
        let times = poster.records.map(\.time)
        let expected = [0, 0.04, 0.11, 0.15, 0.22, 0.26]
        for (time, want) in zip(times, expected) {
            #expect(abs(time - want) < 1e-6)
        }
    }

    @MainActor @Test func rightAndMiddleClicksUseTheirEventTypes() async {
        let (actuator, poster, clock) = makeActuator()
        Task {
            await actuator.click(at: .zero, button: .right)
            await actuator.click(at: .zero, button: .other)
        }
        await clock.advance(by: 1)
        let types = poster.events.compactMap { event -> SyntheticMouseEventType? in
            if case .mouse(let type, _, _, _, _) = event { return type }
            return nil
        }
        #expect(types == [.rightDown, .rightUp, .otherDown, .otherUp])
        #expect(SyntheticMouseEventType.rightDown.rawValue == 3)
        #expect(SyntheticMouseEventType.rightUp.rawValue == 4)
        #expect(SyntheticMouseEventType.otherDown.rawValue == 25)
        #expect(SyntheticMouseEventType.otherUp.rawValue == 26)
    }

    @MainActor @Test func modifierWrapPressesInOrderWithTwelveMillisecondSpacingAndReleasesInReverse() async {
        let (actuator, poster, clock) = makeActuator()
        Task { await actuator.click(at: .zero, flags: [.command, .shift]) }
        await clock.advance(by: 1)
        let shift = SyntheticModifierFlags.shift
        let both: SyntheticModifierFlags = [.shift, .command]
        #expect(poster.events == [
            .flagsChanged(keyCode: 56, isDown: true, flags: shift),
            .flagsChanged(keyCode: 55, isDown: true, flags: both),
            .mouse(type: .leftDown, at: .zero, button: .left, clickState: 1, flags: both),
            .mouse(type: .leftUp, at: .zero, button: .left, clickState: 1, flags: both),
            .flagsChanged(keyCode: 55, isDown: false, flags: shift),
            .flagsChanged(keyCode: 56, isDown: false, flags: []),
        ])
        let times = poster.records.map(\.time)
        let expected = [0, 0.012, 0.024, 0.064, 0.064, 0.076]
        for (time, want) in zip(times, expected) {
            #expect(abs(time - want) < 1e-6)
        }
    }

    @MainActor @Test func modifierPressOrderIsControlOptionShiftCommandFunction() async {
        let (actuator, poster, clock) = makeActuator()
        Task { _ = await actuator.press(combo: "fn+cmd+shift+opt+ctrl+a") }
        await clock.advance(by: 1)
        let downs = poster.events.compactMap { event -> UInt16? in
            if case .flagsChanged(let code, true, _) = event { return code }
            return nil
        }
        let ups = poster.events.compactMap { event -> UInt16? in
            if case .flagsChanged(let code, false, _) = event { return code }
            return nil
        }
        #expect(downs == [59, 58, 56, 55, 63])
        #expect(ups == [63, 55, 56, 58, 59])
    }

    @MainActor @Test func heldButtonTracksStateAtCurrentPointerAndIgnoresRepeats() {
        let (actuator, poster, _) = makeActuator(pointer: CGPoint(x: 3, y: 4))
        actuator.setMouseHeld(true)
        actuator.setMouseHeld(true)
        #expect(actuator.isMouseHeld)
        #expect(poster.events == [.mouse(type: .leftDown, at: CGPoint(x: 3, y: 4), button: .left, clickState: nil, flags: nil)])
        actuator.releaseHeldMouse()
        actuator.releaseHeldMouse()
        #expect(!actuator.isMouseHeld)
        #expect(poster.events.last == .mouse(type: .leftUp, at: CGPoint(x: 3, y: 4), button: .left, clickState: nil, flags: nil))
        #expect(poster.events.count == 2)
    }

    @MainActor @Test func dragPacesEightyFourteenAndSixtyMilliseconds() async {
        let (actuator, poster, clock) = makeActuator()
        let path = [CGPoint(x: 0, y: 0), CGPoint(x: 120, y: 0)]
        Task { await actuator.drag(path: path) }
        await clock.advance(by: 2)
        // 120 pt / 12 = 10 steps.
        #expect(poster.events.count == 12)
        #expect(poster.events.first == .mouse(type: .leftDown, at: .zero, button: .left, clickState: nil, flags: nil))
        #expect(poster.events.last == .mouse(type: .leftUp, at: CGPoint(x: 120, y: 0), button: .left, clickState: nil, flags: nil))
        #expect(abs(poster.records[1].time - 0.08) < 1e-6)
        #expect(abs(poster.records[2].time - 0.094) < 1e-6)
        #expect(abs(poster.records[10].time - (0.08 + 9 * 0.014)) < 1e-6)
        // The last dragged event, its 14 ms pause, then 60 ms before the up.
        #expect(abs(poster.records[11].time - (0.08 + 10 * 0.014 + 0.06)) < 1e-6)
        guard case .mouse(let type, let point, _, _, _) = poster.events[1] else { return }
        #expect(type == .leftDragged)
        #expect(point == CGPoint(x: 12, y: 0))
    }

    @Test func dragSegmentHasAtLeastSixSteps() {
        #expect(ScreenActuator.dragSegmentSteps(from: .zero, to: CGPoint(x: 12, y: 0)) == 6)
        #expect(ScreenActuator.dragSegmentSteps(from: .zero, to: CGPoint(x: 240, y: 0)) == 20)
    }

    @MainActor @Test func scrollPostsOneLineEventPerTickWithSign() async {
        let (actuator, poster, clock) = makeActuator()
        Task { await actuator.scroll(ticks: 3) }
        await clock.advance(by: 1)
        #expect(poster.events == Array(repeating: .scrollLine(wheelDelta: -1), count: 3))
        #expect(abs(poster.records[2].time - 0.05) < 1e-6)
        poster.clear()
        Task { await actuator.scroll(ticks: -2) }
        await clock.advance(by: 1)
        #expect(poster.events == Array(repeating: .scrollLine(wheelDelta: 1), count: 2))
    }

    @MainActor @Test func scrollIsCappedAtFortyTicks() async {
        let (actuator, poster, clock) = makeActuator()
        Task { await actuator.scroll(ticks: 500) }
        await clock.advance(by: 5)
        #expect(poster.events.count == 40)
    }

    @MainActor @Test func typingCarriesUTF16AndKeyCodesAtFourteenMillisecondSpacing() async {
        let (actuator, poster, clock) = makeActuator()
        Task { await actuator.type("aB") }
        await clock.advance(by: 1)
        let a = Array("a".utf16)
        let b = Array("B".utf16)
        #expect(poster.events == [
            .key(keyCode: 0, isDown: true, flags: [], unicode: a),
            .key(keyCode: 0, isDown: false, flags: [], unicode: a),
            .flagsChanged(keyCode: 56, isDown: true, flags: .shift),
            .key(keyCode: 11, isDown: true, flags: .shift, unicode: b),
            .key(keyCode: 11, isDown: false, flags: .shift, unicode: b),
            .flagsChanged(keyCode: 56, isDown: false, flags: []),
        ])
        let times = poster.records.map(\.time)
        #expect(abs(times[1] - 0.008) < 1e-6)
        // down + 8 ms hold + 14 ms pause.
        #expect(abs(times[2] - 0.022) < 1e-6)
    }

    @MainActor @Test func typingEmojiUsesKeyCodeZeroAndItsSurrogatePair() async {
        let (actuator, poster, clock) = makeActuator()
        Task { await actuator.type("😀") }
        await clock.advance(by: 1)
        #expect(poster.events.first == .key(keyCode: 0, isDown: true, flags: [], unicode: Array("😀".utf16)))
        #expect(Array("😀".utf16).count == 2)
    }

    @MainActor @Test func keypressHoldsThirtyMillisecondsAndSetsFlags() async {
        let (actuator, poster, clock) = makeActuator()
        var result = false
        Task { result = await actuator.press(combo: "cmd+a") }
        await clock.advance(by: 1)
        #expect(result)
        #expect(poster.events == [
            .flagsChanged(keyCode: 55, isDown: true, flags: .command),
            .key(keyCode: 0, isDown: true, flags: .command, unicode: nil),
            .key(keyCode: 0, isDown: false, flags: .command, unicode: nil),
            .flagsChanged(keyCode: 55, isDown: false, flags: []),
        ])
        #expect(abs(poster.records[2].time - poster.records[1].time - 0.03) < 1e-6)
    }

    @MainActor @Test func unknownKeypressPostsNothing() async {
        let (actuator, poster, _) = makeActuator()
        #expect(await actuator.press(combo: "cmd+nosuchkey") == false)
        #expect(await actuator.press(combo: "nosuchmod+a") == false)
        #expect(await actuator.press(combo: "") == false)
        #expect(await actuator.press(combo: "cmd") == false)
        #expect(poster.events.isEmpty)
    }

    @MainActor @Test func holdKeyClampsDurationToTheContractRange() async {
        let (actuator, poster, clock) = makeActuator()
        Task { _ = await actuator.hold(keys: ["a"], seconds: 99) }
        await clock.advance(by: 20)
        #expect(abs(poster.records[1].time - poster.records[0].time - 10) < 1e-6)
        poster.clear()
        Task { _ = await actuator.hold(keys: ["a"], seconds: 0.001) }
        await clock.advance(by: 1)
        #expect(abs(poster.records[1].time - poster.records[0].time - 0.1) < 1e-6)
    }

    @MainActor @Test func holdKeyRejectsUnknownAndSecondKeysButAllowsModifiersAlone() async {
        let (actuator, poster, clock) = makeActuator()
        #expect(await actuator.hold(keys: ["a", "b"], seconds: 1) == false)
        #expect(await actuator.hold(keys: ["nope"], seconds: 1) == false)
        #expect(await actuator.hold(keys: [], seconds: 1) == false)
        #expect(poster.events.isEmpty)
        var result = false
        Task { result = await actuator.hold(keys: ["shift"], seconds: 0.2) }
        await clock.advance(by: 1)
        #expect(result)
        #expect(poster.events == [
            .flagsChanged(keyCode: 56, isDown: true, flags: .shift),
            .flagsChanged(keyCode: 56, isDown: false, flags: []),
        ])
    }

    @MainActor @Test func haltStopsMovesAndTypingButNeverLeavesAPressOpen() async {
        let (actuator, poster, clock) = makeActuator()
        var halted = false
        actuator.shouldHalt = { halted }
        Task { await actuator.type("abcdef") }
        clock.schedule(after: 0.03) { halted = true }
        await clock.advance(by: 1)
        let downs = poster.events.filter { if case .key(_, true, _, _) = $0 { return true } else { return false } }
        let ups = poster.events.filter { if case .key(_, false, _, _) = $0 { return true } else { return false } }
        #expect(downs.count == ups.count)
        #expect(downs.count < 6)
    }

    @Test func keyNormalizationFollowsTheContractTable() {
        let cases: [(String, String)] = [
            ("Meta", "cmd"), ("super", "cmd"), ("COMMAND", "cmd"), ("control", "ctrl"), ("alt", "opt"), ("option", "opt"),
            ("enter", "return"), ("esc", "escape"), ("ArrowUp", "up"), ("arrowdown", "down"), ("arrowleft", "left"),
            ("arrowright", "right"), ("backspace", "delete"), ("delete", "forwarddelete"), ("del", "forwarddelete"),
            (" ", "space"), ("spacebar", "space"), ("pageup", "pageup"), ("pagedown", "pagedown"), ("f5", "f5"), ("A", "a"),
        ]
        for (input, want) in cases {
            #expect(ComputerKeyNormalizer.normalize(input) == want, "\(input)")
        }
    }

    @Test func keyTableUsesANSIVirtualCodes() {
        #expect(KeyTable.keyCodes["a"] == 0)
        #expect(KeyTable.keyCodes["return"] == 36)
        #expect(KeyTable.keyCodes["escape"] == 53)
        #expect(KeyTable.keyCodes["delete"] == 51)
        #expect(KeyTable.keyCodes["forwarddelete"] == 117)
        #expect(KeyTable.keyCodes["pageup"] == 116)
        #expect(KeyTable.keyCodes["up"] == 126)
        #expect(KeyTable.keyCodes["f1"] == 122)
        #expect(KeyTable.keyCodes["f12"] == 111)
        #expect(KeyTable.keyCodes["f13"] == nil)
    }

    @Test func charactersResolveToKeysAndShift() {
        #expect(KeyTable.key(for: " ") == .init(keyCode: 49, needsShift: false))
        #expect(KeyTable.key(for: "\n") == .init(keyCode: 36, needsShift: false))
        #expect(KeyTable.key(for: "\r") == .init(keyCode: 36, needsShift: false))
        #expect(KeyTable.key(for: "\t") == .init(keyCode: 48, needsShift: false))
        #expect(KeyTable.key(for: "!") == .init(keyCode: 18, needsShift: true))
        #expect(KeyTable.key(for: "?") == .init(keyCode: 44, needsShift: true))
        #expect(KeyTable.key(for: "~") == .init(keyCode: 50, needsShift: true))
        #expect(KeyTable.key(for: "Q") == .init(keyCode: 12, needsShift: true))
        #expect(KeyTable.key(for: "q") == .init(keyCode: 12, needsShift: false))
        #expect(KeyTable.key(for: "é") == nil)
    }

    @Test func clickFlagsOnlyHonorTheFourModifiers() {
        #expect(ComputerKeyNormalizer.clickFlags(from: ["Meta", "shift", "option", "control", "fn", "a"]) == [.command, .shift, .option, .control])
    }
}

@Suite("CGEvent building")
struct CGEventBuildingTests {
    @Test func provenanceUsesFieldFortyTwoWithTheAppsOwnTag() {
        #expect(InputProvenance.field.rawValue == 42)
        #expect(InputProvenance.tag == 0x4f48_4344)
    }

    @Test func mouseEventCarriesTypeClickStateFlagsAndTag() throws {
        let event = try #require(CGEventFactory.make(.mouse(type: .rightDown, at: CGPoint(x: 7, y: 8), button: .right, clickState: 2, flags: .command)))
        #expect(event.type == .rightMouseDown)
        #expect(event.location == CGPoint(x: 7, y: 8))
        #expect(event.getIntegerValueField(.mouseEventClickState) == 2)
        #expect(event.flags.contains(.maskCommand))
        #expect(InputProvenance.isOurs(event))
    }

    @Test func flagsChangedEventHasTypeTwelve() throws {
        let event = try #require(CGEventFactory.make(.flagsChanged(keyCode: 56, isDown: true, flags: .shift)))
        #expect(event.type == .flagsChanged)
        #expect(event.type.rawValue == 12)
        #expect(event.getIntegerValueField(.keyboardEventKeycode) == 56)
        #expect(event.flags.contains(.maskShift))
        #expect(InputProvenance.isOurs(event))
    }

    @Test func keyEventCarriesUnicode() throws {
        let event = try #require(CGEventFactory.make(.key(keyCode: 0, isDown: true, flags: [], unicode: Array("é".utf16))))
        #expect(event.type == .keyDown)
        var length = 0
        var buffer = [UniChar](repeating: 0, count: 4)
        event.keyboardGetUnicodeString(maxStringLength: 4, actualStringLength: &length, unicodeString: &buffer)
        #expect(String(utf16CodeUnits: buffer, count: length) == "é")
    }

    @Test func scrollEventIsLineUnitSingleAxis() throws {
        let event = try #require(CGEventFactory.make(.scrollLine(wheelDelta: -1)))
        #expect(event.type == .scrollWheel)
        #expect(event.getIntegerValueField(.scrollWheelEventDeltaAxis1) == -1)
        #expect(event.getIntegerValueField(.scrollWheelEventIsContinuous) == 0)
        #expect(InputProvenance.isOurs(event))
    }
}
