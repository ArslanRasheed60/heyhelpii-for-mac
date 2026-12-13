import AppKit
import HelpiiDesign
import CursorMotionKit
import NotchChatUI
import NotchCore
import NotchUI
import AppCore
import PortraitsKit
import SwiftUI

extension NotchCoordinator {
    func makeActions() -> NotchSurfaceActions {
        var actions = NotchSurfaceActions()
        actions.dismissClipboardNotice = { [weak self] in self?.ownInputs.clipboardNoticeTitle = nil }
        actions.dismissLearnedWord = { [weak self] in self?.ownInputs.learnedDictationWord = nil }
        actions.removeLearnedWord = { [weak self] in
            guard let self else { return }
            if let word = self.ownInputs.learnedDictationWord { self.noticeActions.removeLearnedWord(word) }
            self.ownInputs.learnedDictationWord = nil
        }
        actions.dismissMicrophoneNotice = { [weak self] in self?.ownInputs.microphoneNotice = nil }
        actions.openMicrophoneSettings = { [weak self] in self?.environment.features.work?.openSettings(section: .microphone) }
        actions.dismissMeeting = { [weak self] in
            self?.noticeActions.dismissMeeting()
            self?.ownInputs.meetingCountdown = nil
        }
        actions.joinMeeting = { [weak self] in
            guard let self else { return }
            if let url = self.noticeActions.joinMeeting() ?? self.ownInputs.meetingPrimaryURL { NSWorkspace.shared.open(url) }
            self.ownInputs.meetingCountdown = nil
        }
        actions.closeComposer = { [weak self] in self?.mutatePresenter { $0.closeTextInput(now: $1) } }
        actions.closeTutorialComposer = { [weak self] in
            self?.mutatePresenter { $0.closeTextInput(now: $1) }
            self?.onTutorialComposerClosed()
        }
        actions.readAloudToggled = { [weak self] on in self?.environment.defaults.set(on, forKey: NotchPreferencesKey.libraryModeEnabled.rawValue) }
        actions.checkForUpdates = {}
        actions.logOut = {}
        actions.quit = { NSApp?.terminate(nil) }
        actions.closeOnboardingPin = { [weak self] in self?.mutatePresenter { $0.dismissOnboardingPinManually(now: $1) } }
        return actions
    }

    func makeExternalSurfaces() -> NotchExternalSurfaces {
        var external = NotchExternalSurfaces()
        external.textInput = { [weak self] context in
            guard let self else { return AnyView(EmptyView()) }
            return AnyView(
                NotchTextInputSurface(model: self.takeoverComposer, availableWidth: context.availableWidth))
        }
        external.textResponse = { [weak self] context in
            guard let self else { return AnyView(EmptyView()) }
            return AnyView(
                NotchTextResponseSurface(
                    model: self.responseModel, hardwareNotchTopInset: context.hardwareNotchTopInset,
                    open: { NSWorkspace.shared.open($0) }, copy: { [weak self] in self?.chatServices.copyToClipboard($0) }
                ) {
                    NotchTextInputSurface(model: self.followUpComposer, availableWidth: context.availableWidth)
                })
        }
        external.agentPeek = { [weak self] context in
            guard let self else { return AnyView(EmptyView()) }
            return self.peekSurface(context)
        }
        external.voicePill = { [weak self] _ in
            self?.voicePillView(.notch) ?? AnyView(EmptyView())
        }
        external.onboardingCard = { [weak self] context in self?.onboardingCard(context) ?? AnyView(EmptyView()) }
        external.introSkillPing = { [weak self] _ in
            guard let self else { return AnyView(EmptyView()) }
            return AnyView(
                RenderServerLoop(size: NotchMotionConsumers.introSkillPingSize, tracks: [NotchMotionConsumers.introSkillPing], isStatic: self.platform.reduceMotion()) {
                    IntroSkillPingContent(
                        color: Color(nsColor: NSColor(hexString: OverlayCursorColorChoice.matching(hex: self.environment.defaults.string(forKey: SharedPreferenceKey.cursorColorHex)).hex)),
                        pulse: self.ownInputs.powerUpPulse, direction: self.ownInputs.powerUpDirection, glow: self.ownInputs.introPingGlow)
                })
        }
        external.other = { [weak self] kind, context in
            guard let self else { return AnyView(Color.clear) }
            let surface = self.otherSurface(kind, presentation: context.presentation, top: context.hardwareNotchTopInset)
            return self.content()?.applyPortraits(surface) ?? surface
        }
        external.agentFace = { [weak self] task in
            guard let self else { return AnyView(EmptyView()) }
            if let face = self.content()?.agentFace(seed: task.seed, title: task.title) { return face }
            let face = AnyView(HelpiiCharacterPortrait(seed: task.seed, size: 26, mood: .running))
            return self.content()?.applyPortraits(face) ?? face
        }
        return external
    }

    private func peekSurface(_ context: NotchExternalSurfaces.Context) -> AnyView {
        let top = context.hardwareNotchTopInset
        let screenHeight = shell.environment.screens.primaryNotchScreen?.frame.height
        // The peek refreshes the agents' file index when it shows.
        environment.features.work?.refreshAgentFileIndex()
        return AnyView(
            NotchHeyHelpiiPeekSurface(
                model: peek, hardwareNotchTopInset: top,
                resizeHandles: AnyView(
                    NotchChatResizeHandles(store: sizeStore, screenHeight: screenHeight, top: top) { [weak self] _ in self?.refresh() }
                ),
                home: { [weak self] in
                    ZStack(alignment: .bottom) {
                        self?.content()?.peekHome() ?? self?.defaultPeekHome() ?? AnyView(EmptyView())
                        if let self { ApprovalCardView(center: self.environment.approvals, model: self.approvalCard) }
                    }
                },
                chat: { [weak self] in
                    ZStack(alignment: .bottom) {
                        if let self {
                            NotchHeyHelpiiChatView(model: self.chatView)
                            ApprovalCardView(center: self.environment.approvals, model: self.approvalCard)
                        }
                    }
                },
                settings: { [weak self] in
                    ZStack(alignment: .bottom) {
                        if let self {
                            NotchSettingsTab(
                                content: self.content()?.peekSettings(sectionIndex: self.settingsSectionBinding) ?? AnyView(EmptyView()),
                                keyHold: self.settingsKeyHold)
                        }
                        if let self { ApprovalCardView(center: self.environment.approvals, model: self.approvalCard) }
                    }
                },
                document: { [weak self] in
                    if let self, let path = self.shell.presenter.tabs.documentPath {
                        SurfacesDocumentViewerSlot(
                            path: path, composer: self.documentComposer, services: self.chatServices,
                            close: { [weak self] in self?.mutatePresenter { $0.closeDocument(now: $1) } }
                        ) { url in
                            self.content()?.documentContent(url: url) ?? AnyView(EmptyView())
                        }
                        ApprovalCardView(center: self.environment.approvals, model: self.approvalCard)
                    }
                },
                fullReply: { [weak self] entryID in
                    if let self, let entry = self.handOffs.entry(id: entryID) {
                        ZStack(alignment: .bottom) {
                            NotchHeyHelpiiChatFullReply(
                                entry: entry, agentName: self.chatView.liveWork?.displayName(for: entry) ?? HeyHelpiiChatHandOffs.defaultAgentName,
                                composer: self.fullReplyComposer, services: self.chatServices,
                                close: { [weak self] in
                                    self?.mutatePresenter { presenter, _ in presenter.tabs.closeFullReply(reason: nil) }
                                },
                                publishHeight: { [weak self] height in
                                    self?.mutatePresenter { presenter, _ in presenter.tabs.fullReplyContentHeight = height }
                                })
                            ApprovalCardView(center: self.environment.approvals, model: self.approvalCard)
                        }
                    } else {
                        // The reply is gone (removed, or another account): the report closes so the chat shows again
                        // instead of an empty panel.
                        Color.clear.onAppear { [weak self] in
                            self?.mutatePresenter { presenter, _ in presenter.tabs.closeFullReply(reason: nil) }
                        }
                    }
                }))
    }

    func otherSurface(_ kind: NotchSurfaceKind, presentation: NotchPresentation, top: CGFloat) -> AnyView {
        switch kind {
        case .skillPinned:
            var count = 0
            if case .skillPinned(let pinned)? = presentation.liveEvent { count = pinned }
            return AnyView(NotchSkillPinnedContent(count: count, face: { [weak self] index in self?.noticeActions.pinnedSkillFace(index) }))
        case .sidecarLearningSuggestion:
            if presentation == .liveEvent(.spotifyVoiceTip) {
                return AnyView(
                    NotchSpotifyVoiceTipSurface(
                        appIcon: NotchLearningPrompt.ownAppIcon, spotifyIcon: NotchLearningPrompt.appIcon(bundleIdentifier: "com.spotify.client")
                    ) { [weak self] in
                        self?.noticeActions.dismissSpotifyTip()
                        self?.ownInputs.isSpotifyVoiceTipActive = false
                    })
            }
            return AnyView(
                NotchSidecarLearningSuggestionSurface(
                    displayName: ownInputs.learningPrompt?.displayName ?? "", appIcon: NotchLearningPrompt.ownAppIcon,
                    skillAppIcon: NotchLearningPrompt.appIcon(bundleIdentifier: ownInputs.learningPrompt?.bundleIdentifier),
                    activate: { [weak self] in
                        self?.noticeActions.activateLearning()
                        self?.ownInputs.hasSidecarLearningSuggestion = false
                    }))
        case .mutedSpeakerVoiceReply:
            var title = ""
            if case .voiceReplyMutedCopiedToClipboard(let value)? = presentation.liveEvent { title = value }
            return AnyView(
                NotchMutedSpeakerVoiceReplySurface(
                    title: title, subtitle: ownInputs.mutedVoiceReplyNoticeSubtitle, actionTitle: ownInputs.mutedVoiceReplyNoticeActionTitle,
                    top: top, notices: notices,
                    restore: { [weak self] in
                        self?.noticeActions.restoreOutputVolume()
                        self?.ownInputs.mutedVoiceReplyNoticeTitle = nil
                    },
                    dismiss: { [weak self] in self?.ownInputs.mutedVoiceReplyNoticeTitle = nil }))
        case .documentAccess:
            var subtitle = ""
            var dontShow = false
            if case .documentFolderAccessDenied(let text, let shows)? = presentation.liveEvent {
                subtitle = text
                dontShow = shows
            }
            return AnyView(
                NotchDocumentAccessSurface(
                    title: SurfacesNoticeActions.documentAccessTitle, subtitle: subtitle, showsDontShowAgain: dontShow, top: top,
                    givePermission: { [weak self] in
                        if let url = SurfacesNoticeActions.filesAndFoldersSettings { NSWorkspace.shared.open(url) }
                        self?.ownInputs.documentNotice = nil
                    },
                    dontShowAgain: { [weak self] in
                        self?.environment.defaults.set(true, forKey: SurfacesNoticeActions.documentAccessDontShowKey)
                        self?.ownInputs.documentNotice = nil
                    },
                    dismiss: { [weak self] in self?.ownInputs.documentNotice = nil }))
        case .helpiiUpdate:
            if case .helpiiUpdate(let key, let updateKind)? = presentation.liveEvent {
                if let view = content()?.updateCard(railKey: key, kind: updateKind, hardwareNotchTopInset: top) { return view }
                if let view = updateCardView(railKey: key, top: top) { return view }
            }
            return AnyView(Color.clear)
        case .helpiiDrive:
            var isConsent = false
            if case .helpiiDriveConsent? = presentation.liveEvent { isConsent = true }
            return content()?.driveSurface(isConsent: isConsent, hardwareNotchTopInset: top) ?? AnyView(Color.clear)
        case .morningSuggestions:
            if let view = content()?.morningSurface(hardwareNotchTopInset: top) { return view }
            return AnyView(
                NotchMorningSuggestionsSurface(
                    card: ownInputs.morningCard, top: top,
                    appearance: { [weak self] slug in
                        guard let self else { return PortraitRoster.defaultAppearance(forSlug: slug) }
                        return PortraitRoster.appearance(forSlug: slug, in: self.rosterPortraits ?? SurfacesRosterPortraits(documents: self.environment.jobDocuments))
                    },
                    primary: { [weak self] in self?.noticeActions.morningPrimary() },
                    secondary: { [weak self] in self?.noticeActions.morningSecondary() }))
        case .tutorialInvite:
            var showsContinue = true
            var isResume = false
            if case .onboardingTutorialResume(let shows)? = presentation.liveEvent {
                showsContinue = shows
                isResume = true
            }
            _ = showsContinue
            return tutorialInvite(isResume, top)
        default:
            return AnyView(Color.clear)
        }
    }
}

struct SurfacesDocumentViewerSlot: View {
    let path: String
    @ObservedObject var composer: NotchChatComposerModel
    let services: NotchChatServices?
    let close: () -> Void
    let content: (URL) -> AnyView

    var body: some View {
        NotchDocumentViewer(path: path, composer: composer.followUpEntry == nil ? nil : composer, services: services, close: close) { url in
            content(url)
        }
    }
}
