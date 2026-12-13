import CoreGraphics
import Foundation

/// Raw strings from.
public enum NotchChatSessionOpenVia: String, Hashable, Sendable, CaseIterable {
    case doubleControl = "double_control"
    case composerClick = "composer_click"
    case chatTab = "chat_tab"
    case fileDrag = "file_drag"
    case fileDrop = "file_drop"
    case send
}

/// Raw strings from.
public enum NotchChatSessionCloseReason: String, Hashable, Sendable, CaseIterable {
    case escape
    case doubleControl = "double_control"
    case clickElsewhere = "click_elsewhere"
    /// The answer goes on as captions.
    case clickElsewhereDuringAnswer = "click_elsewhere_during_answer"
    case dragAbandoned = "drag_abandoned"
    case leftChatTab = "left_chat_tab"
    case notchFolded = "notch_folded"
    case drawingCaption = "drawing_caption"
    case unspecified
}

/// Side effects the host performs. The presenter only decides; it plays, posts and persists nothing.
public enum NotchPresenterEffect: Equatable, Sendable {
    /// The one publisher changed the presentation; run the window apply pipeline.
    case presentationChanged(from: NotchPresentation, to: NotchPresentation)
    case hoverHaptic(patternRawValue: Int, performanceTimeRawValue: Int)
    /// `helpii-text-open` at 0.22 when hover opens the peek.
    case playTextOpenChime(volume: Double)
    /// Timer starters called when a notice wins the resolver, so one waiting behind a higher surface loses no time.
    case startMutedVoiceReplyNoticeTimer
    case startMicrophoneNoticeTimer
    case startClipboardNoticeTimer
    case morningSuggestionsShown
    case prepareMorningSuggestions
    /// Pause the text response auto-dismiss while hovered.
    case setTextResponseHoverSuspended(Bool)
    /// Changed `voicePillPhase`.
    case voicePillPhaseChanged(NotchActivityPhase?)
    case chatSessionOpened(via: NotchChatSessionOpenVia, notchWasOpen: Bool)
    case chatSessionClosed(reason: NotchChatSessionCloseReason)
    case answerFoldedToCaptions
    /// Dismiss the running text response.
    case dismissTextResponse
    /// Reveal the overlay after a file drag opened a surface.
    case fileDragOpenedSurface
    case markTextComposerDismissFromSubmit
    /// Drop onto a finished text response goes to its follow-up composer.
    case focusResponseFollowUpComposer
    case textInputPresentedChanged(Bool)
    /// On the edge panel controller.
    case edgePanelNotchFolded(reason: String)
}

/// `NotchPresenter`: the one global presentation and the holds behind it. Value type with an effect outbox. Timers are
/// deadlines the host fires through `fireDueTimers(now:)`.
public struct NotchPresenter: Sendable {
    public static let peekRequestTimeout: TimeInterval = 6.0
    public static let hoverRearmDelay: TimeInterval = 1.0
    public static let handoffQueuedToastDuration: TimeInterval = 1.4
    public static let handoffSentToastDuration: TimeInterval = 1.5
    public static let dragCloseDelay: TimeInterval = 0.9
    public static let hoverOpenChimeVolume: Double = 0.22

    public var world = NotchCompanionSnapshot()
    public var tabs = HelpiiNotchTabs()
    public var tabsEnvironment: any HelpiiNotchTabsEnvironment

    public internal(set) var presentation: NotchPresentation = .idle
    public internal(set) var hoveredOverNotch = false
    public internal(set) var hoveredNotchScreen: NotchDisplayIdentifier?
    public internal(set) var isTextInputActive = false
    public internal(set) var isTextInputAgentFollowUp = false
    public var textInputExtraLineCount = 0
    public var textInputAttachmentCount = 0
    public var textResponseFollowUpExtraLineCount = 0
    public var textResponseFollowUpAttachmentCount = 0
    public var multiAgentRotation = NotchMultiAgentRotation()
    public var introHelpiiPeekActive = false
    public var introHomeWelcomeActive = false
    public var introHomeWelcomeAutoShownPin = false
    public var introSkillPingActive = false
    public var introSkillPingScaleBias: CGFloat = 0
    /// Counts the pings, so each one replays its wiggle (`introSkillPingWiggleToken`).
    public var introSkillPingWiggleToken = 0
    public internal(set) var userManuallyDismissedOnboardingPin = false
    public var dockedStripWouldCoverFrontmostAppMenuItems = false
    public var isNotchHeldOpenByArc = false
    public internal(set) var voicePillPhase: NotchActivityPhase?
    public internal(set) var isNotchChatSessionOpen = false
    public var pendingDroppedAttachmentURLs: [URL] = []
    public internal(set) var isFileDropTargetingNotch = false
    public internal(set) var textInputOpenedByFileDrag = false

    public internal(set) var suppressHoverExpandUntilNotchReentry = false
    public internal(set) var hoverExpandRearmNotBefore = Date.distantPast
    public internal(set) var heldVoiceLiveEvent: NotchLiveEvent?
    public internal(set) var heldVoiceLiveEventDeadline: Date?
    public internal(set) var lastObservedVoiceState: NotchVoiceState = .idle
    public internal(set) var voiceTurnTerminationSuppressesNextHandoffHold = false
    var previousOnboardingFingerprint: OnboardingFingerprint?
    public internal(set) var lastObservedRestingMarkIsWorking = false
    public internal(set) var isNotchAgentPeekHeldOpen = false
    public internal(set) var isNotchHeldOpenForPresentation = false
    public internal(set) var isNotchChatBeingResized = false
    public internal(set) var keepsOpenNotchThroughVoiceTurn = false
    public internal(set) var voiceTurnBeganWithListening = true
    public internal(set) var isNotchDocumentOpen = false
    public internal(set) var notchChatSessionOpenedVia: NotchChatSessionOpenVia?
    public var notchChatComposerHasDraft = false
    public var notchChatComposerIsFocused = false
    public internal(set) var notchChatOpenedByFileDrag = false
    public internal(set) var isNotchAgentPeekOpenRequested = false
    public internal(set) var notchAgentPeekRequestSawHover = false
    public internal(set) var dictationLabel: String?
    public internal(set) var dictationIsRecording = false
    public internal(set) var allowsMorningSuggestionsPreparation = false
    var introHomeWelcomeHadHoverIn = false

    public internal(set) var peekRequestTimeoutDeadline: Date?
    public internal(set) var handoffToastCollapseDeadline: Date?
    public internal(set) var dragOpenedChatCloseDeadline: Date?
    public internal(set) var dragOpenedComposerCloseDeadline: Date?
    public internal(set) var heldVoiceLiveEventClearDeadline: Date?

    /// Row of `NotchResolverRow` that produced the latest `recompute`, for diagnostics and tests.
    public internal(set) var lastResolverRow: NotchResolverRow?

    var outbox: [NotchPresenterEffect] = []

    public init(tabsEnvironment: any HelpiiNotchTabsEnvironment) {
        self.tabsEnvironment = tabsEnvironment
    }

    /// Effects produced since the last call, oldest first.
    public mutating func takeEffects() -> [NotchPresenterEffect] {
        defer { outbox = [] }
        return outbox
    }
}

// MARK: - Queries

public extension NotchPresenter {
    var isChatTabSessionOpen: Bool { isNotchChatSessionOpen && tabs.selected == .chat }

    var isHeldOpen: Bool {
        hoveredOverNotch
            || isNotchAgentPeekHeldOpen
            || isNotchHeldOpenForPresentation
            || isNotchChatBeingResized
            || isNotchAgentPeekOpenRequested
            || isNotchDocumentOpen
            || isChatTabSessionOpen
    }

    /// Something still needs the open notch, so it stays with the pointer away: typing (the type bar or a chat draft),
    /// a resize, an answer or voice turn still going, an approval or key settings window holding it, or the intro and
    /// tour.
    var keepsOpenWithPointerAway: Bool {
        isTextInputActive
            || notchChatComposerHasDraft
            || isNotchChatBeingResized
            || isNotchAgentPeekHeldOpen
            || isNotchHeldOpenForPresentation
            || world.notchTextResponseInProgress
            || lastObservedVoiceState != .idle
            || keepsOpenNotchThroughVoiceTurn
            || world.tutorialPhase != .inactive
            || world.shouldShowPreSignInIntro
            || introHomeWelcomeActive
            || introHelpiiPeekActive
            || introHomeWelcomeAutoShownPin
    }

    /// `held` in the resolver.
    var isHeldForResolver: Bool {
        isNotchAgentPeekHeldOpen
            || isNotchHeldOpenForPresentation
            || isNotchHeldOpenByArc
            || isNotchChatBeingResized
            || isNotchAgentPeekOpenRequested
            || isNotchDocumentOpen
            || isChatTabSessionOpen
    }

    var hasPriorityCard: Bool {
        world.hasSidecarLearningSuggestion
            || world.isSpotifyVoiceTipActive
            || world.meetingCountdown != nil
            || world.helpiiUpdate != nil
            || world.learnedDictationWord != nil
            || world.clipboardNoticeTitle != nil
            || world.mutedVoiceReplyNoticeTitle != nil
            || world.microphoneNotice != nil
            || world.documentNotice != nil
            || ((lastObservedVoiceState == .idle || world.isMorningNoticeNarrating) && world.hasActiveMorningNotice)
            || world.tutorialPhase == .invitePresented
    }

    var isHoverExpansionAllowed: Bool {
        !suppressHoverExpandUntilNotchReentry
            && !world.hasModalWindow
            && !world.tutorialBlocksHover
            && !isTextInputActive
            && !world.notchTextResponseInProgress
            && !hasPriorityCard
    }

    /// A fully onboarded user never gets `.textResponse`.
    var routesToChat: Bool {
        isNotchChatSessionOpen || world.mainWindowShowsChat || world.routesRepliesToChatWhenOnboarded
    }

    /// Voice is live, or a held voice event has not expired.
    func isVoiceTurnActive(now: Date) -> Bool {
        if lastObservedVoiceState != .idle { return true }
        guard heldVoiceLiveEvent != nil, let deadline = heldVoiceLiveEventDeadline else { return false }
        return now < deadline
    }

    func voicePillPhase(now: Date) -> NotchActivityPhase? {
        if world.notchTextResponseInProgress { return nil }
        if isNotchChatSessionOpen, !voiceTurnBeganWithListening, lastObservedVoiceState != .listening { return nil }
        switch lastObservedVoiceState {
        case .idle:
            switch heldVoiceLiveEvent {
            case .activityCustomStatus(let label): return .custom(label: label)
            case .activityListening: return .listening
            case .activityThinking: return .thinking
            case .activitySpeaking: return .speaking
            default: return nil
            }
        case .listening:
            return .listening
        case .processing:
            if let label = world.notchActivityCustomStatusLabel, !label.isEmpty { return .custom(label: label) }
            return .thinking
        case .responding:
            return .speaking
        }
    }

    /// Earliest timer the host must fire.
    var nextTimerDeadline: Date? {
        [
            peekRequestTimeoutDeadline,
            handoffToastCollapseDeadline,
            dragOpenedChatCloseDeadline,
            dragOpenedComposerCloseDeadline,
            heldVoiceLiveEventClearDeadline,
        ].compactMap { $0 }.min()
    }

    /// A finished text response takes file drops into its follow-up composer.
    private var isResponseFollowUpDropTarget: Bool {
        presentation == .textResponse && world.notchTextResponseHasFinishedStreaming
    }

    /// File drags go to chat rather than the composer.
    private var fileDragRoutesToChat: Bool {
        (world.routesRepliesToChatWhenOnboarded || isNotchChatSessionOpen)
            && !isTextInputActive
            && !isResponseFollowUpDropTarget
    }
}

// MARK: - Hover

public extension NotchPresenter {
    mutating func setHover(_ hovering: Bool, screen: NotchDisplayIdentifier?, now: Date) {
        if hovering {
            if let screen { hoveredNotchScreen = screen }
        } else {
            hoveredNotchScreen = nil
        }

        let blockedByPreSignIntro = world.shouldShowPreSignInIntro && !introHomeWelcomeActive
        if blockedByPreSignIntro || world.tutorialBlocksHover {
            if hoveredOverNotch {
                hoveredOverNotch = false
                recompute(now: now)
            }
            outbox.append(.setTextResponseHoverSuspended(hoveredOverNotch))
            return
        }

        if introHomeWelcomeAutoShownPin, !introHelpiiPeekActive {
            if hovering {
                introHomeWelcomeHadHoverIn = true
            } else if introHomeWelcomeHadHoverIn {
                introHomeWelcomeAutoShownPin = false
                introHomeWelcomeHadHoverIn = false
            }
        }

        let wasHovered = hoveredOverNotch
        hoveredOverNotch = hovering

        if isNotchAgentPeekOpenRequested {
            if hovering {
                notchAgentPeekRequestSawHover = true
            } else if notchAgentPeekRequestSawHover {
                isNotchAgentPeekOpenRequested = false
                notchAgentPeekRequestSawHover = false
                peekRequestTimeoutDeadline = nil
            }
        }

        if !hovering, now > hoverExpandRearmNotBefore {
            suppressHoverExpandUntilNotchReentry = false
        }
        if hovering, userManuallyDismissedOnboardingPin {
            userManuallyDismissedOnboardingPin = false
        }
        if hovering, !wasHovered, isHoverExpansionAllowed, !presentation.isAgentPeek {
            outbox.append(.hoverHaptic(patternRawValue: 2, performanceTimeRawValue: 1))
        }

        recompute(now: now)
        outbox.append(.setTextResponseHoverSuspended(hoveredOverNotch))
    }

    /// The pointer left and the rearm time has passed. Called by the hover tick.
    mutating func rearmHoverIfDue(now: Date) {
        guard suppressHoverExpandUntilNotchReentry, now > hoverExpandRearmNotBefore else { return }
        suppressHoverExpandUntilNotchReentry = false
        setHover(false, screen: nil, now: now)
    }

    /// Does not clear `hovered`: with the pointer on the notch the surface closes and hover stays off until the pointer
    /// leaves; with the pointer elsewhere any suppression is cleared.
    mutating func dismiss(now: Date) {
        suppressHoverExpandUntilNotchReentry = hoveredOverNotch
        recompute(now: now)
    }

    /// Reached from `helpiiShowPanel`. Returns true when it opened, which also means `collapseSuppressedUntil = now +
    /// 1.6` for the window manager.
    @discardableResult
    mutating func showPanelForOnboarding(now: Date) -> Bool {
        guard !world.isReadyForPeek else { return false }
        userManuallyDismissedOnboardingPin = false
        setHover(true, screen: nil, now: now)
        return true
    }

    /// The onboarding card's Close control.
    mutating func dismissOnboardingPinManually(now: Date) {
        guard !userManuallyDismissedOnboardingPin else { return }
        userManuallyDismissedOnboardingPin = true
        setHover(false, screen: nil, now: now)
    }
}

// MARK: - Peek holds

public extension NotchPresenter {
    mutating func requestPeekOpen(now: Date) {
        isNotchAgentPeekOpenRequested = true
        notchAgentPeekRequestSawHover = hoveredOverNotch
        suppressHoverExpandUntilNotchReentry = false
        peekRequestTimeoutDeadline = now.addingTimeInterval(Self.peekRequestTimeout)
        recompute(now: now)
    }

    /// Only when already showing peek.
    mutating func openPeekDirectly() {
        guard presentation.isAgentPeek else { return }
        suppressHoverExpandUntilNotchReentry = false
        hoveredOverNotch = true
        isNotchAgentPeekOpenRequested = true
        notchAgentPeekRequestSawHover = true
        peekRequestTimeoutDeadline = nil
    }

    /// A key settings window holds the peek open.
    mutating func setAgentPeekHeldOpen(_ held: Bool, now: Date) {
        guard isNotchAgentPeekHeldOpen != held else { return }
        isNotchAgentPeekHeldOpen = held
        recompute(now: now)
    }

    mutating func setHeldOpenForPresentation(_ held: Bool, now: Date) {
        guard isNotchHeldOpenForPresentation != held else { return }
        isNotchHeldOpenForPresentation = held
        recompute(now: now)
    }

    /// From `NotchChatSizeStore.$isResizing`.
    mutating func setChatBeingResized(_ resizing: Bool, now: Date) {
        guard isNotchChatBeingResized != resizing else { return }
        isNotchChatBeingResized = resizing
        recompute(now: now)
    }

    mutating func openDocument(path: String, threadID: String?, now: Date) {
        tabs.openDocument(path: path, threadID: threadID, isOnAgentPeek: presentation.isAgentPeek)
        isNotchDocumentOpen = true
        suppressHoverExpandUntilNotchReentry = false
        recompute(now: now)
    }

    mutating func closeDocument(now: Date) {
        tabs.closeDocument()
        guard isNotchDocumentOpen else { return }
        isNotchDocumentOpen = false
        recompute(now: now)
    }

    /// Runs the peek request after the tabs update.
    mutating func openFullReply(entryID: String, source: HelpiiNotchFullReplyOpenSource?, now: Date) {
        tabs.openFullReply(entryID: entryID, source: source, isOnAgentPeek: presentation.isAgentPeek)
        requestPeekOpen(now: now)
    }

    public mutating func collapse(now: Date) {
        if keepsOpenNotchThroughVoiceTurn {
            keepsOpenNotchThroughVoiceTurn = false
            recompute(now: now)
        }
        let hadRequest = isNotchAgentPeekOpenRequested
        if hadRequest {
            isNotchAgentPeekOpenRequested = false
            notchAgentPeekRequestSawHover = false
            peekRequestTimeoutDeadline = nil
        }
        if isNotchChatSessionOpen {
            if keepsChatOpenThroughCollapse {
                closeChatSession(reason: .clickElsewhereDuringAnswer, now: now)
                outbox.append(.answerFoldedToCaptions)
            } else {
                closeChatSession(reason: .clickElsewhere, now: now)
            }
            return
        }
        let hadHeld = isNotchAgentPeekHeldOpen
        isNotchAgentPeekHeldOpen = false
        if isNotchDocumentOpen {
            isNotchDocumentOpen = false
            tabs.leaveDocumentOnClose()
            hoveredOverNotch = false
            recompute(now: now)
        } else if hadHeld || hadRequest || hoveredOverNotch {
            hoveredOverNotch = false
            recompute(now: now)
        }
    }

    /// A text response in progress, or voice active in a turn that did not begin with listening.
    private var keepsChatOpenThroughCollapse: Bool {
        if world.notchTextResponseInProgress { return true }
        let voiceWorking = lastObservedVoiceState == .processing || lastObservedVoiceState == .responding
        return voiceWorking && !voiceTurnBeganWithListening
    }

    /// The peek folded away.
    mutating func notchFoldedAway(now: Date) {
        defer { outbox.append(.edgePanelNotchFolded(reason: "the notch folded away")) }
        guard presentation.isAgentPeek else { return }
        keepsOpenNotchThroughVoiceTurn = false
        isNotchAgentPeekHeldOpen = false
        isNotchHeldOpenForPresentation = false
        isNotchHeldOpenByArc = false
        isNotchDocumentOpen = false
        if isNotchChatSessionOpen { chatSessionEnded(reason: .notchFolded) }
        isNotchChatSessionOpen = false
        notchChatComposerHasDraft = false
        tabs.leaveDocumentOnClose()
        isNotchAgentPeekOpenRequested = false
        notchAgentPeekRequestSawHover = false
        peekRequestTimeoutDeadline = nil
        suppressHoverExpandUntilNotchReentry = true
        hoverExpandRearmNotBefore = now.addingTimeInterval(Self.hoverRearmDelay)
        hoveredOverNotch = false
        recompute(now: now)
    }
}

// MARK: - Chat session

public extension NotchPresenter {
    mutating func openChatSession(via: NotchChatSessionOpenVia, now: Date) {
        let wasOnPeek = presentation.isAgentPeek
        let wasOpen = isNotchChatSessionOpen
        if isTextInputActive {
            outbox.append(.markTextComposerDismissFromSubmit)
            closeTextInput(now: now)
        }
        isNotchDocumentOpen = false
        if world.notchTextResponseInProgress, world.notchTextResponseHasFinishedStreaming {
            outbox.append(.dismissTextResponse)
        }
        if !wasOpen {
            notchChatSessionOpenedVia = via
            outbox.append(.chatSessionOpened(via: via, notchWasOpen: wasOnPeek))
        }
        tabs.showChatForSession(wasOnAgentPeek: wasOnPeek)
        isNotchChatSessionOpen = true
        suppressHoverExpandUntilNotchReentry = false
        tabs.requestComposerFocus()
        recompute(now: now)
    }

    mutating func closeChatSession(reason: NotchChatSessionCloseReason, now: Date) {
        guard isNotchChatSessionOpen else { return }
        chatSessionEnded(reason: reason)
        dragOpenedChatCloseDeadline = nil
        notchChatOpenedByFileDrag = false
        isNotchChatSessionOpen = false
        notchChatComposerHasDraft = false
        notchChatComposerIsFocused = false
        isNotchAgentPeekHeldOpen = false
        tabs.clearPendingComposerFocusRequest()
        pendingDroppedAttachmentURLs = []
        suppressHoverExpandUntilNotchReentry = hoveredOverNotch
        hoveredOverNotch = false
        recompute(now: now)
    }

    mutating func selectedTabChangedEndChatIfNeeded(isHistoryBusy: Bool, now: Date) {
        guard isNotchChatSessionOpen, !keepsChatOpenThroughCollapse, !isHistoryBusy else { return }
        guard tabs.selected != .chat, tabs.selected != .document else { return }
        dragOpenedChatCloseDeadline = nil
        notchChatOpenedByFileDrag = false
        chatSessionEnded(reason: .leftChatTab)
        isNotchChatSessionOpen = false
        notchChatComposerHasDraft = false
        notchChatComposerIsFocused = false
        tabs.clearPendingComposerFocusRequest()
        pendingDroppedAttachmentURLs = []
        recompute(now: now)
    }

    /// A message was sent, so the next chat turn no longer counts as voice-led.
    mutating func noteMessageSent(now: Date) {
        voiceTurnBeganWithListening = false
        recompute(now: now)
    }

    private mutating func chatSessionEnded(reason: NotchChatSessionCloseReason) {
        notchChatSessionOpenedVia = nil
        outbox.append(.chatSessionClosed(reason: reason))
    }
}

// MARK: - Text input and dictation

public extension NotchPresenter {
    mutating func openTextInput(agentFollowUp: Bool, now: Date) {
        if isTextInputActive {
            isTextInputAgentFollowUp = agentFollowUp || isTextInputAgentFollowUp
            return
        }
        outbox.append(.dismissTextResponse)
        isTextInputActive = true
        outbox.append(.textInputPresentedChanged(true))
        isTextInputAgentFollowUp = agentFollowUp
        recompute(now: now)
    }

    mutating func closeTextInput(now: Date) {
        guard isTextInputActive else { return }
        suppressHoverExpandUntilNotchReentry = hoveredOverNotch
        dragOpenedComposerCloseDeadline = nil
        isTextInputActive = false
        outbox.append(.textInputPresentedChanged(false))
        isTextInputAgentFollowUp = false
        textInputExtraLineCount = 0
        textInputAttachmentCount = 0
        textInputOpenedByFileDrag = false
        pendingDroppedAttachmentURLs = []
        recompute(now: now)
    }

    /// An empty label counts as nil.
    public mutating func setDictationStatus(label: String?, isRecording: Bool, now: Date) {
        let normalized = label?.isEmpty == true ? nil : label
        guard normalized != dictationLabel || isRecording != dictationIsRecording else { return }
        dictationLabel = normalized
        dictationIsRecording = isRecording
        recompute(now: now)
    }
}

// MARK: - File drags

public extension NotchPresenter {
    /// On `onFileDragHoverChanged(true)`.
    mutating func fileDragEntered(now: Date) {
        isFileDropTargetingNotch = true
        guard world.isAuthenticated, !isResponseFollowUpDropTarget else { return }
        if fileDragRoutesToChat {
            dragOpenedChatCloseDeadline = nil
            if !isNotchChatSessionOpen, !notchChatOpenedByFileDrag {
                notchChatOpenedByFileDrag = true
                openChatSession(via: .fileDrag, now: now)
                outbox.append(.fileDragOpenedSurface)
            } else if isNotchChatSessionOpen, tabs.selected != .chat {
                tabs.select(.chat)
            }
        } else {
            dragOpenedComposerCloseDeadline = nil
            if !isTextInputActive, !textInputOpenedByFileDrag {
                textInputOpenedByFileDrag = true
                openTextInput(agentFollowUp: false, now: now)
                outbox.append(.fileDragOpenedSurface)
            }
        }
    }

    /// Drag session ended, or the hover tick saw the buttons up during a drag.
    mutating func fileDragEnded(now: Date) {
        isFileDropTargetingNotch = false
        if notchChatOpenedByFileDrag {
            if dragOpenedChatCloseDeadline == nil {
                dragOpenedChatCloseDeadline = now.addingTimeInterval(Self.dragCloseDelay)
            }
        } else if textInputOpenedByFileDrag, dragOpenedComposerCloseDeadline == nil {
            dragOpenedComposerCloseDeadline = now.addingTimeInterval(Self.dragCloseDelay)
        }
    }

    mutating func filesDropped(_ urls: [URL], now: Date) {
        if fileDragRoutesToChat {
            dragOpenedChatCloseDeadline = nil
            isFileDropTargetingNotch = false
            notchChatOpenedByFileDrag = false
            guard world.isAuthenticated, !urls.isEmpty else { return }
            pendingDroppedAttachmentURLs.append(contentsOf: urls)
            if !isNotchChatSessionOpen {
                openChatSession(via: .fileDrop, now: now)
                outbox.append(.fileDragOpenedSurface)
            } else if tabs.selected != .chat {
                tabs.select(.chat)
            }
        } else {
            dragOpenedComposerCloseDeadline = nil
            isFileDropTargetingNotch = false
            textInputOpenedByFileDrag = false
            guard world.isAuthenticated, !urls.isEmpty else { return }
            pendingDroppedAttachmentURLs.append(contentsOf: urls)
            if isResponseFollowUpDropTarget {
                outbox.append(.focusResponseFollowUpComposer)
            } else if !isTextInputActive {
                openTextInput(agentFollowUp: false, now: now)
                outbox.append(.fileDragOpenedSurface)
            }
        }
    }
}

// MARK: - Voice

public extension NotchPresenter {
    mutating func voiceStateChanged(to newState: NotchVoiceState, now: Date) {
        let oldState = lastObservedVoiceState
        lastObservedVoiceState = newState
        if newState == .listening { voiceTurnBeganWithListening = true }
        updateVoiceHold(from: oldState, to: newState, now: now)
        recompute(now: now)
    }

    private mutating func updateVoiceHold(from oldState: NotchVoiceState, to newState: NotchVoiceState, now: Date) {
        heldVoiceLiveEventClearDeadline = nil
        guard newState == .idle, oldState != .idle else {
            clearVoiceHold()
            return
        }
        if voiceTurnTerminationSuppressesNextHandoffHold {
            voiceTurnTerminationSuppressesNextHandoffHold = false
            clearVoiceHold()
            return
        }
        if presentation == .liveEvent(.morningSuggestions), oldState != .listening {
            clearVoiceHold()
            return
        }
        let hold: (event: NotchLiveEvent, duration: TimeInterval)
        switch oldState {
        case .listening: hold = (.activityThinking, 2.5)
        case .processing: hold = (.activityThinking, 30)
        case .responding: hold = (.activitySpeaking, 0.3)
        case .idle: return
        }
        let deadline = now.addingTimeInterval(hold.duration)
        heldVoiceLiveEvent = hold.event
        heldVoiceLiveEventDeadline = deadline
        heldVoiceLiveEventClearDeadline = deadline
    }

    private mutating func clearVoiceHold() {
        heldVoiceLiveEvent = nil
        heldVoiceLiveEventDeadline = nil
    }

    /// Ends a turn early.
    mutating func endVoiceTurnEarly(now: Date) {
        if lastObservedVoiceState != .idle { voiceTurnTerminationSuppressesNextHandoffHold = true }
        heldVoiceLiveEventClearDeadline = nil
        let hadHold = heldVoiceLiveEvent != nil
        clearVoiceHold()
        if hadHold { recompute(now: now) }
    }
}

// MARK: - Toasts and small setters

public extension NotchPresenter {
    /// Only for a count above 0. Sets the presentation directly, bypassing the resolver.
    mutating func queuedRegionCountChanged(_ count: Int, now: Date) {
        guard count > 0 else { return }
        publish(.liveEvent(.handoffQueued(count: count)), now: now)
        handoffToastCollapseDeadline = now.addingTimeInterval(Self.handoffQueuedToastDuration)
    }

    /// Sets the presentation directly, bypassing the resolver.
    mutating func handoffSent(to targetDisplayName: String, now: Date) {
        publish(.liveEvent(.handoffSent(targetDisplayName: targetDisplayName)), now: now)
        handoffToastCollapseDeadline = now.addingTimeInterval(Self.handoffSentToastDuration)
    }

    mutating func runningTaskCountChanged(_ count: Int, now: Date) {
        let working = count > 0
        guard working != lastObservedRestingMarkIsWorking else { return }
        lastObservedRestingMarkIsWorking = working
        recompute(now: now)
    }
}

// MARK: - Timers

public extension NotchPresenter {
    /// Fires every timer whose deadline has passed, oldest first.
    mutating func fireDueTimers(now: Date) {
        while let deadline = nextTimerDeadline, deadline <= now {
            fireTimer(at: deadline, now: now)
        }
    }

    private mutating func fireTimer(at deadline: Date, now: Date) {
        if peekRequestTimeoutDeadline == deadline {
            // A request that has seen hover outlives the timeout and ends on hover out.
            peekRequestTimeoutDeadline = nil
            if isNotchAgentPeekOpenRequested, !notchAgentPeekRequestSawHover {
                isNotchAgentPeekOpenRequested = false
                notchAgentPeekRequestSawHover = false
                recompute(now: now)
            }
        } else if handoffToastCollapseDeadline == deadline {
            handoffToastCollapseDeadline = nil
            recompute(now: now)
        } else if heldVoiceLiveEventClearDeadline == deadline {
            heldVoiceLiveEventClearDeadline = nil
            clearVoiceHold()
            recompute(now: now)
        } else if dragOpenedChatCloseDeadline == deadline {
            dragOpenedChatCloseDeadline = nil
            guard notchChatOpenedByFileDrag, isNotchChatSessionOpen else { return }
            notchChatOpenedByFileDrag = false
            if !notchChatComposerHasDraft { closeChatSession(reason: .dragAbandoned, now: now) }
        } else if dragOpenedComposerCloseDeadline == deadline {
            dragOpenedComposerCloseDeadline = nil
            guard textInputOpenedByFileDrag, isTextInputActive else { return }
            textInputOpenedByFileDrag = false
            outbox.append(.markTextComposerDismissFromSubmit)
            closeTextInput(now: now)
        }
    }
}

/// The skill ping under the notch.
public enum IntroSkillPingMotion {
    public static let addedStep: CGFloat = 0.09
    public static let addedCeiling: CGFloat = 0.42
    public static let removedStep: CGFloat = 0.1
    public static let removedFloor: CGFloat = -0.18
    public static let settleDelaySeconds = 0.85
    public static let settleSeconds = 1.05
    /// The bump itself animates with `spring(response 0.24, damping 0.76)`.
    public static let bumpResponse = 0.24
    public static let bumpDamping = 0.76
    /// The ping leaves this long after the last switch.
    public static let hideDelaySeconds = 5.0

    /// A skill added grows the ping a step, one removed shrinks it, within bounds.
    public static func bumpedScaleBias(_ bias: CGFloat, added: Bool) -> CGFloat {
        added ? min(addedCeiling, bias + addedStep) : max(removedFloor, bias - removedStep)
    }
}

public extension NotchPresenter {
    /// Show the ping and bump its size for a skill switched on or off.
    mutating func playIntroSkillPing(added: Bool) {
        introSkillPingActive = true
        introSkillPingScaleBias = IntroSkillPingMotion.bumpedScaleBias(introSkillPingScaleBias, added: added)
        introSkillPingWiggleToken += 1
    }

    mutating func settleIntroSkillPing() { introSkillPingScaleBias = 0 }

    /// The ping leaves and its size goes back.
    mutating func endIntroSkillPing() {
        introSkillPingActive = false
        introSkillPingScaleBias = 0
    }
}
