import CoreGraphics
import Foundation

/// Persistence stays with the store's owner.
public enum NotchChatSizing {
    public static let defaultWidth: CGFloat = 500
    /// `round(arcHeight + 84 + 22 + 44 − 8)` with the reference arc height 219.8.
    public static let defaultHeight: CGFloat = 362
    public static let minimumHeight: CGFloat = 260

    public static func clampedWidth(_ width: CGFloat) -> CGFloat {
        max(500, min(784, width))
    }

    /// A missing screen behaves as 900 usable points; `top` under 30 has no effect.
    public static func clampedHeight(_ height: CGFloat, screenHeight: CGFloat?, top: CGFloat) -> CGFloat {
        let usable = screenHeight.map { min(900, max(120, $0 - 80)) } ?? 900
        let reserved = max(30, top) + 8 + 12
        return min(max(height, minimumHeight), max(minimumHeight, usable - reserved))
    }

    public static func currentWidth(widthDelta: CGFloat) -> CGFloat {
        clampedWidth(defaultWidth + widthDelta)
    }

    public static func currentHeight(heightDelta: CGFloat, screenHeight: CGFloat?, top: CGFloat) -> CGFloat {
        clampedHeight(defaultHeight + heightDelta, screenHeight: screenHeight, top: top)
    }
}

/// An open full reply on the chat tab, known once its content height has been measured.
public struct NotchExpandedReplySizing: Equatable, Sendable {
    public var contentHeight: CGFloat
    /// The entry's full reply or reply text, for the wide rule.
    public var text: String?

    public init(contentHeight: CGFloat, text: String?) {
        self.contentHeight = contentHeight
        self.text = text
    }

    /// Long text, a code fence, an image, or a Markdown table separator line.
    public static func isWide(_ text: String?) -> Bool {
        guard let text else { return false }
        if text.count >= 1201 { return true }
        if text.contains("```") || text.contains("~~~") || text.contains("![") { return true }
        return text.split(separator: "\n").contains { line in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            return trimmed.hasPrefix("|") && trimmed.contains("---")
        }
    }
}

/// Peek surface inputs, per tab.
public struct NotchPeekSizing: Equatable, Sendable {
    public var tab: HelpiiNotchTab
    /// Measurement, present only on that controller's own screen and only while on Home.
    public var homePanelSize: CGSize?
    /// `NotchChatSizeStore` deltas, persisted by the store's owner.
    public var chatWidthDelta: CGFloat
    public var chatHeightDelta: CGFloat
    public var expandedReply: NotchExpandedReplySizing?

    public init(
        tab: HelpiiNotchTab = .home,
        homePanelSize: CGSize? = nil,
        chatWidthDelta: CGFloat = 0,
        chatHeightDelta: CGFloat = 0,
        expandedReply: NotchExpandedReplySizing? = nil
    ) {
        self.tab = tab
        self.homePanelSize = homePanelSize
        self.chatWidthDelta = chatWidthDelta
        self.chatHeightDelta = chatHeightDelta
        self.expandedReply = expandedReply
    }

    /// `listContentHeight` is never read.
    public func size(closedWidth: CGFloat, top: CGFloat, screenHeight: CGFloat?) -> CGSize {
        let t = max(30, top)
        let w = max(536, closedWidth + 240)
        switch tab {
        case .home:
            guard let panel = homePanelSize else {
                return CGSize(width: w, height: t + 64 + 44 + 20)
            }
            return CGSize(width: max(w, panel.width + 56), height: t + 64 + 44 + 20 + panel.height + 22)
        case .chat:
            if let reply = expandedReply {
                let width = NotchExpandedReplySizing.isWide(reply.text) ? max(w, 820) : w
                let a = t + 4
                let composerHeight: CGFloat = 52 + 12
                return CGSize(width: width, height: min(t + 8 + 640, max(a + 140, a + reply.contentHeight + composerHeight + 6)))
            }
            let chatWidth = NotchChatSizing.currentWidth(widthDelta: chatWidthDelta)
            let chatHeight = NotchChatSizing.currentHeight(heightDelta: chatHeightDelta, screenHeight: screenHeight, top: top)
            return CGSize(width: max(chatWidth + 36, closedWidth + 240), height: t + 8 + chatHeight)
        case .settings:
            return CGSize(width: max(w, 820), height: t + 8 + 610)
        case .document:
            return CGSize(width: max(w, 820), height: t + 8 + 640)
        }
    }
}

/// Everything the size function reads besides the presentation and the display.
public struct NotchSizingInputs: Equatable, Sendable {
    public var isTextInputAgentFollowUp = false
    public var textInputExtraLineCount = 0
    public var textInputAttachmentCount = 0

    public var responseText = ""
    public var responseHasGalleryImages = false
    public var responseHasFinishedStreaming = false
    public var responseStartedDuringOnboardingTour = false
    public var tutorialStepLocked = false
    public var responseFollowUpExtraLineCount = 0
    public var responseFollowUpAttachmentCount = 0

    /// Count > 0, or a non-demo `codexTasks` entry matching.
    public var hasVisibleRunningTask = false
    public var anyActiveTaskUsingIntegration = false
    public var showAgentLabels = false

    public var hasMorningPaperToday = false
    public var introSkillPingScaleBias: CGFloat = 0

    public var updateCard: NotchUpdateCardSizing?
    public var driveConsent: NotchDriveConsentSizing = .none
    public var peek = NotchPeekSizing()

    public init() {}
}

/// Closed size and top inset for one display, plus the screen height fallback chain.
public struct NotchSizingDisplay: Equatable, Sendable {
    public var closedSize: CGSize
    public var top: CGFloat
    /// Height of the given screen, else the primary's, else 1000.
    public var screenHeight: CGFloat

    public init(closedSize: CGSize, top: CGFloat, screenHeight: CGFloat) {
        self.closedSize = closedSize
        self.top = top
        self.screenHeight = screenHeight
    }

    public init(screen: NotchScreenDescription?, primary: NotchScreenDescription?) {
        closedSize = NotchGeometry.closedSize(for: screen)
        top = NotchGeometry.hardwareTopInset(for: screen)
        screenHeight = screen?.frame.height ?? primary?.frame.height ?? 1000
    }
}

/// Visible size per presentation, before content scale. Frames include 20 pt of shoulders.
public enum NotchVisibleSize {
    public static func size(
        for presentation: NotchPresentation,
        display: NotchSizingDisplay,
        inputs: NotchSizingInputs,
        measuring: some NotchTextMeasuring
    ) -> CGSize {
        let closedWidth = display.closedSize.width
        switch presentation {
        case .idle:
            return display.closedSize
        case .onboardingPinned:
            return CGSize(width: 440, height: min(202, display.screenHeight - 80))
        case .textInput:
            let top = display.top
            let t = top > 1 ? top + 6 : 34
            let f: CGFloat = inputs.isTextInputAgentFollowUp ? 28 : 0
            let composer = composerHeight(
                extraLines: inputs.textInputExtraLineCount,
                attachments: inputs.textInputAttachmentCount,
                measuring: measuring
            )
            return CGSize(width: max(420, closedWidth + 220), height: t + f + composer + 16)
        case .textResponse:
            return CGSize(width: 532, height: textResponseHeight(display: display, inputs: inputs, measuring: measuring))
        case .liveEvent(let event):
            return size(for: event, display: display, inputs: inputs, measuring: measuring)
        }
    }

    /// `A + max(24, L) + 16` with `L = lineH·(clamp(extraLines,0,7)+1) + 6`.
    private static func composerHeight(extraLines: Int, attachments: Int, measuring: some NotchTextMeasuring) -> CGFloat {
        let a: CGFloat = attachments > 0 ? 54 : 0
        let lineHeight = measuring.defaultLineHeight(of: .composer)
        let l = lineHeight * CGFloat(min(max(extraLines, 0), 7) + 1) + 6
        return a + max(24, l) + 16
    }

    private static func textResponseHeight(
        display: NotchSizingDisplay,
        inputs: NotchSizingInputs,
        measuring: some NotchTextMeasuring
    ) -> CGFloat {
        guard !inputs.responseText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return 70 }
        let wrapped = inputs.responseText.components(separatedBy: "\n").reduce(0) { total, line in
            total + max(1, (max(line.count, 1) + 74 - 1) / 74)
        }
        let r = max(3, wrapped)
        let g: CGFloat = inputs.responseHasGalleryImages ? 100 : 0
        var c: CGFloat = 0
        if inputs.responseHasFinishedStreaming, !inputs.responseStartedDuringOnboardingTour, !inputs.tutorialStepLocked {
            c = composerHeight(
                extraLines: inputs.responseFollowUpExtraLineCount,
                attachments: inputs.responseFollowUpAttachmentCount,
                measuring: measuring
            )
        }
        let h = 18 * CGFloat(r) + 56 + g + 32 + c
        return min(h, display.screenHeight * 0.6)
    }

    private static func size(
        for event: NotchLiveEvent,
        display: NotchSizingDisplay,
        inputs: NotchSizingInputs,
        measuring: some NotchTextMeasuring
    ) -> CGSize {
        let closedWidth = display.closedSize.width
        let barHeight = NotchGeometry.barHeight(closedHeight: display.closedSize.height)
        let top = display.top
        let integrationBadge: CGFloat = inputs.anyActiveTaskUsingIntegration ? 26 : 0
        let lead: CGFloat = 18
        let noticeHeight = top + 10 + 34 + 16

        switch event {
        case .activityListening, .activityThinking, .activitySpeaking, .restingMark:
            return CGSize(width: max(360, closedWidth + 160), height: barHeight)

        case .activityCustomStatus(let label):
            let isAgent = inputs.hasVisibleRunningTask
            let hideLabel = isAgent && !inputs.showAgentLabels
            var labelWidth: CGFloat = hideLabel ? 0 : measuring.compactLabelWidth(label)
            if isAgent, !hideLabel { labelWidth = min(labelWidth, 200) }
            let trail: CGFloat = isAgent ? 36 + integrationBadge : 0
            let side: CGFloat = isAgent ? 32 : 10
            let raw = closedWidth + 2 * (max(labelWidth + trail, lead) + side)
            let minimum: CGFloat = hideLabel ? 240 : 360
            let maximum: CGFloat = (isAgent ? 700 : 820) + (inputs.anyActiveTaskUsingIntegration ? 60 : 0)
            return CGSize(width: min(max(minimum, raw), maximum), height: barHeight)

        case .agentMultiActivity(let longestLabel, _):
            let hideLabel = !inputs.showAgentLabels
            let labelWidth: CGFloat = hideLabel ? 0 : min(measuring.compactLabelWidth(longestLabel), 200)
            let raw = closedWidth + 2 * (max(labelWidth + 36 + integrationBadge, lead) + 32)
            let minimum: CGFloat = hideLabel ? 240 : 360
            let maximum: CGFloat = inputs.anyActiveTaskUsingIntegration ? 760 : 700
            return CGSize(width: min(max(minimum, raw), maximum), height: barHeight)

        case .agentTask:
            return CGSize(width: max(360, closedWidth + 160 + integrationBadge), height: barHeight)

        case .dictation(let label, _):
            let labelWidth = measuring.compactLabelWidth(label)
            return CGSize(width: min(max(360, closedWidth + 2 * (max(labelWidth, 30) + 10)), 700), height: barHeight)

        case .handoffSent, .handoffQueued:
            return CGSize(width: max(420, closedWidth + 220), height: 86)

        case .dictionaryWordLearned:
            return CGSize(width: max(460, closedWidth + 230), height: noticeHeight)

        case .dictationCopiedToClipboard:
            return CGSize(width: max(360, closedWidth + 140), height: top + 10 + 42 + 16)

        case .voiceReplyMutedCopiedToClipboard:
            return CGSize(width: max(380, closedWidth + 160), height: top + 10 + 90 + 16)

        case .microphoneTrouble(_, _, let showsSettingsAction):
            let width = showsSettingsAction ? max(540, closedWidth + 300) : max(500, closedWidth + 260)
            return CGSize(width: width, height: noticeHeight)

        case .documentFolderAccessDenied(_, let showsDontShowAgain):
            let width = showsDontShowAgain ? max(630, closedWidth + 390) : max(500, closedWidth + 260)
            return CGSize(width: width, height: noticeHeight)

        case .meetingCountdown:
            return CGSize(width: max(440, closedWidth + 210), height: noticeHeight)

        case .helpiiUpdate(_, let kind):
            let card = inputs.updateCard ?? NotchUpdateCardSizing(kind: kind, bodyText: nil, hasPreview: false)
            return CGSize(width: max(560, closedWidth + 220), height: card.cardHeight(hardwareTopInset: top, measuring: measuring))

        case .helpiiDriveConsent:
            let width = inputs.driveConsent.width(closedWidth: closedWidth)
            return CGSize(width: width, height: top + inputs.driveConsent.height(surfaceWidth: width, measuring: measuring))

        case .helpiiDriving:
            return CGSize(width: max(460, closedWidth + 300), height: top + 54)

        case .onboardingTutorialResume(let showsContinueButton):
            return CGSize(width: max(480, closedWidth + 240), height: top + 10 + (showsContinueButton ? 108 : 44) + 16)

        case .onboardingTutorialInvite:
            return CGSize(width: max(480, closedWidth + 240), height: top + 10 + 108 + 16)

        case .sidecarLearningSuggestion:
            return CGSize(width: max(620, closedWidth + 420), height: 92)

        case .spotifyVoiceTip:
            return CGSize(width: max(680, closedWidth + 460), height: 92)

        case .morningSuggestions:
            let width = inputs.hasMorningPaperToday ? max(540, closedWidth + 220) : max(440, closedWidth + 220)
            return CGSize(width: width, height: top + (inputs.hasMorningPaperToday ? 130 : 92))

        case .dockedIdle, .introHatchPeek:
            return CGSize(width: max(240, closedWidth + 70), height: barHeight)

        case .skillPinned(let count):
            let extra = 26 * CGFloat(min(max(count, 1), 3) - 1)
            return CGSize(width: max(240, closedWidth + 70 + extra), height: barHeight)

        case .introSkillPing:
            return CGSize(width: closedWidth, height: 104 + min(18, max(0, inputs.introSkillPingScaleBias) * 44))

        case .agentPeek:
            return inputs.peek.size(closedWidth: closedWidth, top: top, screenHeight: display.screenHeight)
        }
    }
}
