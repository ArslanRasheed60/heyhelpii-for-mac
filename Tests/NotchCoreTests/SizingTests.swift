import CoreGraphics
import Foundation
import Testing
@testable import NotchCore

private func size(
    _ presentation: NotchPresentation,
    closedW: CGFloat = 206,
    closedH: CGFloat = 33,
    top: CGFloat = 32,
    screenH: CGFloat = 982,
    inputs: NotchSizingInputs = NotchSizingInputs(),
    measuring: FakeMeasuring = FakeMeasuring()
) -> CGSize {
    NotchVisibleSize.size(
        for: presentation,
        display: NotchSizingDisplay(closedSize: CGSize(width: closedW, height: closedH), top: top, screenHeight: screenH),
        inputs: inputs,
        measuring: measuring
    )
}

private func size(
    _ event: NotchLiveEvent,
    closedW: CGFloat = 206,
    closedH: CGFloat = 33,
    top: CGFloat = 32,
    inputs: NotchSizingInputs = NotchSizingInputs(),
    measuring: FakeMeasuring = FakeMeasuring()
) -> CGSize {
    size(.liveEvent(event), closedW: closedW, closedH: closedH, top: top, inputs: inputs, measuring: measuring)
}

@Suite("Size function")
struct SizingTests {
    @Test func idleIsTheClosedSize() {
        #expect(size(.idle) == CGSize(width: 206, height: 33))
        #expect(size(.idle, closedW: 60, closedH: 8, top: 0) == CGSize(width: 60, height: 8))
    }

    @Test func onboardingPinned() {
        #expect(size(.onboardingPinned) == CGSize(width: 440, height: 202))
        #expect(size(.onboardingPinned, screenH: 250) == CGSize(width: 440, height: 170))
    }

    @Test func pinnedScreenFallbackChain() {
        // Given screen, else primary, else 1000 tall.
        let primary = notchedScreen()
        let onExternal = NotchSizingDisplay(screen: externalScreen(), primary: primary)
        #expect(onExternal.screenHeight == 1080)
        let onPrimary = NotchSizingDisplay(screen: nil, primary: primary)
        #expect(onPrimary.screenHeight == 982)
        #expect(onPrimary.closedSize == CGSize(width: 60, height: 8))
        #expect(onPrimary.top == 0)
        #expect(NotchSizingDisplay(screen: nil, primary: nil).screenHeight == 1000)
    }

    @Test func textInputWorkedExample() {
        #expect(size(.textInput) == CGSize(width: 426, height: 94))
    }

    @Test func textInputTerms() {
        #expect(size(.textInput, closedW: 60).width == 420)

        var inputs = NotchSizingInputs()
        inputs.isTextInputAgentFollowUp = true
        #expect(size(.textInput, inputs: inputs).height == pt(94 + 28))

        inputs = NotchSizingInputs()
        inputs.textInputAttachmentCount = 1
        #expect(size(.textInput, inputs: inputs).height == pt(94 + 54))

        // No notch: T is 34, not top + 6.
        #expect(size(.textInput, closedW: 60, closedH: 8, top: 0).height == pt(34 + 40 + 16))

        // L = 16·(1+1)+6 = 38 replaces max(24, 22) = 24.
        inputs = NotchSizingInputs()
        inputs.textInputExtraLineCount = 1
        #expect(size(.textInput, inputs: inputs).height == pt(38 + 38 + 16 + 16))

        // clamp(extraLines, 0, 7): 8 lines at most.
        inputs.textInputExtraLineCount = 40
        #expect(size(.textInput, inputs: inputs).height == pt(38 + (16 * 8 + 6) + 16 + 16))
        inputs.textInputExtraLineCount = -3
        #expect(size(.textInput, inputs: inputs).height == 94)
    }

    @Test func textResponseEmptyTrimmedText() {
        var inputs = NotchSizingInputs()
        inputs.responseText = "  \n "
        #expect(size(.textResponse, inputs: inputs) == CGSize(width: 532, height: 70))
    }

    @Test func textResponseLineCount() {
        var inputs = NotchSizingInputs()
        // One short line: R = max(3, 1) = 3. H = 18·3 + 56 + 0 + 32 + 0 = 142.
        inputs.responseText = "hello"
        #expect(size(.textResponse, inputs: inputs) == CGSize(width: 532, height: 142))

        // ceil(75/74) = 2, plus an empty line counted as 1, plus ceil(148/74) = 2: R = 5.
        inputs.responseText = String(repeating: "a", count: 75) + "\n\n" + String(repeating: "b", count: 148)
        #expect(size(.textResponse, inputs: inputs).height == pt(18 * 5 + 88))

        // Exactly 74 stays 1.
        inputs.responseText = Array(repeating: String(repeating: "c", count: 74), count: 4).joined(separator: "\n")
        #expect(size(.textResponse, inputs: inputs).height == pt(18 * 4 + 88))
    }

    @Test func textResponseGalleryComposerAndCap() {
        var inputs = NotchSizingInputs()
        inputs.responseText = "hello"
        inputs.responseHasGalleryImages = true
        #expect(size(.textResponse, inputs: inputs).height == 242)

        inputs.responseHasGalleryImages = false
        inputs.responseHasFinishedStreaming = true
        // C = A' + 16 + max(24, L'), L' = 22.
        #expect(size(.textResponse, inputs: inputs).height == pt(142 + 40))

        inputs.responseFollowUpAttachmentCount = 2
        inputs.responseFollowUpExtraLineCount = 1
        #expect(size(.textResponse, inputs: inputs).height == pt(142 + 54 + 16 + 38))

        inputs.responseStartedDuringOnboardingTour = true
        #expect(size(.textResponse, inputs: inputs).height == 142)

        inputs.responseStartedDuringOnboardingTour = false
        inputs.tutorialStepLocked = true
        #expect(size(.textResponse, inputs: inputs).height == 142)

        inputs = NotchSizingInputs()
        inputs.responseText = Array(repeating: "line", count: 100).joined(separator: "\n")
        #expect(size(.textResponse, inputs: inputs).height == pt(982 * 0.6))
    }

    @Test(arguments: [NotchLiveEvent.activityListening, .activityThinking, .activitySpeaking, .restingMark(isCursorDocked: true)])
    func stripsAre360Or160WiderThanClosed(event: NotchLiveEvent) {
        #expect(size(event) == CGSize(width: 366, height: 33))
        #expect(size(event, closedW: 60, closedH: 8, top: 0) == CGSize(width: 360, height: 32))
    }

    @Test func agentTask() {
        #expect(size(.agentTask) == CGSize(width: 366, height: 33))
        var inputs = NotchSizingInputs()
        inputs.anyActiveTaskUsingIntegration = true
        #expect(size(.agentTask, inputs: inputs).width == 392)
    }

    @Test func dictationWidth() {
        // tw = ceil(width("Dictating...")) = 12·6 = 72. 206 + 2(72+10) = 370.
        #expect(size(.dictation(label: "Dictating", isRecording: true)) == CGSize(width: 370, height: 33))
        // max(tw, 30): an empty label measures 18.
        #expect(size(.dictation(label: "", isRecording: true)).width == 360)
        var measuring = FakeMeasuring()
        measuring.pinnedWidths["wide..."] = 400
        #expect(size(.dictation(label: "wide", isRecording: true), measuring: measuring).width == 700)
    }

    @Test func compactLabelMeasuresLabelPlusDotsRoundedUp() {
        var measuring = FakeMeasuring()
        measuring.pinnedWidths["Dictating..."] = 71.2
        #expect(measuring.compactLabelWidth("Dictating") == 72)
    }

    @Test func customStatusWithoutAgent() {
        // tw = 8·6 = 48 ("Working…" is 8, plus 3 dots = 11·6 = 66). raw 206 + 2(66+10) = 358, min 360.
        #expect(size(.activityCustomStatus(label: "Working…")).width == 360)
        var measuring = FakeMeasuring()
        measuring.pinnedWidths["long..."] = 200
        // No 200 cap without an agent: 206 + 2(200+10) = 626.
        #expect(size(.activityCustomStatus(label: "long"), measuring: measuring) == CGSize(width: 626, height: 33))
        measuring.pinnedWidths["long..."] = 900
        #expect(size(.activityCustomStatus(label: "long"), measuring: measuring).width == 820)
        var inputs = NotchSizingInputs()
        inputs.anyActiveTaskUsingIntegration = true
        #expect(size(.activityCustomStatus(label: "long"), inputs: inputs, measuring: measuring).width == 880)
    }

    @Test func customStatusLeadIs18() {
        var measuring = FakeMeasuring()
        measuring.pinnedWidths["x..."] = 10
        // Lead 18: max(10, 18) = 18; raw 206 + 2·28 = 262; min 360.
        #expect(size(.activityCustomStatus(label: "x"), inputs: NotchSizingInputs(), measuring: measuring).width == 360)
    }

    @Test func customStatusWithAgent() {
        var inputs = NotchSizingInputs()
        inputs.hasVisibleRunningTask = true
        // Hidden by default: tw 0, trail 36, side 32: 206 + 2·68 = 342; min 240.
        #expect(size(.activityCustomStatus(label: "anything"), inputs: inputs).width == 342)
        #expect(size(.activityCustomStatus(label: "anything"), closedW: 60, closedH: 8, top: 0, inputs: inputs).width == 240)

        inputs.showAgentLabels = true
        var measuring = FakeMeasuring()
        measuring.pinnedWidths["long..."] = 300
        // Capped at 200: 206 + 2(200+36+32) = 742, then maximum 700.
        #expect(size(.activityCustomStatus(label: "long"), inputs: inputs, measuring: measuring).width == 700)

        measuring.pinnedWidths["long..."] = 20
        // min 360 with the label shown: 206 + 2(56+32) = 382.
        #expect(size(.activityCustomStatus(label: "long"), inputs: inputs, measuring: measuring).width == 382)

        inputs.anyActiveTaskUsingIntegration = true
        measuring.pinnedWidths["long..."] = 300
        // d = 26: 206 + 2(200+62+32) = 794; maximum 700 + 60.
        #expect(size(.activityCustomStatus(label: "long"), inputs: inputs, measuring: measuring).width == 760)
    }

    @Test func agentMultiActivity() {
        var inputs = NotchSizingInputs()
        // Hidden: lw 0; 206 + 2(36+32) = 342; M 240.
        #expect(size(.agentMultiActivity(longestLabel: "x", count: 2), inputs: inputs) == CGSize(width: 342, height: 33))
        #expect(size(.agentMultiActivity(longestLabel: "x", count: 2), closedW: 60, closedH: 8, top: 0, inputs: inputs) == CGSize(width: 240, height: 32))

        inputs.showAgentLabels = true
        var measuring = FakeMeasuring()
        measuring.pinnedWidths["x..."] = 500
        // 200 cap: 206 + 2(236+32) = 742; N 700.
        #expect(size(.agentMultiActivity(longestLabel: "x", count: 2), inputs: inputs, measuring: measuring).width == 700)
        inputs.anyActiveTaskUsingIntegration = true
        #expect(size(.agentMultiActivity(longestLabel: "x", count: 2), inputs: inputs, measuring: measuring).width == 760)

        measuring.pinnedWidths["x..."] = 10
        inputs.anyActiveTaskUsingIntegration = false
        // M is 360 with labels shown: 206 + 2(46+32) = 362.
        #expect(size(.agentMultiActivity(longestLabel: "x", count: 2), inputs: inputs, measuring: measuring).width == 362)
    }

    @Test func handoffToasts() {
        #expect(size(.handoffSent(targetDisplayName: "Notes")) == CGSize(width: 426, height: 86))
        #expect(size(.handoffQueued(count: 2), closedW: 60, closedH: 8, top: 0) == CGSize(width: 420, height: 86))
    }

    @Test func noticeHeightsAndWidths() {
        #expect(size(.dictionaryWordLearned(word: "w")) == CGSize(width: 460, height: 92))
        #expect(size(.dictionaryWordLearned(word: "w"), closedW: 300) == CGSize(width: 530, height: 92))
        #expect(size(.dictationCopiedToClipboard(title: "t")) == CGSize(width: 360, height: 100))
        #expect(size(.dictationCopiedToClipboard(title: "t"), closedW: 300).width == 440)
        #expect(size(.voiceReplyMutedCopiedToClipboard(title: "t")) == CGSize(width: 380, height: 148))
        #expect(size(.voiceReplyMutedCopiedToClipboard(title: "t"), closedW: 300).width == 460)
        #expect(size(.meetingCountdown(title: "t", startsAt: t0, hasJoinAction: true)) == CGSize(width: 440, height: 92))
        #expect(size(.meetingCountdown(title: "t", startsAt: t0, hasJoinAction: false), closedW: 300).width == 510)
    }

    @Test func microphoneTrouble() {
        let withAction = NotchLiveEvent.microphoneTrouble(title: "t", subtitle: "s", showsSettingsAction: true)
        let without = NotchLiveEvent.microphoneTrouble(title: "t", subtitle: "s", showsSettingsAction: false)
        #expect(size(withAction) == CGSize(width: 540, height: 92))
        #expect(size(without) == CGSize(width: 500, height: 92))
        #expect(size(withAction, closedW: 300).width == 600)
        #expect(size(without, closedW: 300).width == 560)
    }

    @Test func documentFolderAccessDenied() {
        let dontShow = NotchLiveEvent.documentFolderAccessDenied(subtitle: "s", showsDontShowAgain: true)
        let plain = NotchLiveEvent.documentFolderAccessDenied(subtitle: "s", showsDontShowAgain: false)
        #expect(size(dontShow) == CGSize(width: 630, height: 92))
        #expect(size(plain) == CGSize(width: 500, height: 92))
        #expect(size(dontShow, closedW: 300).width == 690)
        #expect(size(plain, closedW: 300).width == 560)
    }

    @Test func drive() {
        let id = UUID()
        var inputs = NotchSizingInputs()
        #expect(size(.helpiiDriveConsent(id: id), inputs: inputs) == CGSize(width: 506, height: 32 + 110))
        #expect(size(.helpiiDriveConsent(id: id), closedW: 60, closedH: 8, top: 0, inputs: inputs).width == 500)
        #expect(size(.helpiiDriving) == CGSize(width: 506, height: 86))
        #expect(size(.helpiiDriving, closedW: 60, closedH: 8, top: 0) == CGSize(width: 460, height: 54))

        // Lines are 16 high in the fake. Each text is at least one line and at most two.
        var measuring = FakeMeasuring()
        measuring.boundingHeights["line"] = 20
        measuring.boundingHeights["very long line"] = 70
        measuring.boundingHeights["goal"] = 16
        measuring.boundingHeights["note"] = 29.2
        inputs.driveConsent = NotchDriveConsentSizing(line: "line")
        #expect(size(.helpiiDriveConsent(id: id), inputs: inputs, measuring: measuring).height == pt(32 + 110))
        inputs.driveConsent = NotchDriveConsentSizing(line: "very long line", goal: "goal")
        #expect(size(.helpiiDriveConsent(id: id), inputs: inputs, measuring: measuring).height == pt(32 + 78 + 32 + 3 + 16))
        inputs.driveConsent = NotchDriveConsentSizing(line: "line", goal: "goal", note: "note")
        #expect(size(.helpiiDriveConsent(id: id), inputs: inputs, measuring: measuring).height == pt(32 + 78 + 20 + 3 + 16 + 3 + 30))
        inputs.driveConsent = NotchDriveConsentSizing(line: "line", goal: "", note: "")
        #expect(size(.helpiiDriveConsent(id: id), inputs: inputs, measuring: measuring).height == pt(32 + 110))

        // An "always" button widens the card: max(600, notch + 400).
        inputs.driveConsent = NotchDriveConsentSizing(line: "line", hasAlways: true)
        #expect(size(.helpiiDriveConsent(id: id), inputs: inputs, measuring: measuring).width == 606)
        #expect(size(.helpiiDriveConsent(id: id), closedW: 60, closedH: 8, top: 0, inputs: inputs, measuring: measuring).width == 600)
    }

    @Test func cardHeightUsesAtLeast30ForTop() {
        let card = NotchUpdateCardSizing(kind: .done, bodyText: nil, hasPreview: false)
        let measuring = FakeMeasuring()
        #expect(card.cardHeight(hardwareTopInset: 0, measuring: measuring) == pt(30 + 4 + 78 + 20))
        #expect(card.cardHeight(hardwareTopInset: 38, measuring: measuring) == pt(38 + 4 + 78 + 20))
    }

    @Test func driveConsentMeasuresInSurfaceWidthMinus90AndTheTitle48Narrower() {
        final class Recorder: @unchecked Sendable { var widths: [CGFloat] = [] }
        struct Recording: NotchTextMeasuring {
            let recorder: Recorder
            func width(of text: String, font: NotchMeasuredFont) -> CGFloat { 0 }
            func boundingHeight(of text: String, font: NotchMeasuredFont, constrainedToWidth width: CGFloat) -> CGFloat {
                recorder.widths.append(width)
                return 1
            }
            func defaultLineHeight(of font: NotchMeasuredFont) -> CGFloat { 16 }
            func metrics(of font: NotchMeasuredFont) -> NotchFontMetrics { NotchFontMetrics(ascender: 10, descender: -3, leading: 0) }
        }
        let recorder = Recorder()
        _ = NotchDriveConsentSizing(line: "x", goal: "g", note: "n").height(surfaceWidth: 506, measuring: Recording(recorder: recorder))
        #expect(recorder.widths == [368, 416, 416])
    }
}
