import Foundation

/// The rows of the presentation resolver, in priority order.
public enum NotchResolverRow: Int, Hashable, Sendable, CaseIterable {
    case textInput = 1
    case driveConsent
    case driving
    case dictation
    case textResponseRoute
    case voiceTurnPeek = 7
    case mutedVoiceReply
    case listening
    case held
    case hoverOpen
    case morningNarration
    case helpiiUpdate
    case processing
    case responding
    case heldVoiceEvent
    case tutorialInvite
    case tutorialResume
    case microphoneTrouble
    case dictationClipboard
    /// Re-reads the card after rows 14 to 20. With an immutable snapshot row 13 always wins first.
    case helpiiUpdateReread
    case meetingCountdown
    case documentNotice
    case morningInvite
    case spotifyTip
    case sidecarSuggestion
    case learnedWord = 28
    case introHatchPeek = 30
    case introSkillPing
    case preSignPinned
    case onboardingPinned
    case skillPinned
    case restingMark
    case dockedIdle
    case idle
}

/// `(auth, perm, onb, ack)`: a change clears the manual pin dismissal.
struct OnboardingFingerprint: Equatable, Sendable {
    var isAuthenticated: Bool
    var permissionsGranted: Bool
    var hasCompletedOnboarding: Bool
    var hasAcknowledgedPermissionIntro: Bool
}

public extension NotchPresenter {
    /// First match wins.
    mutating func recompute(now: Date) {
        allowsMorningSuggestionsPreparation = false
        applyDismissRearm(now: now)
        updateOnboardingFingerprint()
        let resolution = resolve(now: now)
        lastResolverRow = resolution.row
        publish(resolution.presentation, now: now)
        if let effect = resolution.afterPublish { outbox.append(effect) }
    }

    /// The only publisher: toasts go through it too, skipping only the resolver.
    internal mutating func publish(_ new: NotchPresentation, now: Date) {
        guard new != presentation else { return }
        let old = presentation
        if old == .textInput { pendingDroppedAttachmentURLs = [] }
        if old.isAgentPeek, !new.isAgentPeek { tabs.rememberOnClose(now: now) }
        presentation = new
        outbox.append(.presentationChanged(from: old, to: new))
    }
}

private struct Resolution {
    var row: NotchResolverRow
    var presentation: NotchPresentation
    var afterPublish: NotchPresenterEffect?

    init(_ row: NotchResolverRow, _ presentation: NotchPresentation, afterPublish: NotchPresenterEffect? = nil) {
        self.row = row
        self.presentation = presentation
        self.afterPublish = afterPublish
    }

    init(_ row: NotchResolverRow, _ event: NotchLiveEvent, afterPublish: NotchPresenterEffect? = nil) {
        self.init(row, .liveEvent(event), afterPublish: afterPublish)
    }
}

private extension NotchPresenter {
    /// When a card disappears under the pointer, hover does not instantly open the peek. Applies to tags 5–9, 0xb–0xd,
    /// 0x18, 0x19, 0x1b, 0x1c.
    mutating func applyDismissRearm(now: Date) {
        guard case .liveEvent(let event) = presentation, cardSourceIsGone(event) else { return }
        suppressHoverExpandUntilNotchReentry = true
        hoverExpandRearmNotBefore = now.addingTimeInterval(Self.hoverRearmDelay)
    }

    func cardSourceIsGone(_ event: NotchLiveEvent) -> Bool {
        switch event {
        case .dictionaryWordLearned: world.learnedDictationWord == nil
        case .dictationCopiedToClipboard: world.clipboardNoticeTitle == nil
        case .voiceReplyMutedCopiedToClipboard: world.mutedVoiceReplyNoticeTitle == nil
        case .microphoneTrouble: world.microphoneNotice == nil
        case .documentFolderAccessDenied: world.documentNotice == nil
        case .meetingCountdown: world.meetingCountdown == nil
        case .helpiiUpdate: world.helpiiUpdate == nil
        case .helpiiDriveConsent: world.driveConsentID == nil
        case .sidecarLearningSuggestion: !world.hasSidecarLearningSuggestion
        case .spotifyVoiceTip: !world.isSpotifyVoiceTipActive
        case .onboardingTutorialInvite: world.tutorialPhase != .invitePresented
        case .morningSuggestions: !world.hasMorningSuggestionsNotice
        default: false
        }
    }

    mutating func updateOnboardingFingerprint() {
        let fingerprint = OnboardingFingerprint(
            isAuthenticated: world.isAuthenticated,
            permissionsGranted: world.permissionsGranted,
            hasCompletedOnboarding: world.hasCompletedOnboarding,
            hasAcknowledgedPermissionIntro: world.hasAcknowledgedPermissionIntro
        )
        if let previous = previousOnboardingFingerprint, previous != fingerprint {
            userManuallyDismissedOnboardingPin = false
        }
        previousOnboardingFingerprint = fingerprint
    }

    mutating func setVoicePill(_ phase: NotchActivityPhase?) {
        guard phase != voicePillPhase else { return }
        voicePillPhase = phase
        outbox.append(.voicePillPhaseChanged(phase))
    }

    mutating func resolve(now: Date) -> Resolution {
        let auth = world.isAuthenticated
        let onb = world.hasCompletedOnboarding
        let perm = world.permissionsGranted
        let intro = world.isOnboardingIntroActive
        let a = world.isTutorialActive || intro
        let b = (!perm || !onb) && !a
        let preSign = world.shouldShowPreSignInIntro
        let tutorialStep = world.isTutorialStepLocked
        let hoverArmed = hoveredOverNotch && !suppressHoverExpandUntilNotchReentry
        let hoverOpen = hoverArmed && !b && !preSign && !hasPriorityCard && !intro && !tutorialStep
        let expanded = presentation.isExpanded
        let customStatusLabel = world.notchActivityCustomStatusLabel.flatMap { $0.isEmpty ? nil : $0 }

        if isTextInputActive {
            return Resolution(.textInput, .textInput)
        }
        if let id = world.driveConsentID {
            return Resolution(.driveConsent, .helpiiDriveConsent(id: id))
        }
        if world.isDriving {
            return Resolution(.driving, .helpiiDriving)
        }
        if let label = dictationLabel {
            return Resolution(.dictation, .dictation(label: label, isRecording: dictationIsRecording))
        }
        // The reply can't end until the approval does, so the reply's row stands aside.
        if !routesToChat, world.notchTextResponseInProgress, !world.isApprovalWaiting {
            if world.notchTextResponseStreamingText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                if let label = customStatusLabel {
                    return Resolution(.textResponseRoute, .activityCustomStatus(label: label))
                }
                return Resolution(.textResponseRoute, .activityThinking)
            }
            return Resolution(.textResponseRoute, .textResponse)
        }

        // Row 7: a voice turn that starts on the peek keeps it open, with the voice pill on top.
        if isVoiceTurnActive(now: now), presentation.isAgentPeek {
            keepsOpenNotchThroughVoiceTurn = true
        }
        if keepsOpenNotchThroughVoiceTurn {
            if isVoiceTurnActive(now: now), isHeldForResolver || hoveredOverNotch {
                setVoicePill(world.isVoiceOverlayShowing ? nil : voicePillPhase(now: now))
                return Resolution(.voiceTurnPeek, .agentPeekDefault)
            }
            keepsOpenNotchThroughVoiceTurn = false
        }
        setVoicePill(nil)

        if let title = world.mutedVoiceReplyNoticeTitle {
            return Resolution(
                .mutedVoiceReply,
                .voiceReplyMutedCopiedToClipboard(title: title),
                afterPublish: .startMutedVoiceReplyNoticeTimer
            )
        }
        if lastObservedVoiceState == .listening {
            return Resolution(.listening, .activityListening)
        }
        if isHeldForResolver {
            if !presentation.isAgentPeek {
                tabs.restoreOnOpen(ignoringPendingTab: false, now: now, environment: tabsEnvironment)
                if isChatTabSessionOpen, tabs.selected != .chat { tabs.select(.chat) }
            }
            return Resolution(.held, .agentPeekDefault)
        }
        if hoverOpen {
            if world.isReadyForPeek {
                // Is the constant true.
                if !presentation.isAgentPeek {
                    outbox.append(.playTextOpenChime(volume: Self.hoverOpenChimeVolume))
                    tabs.restoreOnOpen(ignoringPendingTab: true, now: now, environment: tabsEnvironment)
                }
                return Resolution(.hoverOpen, .agentPeekDefault)
            }
            if !auth {
                return Resolution(.hoverOpen, .onboardingPinned)
            }
        }
        if lastObservedVoiceState != .listening, world.isMorningNoticeNarrating {
            return Resolution(.morningNarration, .morningSuggestions, afterPublish: .morningSuggestionsShown)
        }
        if let update = world.helpiiUpdate {
            return Resolution(.helpiiUpdate, .helpiiUpdate(railKey: update.railKey, kind: update.kind))
        }
        switch lastObservedVoiceState {
        case .listening:
            return Resolution(.listening, .activityListening)
        case .processing:
            if let label = customStatusLabel {
                return Resolution(.processing, .activityCustomStatus(label: label))
            }
            return Resolution(.processing, .activityThinking)
        case .responding:
            return Resolution(.responding, .activitySpeaking)
        case .idle:
            break
        }

        // From here on voice is idle.
        if let held = heldVoiceLiveEvent, let deadline = heldVoiceLiveEventDeadline, now < deadline {
            return Resolution(.heldVoiceEvent, held)
        }
        if world.tutorialPhase == .invitePresented {
            return Resolution(.tutorialInvite, .onboardingTutorialInvite)
        }
        if tutorialStep, hoverArmed {
            return Resolution(.tutorialResume, .onboardingTutorialResume(showsContinueButton: !world.isTutorialPanelVisible))
        }
        if let notice = world.microphoneNotice {
            return Resolution(
                .microphoneTrouble,
                .microphoneTrouble(
                    title: notice.title,
                    subtitle: notice.subtitle,
                    showsSettingsAction: notice.showsMicrophoneSettingsAction
                ),
                afterPublish: .startMicrophoneNoticeTimer
            )
        }
        if let title = world.clipboardNoticeTitle {
            return Resolution(
                .dictationClipboard,
                .dictationCopiedToClipboard(title: title),
                afterPublish: .startClipboardNoticeTimer
            )
        }
        if let update = world.helpiiUpdate {
            return Resolution(.helpiiUpdateReread, .helpiiUpdate(railKey: update.railKey, kind: update.kind))
        }
        if let meeting = world.meetingCountdown {
            return Resolution(
                .meetingCountdown,
                .meetingCountdown(title: meeting.title, startsAt: meeting.startsAt, hasJoinAction: meeting.hasJoinAction)
            )
        }
        if let notice = world.documentNotice {
            return Resolution(
                .documentNotice,
                .documentFolderAccessDenied(subtitle: notice.subtitle, showsDontShowAgain: notice.showsDontShowAgain)
            )
        }
        if world.isMorningInviteEligible {
            allowsMorningSuggestionsPreparation = true
            outbox.append(.prepareMorningSuggestions)
            if world.hasActiveMorningNotice {
                return Resolution(.morningInvite, .morningSuggestions, afterPublish: .morningSuggestionsShown)
            }
        }
        if !expanded {
            if world.isSpotifyVoiceTipActive {
                return Resolution(.spotifyTip, .spotifyVoiceTip)
            }
            if world.hasSidecarLearningSuggestion {
                return Resolution(.sidecarSuggestion, .sidecarLearningSuggestion)
            }
        }
        if let word = world.learnedDictationWord {
            return Resolution(.learnedWord, .dictionaryWordLearned(word: word))
        }
        if introHelpiiPeekActive {
            return Resolution(.introHatchPeek, .introHatchPeek)
        }
        if introSkillPingActive {
            return Resolution(.introSkillPing, .introSkillPing)
        }
        if preSign {
            if introHomeWelcomeActive, hoveredOverNotch || introHomeWelcomeAutoShownPin {
                return Resolution(.preSignPinned, .onboardingPinned)
            }
        } else {
            if b, !userManuallyDismissedOnboardingPin {
                return Resolution(.onboardingPinned, .onboardingPinned)
            }
            if world.activeSkillCount > 0, world.skillPinnedStateEnabled {
                return Resolution(.skillPinned, .skillPinned(count: world.activeSkillCount))
            }
            if world.isRestingMarkAllowed, lastObservedRestingMarkIsWorking {
                return Resolution(.restingMark, .restingMark(isCursorDocked: world.isCursorRestingInDock))
            }
        }
        if world.isCursorRestingInDock {
            return Resolution(.dockedIdle, .dockedIdle)
        }
        return Resolution(.idle, .idle)
    }
}
