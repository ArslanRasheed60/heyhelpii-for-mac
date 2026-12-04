import CoreGraphics
import Foundation
import Testing
@testable import NotchCore

@Suite("Voice hold")
struct VoiceHoldTests {
    @Test(arguments: [
        (NotchVoiceState.listening, NotchLiveEvent.activityThinking, 2.5),
        (NotchVoiceState.processing, NotchLiveEvent.activityThinking, 30.0),
        (NotchVoiceState.responding, NotchLiveEvent.activitySpeaking, 0.3),
    ])
    func holdByOldState(old: NotchVoiceState, event: NotchLiveEvent, duration: TimeInterval) {
        var presenter = makePresenter()
        presenter.voiceStateChanged(to: old, now: t0)
        presenter.voiceStateChanged(to: .idle, now: at(1))
        #expect(presenter.heldVoiceLiveEvent == event)
        #expect(presenter.heldVoiceLiveEventDeadline == at(1 + duration))
        #expect(presenter.presentation == .liveEvent(event))
        #expect(presenter.lastResolverRow == .heldVoiceEvent)
        #expect(presenter.nextTimerDeadline == at(1 + duration))
    }

    @Test func releasingPushToTalkBridgesIntoThinking() {
        var presenter = makePresenter()
        presenter.voiceStateChanged(to: .listening, now: t0)
        #expect(presenter.presentation == .liveEvent(.activityListening))
        presenter.voiceStateChanged(to: .idle, now: at(0.5))
        #expect(presenter.presentation == .liveEvent(.activityThinking))
        presenter.voiceStateChanged(to: .processing, now: at(1))
        #expect(presenter.heldVoiceLiveEvent == nil)
        #expect(presenter.presentation == .liveEvent(.activityThinking))
        #expect(presenter.lastResolverRow == .processing)
    }

    @Test func timerClearsTheHoldAndRecomputes() {
        var presenter = makePresenter()
        presenter.voiceStateChanged(to: .responding, now: t0)
        presenter.voiceStateChanged(to: .idle, now: t0)
        presenter.fireDueTimers(now: at(0.29))
        #expect(presenter.heldVoiceLiveEvent == .activitySpeaking)
        #expect(presenter.presentation == .liveEvent(.activitySpeaking))
        presenter.fireDueTimers(now: at(0.3))
        #expect(presenter.heldVoiceLiveEvent == nil)
        #expect(presenter.heldVoiceLiveEventDeadline == nil)
        #expect(presenter.presentation == .idle)
        #expect(presenter.nextTimerDeadline == nil)
    }

    @Test func aLaterVoiceChangeCancelsTheClearTask() {
        var presenter = makePresenter()
        presenter.voiceStateChanged(to: .processing, now: t0)
        presenter.voiceStateChanged(to: .idle, now: t0)
        presenter.voiceStateChanged(to: .listening, now: at(1))
        #expect(presenter.heldVoiceLiveEvent == nil)
        #expect(presenter.heldVoiceLiveEventClearDeadline == nil)
    }

    @Test func noHoldWithoutATransitionToIdleFromActive() {
        var presenter = makePresenter()
        presenter.voiceStateChanged(to: .idle, now: t0)
        #expect(presenter.heldVoiceLiveEvent == nil)
        presenter.voiceStateChanged(to: .listening, now: t0)
        presenter.voiceStateChanged(to: .responding, now: t0)
        #expect(presenter.heldVoiceLiveEvent == nil)
    }

    @Test func suppressionFlagIsConsumedOnce() {
        var presenter = makePresenter()
        presenter.voiceStateChanged(to: .processing, now: t0)
        presenter.endVoiceTurnEarly(now: t0)
        #expect(presenter.voiceTurnTerminationSuppressesNextHandoffHold)
        presenter.voiceStateChanged(to: .idle, now: t0)
        #expect(!presenter.voiceTurnTerminationSuppressesNextHandoffHold)
        #expect(presenter.heldVoiceLiveEvent == nil)
        #expect(presenter.presentation == .idle)

        presenter.voiceStateChanged(to: .processing, now: t0)
        presenter.voiceStateChanged(to: .idle, now: t0)
        #expect(presenter.heldVoiceLiveEvent == .activityThinking)
    }

    @Test func endVoiceTurnEarlyClearsAnyHoldAndOnlySetsFlagWhileActive() {
        var presenter = makePresenter()
        presenter.voiceStateChanged(to: .processing, now: t0)
        presenter.voiceStateChanged(to: .idle, now: t0)
        #expect(presenter.presentation == .liveEvent(.activityThinking))
        presenter.endVoiceTurnEarly(now: t0)
        #expect(presenter.heldVoiceLiveEvent == nil)
        #expect(!presenter.voiceTurnTerminationSuppressesNextHandoffHold)
        #expect(presenter.presentation == .idle)
        #expect(presenter.nextTimerDeadline == nil)
    }

    @Test func morningExceptionUnlessOldStateWasListening() {
        var presenter = makePresenter()
        presenter.world.isMorningNoticeNarrating = true
        presenter.world.hasActiveMorningNotice = true
        presenter.world.hasMorningSuggestionsNotice = true
        presenter.voiceStateChanged(to: .responding, now: t0)
        #expect(presenter.presentation == .liveEvent(.morningSuggestions))
        presenter.voiceStateChanged(to: .idle, now: t0)
        #expect(presenter.heldVoiceLiveEvent == nil)

        presenter.voiceStateChanged(to: .listening, now: t0)
        #expect(presenter.presentation == .liveEvent(.activityListening))
        presenter.publish(.liveEvent(.morningSuggestions), now: t0)
        presenter.voiceStateChanged(to: .idle, now: t0)
        #expect(presenter.heldVoiceLiveEvent == .activityThinking)
    }

    @Test func listeningMarksTheTurnAndASentMessageClearsIt() {
        var presenter = makePresenter()
        #expect(presenter.voiceTurnBeganWithListening)
        presenter.noteMessageSent(now: t0)
        #expect(!presenter.voiceTurnBeganWithListening)
        presenter.voiceStateChanged(to: .listening, now: t0)
        #expect(presenter.voiceTurnBeganWithListening)
    }
}

@Suite("Hover setter")
struct HoverSetterTests {
    @Test func hapticOnFalseToTrueEdgeWhenExpansionIsAllowed() {
        var presenter = makePresenter()
        presenter.setHover(true, screen: 1, now: t0)
        #expect(presenter.takeEffects().contains(.hoverHaptic(patternRawValue: 2, performanceTimeRawValue: 1)))
        presenter.setHover(true, screen: 1, now: t0)
        #expect(!presenter.takeEffects().contains(.hoverHaptic(patternRawValue: 2, performanceTimeRawValue: 1)))
        presenter.setHover(false, screen: nil, now: t0)
        #expect(!presenter.takeEffects().contains(.hoverHaptic(patternRawValue: 2, performanceTimeRawValue: 1)))
    }

    @Test func noHapticWhenExpansionIsNotAllowedOrAlreadyPeek() {
        var card = makePresenter()
        card.world.learnedDictationWord = "w"
        card.setHover(true, screen: 1, now: t0)
        #expect(!card.takeEffects().contains(.hoverHaptic(patternRawValue: 2, performanceTimeRawValue: 1)))

        var peek = makePresenter()
        peek.setAgentPeekHeldOpen(true, now: t0)
        _ = peek.takeEffects()
        peek.setHover(true, screen: 1, now: t0)
        #expect(!peek.takeEffects().contains(.hoverHaptic(patternRawValue: 2, performanceTimeRawValue: 1)))
    }

    @Test func updatesHoveredScreen() {
        var presenter = makePresenter()
        presenter.setHover(true, screen: 7, now: t0)
        #expect(presenter.hoveredNotchScreen == 7)
        presenter.setHover(true, screen: nil, now: t0)
        #expect(presenter.hoveredNotchScreen == 7)
        presenter.setHover(false, screen: nil, now: t0)
        #expect(presenter.hoveredNotchScreen == nil)
    }

    @Test func ignoredPreSignWithoutWelcomeOnlyClearsHover() {
        var world = NotchCompanionSnapshot()
        world.isAuthenticated = false
        var presenter = makePresenter(world: world)
        presenter.setHover(true, screen: 1, now: t0)
        #expect(!presenter.hoveredOverNotch)

        presenter.hoveredOverNotch = true
        presenter.setHover(true, screen: 1, now: t0)
        #expect(!presenter.hoveredOverNotch)

        presenter.introHomeWelcomeActive = true
        presenter.setHover(true, screen: 1, now: t0)
        #expect(presenter.hoveredOverNotch)
    }

    @Test(arguments: 0..<7)
    func tutorialBlocksHover(term: Int) {
        var world = onboardedWorld()
        switch term {
        case 0: world.isOnboardingIntroActive = true
        case 1: world.isOnboardingIntroSequenceActive = true
        case 2: world.isOnboardingTourFlagSet = true
        case 3: world.isOnboardingTourSecondFlagSet = true
        case 4: world.isOnboardingRevealHoldingHome = true
        case 5: world.isOnboardingInterviewSendOffInProgress = true
        default: world.tutorialPhase = .running(.finale)
        }
        var presenter = makePresenter(world: world)
        presenter.setHover(true, screen: 1, now: t0)
        #expect(!presenter.hoveredOverNotch)
    }

    @Test func welcomeAutoPinClearsAfterHoverInThenOut() {
        var world = NotchCompanionSnapshot()
        world.isAuthenticated = false
        var presenter = makePresenter(world: world)
        presenter.introHomeWelcomeActive = true
        presenter.introHomeWelcomeAutoShownPin = true
        presenter.setHover(false, screen: nil, now: t0)
        #expect(presenter.introHomeWelcomeAutoShownPin)
        presenter.setHover(true, screen: 1, now: t0)
        #expect(presenter.introHomeWelcomeAutoShownPin)
        presenter.setHover(false, screen: nil, now: t0)
        #expect(!presenter.introHomeWelcomeAutoShownPin)
    }

    @Test func welcomeAutoPinStaysWhileHelpiiPeekIsActive() {
        var world = NotchCompanionSnapshot()
        world.isAuthenticated = false
        var presenter = makePresenter(world: world)
        presenter.introHomeWelcomeActive = true
        presenter.introHomeWelcomeAutoShownPin = true
        presenter.introHelpiiPeekActive = true
        presenter.setHover(true, screen: 1, now: t0)
        presenter.setHover(false, screen: nil, now: t0)
        #expect(presenter.introHomeWelcomeAutoShownPin)
    }

    @Test func hoverOutClearsSuppressOnlyPastTheRearmTime() {
        var presenter = makePresenter()
        presenter.suppressHoverExpandUntilNotchReentry = true
        presenter.hoverExpandRearmNotBefore = at(1)
        presenter.setHover(false, screen: nil, now: at(0.5))
        #expect(presenter.suppressHoverExpandUntilNotchReentry)
        presenter.setHover(false, screen: nil, now: at(1))
        #expect(presenter.suppressHoverExpandUntilNotchReentry) // strictly after
        presenter.setHover(false, screen: nil, now: at(1.01))
        #expect(!presenter.suppressHoverExpandUntilNotchReentry)
    }

    @Test func hoverInClearsManualPinDismissal() {
        var presenter = makePresenter()
        presenter.userManuallyDismissedOnboardingPin = true
        presenter.setHover(true, screen: 1, now: t0)
        #expect(!presenter.userManuallyDismissedOnboardingPin)
    }

    @Test func reportsHoverSuspensionForTheTextResponseCountdown() {
        var presenter = makePresenter()
        presenter.setHover(true, screen: 1, now: t0)
        #expect(presenter.takeEffects().last == .setTextResponseHoverSuspended(true))
        presenter.setHover(false, screen: nil, now: t0)
        #expect(presenter.takeEffects().last == .setTextResponseHoverSuspended(false))
    }

    @Test func hoverExpansionAllowedTerms() {
        var presenter = makePresenter()
        #expect(presenter.isHoverExpansionAllowed)
        presenter.suppressHoverExpandUntilNotchReentry = true
        #expect(!presenter.isHoverExpansionAllowed)

        presenter = makePresenter()
        presenter.world.hasModalWindow = true
        #expect(!presenter.isHoverExpansionAllowed)

        presenter = makePresenter()
        presenter.world.tutorialPhase = .running(.finale)
        #expect(!presenter.isHoverExpansionAllowed)

        presenter = makePresenter()
        presenter.isTextInputActive = true
        #expect(!presenter.isHoverExpansionAllowed)

        presenter = makePresenter()
        presenter.world.notchTextResponseInProgress = true
        #expect(!presenter.isHoverExpansionAllowed)
    }

    @Test(arguments: [0, 2, 3, 4, 5, 6, 7, 8, 9, 11, 12])
    func priorityCardSources(source: Int) {
        var world = onboardedWorld()
        switch source {
        case 0: world.hasSidecarLearningSuggestion = true
        case 2: world.isSpotifyVoiceTipActive = true
        case 3: world.meetingCountdown = NotchMeetingCountdown(title: "m", startsAt: t0, hasJoinAction: false)
        case 4: world.helpiiUpdate = HelpiiNotchUpdateSummary(railKey: "k", kind: .done)
        case 5: world.learnedDictationWord = "w"
        case 6: world.clipboardNoticeTitle = "c"
        case 7: world.mutedVoiceReplyNoticeTitle = "m"
        case 8: world.microphoneNotice = MicrophoneTroubleNotice(title: "t", subtitle: "s", showsMicrophoneSettingsAction: false)
        case 9: world.documentNotice = NotchDocumentAccessNotice(subtitle: "s", showsDontShowAgain: false)
        case 11: world.hasActiveMorningNotice = true
        default: world.tutorialPhase = .invitePresented
        }
        #expect(makePresenter(world: world).hasPriorityCard)
    }

    @Test func morningNoticeIsACardWhileVoiceIsIdleOrItNarrates() {
        var presenter = makePresenter()
        #expect(!presenter.hasPriorityCard)
        presenter.world.hasActiveMorningNotice = true
        #expect(presenter.hasPriorityCard)
        presenter.lastObservedVoiceState = .responding
        #expect(!presenter.hasPriorityCard)
        presenter.world.isMorningNoticeNarrating = true
        #expect(presenter.hasPriorityCard)
    }
}

@Suite("Peek request, dismiss and collapse")
struct PeekHoldTests {
    @Test func peekRequestOpensAndTimesOutAfterSixSeconds() {
        var presenter = makePresenter()
        presenter.suppressHoverExpandUntilNotchReentry = true
        presenter.requestPeekOpen(now: t0)
        #expect(presenter.isNotchAgentPeekOpenRequested)
        #expect(!presenter.notchAgentPeekRequestSawHover)
        #expect(!presenter.suppressHoverExpandUntilNotchReentry)
        #expect(presenter.presentation.isAgentPeek)
        #expect(presenter.peekRequestTimeoutDeadline == at(6))

        presenter.fireDueTimers(now: at(5.9))
        #expect(presenter.isNotchAgentPeekOpenRequested)
        presenter.fireDueTimers(now: at(6))
        #expect(!presenter.isNotchAgentPeekOpenRequested)
        #expect(presenter.presentation == .idle)
    }

    @Test func aRequestThatSawHoverOutlivesTheTimeoutAndEndsOnHoverOut() {
        var presenter = makePresenter()
        presenter.requestPeekOpen(now: t0)
        presenter.setHover(true, screen: 1, now: at(1))
        #expect(presenter.notchAgentPeekRequestSawHover)

        presenter.fireDueTimers(now: at(6))
        #expect(presenter.isNotchAgentPeekOpenRequested)

        presenter.setHover(false, screen: nil, now: at(7))
        #expect(!presenter.isNotchAgentPeekOpenRequested)
        #expect(!presenter.notchAgentPeekRequestSawHover)
        #expect(presenter.presentation == .idle)
    }

    @Test func aNewRequestCancelsTheOldTimeout() {
        var presenter = makePresenter()
        presenter.requestPeekOpen(now: t0)
        presenter.requestPeekOpen(now: at(4))
        #expect(presenter.peekRequestTimeoutDeadline == at(10))
        presenter.fireDueTimers(now: at(6))
        #expect(presenter.isNotchAgentPeekOpenRequested)
    }

    @Test func directOpenOnlyWhenAlreadyShowingPeek() {
        var closed = makePresenter()
        closed.openPeekDirectly()
        #expect(!closed.hoveredOverNotch)

        var open = makePresenter()
        open.requestPeekOpen(now: t0)
        open.suppressHoverExpandUntilNotchReentry = true
        open.openPeekDirectly()
        #expect(open.hoveredOverNotch)
        #expect(open.isNotchAgentPeekOpenRequested)
        #expect(open.notchAgentPeekRequestSawHover)
        #expect(!open.suppressHoverExpandUntilNotchReentry)
        #expect(open.peekRequestTimeoutDeadline == nil)
    }

    @Test func dismissWithPointerOnTheNotchSuppressesUntilItLeaves() {
        var presenter = makePresenter()
        presenter.setHover(true, screen: 1, now: t0)
        #expect(presenter.presentation.isAgentPeek)

        presenter.dismiss(now: at(1))
        #expect(presenter.suppressHoverExpandUntilNotchReentry)
        #expect(presenter.hoveredOverNotch) // does not clear hover
        #expect(presenter.presentation == .idle)

        presenter.setHover(false, screen: nil, now: at(2))
        #expect(!presenter.suppressHoverExpandUntilNotchReentry)
        presenter.setHover(true, screen: 1, now: at(3))
        #expect(presenter.presentation.isAgentPeek)
    }

    @Test func dismissWithPointerElsewhereClearsAnySuppression() {
        var presenter = makePresenter()
        presenter.suppressHoverExpandUntilNotchReentry = true
        presenter.dismiss(now: t0)
        #expect(!presenter.suppressHoverExpandUntilNotchReentry)
    }

    @Test func collapseClearsHoldsAndHover() {
        var presenter = makePresenter()
        presenter.setHover(true, screen: 1, now: t0)
        presenter.setAgentPeekHeldOpen(true, now: t0)
        presenter.requestPeekOpen(now: t0)
        presenter.collapse(now: at(1))
        #expect(!presenter.hoveredOverNotch)
        #expect(!presenter.isNotchAgentPeekHeldOpen)
        #expect(!presenter.isNotchAgentPeekOpenRequested)
        #expect(presenter.peekRequestTimeoutDeadline == nil)
        #expect(presenter.presentation == .idle)
    }

    @Test func collapseClearsTheVoiceKeep() {
        var presenter = makePresenter()
        presenter.setHover(true, screen: 1, now: t0)
        presenter.voiceStateChanged(to: .listening, now: t0)
        #expect(presenter.keepsOpenNotchThroughVoiceTurn)
        presenter.collapse(now: at(1))
        #expect(!presenter.keepsOpenNotchThroughVoiceTurn)
        #expect(presenter.presentation == .liveEvent(.activityListening))
    }

    @Test func collapseLeavesAnOpenDocumentForLater() {
        var presenter = makePresenter()
        presenter.setHover(true, screen: 1, now: t0)
        presenter.openDocument(path: "/doc.md", threadID: "t", now: t0)
        #expect(presenter.isNotchDocumentOpen)
        #expect(presenter.tabs.selected == .document)
        presenter.collapse(now: at(1))
        #expect(!presenter.isNotchDocumentOpen)
        #expect(presenter.presentation == .idle)
        #expect(presenter.tabs.rememberedPlace?.tab == .document)
        #expect(presenter.tabs.rememberedPlace?.document?.path == "/doc.md")
    }

    @Test func collapseClosesTheChatWithClickElsewhere() {
        var presenter = makePresenter()
        presenter.openChatSession(via: .doubleControl, now: t0)
        _ = presenter.takeEffects()
        presenter.notchChatComposerHasDraft = true
        presenter.notchChatComposerIsFocused = true
        presenter.pendingDroppedAttachmentURLs = [URL(fileURLWithPath: "/a")]
        presenter.collapse(now: at(1))
        #expect(!presenter.isNotchChatSessionOpen)
        #expect(!presenter.notchChatComposerHasDraft)
        #expect(!presenter.notchChatComposerIsFocused)
        #expect(presenter.pendingDroppedAttachmentURLs.isEmpty)
        #expect(presenter.takeEffects().contains(.chatSessionClosed(reason: .clickElsewhere)))
        #expect(presenter.presentation == .idle)
    }

    /// The answer moving onto the drawing closes the chat with `drawing_caption`.
    @Test func theDrawingCaptionClosesTheChat() {
        var presenter = makePresenter()
        presenter.openChatSession(via: .send, now: t0)
        _ = presenter.takeEffects()
        presenter.closeChatSession(reason: .drawingCaption, now: at(1))
        #expect(!presenter.isNotchChatSessionOpen)
        #expect(presenter.takeEffects().contains(.chatSessionClosed(reason: .drawingCaption)))
        #expect(NotchChatSessionCloseReason.drawingCaption.rawValue == "drawing_caption")
    }

    @Test func collapseDuringATypedAnswerFoldsTheChatToCaptions() {
        var responding = makePresenter()
        responding.openChatSession(via: .doubleControl, now: t0)
        _ = responding.takeEffects()
        responding.world.notchTextResponseInProgress = true
        responding.collapse(now: at(1))
        #expect(!responding.isNotchChatSessionOpen)
        let effects = responding.takeEffects()
        #expect(effects.contains(.chatSessionClosed(reason: .clickElsewhereDuringAnswer)))
        #expect(effects.contains(.answerFoldedToCaptions))

        var typedVoice = makePresenter()
        typedVoice.openChatSession(via: .doubleControl, now: t0)
        typedVoice.noteMessageSent(now: t0)
        typedVoice.voiceStateChanged(to: .processing, now: t0)
        typedVoice.collapse(now: at(1))
        #expect(!typedVoice.isNotchChatSessionOpen)
        #expect(typedVoice.takeEffects().contains(.answerFoldedToCaptions))

        // A voice-led turn does not keep it.
        var voiceLed = makePresenter()
        voiceLed.openChatSession(via: .doubleControl, now: t0)
        voiceLed.voiceStateChanged(to: .listening, now: t0)
        voiceLed.voiceStateChanged(to: .processing, now: t0)
        voiceLed.collapse(now: at(1))
        #expect(!voiceLed.isNotchChatSessionOpen)
    }

    @Test func notchFoldedAwayResetsAndSuppressesForOneSecond() {
        var presenter = makePresenter()
        presenter.openChatSession(via: .chatTab, now: t0)
        presenter.setHover(true, screen: 1, now: t0)
        _ = presenter.takeEffects()
        presenter.notchFoldedAway(now: at(5))
        #expect(!presenter.isNotchChatSessionOpen)
        #expect(!presenter.hoveredOverNotch)
        #expect(presenter.suppressHoverExpandUntilNotchReentry)
        #expect(presenter.hoverExpandRearmNotBefore == at(6))
        let effects = presenter.takeEffects()
        #expect(effects.contains(.chatSessionClosed(reason: .notchFolded)))
        #expect(effects.contains(.edgePanelNotchFolded(reason: "the notch folded away")))
    }

    @Test func notchFoldedAwayOutsidePeekOnlyTellsTheEdgePanel() {
        var presenter = makePresenter()
        presenter.notchFoldedAway(now: t0)
        #expect(!presenter.suppressHoverExpandUntilNotchReentry)
        #expect(presenter.takeEffects() == [.edgePanelNotchFolded(reason: "the notch folded away")])
    }

    @Test func showPanelOnlyWhenNotReady() {
        var ready = makePresenter()
        let openedWhenReady = ready.showPanelForOnboarding(now: t0)
        #expect(!openedWhenReady)
        #expect(!ready.hoveredOverNotch)

        var world = onboardedWorld()
        world.permissionsGranted = false
        var notReady = makePresenter(world: world)
        notReady.userManuallyDismissedOnboardingPin = true
        let opened = notReady.showPanelForOnboarding(now: t0)
        #expect(opened)
        #expect(notReady.hoveredOverNotch)
        #expect(!notReady.userManuallyDismissedOnboardingPin)
    }
}

@Suite("Dismiss rearm")
struct DismissRearmTests {
    fileprivate struct Card: CustomTestStringConvertible, Sendable {
        let event: NotchLiveEvent
        let configure: @Sendable (inout NotchPresenter, Bool) -> Void
        var testDescription: String { "tag \(event.tag)" }
    }

    fileprivate static let cards: [Card] = [
        Card(event: .dictionaryWordLearned(word: "w")) { p, on in p.world.learnedDictationWord = on ? "w" : nil },
        Card(event: .dictationCopiedToClipboard(title: "c")) { p, on in p.world.clipboardNoticeTitle = on ? "c" : nil },
        Card(event: .voiceReplyMutedCopiedToClipboard(title: "m")) { p, on in p.world.mutedVoiceReplyNoticeTitle = on ? "m" : nil },
        Card(event: .microphoneTrouble(title: "t", subtitle: "s", showsSettingsAction: false)) { p, on in
            p.world.microphoneNotice = on ? MicrophoneTroubleNotice(title: "t", subtitle: "s", showsMicrophoneSettingsAction: false) : nil
        },
        Card(event: .documentFolderAccessDenied(subtitle: "s", showsDontShowAgain: false)) { p, on in
            p.world.documentNotice = on ? NotchDocumentAccessNotice(subtitle: "s", showsDontShowAgain: false) : nil
        },
        Card(event: .meetingCountdown(title: "m", startsAt: t0, hasJoinAction: false)) { p, on in
            p.world.meetingCountdown = on ? NotchMeetingCountdown(title: "m", startsAt: t0, hasJoinAction: false) : nil
        },
        Card(event: .helpiiUpdate(railKey: "k", kind: .done)) { p, on in
            p.world.helpiiUpdate = on ? HelpiiNotchUpdateSummary(railKey: "k", kind: .done) : nil
        },
        Card(event: .helpiiDriveConsent(id: UUID(uuidString: "00000000-0000-0000-0000-000000000002")!)) { p, on in
            p.world.driveConsentID = on ? UUID(uuidString: "00000000-0000-0000-0000-000000000002")! : nil
        },
        Card(event: .sidecarLearningSuggestion) { p, on in p.world.hasSidecarLearningSuggestion = on },
        Card(event: .spotifyVoiceTip) { p, on in p.world.isSpotifyVoiceTipActive = on },
        Card(event: .onboardingTutorialInvite) { p, on in p.world.tutorialPhase = on ? .invitePresented : .inactive },
        Card(event: .morningSuggestions) { p, on in
            p.world.hasMorningSuggestionsNotice = on
            p.world.isMorningNoticeNarrating = on
            p.world.hasActiveMorningNotice = on
        },
    ]

    /// Narration alone is no priority card.
    @Test func narrationWithoutAnActiveNoticeDoesNotBlockHover() {
        var presenter = makePresenter()
        presenter.hoveredOverNotch = true
        presenter.world.hasMorningSuggestionsNotice = true
        presenter.world.isMorningNoticeNarrating = true
        presenter.recompute(now: t0)
        #expect(presenter.presentation.isAgentPeek)
    }

    @Test func coversExactlyTheContractTags() {
        let tags = Set(Self.cards.map(\.event.tag))
        #expect(tags == Set([5, 6, 7, 8, 9, 0xb, 0xc, 0xd, 0x18, 0x19, 0x1b, 0x1c]))
    }

    @Test(arguments: cards)
    fileprivate func aCardDisappearingUnderThePointerSuppressesHover(card: Card) {
        var presenter = makePresenter()
        presenter.hoveredOverNotch = true
        card.configure(&presenter, true)
        presenter.recompute(now: t0)
        #expect(presenter.presentation == .liveEvent(card.event))
        #expect(!presenter.suppressHoverExpandUntilNotchReentry)

        card.configure(&presenter, false)
        presenter.recompute(now: at(3))
        #expect(presenter.suppressHoverExpandUntilNotchReentry)
        #expect(presenter.hoverExpandRearmNotBefore == at(4))
        #expect(!presenter.presentation.isAgentPeek)
    }

    @Test func eventsOutsideTheListDoNotRearm() {
        var presenter = makePresenter()
        for event in [
            NotchLiveEvent.activityThinking, .handoffSent(targetDisplayName: "n"), .restingMark(isCursorDocked: false),
            .onboardingTutorialResume(showsContinueButton: true), .helpiiDriving, .skillPinned(count: 1), .agentPeekDefault,
        ] {
            presenter.publish(.liveEvent(event), now: t0)
            presenter.recompute(now: t0)
            #expect(!presenter.suppressHoverExpandUntilNotchReentry)
            presenter.publish(.idle, now: t0)
        }
    }

    @Test func rearmClearsSuppressAndHoverPastTheTime() {
        var presenter = makePresenter()
        presenter.hoveredOverNotch = true
        presenter.suppressHoverExpandUntilNotchReentry = true
        presenter.hoverExpandRearmNotBefore = at(1)
        presenter.rearmHoverIfDue(now: at(0.5))
        #expect(presenter.suppressHoverExpandUntilNotchReentry)
        #expect(presenter.hoveredOverNotch)
        presenter.rearmHoverIfDue(now: at(1.01))
        #expect(!presenter.suppressHoverExpandUntilNotchReentry)
        #expect(!presenter.hoveredOverNotch)
    }
}

@Suite("Handoff and connected toasts")
struct ToastTests {
    @Test func queuedToastSetsThePresentationDirectlyForOnePointFourSeconds() {
        var presenter = makePresenter()
        presenter.queuedRegionCountChanged(2, now: t0)
        #expect(presenter.presentation == .liveEvent(.handoffQueued(count: 2)))
        #expect(presenter.handoffToastCollapseDeadline == at(1.4))
        presenter.fireDueTimers(now: at(1.39))
        #expect(presenter.presentation == .liveEvent(.handoffQueued(count: 2)))
        presenter.fireDueTimers(now: at(1.4))
        #expect(presenter.presentation == .idle)
    }

    @Test func queuedToastNeedsACountAboveZero() {
        var presenter = makePresenter()
        presenter.queuedRegionCountChanged(0, now: t0)
        #expect(presenter.presentation == .idle)
        #expect(presenter.handoffToastCollapseDeadline == nil)
    }

    @Test func sentToastIsOnePointFiveSecondsAndReplacesTheQueuedOne() {
        var presenter = makePresenter()
        presenter.queuedRegionCountChanged(1, now: t0)
        presenter.handoffSent(to: "Notes", now: at(1))
        #expect(presenter.presentation == .liveEvent(.handoffSent(targetDisplayName: "Notes")))
        #expect(presenter.handoffToastCollapseDeadline == at(2.5))
        presenter.fireDueTimers(now: at(1.4))
        #expect(presenter.presentation == .liveEvent(.handoffSent(targetDisplayName: "Notes")))
        presenter.fireDueTimers(now: at(2.5))
        #expect(presenter.presentation == .idle)
    }
}

@Suite("Chat, composer and dictation")
struct SessionTests {
    @Test func openingChatEndsTheComposerAndSelectsChat() {
        var presenter = makePresenter()
        presenter.openTextInput(agentFollowUp: true, now: t0)
        _ = presenter.takeEffects()
        presenter.isNotchDocumentOpen = true
        presenter.openChatSession(via: .composerClick, now: t0)
        #expect(!presenter.isTextInputActive)
        #expect(!presenter.isNotchDocumentOpen)
        #expect(presenter.isNotchChatSessionOpen)
        #expect(presenter.tabs.selected == .chat)
        #expect(presenter.isChatTabSessionOpen)
        #expect(presenter.tabs.composerFocusRequestID == 1)
        let effects = presenter.takeEffects()
        #expect(effects.contains(.markTextComposerDismissFromSubmit))
        #expect(effects.contains(.chatSessionOpened(via: .composerClick, notchWasOpen: false)))
        #expect(presenter.presentation.isAgentPeek)
    }

    @Test func openingAnOpenSessionDoesNotReportAgain() {
        var presenter = makePresenter()
        presenter.openChatSession(via: .chatTab, now: t0)
        _ = presenter.takeEffects()
        presenter.openChatSession(via: .send, now: t0)
        #expect(!presenter.takeEffects().contains { if case .chatSessionOpened = $0 { return true } else { return false } })
    }

    @Test func closeSessionSetsSuppressFromHoverThenClearsHover() {
        var presenter = makePresenter()
        presenter.openChatSession(via: .doubleControl, now: t0)
        presenter.setHover(true, screen: 1, now: t0)
        presenter.closeChatSession(reason: .doubleControl, now: at(1))
        #expect(presenter.suppressHoverExpandUntilNotchReentry)
        #expect(!presenter.hoveredOverNotch)
        #expect(presenter.presentation == .idle)
    }

    @Test func leavingTheChatTabEndsTheSessionExceptForTheDocument() {
        var presenter = makePresenter()
        presenter.openChatSession(via: .doubleControl, now: t0)
        presenter.tabs.select(.document)
        presenter.selectedTabChangedEndChatIfNeeded(isHistoryBusy: false, now: t0)
        #expect(presenter.isNotchChatSessionOpen)
        presenter.tabs.select(.home)
        presenter.selectedTabChangedEndChatIfNeeded(isHistoryBusy: true, now: t0)
        #expect(presenter.isNotchChatSessionOpen)
        _ = presenter.takeEffects()
        presenter.selectedTabChangedEndChatIfNeeded(isHistoryBusy: false, now: t0)
        #expect(!presenter.isNotchChatSessionOpen)
        #expect(presenter.takeEffects().contains(.chatSessionClosed(reason: .leftChatTab)))
    }

    @Test func textInputOpenAndClose() {
        var presenter = makePresenter()
        presenter.openTextInput(agentFollowUp: false, now: t0)
        #expect(presenter.isTextInputActive)
        #expect(presenter.presentation == .textInput)
        let opened = presenter.takeEffects()
        #expect(opened.contains(.dismissTextResponse))
        #expect(opened.contains(.textInputPresentedChanged(true)))

        // Already open: the follow-up flag only ever turns on.
        presenter.openTextInput(agentFollowUp: true, now: t0)
        #expect(presenter.isTextInputAgentFollowUp)
        presenter.openTextInput(agentFollowUp: false, now: t0)
        #expect(presenter.isTextInputAgentFollowUp)

        presenter.textInputExtraLineCount = 3
        presenter.textInputAttachmentCount = 2
        presenter.closeTextInput(now: t0)
        #expect(!presenter.isTextInputActive)
        #expect(!presenter.isTextInputAgentFollowUp)
        #expect(presenter.textInputExtraLineCount == 0)
        #expect(presenter.textInputAttachmentCount == 0)
        #expect(presenter.presentation == .idle)
    }

    @Test func closingTheComposerUnderThePointerSuppressesHover() {
        var presenter = makePresenter()
        presenter.hoveredOverNotch = true
        presenter.openTextInput(agentFollowUp: false, now: t0)
        presenter.closeTextInput(now: t0)
        #expect(presenter.suppressHoverExpandUntilNotchReentry)
        #expect(presenter.presentation == .idle)
    }

    @Test func dictationStatusEmptyMeansNil() {
        var presenter = makePresenter()
        presenter.setDictationStatus(label: "Dictating", isRecording: true, now: t0)
        #expect(presenter.presentation == .liveEvent(.dictation(label: "Dictating", isRecording: true)))
        presenter.setDictationStatus(label: "Transcribing", isRecording: false, now: t0)
        #expect(presenter.presentation == .liveEvent(.dictation(label: "Transcribing", isRecording: false)))
        presenter.setDictationStatus(label: "", isRecording: false, now: t0)
        #expect(presenter.dictationLabel == nil)
        #expect(presenter.presentation == .idle)
    }

    @Test func documentOpenClearsSuppressAndCloseReleases() {
        var presenter = makePresenter()
        presenter.suppressHoverExpandUntilNotchReentry = true
        presenter.openDocument(path: "/d", threadID: nil, now: t0)
        #expect(!presenter.suppressHoverExpandUntilNotchReentry)
        #expect(presenter.presentation.isAgentPeek)
        presenter.closeDocument(now: t0)
        #expect(!presenter.isNotchDocumentOpen)
        #expect(presenter.presentation == .idle)
    }

    @Test func openFullReplyRequestsThePeek() {
        var presenter = makePresenter()
        presenter.openFullReply(entryID: "e", source: .showMore, now: t0)
        #expect(presenter.isNotchAgentPeekOpenRequested)
        #expect(presenter.tabs.expandedReplyEntryID == "e")
        #expect(presenter.tabs.selected == .chat)
        #expect(presenter.presentation.isAgentPeek)
    }

    @Test func runningTaskCountDrivesTheRestingMark() {
        var presenter = makePresenter()
        presenter.runningTaskCountChanged(1, now: t0)
        #expect(presenter.lastObservedRestingMarkIsWorking)
        #expect(presenter.presentation == .liveEvent(.restingMark(isCursorDocked: false)))
        presenter.runningTaskCountChanged(0, now: t0)
        #expect(presenter.presentation == .idle)
    }
}

@Suite("File drags")
struct FileDragTests {
    @Test func dragOntoOnboardedNotchOpensChatAndClosesAfterAbandon() {
        var presenter = makePresenter()
        presenter.fileDragEntered(now: t0)
        #expect(presenter.isFileDropTargetingNotch)
        #expect(presenter.notchChatOpenedByFileDrag)
        #expect(presenter.isNotchChatSessionOpen)
        #expect(presenter.notchChatSessionOpenedVia == .fileDrag)

        presenter.fileDragEnded(now: at(1))
        #expect(!presenter.isFileDropTargetingNotch)
        #expect(presenter.dragOpenedChatCloseDeadline == at(1.9))

        _ = presenter.takeEffects()
        presenter.fireDueTimers(now: at(1.9))
        #expect(!presenter.isNotchChatSessionOpen)
        #expect(presenter.takeEffects().contains(.chatSessionClosed(reason: .dragAbandoned)))
    }

    @Test func aDraftKeepsTheDragOpenedChat() {
        var presenter = makePresenter()
        presenter.fileDragEntered(now: t0)
        presenter.notchChatComposerHasDraft = true
        presenter.fileDragEnded(now: t0)
        presenter.fireDueTimers(now: at(0.9))
        #expect(presenter.isNotchChatSessionOpen)
        #expect(!presenter.notchChatOpenedByFileDrag)
    }

    @Test func dragDuringOnboardingOpensTheComposerAndClosesIt() {
        var world = onboardedWorld()
        world.tutorialPhase = .running(.finale)
        var presenter = makePresenter(world: world)
        presenter.fileDragEntered(now: t0)
        #expect(presenter.textInputOpenedByFileDrag)
        #expect(presenter.isTextInputActive)

        presenter.fileDragEnded(now: at(1))
        #expect(presenter.dragOpenedComposerCloseDeadline == at(1.9))
        _ = presenter.takeEffects()
        presenter.fireDueTimers(now: at(1.9))
        #expect(!presenter.isTextInputActive)
        #expect(!presenter.textInputOpenedByFileDrag)
        #expect(presenter.takeEffects().contains(.markTextComposerDismissFromSubmit))
    }

    @Test func aSecondEndDoesNotRestartTheCloseTimer() {
        var presenter = makePresenter()
        presenter.fileDragEntered(now: t0)
        presenter.fileDragEnded(now: at(1))
        presenter.fileDragEnded(now: at(1.5))
        #expect(presenter.dragOpenedChatCloseDeadline == at(1.9))
    }

    @Test func draggingBackCancelsTheCloseTimer() {
        var presenter = makePresenter()
        presenter.fileDragEntered(now: t0)
        presenter.fileDragEnded(now: at(1))
        presenter.fileDragEntered(now: at(1.2))
        #expect(presenter.dragOpenedChatCloseDeadline == nil)
    }

    @Test func dropQueuesURLsAndOpensChat() {
        let url = URL(fileURLWithPath: "/tmp/a.png")
        var presenter = makePresenter()
        presenter.filesDropped([url], now: t0)
        #expect(presenter.pendingDroppedAttachmentURLs == [url])
        #expect(presenter.isNotchChatSessionOpen)
        #expect(presenter.notchChatSessionOpenedVia == .fileDrop)
    }

    @Test func dropOntoAFinishedResponseGoesToItsComposer() {
        var world = onboardedWorld()
        world.tutorialPhase = .running(.finale)
        world.notchTextResponseInProgress = true
        world.notchTextResponseStreamingText = "done"
        world.notchTextResponseHasFinishedStreaming = true
        var presenter = makePresenter(world: world)
        presenter.recompute(now: t0)
        #expect(presenter.presentation == .textResponse)
        _ = presenter.takeEffects()
        presenter.filesDropped([URL(fileURLWithPath: "/a")], now: t0)
        #expect(presenter.takeEffects().contains(.focusResponseFollowUpComposer))
        #expect(!presenter.isTextInputActive)
    }

    @Test func dropNeedsAuthenticationAndURLs() {
        var world = onboardedWorld()
        world.isAuthenticated = false
        var presenter = makePresenter(world: world)
        presenter.filesDropped([URL(fileURLWithPath: "/a")], now: t0)
        #expect(presenter.pendingDroppedAttachmentURLs.isEmpty)

        var empty = makePresenter()
        empty.filesDropped([], now: t0)
        #expect(!empty.isNotchChatSessionOpen)
    }
}

@Suite struct OutsideClickFoldTests {
    @Test func anOutsideClickFoldsAChatWhoseAnswerIsComing() {
        var shell = makeShell()
        shell.presenter.openChatSession(via: .doubleControl, now: t0)
        _ = shell.presenter.takeEffects()
        _ = shell.takeCommands(now: t0)
        shell.presenter.world.notchTextResponseInProgress = true
        shell.outsideMouseDown(at: CGPoint(x: 5, y: 500), now: at(1))
        #expect(!shell.presenter.isNotchChatSessionOpen)
        #expect(shell.takeCommands(now: at(1)).contains(.presenter(.answerFoldedToCaptions)))
    }

    @Test func anAnswerOutsideAChatStillHoldsAgainstOutsideClicks() {
        var shell = makeShell()
        shell.presenter.world.notchTextResponseInProgress = true
        shell.outsideMouseDown(at: CGPoint(x: 5, y: 500), now: at(1))
        #expect(!shell.takeCommands(now: at(1)).contains(.presenter(.answerFoldedToCaptions)))
    }
}

/// The shell runs the presenter's end-chat rule whenever the selected tab changes.
@Suite struct LeaveChatTabTests {
    @Test func leavingChatForHomeEndsTheSession() {
        var shell = makeShell()
        shell.presenter.openChatSession(via: .doubleControl, now: t0)
        shell.presenter.tabs.select(.chat)
        _ = shell.takeCommands(now: t0)
        #expect(shell.presenter.isNotchChatSessionOpen)
        shell.presenter.tabs.select(.home)
        let commands = shell.takeCommands(now: t0)
        #expect(!shell.presenter.isNotchChatSessionOpen)
        #expect(commands.contains(.presenter(.chatSessionClosed(reason: .leftChatTab))))
    }

    @Test func theDocumentTabOrABusyChatKeepsItOpen() {
        var shell = makeShell()
        shell.presenter.openChatSession(via: .doubleControl, now: t0)
        shell.presenter.tabs.select(.chat)
        _ = shell.takeCommands(now: t0)
        shell.presenter.tabs.select(.document)
        _ = shell.takeCommands(now: t0)
        #expect(shell.presenter.isNotchChatSessionOpen)
        shell.presenter.world.isChatHistoryBusy = true
        shell.presenter.tabs.select(.settings)
        _ = shell.takeCommands(now: t0)
        #expect(shell.presenter.isNotchChatSessionOpen)
    }
}

/// Every 0.75 s the hover tick asks which display shows a full-screen app; on that display the ambient notch is hidden
/// and its hit frame shrinks to the closed notch.
@Suite struct FullscreenHostTests {
    private func tick(_ shell: inout NotchShell, at seconds: TimeInterval, host: NotchDisplayIdentifier?, probes: inout Int) -> [NotchShellCommand] {
        shell.hoverTick(now: at(seconds), pressedMouseButtons: 0, currentPanelFrames: [:]) {
            probes += 1
            return host
        }
        return shell.takeCommands(now: at(seconds))
    }

    @Test func theHostDisplayHidesTheRestingNotchUntilItLeaves() {
        var shell = makeShell()
        var probes = 0
        let first = tick(&shell, at: 1, host: 1, probes: &probes)
        #expect(first.contains(.window(.postFullscreenHostDisplayChanged)))
        #expect(shell.windows.instances[1]?.panelState.isSuppressedForFullscreen == true)
        let closed = NotchGeometry.closedSize(for: notchedScreen())
        #expect(shell.windows.instances[1]?.lastAppliedFrame.size == closed)

        // Not due yet: no probe within 0.75 s.
        _ = tick(&shell, at: 1.5, host: nil, probes: &probes)
        #expect(probes == 1)
        #expect(shell.windows.instances[1]?.panelState.isSuppressedForFullscreen == true)

        let left = tick(&shell, at: 1.75, host: nil, probes: &probes)
        #expect(probes == 2)
        #expect(left.contains(.window(.postFullscreenHostDisplayChanged)))
        #expect(shell.windows.instances[1]?.panelState.isSuppressedForFullscreen == false)
    }

    @Test func anOpenSurfaceStillShowsOverAFullScreenApp() {
        var shell = makeShell()
        var probes = 0
        shell.presenter.openChatSession(via: .doubleControl, now: t0)
        _ = shell.takeCommands(now: t0)
        _ = tick(&shell, at: 1, host: 1, probes: &probes)
        #expect(shell.windows.cachedFullscreenHostDisplayIdentifier == 1)
        #expect(shell.windows.instances[1]?.panelState.isSuppressedForFullscreen == false)
    }

    @Test func anotherDisplaysFullScreenAppLeavesThisOneAlone() {
        var shell = makeShell()
        var probes = 0
        _ = tick(&shell, at: 1, host: 9, probes: &probes)
        #expect(shell.windows.instances[1]?.panelState.isSuppressedForFullscreen == false)
    }
}

@Suite struct ToolStatusStreamStateTests {
    @Test func searchingShowsUntilTheNextStatus() {
        var state = NotchToolStatusStreamState()
        #expect(state.label == nil)
        state.apply(status: "searching")
        #expect(state.isSearchingTheWeb)
        #expect(state.label == "Searching the web…")
        state.apply(status: "")
        #expect(!state.isSearchingTheWeb)
        #expect(state.label == nil)
    }

    /// `tool:` and `tool_done:` only touch the running tool; the search flag stays.
    @Test func toolStatusesKeepTheSearchFlag() {
        var state = NotchToolStatusStreamState()
        state.apply(status: "searching")
        state.apply(status: "tool:capture_screen")
        #expect(state.isSearchingTheWeb)
        #expect(state.runningToolName == "capture_screen")
        #expect(state.label == "Searching the web…")
        state.apply(status: "tool_done:open_url")
        #expect(state.runningToolName == "capture_screen")
        state.apply(status: "tool_done:capture_screen")
        #expect(state.runningToolName == nil)
        state.apply(status: "tool:capture_screen")
        state.apply(status: "writing")
        #expect(state.label == "Looking at your screen…")
    }

    @Test func searchingComesBeforeTheRunningTool() {
        #expect(NotchToolStatus.streamLabel(isWebSearchActive: true, toolName: "capture_screen") == "Searching the web…")
    }
}

@Suite struct MutedReplyCountdownTests {
    @Test func tenSecondsInTenthsPausedByHover() {
        var countdown = NotchMutedReplyCountdown()
        #expect(countdown.remaining == 10 && countdown.progress == 1)
        for _ in 0..<50 {
            let finished = countdown.tick(isHovered: false)
            #expect(!finished)
        }
        #expect(abs(countdown.remaining - 5) < 1e-9)
        for _ in 0..<30 {
            let finished = countdown.tick(isHovered: true)
            #expect(!finished)
        }
        #expect(abs(countdown.remaining - 5) < 1e-9)
        var finished = false
        var steps = 0
        while !finished { finished = countdown.tick(isHovered: false); steps += 1 }
        #expect((49...51).contains(steps))
        #expect(countdown.remaining == 0)
    }
}

@Suite struct MeetingActionTitleTests {
    @Test func eachKindHasItsTitle() {
        #expect(NotchMeetingActionKind.join.title == "Join")
        #expect(NotchMeetingActionKind.open.title == "Open")
        #expect(NotchMeetingActionKind.directions.title == "Get directions")
    }
}

/// The morning card's constellation.
@Suite struct MorningConstellationTests {
    @Test func threeFacesWithTheCenterOnTop() {
        let faces = MorningHelpiiConstellation.faces
        #expect(faces.map(\.character) == [.left, .right, .center])
        #expect(faces.map(\.size) == [88, 86, 120])
        #expect(faces.map(\.offset) == [CGSize(width: -64, height: -5), CGSize(width: 64, height: -6), CGSize(width: 0, height: 4)])
        #expect(faces.map(\.tilt) == [-9, 8, -2])
        #expect(faces.map(\.delay) == [0, 0.12, 0.24])
        #expect(faces.map(\.duration) == [3.2, 3.7, 3.4])
        #expect(MorningHelpiiConstellation.canvas == CGSize(width: 260, height: 94))
        #expect(MorningHelpiiConstellation.heightFactor == 0.74 && MorningHelpiiConstellation.arrivalScale == 0.84 && MorningHelpiiConstellation.arrivalLift == -14)
    }

    /// The pointer in the face's own turned frame, in half-sizes.
    @Test func gazeFollowsThePointerInTheFacesFrame() {
        let center = MorningHelpiiConstellation.faces[2]
        #expect(MorningHelpiiConstellation.gazeTarget(pointer: nil, face: center) == nil)
        // Right over the center face: nothing to look at.
        let over = MorningHelpiiConstellation.gazeTarget(pointer: CGPoint(x: 130, y: 51), face: center)!
        #expect(abs(over.x) < 1e-9 && abs(over.y) < 1e-9)
        // 60 to its right is one half-size away, turned by its -2° tilt.
        let right = MorningHelpiiConstellation.gazeTarget(pointer: CGPoint(x: 190, y: 51), face: center)!
        #expect(abs(right.x - cos(-2 * Double.pi / 180)) < 1e-9)
        #expect(abs(right.y - -sin(-2 * Double.pi / 180)) < 1e-9)
        let left = MorningHelpiiConstellation.faces[0]
        let far = MorningHelpiiConstellation.gazeTarget(pointer: CGPoint(x: 260, y: 0), face: left)!
        #expect(far.x > 3)  // not clamped here
    }

    @Test func theGreetingScript() {
        let script = MorningHelpiiConstellation.greetingScript
        #expect(script.map(\.beat) == [.centerBlink, .waiting, .lookLeft, .leftLooksBack, .leftBlink, .leftLooksBack, .lookRight, .rightLooksBack, .rightBlink, .rightLooksBack, .settle])
        #expect(script.map(\.seconds) == [0.13, 0.22, 0.36, 0.25, 0.12, 0.55, 0.40, 0.28, 0.14, 0.60, 0.45])
        #expect(MorningHelpiiConstellation.greetingLeadIn == 1 && MorningHelpiiConstellation.greetingJitter == 0.9...1.1)
        #expect(MorningHelpiiConstellation.startsGreeting(hasPointer: false, isStill: false, hasStarted: false))
        #expect(!MorningHelpiiConstellation.startsGreeting(hasPointer: true, isStill: false, hasStarted: false))
        #expect(!MorningHelpiiConstellation.startsGreeting(hasPointer: false, isStill: true, hasStarted: false))
        #expect(!MorningHelpiiConstellation.startsGreeting(hasPointer: false, isStill: false, hasStarted: true))
    }

    @Test func eachBeatMovesTheRightEyes() {
        typealias C = MorningHelpiiConstellation
        #expect(C.eyeOverride(beat: nil, character: .center) == nil)
        #expect(C.eyeOverride(beat: .centerBlink, character: .center) == MorningHelpiiEyeOverride(gaze: .zero, isBlinking: true))
        #expect(C.eyeOverride(beat: .centerBlink, character: .left) == nil)
        #expect(C.eyeOverride(beat: .lookLeft, character: .center)?.gaze == CGPoint(x: -1, y: -0.3))
        #expect(C.eyeOverride(beat: .lookLeft, character: .left) == nil)
        #expect(C.eyeOverride(beat: .leftLooksBack, character: .left) == MorningHelpiiEyeOverride(gaze: CGPoint(x: 1, y: 0.3), isBlinking: false))
        #expect(C.eyeOverride(beat: .leftBlink, character: .left)?.isBlinking == true)
        #expect(C.eyeOverride(beat: .leftBlink, character: .center) == MorningHelpiiEyeOverride(gaze: CGPoint(x: -1, y: -0.3), isBlinking: false))
        #expect(C.eyeOverride(beat: .lookRight, character: .center)?.gaze == CGPoint(x: 1, y: -0.3))
        #expect(C.eyeOverride(beat: .rightLooksBack, character: .right) == MorningHelpiiEyeOverride(gaze: CGPoint(x: -1, y: 0.3), isBlinking: false))
        #expect(C.eyeOverride(beat: .rightBlink, character: .right)?.isBlinking == true)
        #expect(C.eyeOverride(beat: .rightBlink, character: .left) == nil)
        for character in MorningHelpiiCharacter.allCases {
            #expect(C.eyeOverride(beat: .waiting, character: character) == nil)
            #expect(C.eyeOverride(beat: .settle, character: character) == nil)
        }
    }

    @Test func facesTakeTheSendersLooksInOrder() {
        typealias C = MorningHelpiiConstellation
        #expect(C.sender(for: .left, senders: []) == nil)
        #expect(C.sender(for: .left, senders: ["a", "a", "b", "c", "d"]) == "a")
        #expect(C.sender(for: .center, senders: ["a", "a", "b", "c", "d"]) == "b")
        #expect(C.sender(for: .right, senders: ["a", "a", "b", "c", "d"]) == "c")
        #expect(C.sender(for: .right, senders: ["a", "b"]) == "a")
        #expect(C.sender(for: .center, senders: ["a"]) == "a")
        #expect(MorningHelpiiCharacter.allCases.map(C.classicColorIndex) == [3, 1, 0])
    }

    @Test func whatTheCardSays() {
        #expect(MorningCardCopy.paperHeadline(hasPaperToday: false, headline: "News", line: "l") == nil)
        let real = MorningCardCopy.paperHeadline(hasPaperToday: true, headline: "News", line: "l")
        #expect(real?.headline == "News" && real?.line == "l")
        let ready = MorningCardCopy.paperHeadline(hasPaperToday: true, headline: "", line: "l")
        #expect(ready?.headline == "Your morning paper is ready" && ready?.line == nil)
        #expect(MorningCardCopy.suggestionsTitle(count: 1) == "1 thing I could do for you today")
        #expect(MorningCardCopy.suggestionsTitle(count: 4) == "4 things I could do for you today")
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let wednesday = Date(timeIntervalSince1970: 1_700_000_000 + 86_400)
        #expect(MorningCardCopy.eyebrow(date: wednesday, calendar: calendar, locale: Locale(identifier: "en_US")) == "THIS WEDNESDAY MORNING")
    }
}

/// The status label's "Reading your document…" turn and its conditional hand-back.
@Suite struct ReadingDocumentLabelTests {
    @Test func theReplacedLabelComesBackOnlyIfStillReading() {
        var status = NotchActivityStatusLabel()
        status.setToolLabel("Working…")
        status.beginReadingDocument()
        #expect(status.label == "Reading your document…")
        status.endReadingDocument()
        #expect(status.label == "Working…")

        status.beginReadingDocument()
        status.setToolLabel(nil)
        status.endReadingDocument()
        #expect(status.label == nil)
        status.endReadingDocument()
        #expect(status.label == nil)
    }
}
