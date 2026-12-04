import AppKit
import HelpiiModel
import HelpiiSound
import CompanionApp
import SurfacesApp
import WorkApp
import Foundation
import NotchCore
import OnboardingKit
import AppCore
import ShortcutsKit
import SystemContext
import Testing
import VoiceKit

@testable import CompanionApp
@testable import SurfacesApp
@testable import WorkApp
@testable import HeyHelpii

/// From the shell over fakes.
@MainActor @Suite struct VoiceShellTests {
    private func onboarded() -> ShellRig {
        let rig = ShellRig(replies: [])
        rig.defaults.set(true, forKey: OnboardingCoordinator.providerConnectedKey)
        rig.defaults.set(true, forKey: OnboardingDefaultsKey.onboardingCompleted)
        rig.defaults.set(true, forKey: OnboardingDefaultsKey.permissionIntroAcknowledged)
        rig.defaults.set(true, forKey: OnboardingDefaultsKey.introDismissed)
        rig.defaults.set(1.0, forKey: OnboardingDefaultsKey.tutorialCompletedAt)
        rig.surfaces.startCursorAndNotch()
        return rig
    }

    @Test func doubleControlOpensFocusesAndClosesTheChat() {
        let rig = onboarded()
        defer { rig.cleanUp() }
        let effects = rig.shell.companion.surfaceEffects!
        let notch = rig.shell.surfaces.notch
        notch.refresh()
        let world = notch.shell.presenter.world
        #expect(world.routesRepliesToChatWhenOnboarded, "auth \(world.isAuthenticated) done \(world.hasCompletedOnboarding) tutorial \(world.isTutorialActive) intro \(world.isOnboardingIntroActive)")
        effects.textTriggerPressed()
        #expect(notch.shell.presenter.isNotchChatSessionOpen)
        #expect(!notch.shell.presenter.isTextInputActive)
        #expect(rig.companionRig.chimes.played.last == .controlDoubleTapOpenedTextInput)

        let request = notch.shell.presenter.tabs.composerFocusRequestID
        notch.mutatePresenter { presenter, _ in presenter.notchChatComposerIsFocused = false }
        effects.textTriggerPressed()
        #expect(notch.shell.presenter.isNotchChatSessionOpen)
        #expect(notch.shell.presenter.tabs.composerFocusRequestID == request + 1)

        notch.mutatePresenter { presenter, _ in presenter.notchChatComposerIsFocused = true }
        effects.textTriggerPressed()
        #expect(!notch.shell.presenter.isNotchChatSessionOpen)
        #expect(rig.companionRig.chimes.played.last == .controlDoubleTapClosedTextInput)
    }

    @Test func doubleControlIsIgnoredWhileDictationRecords() {
        let rig = onboarded()
        defer { rig.cleanUp() }
        rig.companionRig.dictation.isRecordingFromKeyboard = true
        rig.shell.companion.handle(shortcut: .textTriggerPressed)
        #expect(!rig.shell.surfaces.notch.shell.presenter.isNotchChatSessionOpen)
    }

    @Test func aFinishedReplyKeepsItsCountdownAcrossRefreshes() {
        let rig = onboarded()
        defer { rig.cleanUp() }
        let state = rig.environment.companionState
        let notch = rig.shell.surfaces.notch
        state.isTextResponseInProgress = true
        state.textResponseStreamingText = "answer"
        state.textResponseHasFinishedStreaming = true
        notch.refresh()
        notch.refresh()
        notch.refresh()
        #expect(notch.responseModel.hasFinishedStreaming)
        #expect(notch.responseModel.text == "answer")
        notch.responseModel.dismiss(reason: "auto_dismiss")
        #expect(!state.isTextResponseInProgress)
        #expect(!state.textResponseHasFinishedStreaming)
    }

    @Test func aNewReplyRestartsAFinishedCard() {
        let rig = onboarded()
        defer { rig.cleanUp() }
        let state = rig.environment.companionState
        let notch = rig.shell.surfaces.notch
        state.isTextResponseInProgress = true
        state.textResponseStreamingText = "old"
        state.textResponseHasFinishedStreaming = true
        notch.refresh()
        state.textResponseStreamingText = "new"
        state.textResponseHasFinishedStreaming = false
        notch.refresh()
        #expect(!notch.responseModel.hasFinishedStreaming)
        #expect(notch.responseModel.text == "new")
    }

    @Test func dockPolicyFollowsTheKeyAndAbsentIsOn() {
        let rig = ShellRig(replies: [])
        defer { rig.cleanUp() }
        var platform = rig.shell.work.platform
        var regular = false
        var sets: [Bool] = []
        platform.isRegularActivationPolicy = { regular }
        platform.setRegularActivationPolicy = {
            regular = $0
            sets.append($0)
        }
        platform.applyDockPolicy(defaults: rig.defaults)
        #expect(sets == [true])
        platform.applyDockPolicy(defaults: rig.defaults)
        #expect(sets == [true])
        rig.defaults.set(false, forKey: SharedPreferenceKey.dockIcon)
        platform.applyDockPolicy(defaults: rig.defaults)
        #expect(sets == [true, false])
    }

    @Test func prepareAppliesTheRecordingsDefault() async {
        let rig = ShellRig(replies: [])
        defer { rig.cleanUp() }
        await rig.shell.prepare()
        #expect(!rig.environment.capture.showInRecordings)
        let unprotected = ShellRig(replies: [])
        defer { unprotected.cleanUp() }
        unprotected.defaults.set(true, forKey: SharedPreferenceKey.showInScreenRecordings)
        await unprotected.shell.prepare()
        #expect(unprotected.environment.capture.showInRecordings)
    }

    @Test func helpMenuAndSettingsCommandExist() {
        let menu = ApplicationDelegate.makeMainMenu()
        let items = menu.items.compactMap(\.submenu).flatMap(\.items)
        #expect(items.contains { $0.title == "Report a Bug…" })
        #expect(items.contains { $0.title == "Request a Feature…" })
        #expect(items.contains { $0.keyEquivalent == "," && $0.action == #selector(ApplicationDelegate.openSettingsFromMenu(_:)) })
    }

    @Test func helpMailHasNoRecipient() throws {
        let body = HelpMailDraft.body(version: "1", build: "2", macOS: "m", mac: "Mac", screens: 2, triggeredFrom: "menu_bar_help")
        #expect(body.hasPrefix("Hey team,\n\n<describe the bug or the feature you want>\n\n--\n\n"))
        #expect(body.contains("Number of screens: 2"))
        let url = try #require(HelpMailDraft.url(body: body))
        #expect(url.scheme == "mailto")
        #expect(url.absoluteString.hasPrefix("mailto:?"))
    }

    @Test func theBugReportStateCarriesItsSections() throws {
        let document = ShellBugReport.document(
            id: "r1", version: "1.0", settings: ["screenShareDemoModeEnabled": "false"], permissions: PermissionStatus(accessibility: true),
            displays: ["1512x982@2.0"], bundlePath: "/Applications/HeyHelpii.app", voiceState: "idle", lastTranscript: nil)
        let text = String(decoding: try document.encodedRedacted(), as: UTF8.self)
        #expect(text.contains("\"reportIdentifier\" : \"r1\""))
        #expect(text.contains("\"accessibility\" : true"))
        #expect(text.contains("\"voiceState\" : \"idle\""))
        #expect(document.installLocation.category == "applications")
    }

    @Test func instantTooltipsAreRegistered() throws {
        let suite = "tooltips-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        ApplicationDelegate.registerLaunchDefaults(defaults)
        #expect(defaults.object(forKey: "NSInitialToolTipDelay") as? Int == 0)
    }

    @Test func aJobsCommentaryReachesTheVoiceLane() {
        let rig = ShellRig(replies: [])
        defer { rig.cleanUp() }
        let request = JobTurnRequest(jobID: "j", helpiiSlug: nil, threadKey: "t", turnID: "x", title: "Report", prompt: "p", systemAdditions: [], workspace: rig.root, attachments: [])
        rig.shell.work.jobs.onCommentary?(request, "reading the file")
        #expect(rig.shell.companion.pendingNotes.contains { $0.text.contains("Job \"Report\" is still busy; its latest words: \"reading the file\"") })
    }

    @Test func theFailedNoteCarriesTheSlugAndHowToRetry() {
        let note = WorkFinishPolicy.silentNote(name: "Ada", slug: "ada", failed: true, task: "the report")
        #expect(note.contains("(helpii_slug: ada) FAILED"))
        #expect(note.contains("send that Helpii the same task with sessions_send"))
        #expect(WorkFinishPolicy.silentNote(name: "Job", slug: nil, failed: false, task: "t").contains("was INTERRUPTED"))
    }

    @Test func dictationStepsMapByName() {
        for step in OnboardingKit.OnboardingTutorialStep.allCases {
            #expect(ShellDictationTutorial.dictationStep(step) != nil)
        }
    }
}
