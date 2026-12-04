import CoreGraphics
import Foundation
import Testing
@testable import DictationKit

@Suite struct TypedDeliveryRuleTests {
    @Test func emDashesBecomeCommas() {
        #expect(DictationTypedDelivery.normalize("one — two") == "one, two")
        #expect(DictationTypedDelivery.normalize("one—two") == "one, two")
        #expect(DictationTypedDelivery.normalize("one \t—\t two") == "one, two")
    }

    @Test func aLineStartingWithADashLosesIt() {
        #expect(DictationTypedDelivery.normalize("— start") == "start")
        #expect(DictationTypedDelivery.normalize("first\n— second") == "first\nsecond")
    }

    @Test func textWithNoDashIsUntouched() {
        #expect(DictationTypedDelivery.normalize(", keeps its comma\n, here") == ", keeps its comma\n, here")
    }

    @Test func addressBarsAreRecognized() {
        func element(identifier: String? = nil, description: String? = nil) -> FakeElement {
            let element = FakeElement()
            element.strings[DictationAXAttribute.identifier] = identifier
            element.strings[DictationAXAttribute.description] = description
            return element
        }
        #expect(DictationTypedDelivery.isAddressBar(element(identifier: "AddressField")))
        #expect(DictationTypedDelivery.isAddressBar(element(identifier: "WEB_BROWSER_URLANDSEARCH")))
        #expect(DictationTypedDelivery.isAddressBar(element(identifier: "location_bar_1")))
        #expect(DictationTypedDelivery.isAddressBar(element(description: "Address and search bar")))
        #expect(DictationTypedDelivery.isAddressBar(element(description: "URL field")))
        #expect(!DictationTypedDelivery.isAddressBar(element(identifier: "body", description: "Message")))
    }

    @Test func screenshotPixelsMapToTopLeftScreenPoints() {
        // A 2x capture of a display at (100, 50) in AppKit space, first screen 1000 tall.
        let capture = DictationScreenCapture(imageWidth: 2000, imageHeight: 1000, displayWidth: 1000, displayHeight: 500, frame: CGRect(x: 100, y: 50, width: 1000, height: 500))
        let point = capture.screenPoint(forImagePoint: CGPoint(x: 400, y: 200), firstScreenMaxY: 1000)
        // x: 400 * 0.5 + 100 = 300. AppKit y: (500 - 200 * 0.5) + 50 = 450. Flipped: 1000 - 450 = 550.
        #expect(point == CGPoint(x: 300, y: 550))
    }

    @Test func pointsOutsideTheImageAreRejectedAndEdgesAreNot() {
        let capture = DictationScreenCapture(imageWidth: 100, imageHeight: 100, displayWidth: 100, displayHeight: 100, frame: .init(x: 0, y: 0, width: 100, height: 100))
        #expect(capture.screenPoint(forImagePoint: CGPoint(x: -1, y: 0), firstScreenMaxY: 100) == nil)
        #expect(capture.screenPoint(forImagePoint: CGPoint(x: 0, y: -1), firstScreenMaxY: 100) == nil)
        #expect(capture.screenPoint(forImagePoint: CGPoint(x: 101, y: 0), firstScreenMaxY: 100) == nil)
        #expect(capture.screenPoint(forImagePoint: CGPoint(x: 0, y: 101), firstScreenMaxY: 100) == nil)
        #expect(capture.screenPoint(forImagePoint: CGPoint(x: 100, y: 100), firstScreenMaxY: 100) != nil)
    }

    @Test func theCaptureComesFromTheOneBasedScreenIndexElseTheFirst() {
        let one = DictationScreenCapture(imageWidth: 1, imageHeight: 1, displayWidth: 1, displayHeight: 1, frame: .zero)
        let two = DictationScreenCapture(imageWidth: 2, imageHeight: 2, displayWidth: 2, displayHeight: 2, frame: .zero)
        #expect(DictationScreenCapture.select(from: [one, two], screenIndex: 2) == two)
        #expect(DictationScreenCapture.select(from: [one, two], screenIndex: 1) == one)
        #expect(DictationScreenCapture.select(from: [one, two], screenIndex: 9) == one)
        #expect(DictationScreenCapture.select(from: [one, two], screenIndex: nil) == one)
        #expect(DictationScreenCapture.select(from: [], screenIndex: 1) == nil)
    }
}

@Suite @MainActor struct TypedDeliveryTests {
    @MainActor private final class World {
        let clock = ManualClock()
        let accessibility = FakeAccessibility()
        let workspace = FakeWorkspace()
        let pasteboard = FakePasteboard()
        let keyEvents = FakeKeyEvents()
        let primitive: DictationPastePrimitive
        let delivery: DictationTypedDelivery
        let capture = DictationScreenCapture(imageWidth: 1000, imageHeight: 1000, displayWidth: 1000, displayHeight: 1000, frame: CGRect(x: 0, y: 0, width: 1000, height: 1000))
        let point = CGPoint(x: 500, y: 500)
        let field: FakeElement
        let elementAtPoint: FakeElement

        init() {
            workspace.add(200, bundle: "com.example.notes", name: "Notes", frontmost: true)
            workspace.add(300, bundle: "com.example.other", name: "Other")
            primitive = DictationPastePrimitive(pasteboard: pasteboard, keyEvents: keyEvents, fieldReader: InlineDictationFieldReader(), clock: clock, sourceIdentifier: "test.source")
            delivery = DictationTypedDelivery(accessibility: accessibility, workspace: workspace, keyEvents: keyEvents, primitive: primitive, clock: clock, log: { _ in })
            field = FakeElement(pid: 200, role: DictationAXRole.textArea)
            field.rect = CGRect(x: 0, y: 0, width: 100, height: 100)
            elementAtPoint = FakeElement(pid: 300, role: DictationAXRole.textField)
        }

        func deliver(_ text: String = "hi") -> DictationTypedDeliveryOutcome {
            delivery.deliver(text, imagePoint: point, capture: capture)
        }
    }

    @Test func aCarriageReturnIsRefusedBeforeAnythingElse() {
        let world = World()
        world.accessibility.isProcessTrusted = false
        #expect(world.deliver("send\rnow") == .refusedSendKeyDetected)
        #expect(world.pasteboard.writes.isEmpty)
    }

    @Test func noAccessibilityCopiesTheDraft() {
        let world = World()
        world.accessibility.isProcessTrusted = false
        #expect(world.deliver("one — two") == .copiedToClipboard)
        #expect(world.pasteboard.writes == [FakePasteboard.Write(text: "one, two", source: "test.source", withMarkers: false)])
    }

    @Test func aFailedCopyReportsTheContractsString() {
        let world = World()
        world.accessibility.isProcessTrusted = false
        world.pasteboard.shouldFailWrite = true
        #expect(world.deliver() == .failed(reason: "Typing failed and so did copying to the clipboard."))
    }

    @Test func theFocusedFieldMustBeAnotherProcessAndEditable() {
        let world = World()
        world.accessibility.focus(FakeElement(pid: 1, role: DictationAXRole.textArea))
        #expect(world.delivery.focusedField() == nil, "This process")
        world.accessibility.focus(FakeElement(pid: 200, role: "AXGroup"))
        #expect(world.delivery.focusedField() == nil, "Not editable")
        world.accessibility.focus(world.field)
        #expect(world.delivery.focusedField() === world.field)
        let settable = FakeElement(pid: 200, role: "AXGroup")
        settable.settable = ["AXValue"]
        settable.names = ["AXFocused"]
        world.accessibility.focus(settable)
        #expect(world.delivery.focusedField() === settable)
    }

    @Test func aFocusedFieldWithThePointInsideIsTypedInto() {
        let world = World()
        world.accessibility.focus(world.field)
        world.field.rect = CGRect(x: 400, y: 400, width: 200, height: 200)
        world.accessibility.hitTest[world.point] = world.elementAtPoint
        #expect(world.deliver("hi") == .typed(targetAppName: "Notes"))
        #expect(world.keyEvents.typedText == "hi")
        #expect(!world.keyEvents.events.contains { if case .click = $0 { true } else { false } })
    }

    @Test func aPointWithin6PointsOfTheFieldCountsAsInside() {
        let inside = World()
        inside.accessibility.focus(inside.field)
        inside.field.rect = CGRect(x: 505, y: 400, width: 100, height: 200)
        inside.accessibility.hitTest[inside.point] = inside.elementAtPoint
        _ = inside.deliver("hi")
        #expect(!inside.keyEvents.events.contains { if case .click = $0 { true } else { false } })

        let outside = World()
        outside.accessibility.focus(outside.field)
        outside.field.rect = CGRect(x: 507, y: 400, width: 100, height: 200)
        outside.accessibility.hitTest[outside.point] = outside.elementAtPoint
        _ = outside.deliver("hi")
        #expect(outside.keyEvents.events.contains(.click(outside.point, pid: 300)))
    }

    @Test func aUsableInputOutsideTheFocusedFieldIsClickedAndTyped() {
        let world = World()
        world.accessibility.focus(world.field)
        world.accessibility.hitTest[world.point] = world.elementAtPoint
        #expect(world.deliver("hi") == .typed(targetAppName: "Other"))
        #expect(world.keyEvents.events.first == .click(world.point, pid: 300))
        #expect(world.keyEvents.typedText == "hi")
        #expect(world.clock.blockingSleeps == [0.05, 0.05], "Settle after focus, then after the click")
    }

    @Test func noUsableInputOutsideTheFocusedFieldCopies() {
        let world = World()
        world.accessibility.focus(world.field)
        #expect(world.deliver("hi") == .copiedToClipboard)
        #expect(world.keyEvents.events.isEmpty)
    }

    @Test func noUsableInputInsideTheFocusedFieldTypesThere() {
        let world = World()
        world.accessibility.focus(world.field)
        world.field.rect = CGRect(x: 400, y: 400, width: 200, height: 200)
        #expect(world.deliver("hi") == .typed(targetAppName: "Notes"))
    }

    @Test func aFocusedFieldWithNoFrameTypesThereWhenThePointHasNoInput() {
        let world = World()
        world.accessibility.focus(world.field)
        world.field.rect = nil
        #expect(world.deliver("hi") == .typed(targetAppName: "Notes"))
    }

    @Test func noFocusedFieldTypesAtThePoint() {
        let world = World()
        world.accessibility.hitTest[world.point] = world.elementAtPoint
        #expect(world.deliver("hi") == .typed(targetAppName: "Other"))
        #expect(world.keyEvents.events.first == .click(world.point, pid: 300))
    }

    @Test func noFocusedFieldAndNoInputCopies() {
        let world = World()
        #expect(world.deliver("hi") == .copiedToClipboard)
    }

    @Test func aNilCaptureIsUnresolvableAndUsesTheFocusedField() {
        let world = World()
        world.accessibility.focus(world.field)
        #expect(world.delivery.deliver("hi", imagePoint: world.point, capture: nil) == .typed(targetAppName: "Notes"))
        #expect(world.accessibility.hitTestPoints.isEmpty)
    }

    @Test func aPointOutsideTheImageIsUnresolvable() {
        let world = World()
        #expect(world.delivery.deliver("hi", imagePoint: CGPoint(x: 5000, y: 5), capture: world.capture) == .copiedToClipboard)
        #expect(world.accessibility.hitTestPoints.isEmpty)
    }

    @Test func aSecureInputAtThePointIsRefusedOutright() {
        let world = World()
        world.accessibility.focus(world.field)
        world.elementAtPoint.strings[DictationAXAttribute.subrole] = "AXSecureTextField"
        world.accessibility.hitTest[world.point] = world.elementAtPoint
        #expect(world.deliver() == .refusedSecureField)
        #expect(world.keyEvents.events.isEmpty)
        #expect(world.pasteboard.writes.isEmpty)
    }

    @Test func anAddressBarAtThePointIsRefusedOutright() {
        let world = World()
        world.elementAtPoint.strings[DictationAXAttribute.identifier] = "urlandsearch"
        world.accessibility.hitTest[world.point] = world.elementAtPoint
        #expect(world.deliver() == .refusedAddressBar)
    }

    @Test func aFailureAtThePointFallsThroughToTheFocusedField() {
        let world = World()
        world.accessibility.focus(world.field)
        world.elementAtPoint.pid = nil
        world.accessibility.hitTest[world.point] = world.elementAtPoint
        #expect(world.deliver("hi") == .typed(targetAppName: "Notes"))
        #expect(world.keyEvents.typedText == "hi")
    }

    @Test func aRefusalFromTheFocusedFieldFallsThroughToThePointWhenNotTriedYet() {
        // Inside the field, so the point was not tried first. The focused path discards its refusal.
        let world = World()
        world.accessibility.focus(world.field)
        world.field.rect = CGRect(x: 400, y: 400, width: 200, height: 200)
        world.field.strings[DictationAXAttribute.subrole] = "AXSecureTextField"
        world.accessibility.hitTest[world.point] = world.elementAtPoint
        #expect(world.deliver("hi") == .typed(targetAppName: "Other"))
    }

    @Test func aFocusedRefusalWithNothingElseCopies() {
        let world = World()
        world.accessibility.focus(world.field)
        world.field.rect = CGRect(x: 400, y: 400, width: 200, height: 200)
        world.field.strings[DictationAXAttribute.subrole] = "AXSecureTextField"
        #expect(world.deliver("hi") == .copiedToClipboard)
    }

    @Test func aFailureAtThePointIsNotRetried() {
        let world = World()
        world.accessibility.focus(world.field)
        world.field.strings[DictationAXAttribute.subrole] = "AXSecureTextField"
        world.elementAtPoint.pid = nil
        world.accessibility.hitTest[world.point] = world.elementAtPoint
        #expect(world.deliver("hi") == .copiedToClipboard)
    }

    @Test func noEventSourceFailsTheAttemptAndFallsThrough() {
        let world = World()
        world.keyEvents.canMakeSource = false
        world.accessibility.focus(world.field)
        world.field.rect = CGRect(x: 400, y: 400, width: 200, height: 200)
        #expect(world.deliver("hi") == .copiedToClipboard)
    }

    @Test func typingActivatesFocusesAndSettles() {
        let world = World()
        world.accessibility.focus(world.field)
        world.field.rect = CGRect(x: 400, y: 400, width: 200, height: 200)
        _ = world.deliver("hi")
        #expect(world.workspace.activated == [200])
        #expect(world.field.boolWrites.first?.attribute == "AXFocused")
        #expect(world.clock.blockingSleeps == [0.05])
    }

    @Test func tabsAreKeyPressesAndOtherCharactersAreUnicode() {
        let world = World()
        world.accessibility.focus(world.field)
        world.field.rect = CGRect(x: 400, y: 400, width: 200, height: 200)
        _ = world.deliver("a\tb")
        #expect(world.keyEvents.events == [
            .character("a", pid: 200),
            .key(code: 0x30, flags: 0, isDown: true, pid: 200),
            .key(code: 0x30, flags: 0, isDown: false, pid: 200),
            .character("b", pid: 200),
        ])
    }

    @Test func multilineTextIsPastedWithAn0Point8SecondRestore() {
        let world = World()
        world.accessibility.focus(world.field)
        world.field.rect = CGRect(x: 400, y: 400, width: 200, height: 200)
        #expect(world.deliver("one\ntwo") == .typed(targetAppName: "Notes"))
        #expect(world.pasteboard.writes.first?.text == "one\ntwo")
        #expect(world.pasteboard.writes.first?.withMarkers == true)
        world.clock.advance(by: 0.79)
        #expect(world.pasteboard.restores.isEmpty)
        world.clock.advance(by: 0.02)
        #expect(world.pasteboard.restores.count == 1)
    }

    @Test func aSingleLineTargetCollapsesAndTrimsThenTypes() {
        let world = World()
        let field = FakeElement(pid: 200, role: DictationAXRole.textField)
        field.rect = CGRect(x: 400, y: 400, width: 200, height: 200)
        world.accessibility.focus(field)
        _ = world.deliver("one\ntwo\n")
        #expect(world.keyEvents.typedText == "one two")
        #expect(world.pasteboard.writes.isEmpty)
    }

    @Test func aFailedMultilineWriteFallsThroughToTheCopyAttempt() {
        let world = World()
        world.accessibility.focus(world.field)
        world.field.rect = CGRect(x: 400, y: 400, width: 200, height: 200)
        world.pasteboard.shouldFailWrite = true
        // The copy fails too, so the last failure is what comes back.
        #expect(world.deliver("one\ntwo") == .failed(reason: "Typing failed and so did copying to the clipboard."))
    }

    @Test func theFailureStringsAreTheContracts() {
        #expect(DictationTypedDelivery.cannotResolvePID == "Could not resolve target PID.")
        #expect(DictationTypedDelivery.cannotCreateEventSource == "Unable to create a CGEventSource.")
        #expect(DictationTypedDelivery.cannotWriteMultiline == "Unable to put the multiline text on the pasteboard.")
        #expect(DictationTypedDelivery.cannotTypeOrCopy == "Typing failed and so did copying to the clipboard.")
    }

    @Test func constantsMatchTheContract() {
        #expect(DictationTypedDelivery.fieldInset == -6)
        #expect(DictationTypedDelivery.activationSettle == 0.05)
        #expect(DictationTypedDelivery.pasteboardRestoreDelay == 0.8)
        #expect(DictationTypedDelivery.returnKeyCode == 0x24)
        #expect(DictationTypedDelivery.tabKeyCode == 0x30)
    }
}
