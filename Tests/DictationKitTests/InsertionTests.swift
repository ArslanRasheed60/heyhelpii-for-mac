import CoreGraphics
import Foundation
import Testing
@testable import DictationKit

@Suite struct TextRuleTests {
    @Test func collapseReplacesNewlinesThenDoubleSpaces() {
        #expect(DictationTextRules.collapseNewlines("one\ntwo") == "one two")
        #expect(DictationTextRules.collapseNewlines("one \ntwo") == "one two")
        #expect(DictationTextRules.collapseNewlines("one\n\ntwo") == "one two")
    }

    @Test func latinTextGetsATrailingSpace() {
        #expect(DictationTextRules.wantsTrailingSpace(after: "hello"))
        #expect(DictationTextRules.wantsTrailingSpace(after: "hello."))
        #expect(DictationTextRules.wantsTrailingSpace(after: "Привет"))
    }

    @Test func eachListedRangeRefusesTheSpaceAtBothEnds() {
        let bounds: [(UInt32, UInt32)] = [
            (0xE00, 0xE7F), (0xE80, 0xEFF), (0x1000, 0x109F), (0x1780, 0x17FF), (0x3040, 0x30FF),
            (0x3400, 0x4DBF), (0x4E00, 0x9FFF), (0xF900, 0xFAFF),
        ]
        for (low, high) in bounds {
            for value in [low, high] {
                let scalar = Unicode.Scalar(value)!
                #expect(!DictationTextRules.wantsTrailingSpace(after: "a" + String(scalar)), "U+\(String(value, radix: 16))")
            }
        }
    }

    @Test func theRangeTableIsTheContractsTen() {
        let table = DictationTextRules.noTrailingSpaceRanges
        #expect(table.count == 10)
        #expect(table.contains(0x3000...0x303F))
        #expect(table.contains(0xFF00...0xFFEF))
    }

    @Test func scalarsJustOutsideARangeGetTheSpace() {
        for value in [UInt32(0xDFF), 0xF00, 0xFFF, 0x10A0, 0x4DC0, 0xA000] {
            let scalar = Unicode.Scalar(value)!
            #expect(DictationTextRules.wantsTrailingSpace(after: "a" + String(scalar)), "U+\(String(value, radix: 16))")
        }
    }

    @Test func punctuationAndSpacesAreSkippedBeforeTheScalarIsRead() {
        #expect(!DictationTextRules.wantsTrailingSpace(after: "你好。"))
        #expect(!DictationTextRules.wantsTrailingSpace(after: "你好！ "))
        #expect(DictationTextRules.wantsTrailingSpace(after: "。。。"), "Nothing but punctuation")
        #expect(DictationTextRules.wantsTrailingSpace(after: ""))
    }

    @Test func terminalsMatchByBundleOrByDescriptionOrTitle() {
        let plain = FakeElement()
        #expect(DictationTextRules.isTerminalTarget(bundleIdentifier: "com.apple.Terminal", element: plain))
        #expect(!DictationTextRules.isTerminalTarget(bundleIdentifier: "com.example", element: plain))
        let described = FakeElement()
        described.strings[DictationAXAttribute.description] = "Integrated TERMINAL 1"
        #expect(DictationTextRules.isTerminalTarget(bundleIdentifier: "com.microsoft.VSCode", element: described))
        let titled = FakeElement()
        titled.strings[DictationAXAttribute.title] = "terminal"
        #expect(DictationTextRules.isTerminalTarget(bundleIdentifier: nil, element: titled))
    }
}

@Suite @MainActor struct InserterTests {
    @MainActor private final class World {
        let clock = ManualClock()
        let accessibility = FakeAccessibility()
        let workspace = FakeWorkspace()
        let pasteboard = FakePasteboard()
        let keyEvents = FakeKeyEvents()
        let primitive: DictationPastePrimitive
        let inserter: DictationInserter
        let field = FakeElement(pid: 200, role: DictationAXRole.textArea)
        var logs: [String] { logBox.lines }
        private final class LogBox { var lines: [String] = [] }
        private let logBox = LogBox()

        init() {
            workspace.add(200, bundle: "com.example.notes", name: "Notes", frontmost: true)
            primitive = DictationPastePrimitive(pasteboard: pasteboard, keyEvents: keyEvents, fieldReader: InlineDictationFieldReader(), clock: clock, sourceIdentifier: "test.source")
            let box = logBox
            inserter = DictationInserter(accessibility: accessibility, workspace: workspace, keyEvents: keyEvents, primitive: primitive, clock: clock, log: { box.lines.append($0) })
            field.bools[DictationAXAttribute.focused] = true
            field.rect = CGRect(x: 10, y: 20, width: 300, height: 100)
        }

        func context(role: String? = DictationAXRole.textArea, secure: Bool = false) -> DictationFocusContext {
            DictationFocusContext(element: field, processIdentifier: 200, appName: "Notes", role: role, elementFrame: field.rect, isSecure: secure)
        }
    }

    @Test func refusesWithoutAccessibility() {
        let world = World()
        world.accessibility.isProcessTrusted = false
        #expect(world.inserter.insert("hi", into: world.context()) == .refusedAccessibilityPermission)
        #expect(world.workspace.activated.isEmpty)
    }

    @Test func refusesASecureCapture() {
        let world = World()
        #expect(world.inserter.insert("hi", into: world.context(secure: true)) == .refusedUnsafeTarget)
        #expect(world.pasteboard.writes.isEmpty)
    }

    @Test func refusesAnEmptyTranscript() {
        let world = World()
        #expect(world.inserter.insert(" \n ", into: world.context()) == .failed(.emptyTranscript))
        #expect(DictationInsertionFailure.emptyTranscript.rawValue == "empty_transcript")
    }

    @Test func failureReasonsAreTheFixedStrings() {
        #expect(DictationInsertionFailure.focusLost.rawValue == "focus_lost")
        #expect(DictationInsertionFailure.eventSourceUnavailable.rawValue == "event_source_unavailable")
        #expect(DictationInsertionFailure.pasteboardWriteFailed.rawValue == "pasteboard_write_failed")
    }

    @Test func insertingActivatesFocusesSettlesAndPastes() {
        let world = World()
        #expect(world.inserter.insert("hello", into: world.context()) == .inserted(targetAppName: "Notes"))
        #expect(world.workspace.activated == [200])
        #expect(world.field.boolWrites.first?.attribute == "AXFocused")
        #expect(world.field.boolWrites.first?.value == true)
        #expect(world.clock.blockingSleeps == [0.05])
        #expect(world.field.timeouts.first == 1.0)
        #expect(world.pasteboard.writes.first == FakePasteboard.Write(text: "hello ", source: "test.source", withMarkers: true))
        #expect(world.keyEvents.events == [
            .key(code: 9, flags: 0x100000, isDown: true, pid: 200),
            .key(code: 9, flags: 0x100000, isDown: false, pid: 200),
        ])
    }

    @Test func thePasteIsRestoredAfter0Point6SecondsWhenNothingLands() {
        let world = World()
        world.field.value = "unchanged"
        _ = world.inserter.insert("hello", into: world.context())
        world.clock.advance(by: 0.59)
        #expect(world.pasteboard.restores.isEmpty)
        world.clock.advance(by: 1.9)
        #expect(world.pasteboard.restores.count == 1)
    }

    @Test func aMissingTrailingSpaceFlagLeavesTheTextAlone() {
        let world = World()
        _ = world.inserter.insert("hello", into: world.context(), appendsTrailingSpace: false)
        #expect(world.pasteboard.writes.first?.text == "hello")
    }

    @Test func chineseGetsNoTrailingSpace() {
        let world = World()
        _ = world.inserter.insert("你好", into: world.context())
        #expect(world.pasteboard.writes.first?.text == "你好")
    }

    @Test func singleLineTargetsCollapseNewlines() {
        let world = World()
        _ = world.inserter.insert("one\ntwo", into: world.context(role: DictationAXRole.textField))
        #expect(world.pasteboard.writes.first?.text == "one two ")
    }

    @Test func multiLineTextInATerminalCollapses() {
        let world = World()
        world.workspace.add(200, bundle: "com.googlecode.iterm2", name: "iTerm", frontmost: true)
        _ = world.inserter.insert("one\ntwo", into: world.context())
        #expect(world.pasteboard.writes.first?.text == "one two ")
    }

    @Test func aTextAreaElsewhereKeepsNewlines() {
        let world = World()
        _ = world.inserter.insert("one\ntwo", into: world.context())
        #expect(world.pasteboard.writes.first?.text == "one\ntwo ")
    }

    @Test func focusIsAcceptedThroughTheAppsFocusedElement() {
        let world = World()
        world.field.bools[DictationAXAttribute.focused] = false
        let app = FakeElement(pid: 200)
        app.elements[DictationAXAttribute.focusedUIElement] = world.field
        world.accessibility.applications[200] = app
        #expect(world.inserter.insert("hi", into: world.context()) == .inserted(targetAppName: "Notes"))
        #expect(app.timeouts == [0.25])
    }

    @Test func focusIsAcceptedThroughTheSystemWideFocusedElement() {
        let world = World()
        world.field.bools[DictationAXAttribute.focused] = false
        world.accessibility.focus(world.field)
        #expect(world.inserter.insert("hi", into: world.context()) == .inserted(targetAppName: "Notes"))
    }

    private func replacement(_ world: World, frame: CGRect, role: String = DictationAXRole.textArea) -> FakeElement {
        world.field.bools[DictationAXAttribute.focused] = false
        let replaced = FakeElement(pid: 200, role: role)
        replaced.rect = frame
        let app = FakeElement(pid: 200)
        app.elements[DictationAXAttribute.focusedUIElement] = replaced
        world.accessibility.applications[200] = app
        return replaced
    }

    @Test func aReplacedElementWithTheSameRoleAndFrameWithin8PointsIsAccepted() {
        let world = World()
        _ = replacement(world, frame: CGRect(x: 18, y: 12, width: 308, height: 92))
        #expect(world.inserter.insert("hi", into: world.context()) == .inserted(targetAppName: "Notes"))
        #expect(world.logs.contains("lost track of the captured element; accepting the focused field with the same role and frame"))
    }

    @Test(arguments: [
        CGRect(x: 18.5, y: 20, width: 300, height: 100),
        CGRect(x: 10, y: 28.5, width: 300, height: 100),
        CGRect(x: 10, y: 20, width: 308.5, height: 100),
        CGRect(x: 10, y: 20, width: 300, height: 108.5),
    ])
    func anyEdgePast8PointsIsRefused(frame: CGRect) {
        let world = World()
        _ = replacement(world, frame: frame)
        #expect(world.inserter.insert("hi", into: world.context()) == .failed(.focusLost))
        #expect(world.logs.contains("insert refused: the captured field lost focus"))
        #expect(world.pasteboard.writes.isEmpty)
    }

    @Test func aDifferentRoleIsRefused() {
        let world = World()
        _ = replacement(world, frame: world.field.rect!, role: DictationAXRole.textField)
        #expect(world.inserter.insert("hi", into: world.context()) == .failed(.focusLost))
    }

    @Test func aSecureReplacementIsRefused() {
        let world = World()
        let replaced = replacement(world, frame: world.field.rect!)
        replaced.strings[DictationAXAttribute.subrole] = "AXSecureTextField"
        #expect(world.inserter.insert("hi", into: world.context()) == .failed(.focusLost))
    }

    @Test func noEventSourceFails() {
        let world = World()
        world.keyEvents.canMakeSource = false
        #expect(world.inserter.insert("hi", into: world.context()) == .failed(.eventSourceUnavailable))
    }

    @Test func aPasteboardWriteFailureFails() {
        let world = World()
        world.pasteboard.shouldFailWrite = true
        #expect(world.inserter.insert("hi", into: world.context()) == .failed(.pasteboardWriteFailed))
        #expect(world.keyEvents.events.isEmpty)
    }

    private func blindApp() -> DictationKeyDownApp {
        DictationKeyDownApp(processIdentifier: 200, name: "Notes", allowsBlindPaste: true)
    }

    @Test func blindPastePastesWithNoRestoreOrVerification() {
        let world = World()
        #expect(world.inserter.blindPaste("  hello  ", into: blindApp()))
        #expect(world.workspace.activated == [200])
        #expect(world.clock.blockingSleeps == [0.05])
        #expect(world.pasteboard.writes.first?.text == "hello ")
        #expect(world.keyEvents.events.count == 2)
        world.clock.advance(by: 10)
        #expect(world.pasteboard.restores.isEmpty)
    }

    @Test func blindPasteRefusesWithoutAccessibility() {
        let world = World()
        world.accessibility.isProcessTrusted = false
        #expect(!world.inserter.blindPaste("hi", into: blindApp()))
    }

    @Test func blindPasteRefusesSecureInputBeforeActivating() {
        let world = World()
        world.keyEvents.secureInputAnswers = [true]
        #expect(!world.inserter.blindPaste("hi", into: blindApp()))
        #expect(world.workspace.activated.isEmpty)
    }

    @Test func blindPasteChecksSecureInputAgainAfterActivating() {
        let world = World()
        world.keyEvents.secureInputAnswers = [false, true]
        #expect(!world.inserter.blindPaste("hi", into: blindApp()))
        #expect(world.workspace.activated == [200])
        #expect(world.pasteboard.writes.isEmpty)
    }

    @Test func blindPasteRefusesEmptyTextAndAGoneApp() {
        let world = World()
        #expect(!world.inserter.blindPaste("   ", into: blindApp()))
        #expect(!world.inserter.blindPaste("hi", into: DictationKeyDownApp(processIdentifier: 999, name: "Gone", allowsBlindPaste: true)))
        world.workspace.apps[200]?.isTerminated = true
        #expect(!world.inserter.blindPaste("hi", into: blindApp()))
    }
}

@Suite @MainActor struct PastePrimitiveTests {
    @MainActor private final class World {
        let clock = ManualClock()
        let pasteboard = FakePasteboard()
        let keyEvents = FakeKeyEvents()
        let primitive: DictationPastePrimitive
        let field = FakeElement(pid: 200)
        var landing: [(DictationPasteLanding, Int)] = []

        init() {
            primitive = DictationPastePrimitive(pasteboard: pasteboard, keyEvents: keyEvents, fieldReader: InlineDictationFieldReader(), clock: clock, sourceIdentifier: "test.source")
            field.value = "before "
        }

        @discardableResult
        func paste(_ text: String = "hello", delay: TimeInterval? = 0.6, element: FakeElement? = nil) -> Bool {
            primitive.paste(text, toPid: 200, restoreDelay: delay, landingElement: element) { [unowned self] in
                landing.append(($0, $1))
            }
        }
    }

    private let original = DictationPasteboardSnapshot(items: [["public.utf8-plain-text": Data("user clipboard".utf8)]])

    @Test func constantsMatchTheContract() {
        #expect(DictationPastePrimitive.landingPollDelays == [0.15, 0.15, 0.3, 0.6, 1.2])
        #expect(DictationPastePrimitive.landingNeedleLength == 24)
        #expect(DictationPastePrimitive.valueLengthLimit == 200_000)
        #expect(DictationPastePrimitive.fallbackVKey == 9)
        #expect(DictationPastePrimitive.commandFlag == 0x100000)
    }

    @Test func thePasteUsesTheLayoutsVKeyAndCommand() {
        let world = World()
        world.keyEvents.keyCode = 47
        world.paste()
        #expect(world.keyEvents.events == [
            .key(code: 47, flags: 0x100000, isDown: true, pid: 200),
            .key(code: 47, flags: 0x100000, isDown: false, pid: 200),
        ])
    }

    @Test func theWriteIncludesMarkers() {
        let world = World()
        world.paste()
        #expect(world.pasteboard.writes == [FakePasteboard.Write(text: "hello", source: "test.source", withMarkers: true)])
    }

    @Test func aWriteFailureRestoresAndReturnsFalse() {
        let world = World()
        world.pasteboard.shouldFailWrite = true
        #expect(!world.paste())
        #expect(world.pasteboard.restores == [original])
        #expect(world.keyEvents.events.isEmpty)
    }

    @Test func noElementReportsUnverifiableFirstThenRestoresAtTheDelay() {
        let world = World()
        world.paste()
        #expect(world.landing.count == 1)
        #expect(world.landing[0].0 == .unverifiable)
        #expect(world.landing[0].1 == 0)
        world.clock.advance(by: 0.59)
        #expect(world.pasteboard.restores.isEmpty)
        world.clock.advance(by: 0.02)
        #expect(world.pasteboard.restores == [original])
    }

    @Test func aPasteboardChangedMeanwhileIsNotOverwritten() {
        let world = World()
        world.paste()
        world.pasteboard.userCopied("new thing")
        world.clock.advance(by: 1)
        #expect(world.pasteboard.restores.isEmpty)
    }

    @Test func landingPollsRunAtTheContractsTimes() {
        let world = World()
        var reads: [TimeInterval] = []
        let reader = RecordingReader(clock: world.clock) { reads.append($0) }
        let primitive = DictationPastePrimitive(pasteboard: world.pasteboard, keyEvents: world.keyEvents, fieldReader: reader, clock: world.clock, sourceIdentifier: "s")
        primitive.paste("hello", toPid: 200, restoreDelay: 0.6, landingElement: world.field) { _, _ in }
        world.clock.advance(by: 5)
        let expected = [0.15, 0.3, 0.6, 1.2, 2.4]
        #expect(reads.count == expected.count)
        for (read, value) in zip(reads, expected) {
            #expect(abs(read - value) < 1e-9)
        }
    }

    @Test func aLandedPasteRestoresAtOnceAndReportsElapsedTime() {
        let world = World()
        world.paste(element: world.field)
        world.field.value = "before hello "
        world.clock.advance(by: 0.15)
        #expect(world.landing.count == 1)
        #expect(world.landing[0].0 == .landed)
        #expect(world.landing[0].1 == 150)
        #expect(world.pasteboard.restores == [original], "No wait for the 0.6 s delay")
    }

    @Test func landedNeedsMoreOccurrencesThanBefore() {
        let world = World()
        world.field.value = "already says hello"
        world.paste(element: world.field)
        world.clock.advance(by: 0.3)
        #expect(world.landing.isEmpty, "The same count is not a landing")
        world.field.value = "already says hello hello"
        world.clock.advance(by: 0.3)
        #expect(world.landing.first?.0 == .landed)
    }

    @Test func noLandingReportsNotObservedAfterTheLastPoll() {
        let world = World()
        world.paste(element: world.field)
        world.clock.advance(by: 2.3)
        #expect(world.landing.isEmpty)
        world.clock.advance(by: 0.2)
        #expect(world.landing.first?.0 == .notObserved)
        #expect(world.pasteboard.restores == [original], "The polls outlasted the delay, so no more waiting")
    }

    @Test func anUnreadableFieldWaitsOutTheDelayBeforeRestoring() {
        let world = World()
        world.paste(delay: 0.6, element: world.field)
        world.field.value = nil
        world.clock.advance(by: 0.15)
        #expect(world.landing.isEmpty, "The callback follows the restore")
        #expect(world.pasteboard.restores.isEmpty)
        world.clock.advance(by: 0.44)
        #expect(world.pasteboard.restores.isEmpty)
        world.clock.advance(by: 0.02)
        #expect(world.pasteboard.restores == [original])
        #expect(world.landing.first?.0 == .unverifiable)
        #expect((599...601).contains(world.landing.first?.1 ?? 0))
    }

    @Test func aFieldOverTheLimitHasNoBaseline() {
        let world = World()
        world.field.ints[DictationAXAttribute.numberOfCharacters] = 200_001
        world.paste(element: world.field)
        #expect(world.landing.first?.0 == .unverifiable)
        #expect(world.landing.first?.1 == 0)
        #expect(!world.field.stringReads.contains("AXValue"), "The count alone rules it out")
    }

    @Test func aValueOverTheLimitHasNoBaseline() {
        let world = World()
        world.field.value = String(repeating: "x", count: 200_001)
        world.paste(element: world.field)
        #expect(world.landing.first?.0 == .unverifiable)
    }

    @Test func aValueExactlyAtTheLimitIsUsed() {
        let world = World()
        world.field.value = String(repeating: "x", count: 200_000)
        world.paste(element: world.field)
        #expect(world.landing.isEmpty)
    }

    @Test func theNeedleIsTheLast24CharactersOfTheTrimmedText() {
        let world = World()
        let tail = String(repeating: "b", count: 24)
        let text = String(repeating: "a", count: 30) + tail + "  \n"
        world.field.value = ""
        world.paste(text, element: world.field)
        world.field.value = tail
        world.clock.advance(by: 0.15)
        #expect(world.landing.first?.0 == .landed, "Only the tail needs to show up")
    }

    @Test func aSecondPasteBeforeTheRestoreKeepsTheUsersClipboard() {
        let world = World()
        world.paste("one")
        world.paste("two")
        #expect(world.pasteboard.snapshotCount == 1, "The pending snapshot is reused")
        world.clock.advance(by: 0.61)
        #expect(world.pasteboard.restores == [original], "The first restore sees a changed pasteboard and stands down")
    }

    @Test func aPasteAfterTheUserCopiedTakesANewSnapshot() {
        let world = World()
        world.paste("one")
        world.pasteboard.userCopied("mine")
        let mine = world.pasteboard.contents
        world.paste("two")
        #expect(world.pasteboard.snapshotCount == 2)
        world.clock.advance(by: 0.61)
        #expect(world.pasteboard.restores == [mine])
    }

    @Test func aNilDelayMeansNoRestoreAndNoCallback() {
        let world = World()
        #expect(world.paste(delay: nil, element: world.field))
        #expect(world.landing.isEmpty)
        world.clock.advance(by: 10)
        #expect(world.pasteboard.restores.isEmpty)
        #expect(!world.field.stringReads.contains("AXValue"), "No baseline is taken")
    }

    @Test func restorePendingNowRestoresOnce() {
        let world = World()
        world.paste()
        world.primitive.restorePendingNow()
        #expect(world.pasteboard.restores == [original])
        world.primitive.restorePendingNow()
        #expect(world.pasteboard.restores.count == 1)
    }

    @Test func copyWithoutMarkersWritesOnlyTheSource() {
        let world = World()
        #expect(world.primitive.copyWithoutMarkers("draft"))
        #expect(world.pasteboard.writes == [FakePasteboard.Write(text: "draft", source: "test.source", withMarkers: false)])
    }

    @Test func occurrencesDoNotOverlap() {
        #expect(DictationPastePrimitive.occurrences(of: "aa", in: "aaaa") == 2)
        #expect(DictationPastePrimitive.occurrences(of: "aa", in: "aaa") == 1)
        #expect(DictationPastePrimitive.occurrences(of: "x", in: "abc") == 0)
        #expect(DictationPastePrimitive.occurrences(of: "", in: "abc") == 0)
    }

    @MainActor private final class RecordingReader: DictationFieldReading {
        let clock: ManualClock
        let onRead: (TimeInterval) -> Void

        init(clock: ManualClock, onRead: @escaping (TimeInterval) -> Void) {
            self.clock = clock
            self.onRead = onRead
        }

        func readValue(of element: any DictationAXElement, limit: Int?, completion: @escaping @MainActor (String?) -> Void) {
            onRead(clock.elapsed)
            completion(DictationFieldValue.read(element, limit: limit))
        }
    }
}
