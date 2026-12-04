import CoreGraphics
import Foundation
import Testing
@testable import NotchCore

private let consentID = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
private let meetingStart = Date(timeIntervalSinceReferenceDate: 2_000_000)

/// A world where the typed reply route is open: onboarded, but the tutorial is at its finale.
private func notRoutedToChat() -> NotchCompanionSnapshot {
    var world = onboardedWorld()
    world.tutorialPhase = .running(.finale)
    return world
}

private struct RowCase: CustomTestStringConvertible, Sendable {
    let row: NotchResolverRow
    let expected: NotchPresentation
    let world: @Sendable (inout NotchCompanionSnapshot) -> Void
    let presenter: @Sendable (inout NotchPresenter) -> Void
    /// The next row's condition, which must lose.
    let lowerWorld: @Sendable (inout NotchCompanionSnapshot) -> Void
    let lowerPresenter: @Sendable (inout NotchPresenter) -> Void

    init(
        _ row: NotchResolverRow,
        _ expected: NotchPresentation,
        world: @escaping @Sendable (inout NotchCompanionSnapshot) -> Void = { _ in },
        presenter: @escaping @Sendable (inout NotchPresenter) -> Void = { _ in },
        lowerWorld: @escaping @Sendable (inout NotchCompanionSnapshot) -> Void = { _ in },
        lowerPresenter: @escaping @Sendable (inout NotchPresenter) -> Void = { _ in }
    ) {
        self.row = row
        self.expected = expected
        self.world = world
        self.presenter = presenter
        self.lowerWorld = lowerWorld
        self.lowerPresenter = lowerPresenter
    }

    var testDescription: String { "row \(row.rawValue) \(row)" }
}

/// Each case sets its own row's condition plus the next row's, and asserts its own row wins.
private let priorityLadder: [RowCase] = [
    RowCase(.textInput, .textInput,
            presenter: { $0.openTextInput(agentFollowUp: false, now: t0) },
            lowerWorld: { $0.driveConsentID = consentID }),
    RowCase(.driveConsent, .liveEvent(.helpiiDriveConsent(id: consentID)),
            world: { $0.driveConsentID = consentID },
            lowerWorld: { $0.isDriving = true }),
    RowCase(.driving, .liveEvent(.helpiiDriving),
            world: { $0.isDriving = true },
            lowerPresenter: { $0.setDictationStatus(label: "Dictating", isRecording: true, now: t0) }),
    RowCase(.dictation, .liveEvent(.dictation(label: "Dictating", isRecording: true)),
            presenter: { $0.setDictationStatus(label: "Dictating", isRecording: true, now: t0) },
            lowerWorld: {
                $0.tutorialPhase = .running(.finale)
                $0.notchTextResponseInProgress = true
                $0.notchTextResponseStreamingText = "hello"
            }),
    RowCase(.textResponseRoute, .textResponse,
            world: {
                $0.tutorialPhase = .running(.finale)
                $0.notchTextResponseInProgress = true
                $0.notchTextResponseStreamingText = "hello"
            },
            lowerWorld: { $0.mutedVoiceReplyNoticeTitle = "muted" }),
    RowCase(.mutedVoiceReply, .liveEvent(.voiceReplyMutedCopiedToClipboard(title: "muted")),
            world: { $0.mutedVoiceReplyNoticeTitle = "muted" },
            lowerPresenter: { $0.voiceStateChanged(to: .listening, now: t0) }),
    RowCase(.listening, .liveEvent(.activityListening),
            presenter: { $0.voiceStateChanged(to: .listening, now: t0) },
            lowerPresenter: { $0.setAgentPeekHeldOpen(true, now: t0) }),
    RowCase(.held, .agentPeek,
            presenter: { $0.setAgentPeekHeldOpen(true, now: t0) },
            lowerPresenter: { $0.setHover(true, screen: 1, now: t0) }),
    RowCase(.hoverOpen, .agentPeek,
            presenter: { $0.setHover(true, screen: 1, now: t0) },
            lowerWorld: { $0.isMorningNoticeNarrating = true }),
    RowCase(.morningNarration, .liveEvent(.morningSuggestions),
            world: { $0.isMorningNoticeNarrating = true },
            lowerWorld: { $0.helpiiUpdate = HelpiiNotchUpdateSummary(railKey: "k", kind: .done) }),
    RowCase(.helpiiUpdate, .liveEvent(.helpiiUpdate(railKey: "k", kind: .done)),
            world: { $0.helpiiUpdate = HelpiiNotchUpdateSummary(railKey: "k", kind: .done) },
            lowerPresenter: { $0.voiceStateChanged(to: .processing, now: t0) }),
    RowCase(.processing, .liveEvent(.activityThinking),
            presenter: { $0.voiceStateChanged(to: .processing, now: t0) },
            lowerWorld: { $0.tutorialPhase = .invitePresented }),
    RowCase(.responding, .liveEvent(.activitySpeaking),
            presenter: { $0.voiceStateChanged(to: .responding, now: t0) },
            lowerWorld: { $0.tutorialPhase = .invitePresented }),
    RowCase(.heldVoiceEvent, .liveEvent(.activityThinking),
            presenter: {
                $0.voiceStateChanged(to: .processing, now: t0)
                $0.voiceStateChanged(to: .idle, now: t0)
            },
            lowerWorld: { $0.tutorialPhase = .invitePresented }),
    RowCase(.tutorialInvite, .liveEvent(.onboardingTutorialInvite),
            world: { $0.tutorialPhase = .invitePresented },
            lowerPresenter: { $0.setHover(true, screen: 1, now: t0) }),
    RowCase(.tutorialResume, .liveEvent(.onboardingTutorialResume(showsContinueButton: true)),
            world: { $0.tutorialPhase = .running(.textMode) },
            presenter: { $0.hoveredOverNotch = true },
            lowerWorld: { $0.microphoneNotice = MicrophoneTroubleNotice(title: "t", subtitle: "s", showsMicrophoneSettingsAction: true) }),
    RowCase(.microphoneTrouble, .liveEvent(.microphoneTrouble(title: "t", subtitle: "s", showsSettingsAction: true)),
            world: { $0.microphoneNotice = MicrophoneTroubleNotice(title: "t", subtitle: "s", showsMicrophoneSettingsAction: true) },
            lowerWorld: { $0.clipboardNoticeTitle = "Copied" }),
    RowCase(.dictationClipboard, .liveEvent(.dictationCopiedToClipboard(title: "Copied")),
            world: { $0.clipboardNoticeTitle = "Copied" },
            lowerWorld: { $0.meetingCountdown = NotchMeetingCountdown(title: "m", startsAt: meetingStart, hasJoinAction: true) }),
    RowCase(.meetingCountdown, .liveEvent(.meetingCountdown(title: "m", startsAt: meetingStart, hasJoinAction: true)),
            world: { $0.meetingCountdown = NotchMeetingCountdown(title: "m", startsAt: meetingStart, hasJoinAction: true) },
            lowerWorld: { $0.documentNotice = NotchDocumentAccessNotice(subtitle: "d", showsDontShowAgain: true) }),
    RowCase(.documentNotice, .liveEvent(.documentFolderAccessDenied(subtitle: "d", showsDontShowAgain: true)),
            world: { $0.documentNotice = NotchDocumentAccessNotice(subtitle: "d", showsDontShowAgain: true) },
            lowerWorld: {
                $0.isMorningInviteEligible = true
                $0.hasActiveMorningNotice = true
            }),
    RowCase(.morningInvite, .liveEvent(.morningSuggestions),
            world: {
                $0.isMorningInviteEligible = true
                $0.hasActiveMorningNotice = true
            },
            lowerWorld: { $0.isSpotifyVoiceTipActive = true }),
    RowCase(.spotifyTip, .liveEvent(.spotifyVoiceTip),
            world: { $0.isSpotifyVoiceTipActive = true },
            lowerWorld: { $0.hasSidecarLearningSuggestion = true }),
    RowCase(.sidecarSuggestion, .liveEvent(.sidecarLearningSuggestion),
            world: { $0.hasSidecarLearningSuggestion = true },
            lowerWorld: { $0.learnedDictationWord = "word" }),
    RowCase(.learnedWord, .liveEvent(.dictionaryWordLearned(word: "word")),
            world: { $0.learnedDictationWord = "word" },
            lowerPresenter: { $0.introHelpiiPeekActive = true }),
    RowCase(.introHatchPeek, .liveEvent(.introHatchPeek),
            presenter: { $0.introHelpiiPeekActive = true },
            lowerPresenter: { $0.introSkillPingActive = true }),
    RowCase(.introSkillPing, .liveEvent(.introSkillPing),
            presenter: { $0.introSkillPingActive = true },
            lowerWorld: { $0.permissionsGranted = false }),
    RowCase(.onboardingPinned, .onboardingPinned,
            world: { $0.permissionsGranted = false },
            lowerWorld: {
                $0.activeSkillCount = 2
                $0.skillPinnedStateEnabled = true
            }),
    RowCase(.skillPinned, .liveEvent(.skillPinned(count: 2)),
            world: {
                $0.activeSkillCount = 2
                $0.skillPinnedStateEnabled = true
            },
            lowerPresenter: { $0.runningTaskCountChanged(1, now: t0) }),
    RowCase(.restingMark, .liveEvent(.restingMark(isCursorDocked: true)),
            world: { $0.isHelpiiCursorDocked = true },
            presenter: { $0.runningTaskCountChanged(1, now: t0) }),
    RowCase(.dockedIdle, .liveEvent(.dockedIdle),
            world: { $0.isHelpiiCursorDocked = true }),
    RowCase(.idle, .idle),
]

@Suite("Resolver")
struct ResolverTests {
    @Test func rowsInOrder() {
        #expect(NotchResolverRow.allCases.count == 34)
        #expect(NotchResolverRow.allCases.map(\.rawValue) == Array(1...37).filter { $0 != 6 && $0 != 27 && $0 != 29 })
        #expect(NotchResolverRow.textInput.rawValue == 1)
        #expect(NotchResolverRow.voiceTurnPeek.rawValue == 7)
        #expect(NotchResolverRow.held.rawValue == 10)
        #expect(NotchResolverRow.hoverOpen.rawValue == 11)
        #expect(NotchResolverRow.helpiiUpdate.rawValue == 13)
        #expect(NotchResolverRow.heldVoiceEvent.rawValue == 16)
        #expect(NotchResolverRow.helpiiUpdateReread.rawValue == 21)
        #expect(NotchResolverRow.morningInvite.rawValue == 24)
        #expect(NotchResolverRow.preSignPinned.rawValue == 32)
        #expect(NotchResolverRow.restingMark.rawValue == 35)
        #expect(NotchResolverRow.idle.rawValue == 37)
    }

    @Test(arguments: priorityLadder)
    fileprivate func rowFiresAlone(_ testCase: RowCase) {
        var presenter = makePresenter()
        testCase.world(&presenter.world)
        testCase.presenter(&presenter)
        presenter.recompute(now: t0)
        #expect(presenter.presentation == testCase.expected)
        #expect(presenter.lastResolverRow == testCase.row)
    }

    @Test(arguments: priorityLadder)
    fileprivate func rowBeatsTheNextOne(_ testCase: RowCase) {
        var presenter = makePresenter()
        testCase.world(&presenter.world)
        testCase.presenter(&presenter)
        testCase.lowerWorld(&presenter.world)
        testCase.lowerPresenter(&presenter)
        presenter.recompute(now: t0)
        #expect(presenter.lastResolverRow == testCase.row)
        #expect(presenter.presentation == testCase.expected)
    }

    // MARK: Row 5

    @Test func typedResponseWithEmptyTextShowsThinkingOrStatus() {
        var presenter = makePresenter(world: notRoutedToChat())
        presenter.world.notchTextResponseInProgress = true
        presenter.world.notchTextResponseStreamingText = " \n"
        presenter.recompute(now: t0)
        #expect(presenter.presentation == .liveEvent(.activityThinking))
        #expect(presenter.lastResolverRow == .textResponseRoute)

        presenter.world.notchActivityCustomStatusLabel = "Searching the web…"
        presenter.recompute(now: t0)
        #expect(presenter.presentation == .liveEvent(.activityCustomStatus(label: "Searching the web…")))

        presenter.world.notchActivityCustomStatusLabel = ""
        presenter.recompute(now: t0)
        #expect(presenter.presentation == .liveEvent(.activityThinking))
    }

    @Test func fullyOnboardedUserNeverGetsTextResponse() {
        var presenter = makePresenter()
        presenter.world.notchTextResponseInProgress = true
        presenter.world.notchTextResponseStreamingText = "hello"
        presenter.recompute(now: t0)
        #expect(presenter.routesToChat)
        #expect(presenter.presentation != .textResponse)
    }

    @Test func routesToChatTerms() {
        var world = notRoutedToChat()
        var presenter = makePresenter(world: world)
        #expect(!presenter.routesToChat)
        world.mainWindowShowsChat = true
        presenter.world = world
        #expect(presenter.routesToChat)

        presenter = makePresenter(world: notRoutedToChat())
        presenter.openChatSession(via: .send, now: t0)
        #expect(presenter.routesToChat)

        world = onboardedWorld()
        world.isOnboardingIntroActive = true
        presenter = makePresenter(world: world)
        #expect(!presenter.routesToChat)
    }

    // MARK: Row 7

    @Test func voiceTurnKeepsPeekOpenWithPill() {
        var presenter = makePresenter()
        presenter.setHover(true, screen: 1, now: t0)
        #expect(presenter.presentation.isAgentPeek)

        presenter.voiceStateChanged(to: .listening, now: t0)
        #expect(presenter.keepsOpenNotchThroughVoiceTurn)
        #expect(presenter.lastResolverRow == .voiceTurnPeek)
        #expect(presenter.presentation.isAgentPeek)
        #expect(presenter.voicePillPhase == .listening)

        presenter.voiceStateChanged(to: .processing, now: t0)
        #expect(presenter.voicePillPhase == .thinking)
        presenter.world.notchActivityCustomStatusLabel = "Reading file…"
        presenter.recompute(now: t0)
        #expect(presenter.voicePillPhase == .custom(label: "Reading file…"))
        presenter.world.notchActivityCustomStatusLabel = nil
        presenter.voiceStateChanged(to: .responding, now: t0)
        #expect(presenter.voicePillPhase == .speaking)
    }

    @Test func voiceTurnReleasesWhenNoLongerHeld() {
        var presenter = makePresenter()
        presenter.setHover(true, screen: 1, now: t0)
        presenter.voiceStateChanged(to: .listening, now: t0)
        #expect(presenter.keepsOpenNotchThroughVoiceTurn)
        presenter.hoveredOverNotch = false
        presenter.recompute(now: t0)
        #expect(!presenter.keepsOpenNotchThroughVoiceTurn)
        #expect(presenter.voicePillPhase == nil)
        #expect(presenter.presentation == .liveEvent(.activityListening))
    }

    @Test func voiceTurnHoldOutlivesVoiceWhileEventHeld() {
        var presenter = makePresenter()
        presenter.setHover(true, screen: 1, now: t0)
        presenter.voiceStateChanged(to: .processing, now: t0)
        presenter.voiceStateChanged(to: .idle, now: at(1))
        // The 30 s hold counts as voice active, so the peek stays with the held phase.
        #expect(presenter.isVoiceTurnActive(now: at(1)))
        #expect(presenter.lastResolverRow == .voiceTurnPeek)
        #expect(presenter.voicePillPhase == .thinking)
        presenter.recompute(now: at(31))
        #expect(!presenter.isVoiceTurnActive(now: at(31)))
        #expect(!presenter.keepsOpenNotchThroughVoiceTurn)
    }

    @Test func voicePillHiddenWhenOverlayShowing() {
        var presenter = makePresenter()
        presenter.setHover(true, screen: 1, now: t0)
        presenter.world.isVoiceOverlayShowing = true
        presenter.voiceStateChanged(to: .responding, now: t0)
        #expect(presenter.lastResolverRow == .voiceTurnPeek)
        #expect(presenter.voicePillPhase == nil)
    }

    @Test func voicePillPhaseTable() {
        var presenter = makePresenter()
        presenter.lastObservedVoiceState = .listening
        #expect(presenter.voicePillPhase(now: t0) == .listening)
        presenter.lastObservedVoiceState = .processing
        #expect(presenter.voicePillPhase(now: t0) == .thinking)
        presenter.world.notchActivityCustomStatusLabel = "x"
        #expect(presenter.voicePillPhase(now: t0) == .custom(label: "x"))
        presenter.lastObservedVoiceState = .responding
        #expect(presenter.voicePillPhase(now: t0) == .speaking)

        presenter.lastObservedVoiceState = .idle
        #expect(presenter.voicePillPhase(now: t0) == nil)
        presenter.heldVoiceLiveEvent = .activityCustomStatus(label: "held")
        #expect(presenter.voicePillPhase(now: t0) == .custom(label: "held"))
        presenter.heldVoiceLiveEvent = .activityListening
        #expect(presenter.voicePillPhase(now: t0) == .listening)
        presenter.heldVoiceLiveEvent = .activityThinking
        #expect(presenter.voicePillPhase(now: t0) == .thinking)
        presenter.heldVoiceLiveEvent = .activitySpeaking
        #expect(presenter.voicePillPhase(now: t0) == .speaking)
        presenter.heldVoiceLiveEvent = .dockedIdle
        #expect(presenter.voicePillPhase(now: t0) == nil)

        // A response in progress hides it.
        presenter.lastObservedVoiceState = .responding
        presenter.world.notchTextResponseInProgress = true
        #expect(presenter.voicePillPhase(now: t0) == nil)
        presenter.world.notchTextResponseInProgress = false

        // Chat session with a turn that did not begin with listening hides it, unless listening now.
        presenter.isNotchChatSessionOpen = true
        presenter.voiceTurnBeganWithListening = false
        #expect(presenter.voicePillPhase(now: t0) == nil)
        presenter.lastObservedVoiceState = .listening
        #expect(presenter.voicePillPhase(now: t0) == .listening)
        presenter.lastObservedVoiceState = .responding
        presenter.voiceTurnBeganWithListening = true
        #expect(presenter.voicePillPhase(now: t0) == .speaking)
    }

    // MARK: Rows 10 and 11

    @Test func heldTermsEachOpenThePeek() {
        let setters: [(inout NotchPresenter) -> Void] = [
            { $0.isNotchAgentPeekHeldOpen = true },
            { $0.isNotchHeldOpenForPresentation = true },
            { $0.isNotchHeldOpenByArc = true },
            { $0.isNotchChatBeingResized = true },
            { $0.isNotchAgentPeekOpenRequested = true },
            { $0.isNotchDocumentOpen = true },
            {
                $0.isNotchChatSessionOpen = true
                $0.tabs.select(.chat)
            },
        ]
        for setter in setters {
            var presenter = makePresenter()
            setter(&presenter)
            presenter.recompute(now: t0)
            #expect(presenter.lastResolverRow == .held)
            #expect(presenter.presentation.isAgentPeek)
        }
    }

    @Test func heldOpenExcludesArcButResolverIncludesIt() {
        var presenter = makePresenter()
        presenter.isNotchHeldOpenByArc = true
        #expect(!presenter.isHeldOpen)
        #expect(presenter.isHeldForResolver)
        presenter.isNotchHeldOpenByArc = false
        presenter.hoveredOverNotch = true
        #expect(presenter.isHeldOpen)
        #expect(!presenter.isHeldForResolver)
    }

    @Test func heldEntryRestoresPendingTabAndHoverEntryIgnoresIt() {
        var held = makePresenter()
        held.tabs.show(.settings)
        held.tabs.select(.home) // the pending tab stays set
        held.setAgentPeekHeldOpen(true, now: t0)
        #expect(held.tabs.selected == .settings)

        var hovered = makePresenter()
        hovered.tabs.show(.settings)
        hovered.setHover(true, screen: 1, now: t0)
        #expect(hovered.lastResolverRow == .hoverOpen)
        #expect(hovered.tabs.selected == .home)
    }

    @Test func heldEntryWithChatSessionSelectsChat() {
        var presenter = makePresenter()
        presenter.openChatSession(via: .doubleControl, now: t0)
        #expect(presenter.presentation.isAgentPeek)
        #expect(presenter.tabs.selected == .chat)
    }

    @Test func hoverOpenChimeOnlyWhenEntering() {
        var presenter = makePresenter()
        presenter.setHover(true, screen: 1, now: t0)
        let effects = presenter.takeEffects()
        #expect(effects.contains(.playTextOpenChime(volume: 0.22)))
        presenter.recompute(now: t0)
        #expect(!presenter.takeEffects().contains(.playTextOpenChime(volume: 0.22)))
    }

    @Test func hoverOpenGates() {
        func hoverRow(_ configure: (inout NotchPresenter) -> Void) -> NotchPresentation {
            var presenter = makePresenter()
            presenter.hoveredOverNotch = true
            configure(&presenter)
            presenter.recompute(now: t0)
            return presenter.presentation
        }
        #expect(hoverRow { _ in }.isAgentPeek)
        #expect(hoverRow { $0.suppressHoverExpandUntilNotchReentry = true } == .idle)
        // A priority card blocks hover, and the card itself shows.
        #expect(hoverRow { $0.world.learnedDictationWord = "w" } == .liveEvent(.dictionaryWordLearned(word: "w")))
        // intro.
        #expect(hoverRow { $0.world.isOnboardingIntroActive = true } == .idle)
        // tutorialStep: the resume card shows instead.
        #expect(hoverRow { $0.world.tutorialPhase = .running(.textMode) } == .liveEvent(.onboardingTutorialResume(showsContinueButton: true)))
    }

    @Test func hoverOpenNotReady() {
        // Not authenticated: pinned.
        var world = onboardedWorld()
        world.isAuthenticated = false
        world.hasDismissedPreSignInIntro = true
        var presenter = makePresenter(world: world)
        presenter.hoveredOverNotch = true
        presenter.recompute(now: t0)
        #expect(presenter.lastResolverRow == .hoverOpen)
        #expect(presenter.presentation == .onboardingPinned)
        #expect(!world.isReadyForPeek)

        // preSign blocks hoverOpen altogether.
        world.hasDismissedPreSignInIntro = false
        presenter = makePresenter(world: world)
        presenter.hoveredOverNotch = true
        presenter.recompute(now: t0)
        #expect(presenter.lastResolverRow == .idle)

        // B blocks hoverOpen; the pinned card comes from row 33 instead.
        world = onboardedWorld()
        world.permissionsGranted = false
        presenter = makePresenter(world: world)
        presenter.hoveredOverNotch = true
        presenter.recompute(now: t0)
        #expect(presenter.lastResolverRow == .onboardingPinned)
    }

    // MARK: Rows 13 to 15

    @Test func updateCardBeatsVoiceProcessingPerShellTable() {
        var presenter = makePresenter()
        presenter.world.helpiiUpdate = HelpiiNotchUpdateSummary(railKey: "k", kind: .needsYou)
        presenter.voiceStateChanged(to: .responding, now: t0)
        #expect(presenter.lastResolverRow == .helpiiUpdate)
        #expect(presenter.presentation == .liveEvent(.helpiiUpdate(railKey: "k", kind: .needsYou)))
    }

    @Test func rowTwentyOneIsUnreachableWithOneSnapshot() {
        var presenter = makePresenter()
        presenter.world.helpiiUpdate = HelpiiNotchUpdateSummary(railKey: "k", kind: .failed)
        presenter.recompute(now: t0)
        #expect(presenter.lastResolverRow == .helpiiUpdate)
    }

    @Test func processingWithCustomStatus() {
        var presenter = makePresenter()
        presenter.world.notchActivityCustomStatusLabel = "Running command…"
        presenter.voiceStateChanged(to: .processing, now: t0)
        #expect(presenter.presentation == .liveEvent(.activityCustomStatus(label: "Running command…")))
        presenter.world.notchActivityCustomStatusLabel = ""
        presenter.recompute(now: t0)
        #expect(presenter.presentation == .liveEvent(.activityThinking))
    }

    // MARK: Row 16

    @Test func heldEventExpiresAtItsDeadline() {
        var presenter = makePresenter()
        presenter.voiceStateChanged(to: .listening, now: t0)
        presenter.voiceStateChanged(to: .idle, now: t0)
        #expect(presenter.lastResolverRow == .heldVoiceEvent)
        presenter.recompute(now: at(2.49))
        #expect(presenter.lastResolverRow == .heldVoiceEvent)
        presenter.recompute(now: at(2.5))
        #expect(presenter.lastResolverRow == .idle)
    }

    // MARK: Row 18

    @Test func tutorialResumeContinueButtonIsInverseOfPanelVisibility() {
        var world = onboardedWorld()
        world.tutorialPhase = .running(.drawDemo)
        world.isTutorialPanelVisible = true
        var presenter = makePresenter(world: world)
        presenter.hoveredOverNotch = true
        presenter.recompute(now: t0)
        #expect(presenter.presentation == .liveEvent(.onboardingTutorialResume(showsContinueButton: false)))

        presenter.suppressHoverExpandUntilNotchReentry = true
        presenter.recompute(now: t0)
        #expect(presenter.lastResolverRow != .tutorialResume)
    }

    @Test func tutorialStepLockFollowsTheStepTests() {
        var world = NotchCompanionSnapshot()
        #expect(!world.isTutorialStepLocked)
        world.tutorialPhase = .running(.finale)
        #expect(!world.isTutorialStepLocked)
        world.tutorialPhase = .running(.helpiiInterview)
        #expect(!world.isTutorialStepLocked)
        world.tutorialPhase = .running(.micCheck)
        #expect(world.isTutorialStepLocked)
        world.tutorialPhase = .invitePresented
        #expect(world.isTutorialStepLocked)
    }

    // MARK: Timer effects

    @Test func noticesStartTheirTimersWhenTheyWin() {
        func effects(_ configure: (inout NotchCompanionSnapshot) -> Void) -> [NotchPresenterEffect] {
            var presenter = makePresenter()
            configure(&presenter.world)
            presenter.recompute(now: t0)
            return presenter.takeEffects()
        }
        #expect(effects { $0.mutedVoiceReplyNoticeTitle = "m" }.contains(.startMutedVoiceReplyNoticeTimer))
        #expect(effects {
            $0.microphoneNotice = MicrophoneTroubleNotice(title: "t", subtitle: "s", showsMicrophoneSettingsAction: false)
        }.contains(.startMicrophoneNoticeTimer))
        #expect(effects { $0.clipboardNoticeTitle = "c" }.contains(.startClipboardNoticeTimer))
        #expect(effects { $0.isMorningNoticeNarrating = true }.contains(.morningSuggestionsShown))
    }

    @Test func aNoticeWaitingBehindAHigherSurfaceDoesNotStartItsTimer() {
        var presenter = makePresenter()
        presenter.world.clipboardNoticeTitle = "c"
        presenter.world.driveConsentID = consentID
        presenter.recompute(now: t0)
        #expect(!presenter.takeEffects().contains(.startClipboardNoticeTimer))
    }

    // MARK: Row 24

    @Test func morningInvitePreparesThenShows() {
        var presenter = makePresenter()
        presenter.world.isMorningInviteEligible = true
        presenter.recompute(now: t0)
        #expect(presenter.allowsMorningSuggestionsPreparation)
        #expect(presenter.takeEffects().contains(.prepareMorningSuggestions))
        #expect(presenter.presentation == .idle)

        presenter.world.hasActiveMorningNotice = true
        presenter.recompute(now: t0)
        #expect(presenter.presentation == .liveEvent(.morningSuggestions))
        #expect(presenter.takeEffects().contains(.morningSuggestionsShown))

        presenter.world.isMorningInviteEligible = false
        presenter.world.hasActiveMorningNotice = false
        presenter.recompute(now: t0)
        #expect(!presenter.allowsMorningSuggestionsPreparation)
    }

    // MARK: Rows 25 and 26

    @Test(arguments: [0, 1])
    func suggestionsWaitWhileExpanded(index: Int) {
        var presenter = makePresenter()
        presenter.setAgentPeekHeldOpen(true, now: t0)
        switch index {
        case 0: presenter.world.isSpotifyVoiceTipActive = true
        default: presenter.world.hasSidecarLearningSuggestion = true
        }
        presenter.isNotchAgentPeekHeldOpen = false
        presenter.recompute(now: t0)
        // Still expanded this pass (the previous presentation is peek), so the card does not show.
        #expect(presenter.lastResolverRow == .idle)
        presenter.recompute(now: t0)
        #expect(presenter.lastResolverRow != .idle)
    }

    // MARK: Rows 32 to 37

    @Test func preSignRows() {
        var world = NotchCompanionSnapshot()
        world.isRestingMarkAllowed = true
        var presenter = makePresenter(world: world)
        #expect(world.shouldShowPreSignInIntro)

        presenter.recompute(now: t0)
        #expect(presenter.lastResolverRow == .idle)

        presenter.introHomeWelcomeActive = true
        presenter.recompute(now: t0)
        #expect(presenter.lastResolverRow == .idle)

        presenter.introHomeWelcomeAutoShownPin = true
        presenter.recompute(now: t0)
        #expect(presenter.lastResolverRow == .preSignPinned)
        #expect(presenter.presentation == .onboardingPinned)

        presenter.introHomeWelcomeAutoShownPin = false
        presenter.hoveredOverNotch = true
        presenter.recompute(now: t0)
        #expect(presenter.lastResolverRow == .preSignPinned)

        // Rows 33 to 35 are skipped pre sign-in, row 36 is not.
        presenter.hoveredOverNotch = false
        presenter.lastObservedRestingMarkIsWorking = true
        presenter.world.activeSkillCount = 1
        presenter.world.skillPinnedStateEnabled = true
        presenter.world.isHelpiiCursorDocked = true
        presenter.recompute(now: t0)
        #expect(presenter.lastResolverRow == .dockedIdle)
    }

    @Test func manualDismissalSkipsThePinnedRow() {
        var world = onboardedWorld()
        world.permissionsGranted = false
        var presenter = makePresenter(world: world)
        presenter.dismissOnboardingPinManually(now: t0)
        presenter.recompute(now: t0)
        #expect(presenter.userManuallyDismissedOnboardingPin)
        #expect(presenter.lastResolverRow == .idle)
    }

    @Test func bIsFalseDuringTutorialOrIntro() {
        var world = onboardedWorld()
        world.permissionsGranted = false
        world.tutorialPhase = .running(.finale)
        var presenter = makePresenter(world: world)
        presenter.recompute(now: t0)
        #expect(presenter.lastResolverRow == .idle)
    }

    @Test func skillPinnedNeedsTheHiddenFlag() {
        var presenter = makePresenter()
        presenter.world.activeSkillCount = 3
        presenter.recompute(now: t0)
        #expect(presenter.lastResolverRow == .idle)
    }

    @Test func restingMarkPayloadIsDockedAndNotFlying() {
        var presenter = makePresenter()
        presenter.runningTaskCountChanged(2, now: t0)
        #expect(presenter.presentation == .liveEvent(.restingMark(isCursorDocked: false)))
        presenter.world.isHelpiiCursorDocked = true
        presenter.world.isHelpiiCursorFlying = true
        presenter.recompute(now: t0)
        #expect(presenter.presentation == .liveEvent(.restingMark(isCursorDocked: false)))
        presenter.world.isHelpiiCursorFlying = false
        presenter.recompute(now: t0)
        #expect(presenter.presentation == .liveEvent(.restingMark(isCursorDocked: true)))
        presenter.world.isRestingMarkAllowed = false
        presenter.recompute(now: t0)
        #expect(presenter.lastResolverRow == .dockedIdle)
    }

    @Test func dockedIdleNeedsNotFlying() {
        var presenter = makePresenter()
        presenter.world.isHelpiiCursorDocked = true
        presenter.world.isHelpiiCursorFlying = true
        presenter.recompute(now: t0)
        #expect(presenter.presentation == .idle)
    }

    @Test func agentTaskAndAgentMultiActivityHaveNoProducer() {
        // The resolver never emits tags 2 and 22.
        var presenter = makePresenter()
        presenter.runningTaskCountChanged(5, now: t0)
        presenter.recompute(now: t0)
        if case .liveEvent(let event) = presenter.presentation {
            #expect(event.tag != 2 && event.tag != 22)
        }
    }

    // MARK: Fingerprint

    @Test func onboardingFingerprintChangeClearsManualDismissal() {
        var world = onboardedWorld()
        world.permissionsGranted = false
        var presenter = makePresenter(world: world)
        presenter.recompute(now: t0)
        presenter.dismissOnboardingPinManually(now: t0)
        #expect(presenter.userManuallyDismissedOnboardingPin)

        presenter.world.hasAcknowledgedPermissionIntro = false
        presenter.recompute(now: t0)
        #expect(!presenter.userManuallyDismissedOnboardingPin)
    }

    @Test func firstRecomputeDoesNotCountAsAFingerprintChange() {
        var presenter = makePresenter()
        presenter.userManuallyDismissedOnboardingPin = true
        presenter.recompute(now: t0)
        #expect(presenter.userManuallyDismissedOnboardingPin)
    }

    // MARK: Publisher

    @Test func publisherEmitsOnlyOnChange() {
        var presenter = makePresenter()
        presenter.recompute(now: t0)
        #expect(presenter.takeEffects().filter { if case .presentationChanged = $0 { return true } else { return false } }.isEmpty)
        presenter.world.learnedDictationWord = "w"
        presenter.recompute(now: t0)
        #expect(presenter.takeEffects() == [.presentationChanged(from: .idle, to: .liveEvent(.dictionaryWordLearned(word: "w")))])
    }

    @Test func leavingTextInputDiscardsPendingDrops() {
        var presenter = makePresenter()
        presenter.openTextInput(agentFollowUp: false, now: t0)
        presenter.pendingDroppedAttachmentURLs = [URL(fileURLWithPath: "/tmp/a")]
        presenter.closeTextInput(now: t0)
        #expect(presenter.pendingDroppedAttachmentURLs.isEmpty)
    }

    @Test func leavingPeekRemembersThePlace() {
        var presenter = makePresenter()
        presenter.setHover(true, screen: 1, now: t0)
        presenter.tabs.select(.settings)
        presenter.hoveredOverNotch = false
        presenter.recompute(now: at(5))
        #expect(presenter.tabs.rememberedPlace?.tab == .settings)
        #expect(presenter.tabs.rememberedPlace?.closedAt == at(5))
    }
}
