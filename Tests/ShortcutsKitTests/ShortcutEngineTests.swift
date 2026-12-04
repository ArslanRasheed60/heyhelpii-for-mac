import Foundation
import Testing
@testable import ShortcutsKit

struct ShortcutTransitionTests {
    private let chord = shortcut([.control, .option])

    @Test func pressingTheExactChordFires() {
        #expect(chord.transition(for: .flagsChanged([.control, .option]), isPressed: false) == .pressed)
        #expect(chord.transition(for: .flagsChanged([.control, .option]), isPressed: true) == .none)
    }

    @Test func anExtraModifierReleasesAndNeverFires() {
        #expect(chord.transition(for: .flagsChanged([.control, .option, .shift]), isPressed: true) == .released)
        #expect(chord.transition(for: .flagsChanged([.control, .option, .shift]), isPressed: false) == .none)
    }

    @Test func partialAndEmptyFlagsRelease() {
        #expect(chord.transition(for: .flagsChanged(.control), isPressed: true) == .released)
        #expect(chord.transition(for: .flagsChanged([]), isPressed: true) == .released)
        #expect(chord.transition(for: .flagsChanged(.control), isPressed: false) == .none)
    }

    @Test func onlyTheFiveManagedModifiersCount() {
        // Caps Lock, numeric pad and device bits do not disturb an exact chord.
        let noisy = ModifierMask(rawValue: ModifierMask([.control, .option]).rawValue | 0x10000 | 0x200000 | 0x1)
        #expect(chord.transition(for: .flagsChanged(noisy), isPressed: false) == .pressed)
    }

    @Test func aModifierOnlyShortcutIgnoresOtherEventTypes() {
        #expect(chord.transition(for: .keyDown(0, flags: [.control, .option]), isPressed: false) == .none)
        #expect(chord.transition(for: .keyUp(0), isPressed: true) == .none)
        #expect(chord.transition(for: ShortcutInputEvent(kind: .leftMouseDown), isPressed: true) == .none)
    }

    @Test func anEmptyMaskNeverFires() {
        #expect(shortcut([]).transition(for: .flagsChanged([]), isPressed: false) == .none)
    }

    @Test func aKeyedShortcutUsesKeyDownAndKeyUp() {
        let keyed = shortcut(.command, keyCode: 49)
        #expect(keyed.transition(for: .keyDown(49, flags: .command), isPressed: false) == .pressed)
        // Flags are a superset test for keyed shortcuts.
        #expect(keyed.transition(for: .keyDown(49, flags: [.command, .shift]), isPressed: false) == .pressed)
        #expect(keyed.transition(for: .keyDown(49, flags: .shift), isPressed: false) == .none)
        #expect(keyed.transition(for: .keyDown(50, flags: .command), isPressed: false) == .none)
        #expect(keyed.transition(for: .keyDown(49, flags: .command), isPressed: true) == .none)
        #expect(keyed.transition(for: .keyUp(49), isPressed: true) == .released)
        #expect(keyed.transition(for: .keyUp(50), isPressed: true) == .none)
        #expect(keyed.transition(for: .keyUp(49), isPressed: false) == .none)
        #expect(keyed.transition(for: .flagsChanged(.command), isPressed: true) == .none)
    }
}

struct ModifierDoubleTapDetectorTests {
    private let target: ModifierMask = [.function, .control]
    private var detector = ModifierDoubleTapDetector()

    private mutating func tap(at start: TimeInterval, hold: TimeInterval = 0.1) -> Bool {
        _ = detector.process(current: target, previous: [], target: target, now: start, activity: noActivity)
        return detector.process(current: [], previous: target, target: target, now: start + hold, activity: noActivity)
    }

    @Test mutating func twoQuickTapsFireOnTheSecondRelease() {
        #expect(!tap(at: 0))
        #expect(tap(at: 0.3))
    }

    @Test mutating func aThirdTapStartsOver() {
        #expect(!tap(at: 0))
        #expect(tap(at: 0.3))
        #expect(!tap(at: 0.6))
        #expect(tap(at: 0.9))
    }

    @Test mutating func holdLimitIsInclusiveAtPointFour() {
        #expect(!tap(at: 0))
        #expect(tap(at: 0.5, hold: 0.4))
    }

    @Test mutating func aTapHeldTooLongClearsTheFirstRelease() {
        #expect(!tap(at: 0))
        #expect(!tap(at: 0.2, hold: 0.41))
        // The long press forgot the first tap, so the next tap is a first tap again.
        #expect(!tap(at: 0.7))
        #expect(tap(at: 0.9))
    }

    @Test mutating func gapIsMeasuredFromFirstReleaseToNextPressAndIsInclusive() {
        #expect(!tap(at: 0, hold: 0.125))
        #expect(tap(at: 0.625))
    }

    @Test mutating func aGapPastTheLimitMakesTheSecondTapAFirstTap() {
        #expect(!tap(at: 0, hold: 0.125))
        #expect(!tap(at: 0.626))
        #expect(tap(at: 0.9))
    }

    @Test mutating func theFullSetMustBeReachedDuringThePress() {
        // Control alone, then release: never the full set, so it clears the first release.
        #expect(!tap(at: 0))
        _ = detector.process(current: .control, previous: [], target: target, now: 0.2, activity: noActivity)
        let fired1 = detector.process(current: [], previous: .control, target: target, now: 0.3, activity: noActivity)
        #expect(!fired1)
        #expect(!tap(at: 0.4))
    }

    @Test mutating func buildingUpToTheFullSetInStepsCounts() {
        _ = detector.process(current: .control, previous: [], target: target, now: 0, activity: noActivity)
        _ = detector.process(current: target, previous: .control, target: target, now: 0.05, activity: noActivity)
        let fired2 = detector.process(current: [], previous: target, target: target, now: 0.1, activity: noActivity)
        #expect(!fired2)
        #expect(tap(at: 0.3))
    }

    @Test mutating func aSupersetResetsEverything() {
        #expect(!tap(at: 0))
        _ = detector.process(current: [.function, .control, .shift], previous: [], target: target, now: 0.2, activity: noActivity)
        #expect(!tap(at: 0.3))
        #expect(tap(at: 0.5))
    }

    @Test mutating func activityDuringAPressDisqualifiesIt() {
        #expect(!tap(at: 0))
        let during = ModifierTapActivitySnapshot(keyDownCount: 1)
        _ = detector.process(current: target, previous: [], target: target, now: 0.2, activity: noActivity)
        let fired3 = detector.process(current: [], previous: target, target: target, now: 0.3, activity: during)
        #expect(!fired3)
        // The disqualified tap also cleared the first release.
        let scrolled = ModifierTapActivitySnapshot(keyDownCount: 1, scrollWheelCount: 2)
        _ = detector.process(current: target, previous: [], target: target, now: 0.4, activity: during)
        let fired4 = detector.process(current: [], previous: target, target: target, now: 0.5, activity: scrolled)
        #expect(!fired4)
    }

    @Test mutating func anEmptyTargetIsInert() {
        let fired5 = detector.process(current: [], previous: [], target: [], now: 0, activity: noActivity)
        #expect(!fired5)
    }

    @Test mutating func aReleaseWithNoPendingPressDoesNothing() {
        let fired6 = detector.process(current: [], previous: [], target: target, now: 0, activity: noActivity)
        #expect(!fired6)
    }
}

struct ControlTapCounterTests {
    private var counter = ControlTapCounter()

    private mutating func tap(at start: TimeInterval, hold: TimeInterval = 0.1) -> ControlTapCounter.Result {
        _ = counter.process(flags: .control, previous: [], now: start, activity: noActivity)
        return counter.process(flags: [], previous: .control, now: start + hold, activity: noActivity)
    }

    @Test mutating func theSecondTapThenTheThirdTapReport() {
        #expect(tap(at: 0) == .none)
        #expect(tap(at: 0.3) == .secondTap)
        #expect(tap(at: 0.6) == .thirdTap)
        #expect(counter.completedTapReleaseTimes.isEmpty)
        #expect(tap(at: 0.9) == .none)
    }

    @Test mutating func holdLimitIsInclusiveAtPointFour() {
        #expect(tap(at: 0) == .none)
        #expect(tap(at: 0.5, hold: 0.4) == .secondTap)
    }

    @Test mutating func aLongHoldResetsTheCount() {
        #expect(tap(at: 0) == .none)
        #expect(tap(at: 0.3, hold: 0.41) == .none)
        #expect(tap(at: 0.8) == .none)
        #expect(tap(at: 1.1) == .secondTap)
    }

    @Test mutating func theGapLimitIsInclusiveAtPointFive() {
        #expect(tap(at: 0, hold: 0.125) == .none)
        #expect(tap(at: 0.625) == .secondTap)
    }

    @Test mutating func aLongerGapStartsANewCount() {
        #expect(tap(at: 0, hold: 0.125) == .none)
        #expect(tap(at: 0.626) == .none)
        #expect(counter.completedTapReleaseTimes.count == 1)
        #expect(tap(at: 0.9) == .secondTap)
    }

    @Test mutating func typingDuringThePressDisqualifiesTheTap() {
        #expect(tap(at: 0) == .none)
        _ = counter.process(flags: .control, previous: [], now: 0.3, activity: noActivity)
        let typed = ModifierTapActivitySnapshot(keyDownCount: 1)
        #expect(counter.process(flags: [], previous: .control, now: 0.4, activity: typed) == .none)
        #expect(counter.completedTapReleaseTimes.isEmpty)
    }

    @Test mutating func scrollingDuringThePressDisqualifiesTheTap() {
        #expect(tap(at: 0) == .none)
        _ = counter.process(flags: .control, previous: [], now: 0.3, activity: noActivity)
        let scrolled = ModifierTapActivitySnapshot(scrollWheelCount: 1)
        #expect(counter.process(flags: [], previous: .control, now: 0.4, activity: scrolled) == .none)
        #expect(counter.completedTapReleaseTimes.isEmpty)
    }

    @Test mutating func activityBetweenTapsDoesNotDisqualify() {
        let before = ModifierTapActivitySnapshot(keyDownCount: 5)
        let after = ModifierTapActivitySnapshot(keyDownCount: 9)
        _ = counter.process(flags: .control, previous: [], now: 0, activity: before)
        #expect(counter.process(flags: [], previous: .control, now: 0.1, activity: before) == .none)
        _ = counter.process(flags: .control, previous: [], now: 0.3, activity: after)
        #expect(counter.process(flags: [], previous: .control, now: 0.4, activity: after) == .secondTap)
    }

    @Test mutating func anyOtherFlagsReset() {
        #expect(tap(at: 0) == .none)
        #expect(counter.process(flags: [.control, .shift], previous: .control, now: 0.2, activity: noActivity) == .none)
        #expect(counter.completedTapReleaseTimes.isEmpty)
    }

    @Test mutating func controlWithSomethingElseJustReleasedDoesNotCountOrReset() {
        #expect(tap(at: 0) == .none)
        #expect(counter.process(flags: .control, previous: [.control, .shift], now: 0.2, activity: noActivity) == .none)
        #expect(counter.completedTapReleaseTimes.count == 1)
        // That Control was not a clean press, so its release does not count either.
        #expect(counter.process(flags: [], previous: .control, now: 0.3, activity: noActivity) == .none)
        #expect(counter.completedTapReleaseTimes.count == 1)
    }

    @Test mutating func aRepeatedDeliveryOfThePressOrReleaseChangesNothing() {
        _ = counter.process(flags: .control, previous: [], now: 0, activity: noActivity)
        #expect(counter.process(flags: .control, previous: .control, now: 0.01, activity: noActivity) == .none)
        #expect(counter.process(flags: [], previous: .control, now: 0.1, activity: noActivity) == .none)
        #expect(counter.process(flags: [], previous: [], now: 0.11, activity: noActivity) == .none)
        #expect(counter.completedTapReleaseTimes == [0.1])
    }
}

struct GlobalShortcutEngineVoiceAndDictationTests {
    @Test func voiceChordPressesAndReleases() {
        var driver = EngineDriver()
        #expect(driver.flags(.control, at: 0) == [])
        #expect(driver.flags([.control, .option], at: 0.1) == [.voice(.pressed)])
        #expect(driver.engine.isShortcutCurrentlyPressed)
        #expect(driver.flags(.control, at: 0.2) == [.voice(.released)])
        #expect(!driver.engine.isShortcutCurrentlyPressed)
        #expect(driver.flags([], at: 0.3) == [])
    }

    @Test func addingAModifierWhileHoldingReleases() {
        var driver = EngineDriver()
        _ = driver.flags([.control, .option], at: 0)
        #expect(driver.flags([.control, .option, .shift], at: 0.1) == [.voice(.released)])
        #expect(driver.flags([.control, .option], at: 0.2) == [.voice(.pressed)])
    }

    @Test func aChordUseCannotCountAsAControlTap() {
        var driver = EngineDriver()
        _ = driver.flags([.control, .option], at: 0)
        _ = driver.flags([], at: 0.1)
        #expect(driver.tap(.control, at: 0.2) == [])
        #expect(driver.flags(.control, at: 0.4) == [])
    }

    @Test func dictationHasItsOwnTransition() {
        var driver = EngineDriver()
        #expect(driver.flags(.function, at: 0) == [])
        #expect(driver.flags([.function, .control], at: 0.05) == [.dictation(.pressed)])
        #expect(driver.flags(.control, at: 0.1) == [.dictation(.released)])
    }

    @Test func dictationIsSuppressedWhileItsMaskEqualsVoiceOrText() {
        var bindings = ShortcutBindings(configuration: .defaults)
        bindings.dictation = shortcut([.control, .option])
        var driver = EngineDriver(bindings)
        #expect(driver.flags([.control, .option], at: 0) == [.voice(.pressed)])

        bindings.dictation = shortcut(.control)
        driver.engine.bindings = bindings
        #expect(driver.flags(.control, at: 0.1) == [.voice(.released)])
    }

    @Test func aDictationThatBecomesSuppressedWhilePressedPublishesRelease() {
        var driver = EngineDriver()
        _ = driver.flags([.function, .control], at: 0)
        driver.engine.bindings.dictation = shortcut([.control, .option])
        #expect(driver.flags([.function, .control], at: 0.1) == [.dictation(.released)])
        #expect(!driver.engine.isDictationShortcutCurrentlyPressed)
    }

    @Test func voiceOutputsComeBeforeDictationOutputs() {
        var bindings = ShortcutBindings(configuration: .defaults)
        bindings.voice = shortcut(.command)
        bindings.dictation = shortcut([.command, .shift])
        var driver = EngineDriver(bindings)
        _ = driver.flags(.command, at: 0)
        #expect(driver.flags([.command, .shift], at: 0.1) == [.voice(.released), .dictation(.pressed)])
        #expect(driver.flags(.command, at: 0.2) == [.voice(.pressed), .dictation(.released)])
    }

    @Test func capsLockDoesNotDisturbAnything() {
        var driver = EngineDriver()
        #expect(driver.flags([.control, .option, .capsLock], at: 0) == [.voice(.pressed)])
        #expect(driver.flags(.capsLock, at: 0.1) == [.voice(.released)])
    }
}

struct GlobalShortcutEngineTextTriggerTests {
    @Test func defaultsFireTheTextTriggerOnTheSecondReleaseAndAlwaysOnOnTheThird() {
        var driver = EngineDriver()
        #expect(driver.tap(.control, at: 0) == [])
        #expect(driver.tap(.control, at: 0.3) == [.textTriggerPressed])
        #expect(driver.tap(.control, at: 0.6) == [.alwaysOnVoiceModeToggle])
        #expect(driver.tap(.control, at: 0.9) == [])
        #expect(driver.tap(.control, at: 1.2) == [.textTriggerPressed])
    }

    @Test func aPauseAfterADoubleTapLetsItFireAgain() {
        var driver = EngineDriver()
        _ = driver.tap(.control, at: 0)
        #expect(driver.tap(.control, at: 0.3) == [.textTriggerPressed])
        _ = driver.tap(.control, at: 1)
        #expect(driver.tap(.control, at: 1.3) == [.textTriggerPressed])
    }

    @Test func capsLockAndDeviceBitsStillCountAsAControlTap() {
        var driver = EngineDriver()
        let noisy = ModifierMask(rawValue: ModifierMask.control.rawValue | 0x10000 | 0x1)
        _ = driver.flags(noisy, at: 0)
        _ = driver.flags(.capsLock, at: 0.1)
        _ = driver.flags(noisy, at: 0.3)
        #expect(driver.flags(.capsLock, at: 0.4) == [.textTriggerPressed])
    }

    @Test func aKeyEventBetweenTapsResetsTheCount() {
        for event in [ShortcutInputEvent.keyDown(0), .keyUp(0)] {
            var driver = EngineDriver()
            _ = driver.tap(.control, at: 0)
            #expect(driver.engine.handle(event, now: 0.2) == [])
            #expect(driver.tap(.control, at: 0.3) == [])
            #expect(driver.tap(.control, at: 0.6) == [.textTriggerPressed])
        }
    }

    @Test func typingOrScrollingDuringATapDisqualifiesIt() {
        var driver = EngineDriver()
        _ = driver.tap(.control, at: 0)
        _ = driver.flags(.control, at: 0.3)
        driver.activity.keyDownCount += 1
        #expect(driver.flags([], at: 0.4) == [])
    }

    @Test func anotherMaskDoubleTapUsesTheDetectorAndStillCountsControl() {
        var bindings = ShortcutBindings(configuration: .defaults)
        bindings.text = shortcut(.command, .doubleTapModifier)
        var driver = EngineDriver(bindings)
        #expect(driver.tap(.command, at: 0) == [])
        #expect(driver.tap(.command, at: 0.3) == [.textTriggerPressed])

        // A Control double tap does not fire text any more, a triple tap still toggles.
        #expect(driver.tap(.control, at: 1) == [])
        #expect(driver.tap(.control, at: 1.3) == [])
        #expect(driver.tap(.control, at: 1.6) == [.alwaysOnVoiceModeToggle])
    }

    @Test func aKeyEventResetsTheOtherMaskDetector() {
        var bindings = ShortcutBindings(configuration: .defaults)
        bindings.text = shortcut(.command, .doubleTapModifier)
        var driver = EngineDriver(bindings)
        _ = driver.tap(.command, at: 0)
        _ = driver.engine.handle(.keyDown(0), now: 0.2)
        #expect(driver.tap(.command, at: 0.3) == [])
    }

    @Test func aHoldComboFiresOnPressOnly() {
        var bindings = ShortcutBindings(configuration: .defaults)
        bindings.text = shortcut([.command, .shift])
        var driver = EngineDriver(bindings)
        #expect(driver.flags([.command, .shift], at: 0) == [.textTriggerPressed])
        #expect(driver.engine.isTextTriggerComboCurrentlyPressed)
        #expect(driver.flags([], at: 0.1) == [])
        #expect(!driver.engine.isTextTriggerComboCurrentlyPressed)
    }

    @Test func aHoldComboStillCountsControlTapsButNotForText() {
        var bindings = ShortcutBindings(configuration: .defaults)
        bindings.text = shortcut([.command, .shift])
        var driver = EngineDriver(bindings)
        _ = driver.tap(.control, at: 0)
        #expect(driver.tap(.control, at: 0.3) == [])
        #expect(driver.tap(.control, at: 0.6) == [.alwaysOnVoiceModeToggle])
    }

    @Test func aHoldComboKeyEventResetsControlTaps() {
        var bindings = ShortcutBindings(configuration: .defaults)
        bindings.text = shortcut([.command, .shift])
        var driver = EngineDriver(bindings)
        _ = driver.tap(.control, at: 0)
        _ = driver.tap(.control, at: 0.3)
        _ = driver.engine.handle(.keyDown(0), now: 0.5)
        #expect(driver.tap(.control, at: 0.6) == [])
    }

    @Test func aControlHoldComboFiresOnPressAndTheCounterKeepsCounting() {
        var bindings = ShortcutBindings(configuration: .defaults)
        bindings.text = shortcut(.control, .holdCombo)
        var driver = EngineDriver(bindings)
        #expect(driver.tap(.control, at: 0) == [.textTriggerPressed])
        #expect(driver.tap(.control, at: 0.3) == [.textTriggerPressed])
        #expect(driver.tap(.control, at: 0.6) == [.textTriggerPressed, .alwaysOnVoiceModeToggle])
    }
}

struct GlobalShortcutEngineHandsFreeTests {
    private func bindings(handsFree: VoiceHoldShortcut?) -> ShortcutBindings {
        var bindings = ShortcutBindings(configuration: .defaults)
        bindings.handsFree = handsFree
        return bindings
    }

    @Test func nilAtDefaultsSoTheMonitorNeverTogglesHandsFree() {
        var driver = EngineDriver()
        #expect(driver.engine.bindings.handsFree == nil)
        _ = driver.tap([.function, .control], at: 0)
        #expect(!driver.tap([.function, .control], at: 0.3).contains(.handsFreeDictationToggle))
    }

    @Test func aDedicatedDoubleTapToggles() {
        var driver = EngineDriver(bindings(handsFree: shortcut([.command, .shift], .doubleTapModifier)))
        #expect(driver.tap([.command, .shift], at: 0) == [])
        #expect(driver.tap([.command, .shift], at: 0.3) == [.handsFreeDictationToggle])
    }

    @Test func aKeyEventResetsTheDedicatedDoubleTap() {
        var driver = EngineDriver(bindings(handsFree: shortcut([.command, .shift], .doubleTapModifier)))
        _ = driver.tap([.command, .shift], at: 0)
        _ = driver.engine.handle(.keyUp(0), now: 0.2)
        #expect(driver.tap([.command, .shift], at: 0.3) == [])
    }

    @Test func aDedicatedHoldComboTogglesOnPressOnly() {
        var driver = EngineDriver(bindings(handsFree: shortcut([.command, .shift], .holdCombo)))
        #expect(driver.flags([.command, .shift], at: 0) == [.handsFreeDictationToggle])
        #expect(driver.engine.isHandsFreeDictationShortcutCurrentlyPressed)
        #expect(driver.flags([], at: 0.1) == [])
        #expect(!driver.engine.isHandsFreeDictationShortcutCurrentlyPressed)
    }

    @Test(arguments: [
        shortcut([.control, .option], .holdCombo),
        shortcut(.control, .doubleTapModifier),
        shortcut([.function, .control], .holdCombo),
    ])
    func aMaskEqualToVoiceTextOrDictationBehavesLikeNil(handsFree: VoiceHoldShortcut) {
        var driver = EngineDriver(bindings(handsFree: handsFree))
        let mask = handsFree.modifierMask
        _ = driver.tap(mask, at: 0)
        #expect(!driver.tap(mask, at: 0.3).contains(.handsFreeDictationToggle))
        #expect(!driver.flags(mask, at: 0.6).contains(.handsFreeDictationToggle))
        #expect(!driver.engine.isHandsFreeDictationShortcutCurrentlyPressed)
    }

    @Test func bindingsAtDefaultsAreNotDedicated() {
        let bindings = ShortcutBindings(configuration: .defaults)
        #expect(bindings.handsFree == nil)
        #expect(!bindings.isDedicatedHandsFreeShortcutConfigured)
    }

    @Test func aHoldOrAnotherMaskIsDedicated() {
        var state = HotkeyConfigurationState.defaults
        state.handsFreeDictation = shortcut([.command, .shift], .doubleTapModifier)
        #expect(ShortcutBindings(configuration: state).handsFree == state.handsFreeDictation)
        #expect(ShortcutBindings(configuration: state).isDedicatedHandsFreeShortcutConfigured)

        state.handsFreeDictation = shortcut([.function, .control], .holdCombo)
        #expect(ShortcutBindings(configuration: state).isDedicatedHandsFreeShortcutConfigured)
    }
}

struct GlobalShortcutEngineShiftOptionTests {
    @Test func aQuickChordFiresOnFullRelease() {
        var driver = EngineDriver()
        _ = driver.flags(.shift, at: 0)
        _ = driver.flags([.shift, .option], at: 0.05)
        _ = driver.flags(.option, at: 0.2)
        #expect(driver.flags([], at: 0.45) == [.shiftOptionTap])
    }

    @Test func theTimeRunsFromTheChordAndIsInclusive() {
        var driver = EngineDriver()
        _ = driver.flags([.shift, .option], at: 0)
        #expect(driver.flags([], at: 0.4) == [.shiftOptionTap])

        _ = driver.flags([.shift, .option], at: 1)
        #expect(driver.flags([], at: 1.41) == [])
    }

    @Test func anotherModifierCancelsIt() {
        var driver = EngineDriver()
        _ = driver.flags([.shift, .option], at: 0)
        _ = driver.flags([.shift, .option, .command], at: 0.1)
        #expect(driver.flags([], at: 0.2) == [])
    }

    @Test func aMouseDownCancelsIt() {
        var driver = EngineDriver()
        _ = driver.flags([.shift, .option], at: 0)
        _ = driver.engine.handle(ShortcutInputEvent(kind: .leftMouseDown, location: ShortcutPoint(x: 1, y: 2)), now: 0.1)
        #expect(driver.flags([], at: 0.2) == [])
    }
}

struct GlobalShortcutEngineMouseTests {
    private let point = ShortcutPoint(x: 10, y: 20)

    @Test func leftPublishesMouseDownThenLeft() {
        var driver = EngineDriver()
        let event = ShortcutInputEvent(kind: .leftMouseDown, location: point)
        #expect(driver.engine.handle(event, now: 0) == [.mouseDown(point), .leftMouseDown(point)])
    }

    @Test func leftWithExactlyOptionAlsoPublishesOptionClick() {
        var driver = EngineDriver()
        let option = ShortcutInputEvent(kind: .leftMouseDown, flags: [.option, .capsLock], location: point)
        #expect(driver.engine.handle(option, now: 0) == [.mouseDown(point), .leftMouseDown(point), .optionClick(point)])

        let more = ShortcutInputEvent(kind: .leftMouseDown, flags: [.option, .shift], location: point)
        #expect(driver.engine.handle(more, now: 0) == [.mouseDown(point), .leftMouseDown(point)])
    }

    @Test(arguments: [ShortcutEventKind.rightMouseDown, .otherMouseDown])
    func otherButtonsPublishOnlyMouseDown(kind: ShortcutEventKind) {
        var driver = EngineDriver()
        let event = ShortcutInputEvent(kind: kind, flags: .option, location: point)
        #expect(driver.engine.handle(event, now: 0) == [.mouseDown(point)])
    }

    @Test func aMouseEventWithoutALocationDoesNothing() {
        var driver = EngineDriver()
        _ = driver.tap(.control, at: 0)
        #expect(driver.engine.handle(ShortcutInputEvent(kind: .leftMouseDown), now: 0.2) == [])
        #expect(driver.tap(.control, at: 0.3) == [.textTriggerPressed])
    }

    @Test func aMouseDownResetsControlTapsAndDetectors() {
        var driver = EngineDriver()
        _ = driver.tap(.control, at: 0)
        _ = driver.engine.handle(ShortcutInputEvent(kind: .rightMouseDown, location: point), now: 0.2)
        #expect(driver.tap(.control, at: 0.3) == [])
    }

    @Test func quartzLocationsConvertWithTheFirstScreenHeight() {
        #expect(ShortcutPoint.appKit(fromQuartzX: 10, y: 20, firstScreenHeight: 900) == ShortcutPoint(x: 10, y: 880))
    }
}

struct GlobalShortcutEngineRecorderTests {
    @Test func whileRecordingEventsGoToTheRecorderAndShortcutsAreSuspended() {
        var engine = GlobalShortcutEngine(bindings: ShortcutBindings(configuration: .defaults))
        var recorder = HotkeyRecorderMachine()
        recorder.start(.voiceHold, now: 0)

        let held = engine.handle(.flagsChanged([.control, .option]), now: 1, recorder: &recorder)
        #expect(held == [])
        #expect(recorder.capturedVoiceHoldShortcut == shortcut([.control, .option]))
        #expect(!engine.isShortcutCurrentlyPressed)
        #expect(engine.handle(.keyDown(0), now: 1.1, recorder: &recorder) == [])
        #expect(recorder.holdCaptureHint != nil)
        #expect(engine.handle(.keyUp(0), now: 1.2, recorder: &recorder) == [])
        #expect(engine.handle(ShortcutInputEvent(kind: .leftMouseDown, location: ShortcutPoint(x: 1, y: 1)), now: 1.3, recorder: &recorder) == [])
    }

    @Test func recordingClearsPressedStateWithoutPublishingARelease() {
        var engine = GlobalShortcutEngine(bindings: ShortcutBindings(configuration: .defaults))
        #expect(engine.handle(.flagsChanged([.control, .option]), now: 0) == [.voice(.pressed)])

        var recorder = HotkeyRecorderMachine()
        recorder.start(.textTrigger, now: 1)
        #expect(engine.handle(.flagsChanged([]), now: 1.1, recorder: &recorder) == [])
        #expect(!engine.isShortcutCurrentlyPressed)
    }

    @Test func recordingForgetsTapsInProgress() {
        var engine = GlobalShortcutEngine(bindings: ShortcutBindings(configuration: .defaults))
        _ = engine.handle(.flagsChanged(.control), now: 0)
        _ = engine.handle(.flagsChanged([]), now: 0.1)

        var recorder = HotkeyRecorderMachine()
        recorder.start(.textTrigger, now: 0.15)
        _ = engine.handle(.flagsChanged(.command), now: 0.16, recorder: &recorder)
        recorder.cancel()

        _ = engine.handle(.flagsChanged(.control), now: 0.2, recorder: &recorder)
        #expect(engine.handle(.flagsChanged([]), now: 0.3, recorder: &recorder) == [])
    }

    @Test func recorderFlagsHaveCapsLockRemoved() {
        var engine = GlobalShortcutEngine(bindings: ShortcutBindings(configuration: .defaults))
        var recorder = HotkeyRecorderMachine()
        recorder.start(.dictationHold, now: 0)
        _ = engine.handle(.flagsChanged([.capsLock]), now: 1, recorder: &recorder)
        #expect(recorder.capturedVoiceHoldShortcut == nil)
    }

    @Test func anIdleRecorderDoesNotSuspend() {
        var engine = GlobalShortcutEngine(bindings: ShortcutBindings(configuration: .defaults))
        var recorder = HotkeyRecorderMachine()
        #expect(engine.handle(.flagsChanged([.control, .option]), now: 0, recorder: &recorder) == [.voice(.pressed)])
    }
}

struct GlobalShortcutEngineLifecycleTests {
    @Test func keyboardActivityIsStampedByFlagsAndKeyDownOnly() {
        var driver = EngineDriver()
        #expect(driver.engine.lastObservedKeyboardActivityTime == nil)
        _ = driver.flags(.control, at: 1)
        #expect(driver.engine.lastObservedKeyboardActivityTime == 1)
        _ = driver.engine.handle(.keyDown(0), now: 2)
        #expect(driver.engine.lastObservedKeyboardActivityTime == 2)
        _ = driver.engine.handle(.keyUp(0), now: 3)
        #expect(driver.engine.lastObservedKeyboardActivityTime == 2)
        _ = driver.engine.handle(ShortcutInputEvent(kind: .leftMouseDown, location: ShortcutPoint(x: 0, y: 0)), now: 4)
        #expect(driver.engine.lastObservedKeyboardActivityTime == 2)
    }

    @Test func recordingStillStampsKeyboardActivity() {
        var engine = GlobalShortcutEngine(bindings: ShortcutBindings(configuration: .defaults))
        var recorder = HotkeyRecorderMachine()
        recorder.start(.voiceHold, now: 0)
        _ = engine.handle(.flagsChanged(.control), now: 5, recorder: &recorder)
        #expect(engine.lastObservedKeyboardActivityTime == 5)
    }

    @Test func resetClearsPressedFlagsTapsAndPreviousFlags() {
        var driver = EngineDriver()
        _ = driver.flags([.control, .option], at: 0)
        driver.engine.reset()
        #expect(!driver.engine.isShortcutCurrentlyPressed)

        var afterStop = EngineDriver()
        _ = afterStop.tap(.control, at: 0)
        afterStop.engine.reset()
        #expect(afterStop.tap(.control, at: 0.2) == [])
    }

    @Test func aNewPressIsSeenAfterAStopThatHappenedWhileHolding() {
        var driver = EngineDriver()
        _ = driver.flags([.control, .option], at: 0)
        driver.engine.reset()
        // Exact chord and no longer pressed: the first flags event after restart fires again.
        #expect(driver.flags([.control, .option], at: 1) == [.voice(.pressed)])
    }

    /// While the app is frontmost the tap and the local monitor deliver the same flagsChanged.
    @Test func deliveringEveryFlagsEventTwiceGivesTheSameOutputs() {
        var once = EngineDriver()
        var twice = EngineDriver()
        let timeline: [(ModifierMask, TimeInterval)] = [
            (.control, 0), ([], 0.1), (.control, 0.3), ([], 0.4), (.control, 0.6), ([], 0.7),
            ([.control, .option], 1), (.control, 1.2), ([], 1.3),
            ([.function, .control], 2), ([], 2.1),
            ([.shift, .option], 3), ([], 3.1),
        ]
        for (flags, time) in timeline {
            let single = once.flags(flags, at: time)
            let first = twice.flags(flags, at: time)
            let second = twice.flags(flags, at: time + 0.001)
            #expect(first == single)
            #expect(second == [])
        }
    }

    @Test func tapEventMaskIsExact() {
        #expect(ShortcutTapMasks.listenOnlyKinds.map(\.rawValue) == [12, 1, 3, 25])
        #expect(ShortcutTapMasks.listenOnlyMask == (1 << 12 | 1 << 1 | 1 << 3 | 1 << 25))
        #expect(ShortcutTapMasks.interruptTapMask == 1 << 10)
    }
}
