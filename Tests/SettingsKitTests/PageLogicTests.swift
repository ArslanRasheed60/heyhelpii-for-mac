import Foundation
import AppKit
import Testing
@testable import SettingsKit

@MainActor
@Suite struct VoiceTests {
    private func make(_ store: InMemorySettingsStore = InMemorySettingsStore(), services: FakeVoice? = nil) -> VoiceSettingsModel {
        VoiceSettingsModel(store: store, services: services ?? FakeVoice(), languages: sampleLanguages, sections: sampleVoiceSections)
    }

    @Test func captionsDefaultOff() {
        #expect(!make().captionsEnabled)
    }

    @Test func automaticGetterAndSetter() {
        let store = InMemorySettingsStore()
        let model = make(store)
        #expect(model.isAutomatic)
        #expect(model.disclosureValue == "Automatic")
        #expect(model.disclosureLine == nil)  // The value beside it already says Automatic.
        model.setAutomatic(false)
        #expect(!model.isAutomatic)
        model.toggleLanguage("fr")
        model.setAutomatic(true)
        #expect(model.isAutomatic)
        #expect(store.stringArray(forKey: "selectedVoiceLanguageCodes") == [])
    }

    @Test func limitOfFiveSetsAndClearsFlag() {
        let store = InMemorySettingsStore()
        let model = make(store)
        model.setAutomatic(false)
        for code in ["fr", "en", "de", "es", "it"] { model.toggleLanguage(code) }
        #expect(!model.languageLimitReached)
        model.toggleLanguage("ja")
        #expect(model.languageLimitReached)
        #expect(model.selectedLanguageCodes.count == 5)
        model.toggleLanguage("fr")
        #expect(!model.languageLimitReached)
        #expect(store.stringArray(forKey: "selectedVoiceLanguageCodes") == ["en", "de", "es", "it"])
    }

    @Test func linesForChosenLanguages() {
        let model = make()
        model.setAutomatic(false)
        model.toggleLanguage("fr")
        #expect(model.disclosureLine == nil)  // The value beside it already names French.
        model.toggleLanguage("en")
        #expect(model.disclosureLine == "Whichever you speak")
        #expect(model.disclosureValue == "French, English")
    }

    @Test func countDrivesCopy() {
        let model = make()
        #expect(model.languageCountCaption == "6 supported")
        #expect(model.searchPlaceholder == "Search 6 languages")
    }

    @Test func listToggleClearsSearch() {
        let model = make()
        model.languageSearchText = "x"
        model.toggleLanguageList()
        #expect(model.isLanguageListOpen)
        #expect(model.languageSearchText == "")
    }

    @Test func noMatchCopy() {
        let model = make()
        model.languageSearchText = "zzz"
        #expect(model.noMatchesText == "No languages match \"zzz\".")
    }

    @Test func speedOptionsAndOnlyChangesPersist() {
        #expect(VoiceSpeedOption.all.map(\.rate) == [0.5, 0.75, 1, 1.25, 1.5])
        #expect(VoiceSpeedOption.all.map(\.label) == ["0.5x", "0.75x", "1x", "1.25x", "1.5x"])
        let store = InMemorySettingsStore()
        let services = FakeVoice()
        let model = make(store, services: services)
        #expect(model.selectedSpeed == 1)
        model.selectSpeed(1)
        #expect(store.double(forKey: SettingsKey.speechSpeed) == nil)
        model.selectSpeed(1.25)
        #expect(store.double(forKey: "selectedRealtimeSpeechSpeed") == 1.25)
        #expect(services.rates == [1.25])
    }

    @Test func pressAlwaysPreviewsAndWritesOnChange() {
        let store = InMemorySettingsStore()
        let services = FakeVoice()
        let model = make(store, services: services)
        model.selectVoice("b")
        model.selectVoice("b")
        #expect(store.string(forKey: "selectedRealtimeVoiceID") == "b")
        #expect(services.previews.count == 2)
        #expect(services.previews[0].1 == 1)
    }

    @Test func unknownVoiceFallsBackToFirst() {
        #expect(make(InMemorySettingsStore([SettingsKey.voiceID: "cedar"])).effectiveVoiceID == "a")
        #expect(make(InMemorySettingsStore([SettingsKey.voiceID: "b"])).effectiveVoiceID == "b")
    }

    @Test func lifecycle() {
        let services = FakeVoice()
        let model = make(services: services)
        model.pageAppeared()
        #expect(services.prefetched == ["a", "b"])
        model.pageDisappeared()
        #expect(services.stops == 1)
    }

    /// A sample that could not be made is remembered for its voice until another sample is asked for, the list is
    /// loaded again, or the page is left.
    @Test func aFailedSampleIsForgottenWhenItNoLongerApplies() {
        let model = make()
        #expect(model.previewFailedID == nil)
        model.previewFailedID = "a"
        model.selectVoice("a")
        #expect(model.previewFailedID == nil)
        model.previewFailedID = "a"
        model.selectVoice("b")
        #expect(model.previewFailedID == nil)
        model.previewFailedID = "b"
        model.pageAppeared()
        #expect(model.previewFailedID == nil)
        model.previewFailedID = "b"
        model.pageDisappeared()
        #expect(model.previewFailedID == nil)
    }
}

@MainActor
@Suite struct MicrophoneTests {
    @Test func statusColorsFollowTheController() {
        #expect(MicrophoneTestStatus.noAudio.statusColorHex == "#FFB224")
        #expect(MicrophoneTestStatus.permissionOff.statusColorHex == "#FFB224")
        #expect(MicrophoneTestStatus.failedToStart.statusColorHex == "#FFB224")
        #expect(MicrophoneTestStatus.receiving.statusColorHex == "#2563eb")
        #expect(MicrophoneTestStatus.listening.statusColorHex == "#9093A0")
    }

    @Test func barThresholds() {
        #expect(MicrophoneLevelBars.paint(index: 0, level: 0) == .unlit)
        #expect(MicrophoneLevelBars.paint(index: 0, level: 0.01) == .green)
        #expect(MicrophoneLevelBars.paint(index: 9, level: 1) == .green)
        #expect(MicrophoneLevelBars.paint(index: 10, level: 1) == .amber)
        #expect(MicrophoneLevelBars.paint(index: 12, level: 1) == .amber)
        #expect(MicrophoneLevelBars.paint(index: 13, level: 1) == .red)
        #expect(MicrophoneLevelBars.paint(index: 15, level: 1) == .red)
    }

    @Test func litIsStrictlyGreater() {
        // level * 16 == 8 lights bars 0...7 only.
        #expect(MicrophoneLevelBars.paint(index: 7, level: 0.5) == .green)
        #expect(MicrophoneLevelBars.paint(index: 8, level: 0.5) == .unlit)
    }

    @Test func statusCopy() {
        #expect(MicrophoneTestStatus.idle.rawValue == "Tap to test selected input")
        #expect(MicrophoneTestStatus.noAudio.rawValue == "HeyHelpii can't hear you. Try different microphone.")
        #expect(MicrophoneTestStatus.allCases.count == 7)
    }

    @Test func filtersAggregateDevicesAndDefaultSelection() {
        let services = FakeMicrophone()
        services.devices = [
            MicrophoneDeviceOption(id: MicrophoneSentinel.systemDefault, displayName: "System Default", isSystemDefault: true),
            MicrophoneDeviceOption(id: "CADefaultDeviceAggregate-1", displayName: "x"),
            MicrophoneDeviceOption(id: "usb", displayName: "USB"),
        ]
        let model = MicrophoneSettingsModel(store: InMemorySettingsStore(), services: services)
        model.refreshDevices()
        #expect(model.devices.map(\.id) == [MicrophoneSentinel.systemDefault, "usb"])
        #expect(model.isSelected(model.devices[0]))
        #expect(!model.isSelected(model.devices[1]))
    }

    @Test func selectPersistsOnlyOnChange() {
        let store = InMemorySettingsStore()
        let services = FakeMicrophone()
        let model = MicrophoneSettingsModel(store: store, services: services)
        let usb = MicrophoneDeviceOption(id: "usb", displayName: "USB")
        model.select(usb)
        model.select(usb)
        #expect(services.changed == ["usb"])
        #expect(store.string(forKey: "selectedMicrophoneCaptureDeviceID") == "usb")
    }

    @Test func testStartsReportsAndStopResets() {
        let services = FakeMicrophone()
        let model = MicrophoneSettingsModel(store: InMemorySettingsStore(), services: services)
        model.toggleTest()
        services.update?(.receiving, 0.6)
        #expect(model.testStatus == .receiving)
        #expect(model.level == 0.6)
        model.toggleTest()
        #expect(services.stops == 1)
        #expect(model.testStatus == .idle)
        #expect(model.level == 0)
        services.update?(.receiving, 0.9)
        #expect(model.level == 0)
    }

    @Test func disappearOnlyStopsARunningTest() {
        let services = FakeMicrophone()
        let model = MicrophoneSettingsModel(store: InMemorySettingsStore(), services: services)
        model.stopTest()
        #expect(services.stops == 0)
    }
}

@MainActor
@Suite struct DictationTests {
    private func make(_ store: InMemorySettingsStore = InMemorySettingsStore()) -> DictationPageModel {
        DictationPageModel(store: store, languages: sampleLanguages)
    }

    @Test func defaults() {
        let model = make()
        #expect(model.isAutoDetectEnabled)
        #expect(model.selectedLanguageCode == "en")
        #expect(model.words == ["HeyHelpii", "Claude"])
    }

    @Test func multiSentinelResetsToEnglish() {
        let store = InMemorySettingsStore([SettingsKey.dictationLanguage: "multi"])
        let model = make(store)
        model.pageAppeared()
        #expect(model.selectedLanguageCode == "en")
        #expect(store.string(forKey: "HelpiiDictationLanguage") == "en")
    }

    @Test func sortAndFilter() {
        let model = make()
        #expect(model.visibleLanguages.map(\.code) == ["en", "fr", "de", "it", "ja", "es"])
        model.languageSearchText = "  GER "
        #expect(model.visibleLanguages.map(\.code) == ["de"])
        model.languageSearchText = "ja"
        #expect(model.visibleLanguages.map(\.code) == ["ja"])
    }

    @Test func addTrimsWritesNewlineJoinedAndClearsDraft() {
        let store = InMemorySettingsStore()
        let model = make(store)
        model.draftWord = "  Arslan "
        model.addDraftWord()
        #expect(store.string(forKey: "HelpiiDictationCustomWords") == "HeyHelpii\nClaude\nArslan")
        #expect(model.draftWord == "")
    }

    @Test func thePageFollowsDictationsRules() {
        let store = InMemorySettingsStore([SettingsKey.dictationCustomWords: "Figma, Notion\nfigma\n  Linear  \n\n" + String(repeating: "x", count: 61)])
        let model = make(store)
        #expect(model.words == ["Figma", "Notion", "Linear"])
        model.draftWord = "NOTION"
        model.addDraftWord()
        #expect(model.words == ["Figma", "Notion", "Linear"])
        #expect(model.draftWord == "NOTION")
        model.draftWord = String(repeating: "y", count: 61)
        model.addDraftWord()
        #expect(model.words.count == 3)
        model.removeWord("figma")
        #expect(model.words == ["Notion", "Linear"])
        #expect(store.string(forKey: "HelpiiDictationCustomWords") == "Notion\nLinear")
    }

    @Test func rejectsEmptyDuplicateAndOverLimit() {
        let store = InMemorySettingsStore()
        let model = make(store)
        model.draftWord = "   "
        model.addDraftWord()
        model.draftWord = "Claude"
        model.addDraftWord()
        #expect(model.words.count == 2)
        for index in 0..<48 {
            model.draftWord = "w\(index)"
            model.addDraftWord()
        }
        #expect(model.words.count == 50)
        model.draftWord = "over"
        model.addDraftWord()
        #expect(model.words.count == 50)
    }

    @Test func removeRejoins() {
        let store = InMemorySettingsStore()
        make(store).removeWord("HeyHelpii")
        #expect(store.string(forKey: SettingsKey.dictationCustomWords) == "Claude")
    }
}

@MainActor
@Suite struct CursorTests {
    @Test func hexValuesAndFallback() {
        #expect(CursorColorChoice.allCases.map(\.hex) == [
            "#FF4C4C", "#3380FF", "#D4A017", "#26C281",
            "#8E5CF7", "#FF5CA8", "#FF8A2B", "#14B8C4", "#5856D6", "#6E6E73",
        ])
        #expect(CursorColorChoice.resolve(hex: nil) == .blue)
        #expect(CursorColorChoice.resolve(hex: "#000000") == .blue)
        #expect(CursorColorChoice.resolve(hex: "#26c281") == .green)
    }

    @Test func accessibility() {
        #expect(CursorColorChoice.red.accessibilityLabel == "Red cursor")
        #expect(CursorColorChoice.purple.accessibilityLabel == "Purple cursor")
        #expect(CursorColorChoice.graphite.accessibilityLabel == "Graphite cursor")
    }

    @Test func addedColorsRoundTrip() {
        for choice in [CursorColorChoice.purple, .pink, .orange, .teal, .indigo, .graphite] {
            #expect(CursorColorChoice.resolve(hex: choice.hex) == choice)
            #expect(CursorColorChoice.resolve(hex: choice.hex.lowercased()) == choice)
        }
        #expect(CursorColorChoice.resolve(hex: "#14B8C4") == .teal)
    }

    @Test func selectWritesOnChangeOnly() {
        let store = InMemorySettingsStore()
        let services = FakeCursor()
        let model = CursorSettingsModel(store: store, services: services)
        model.select(.blue)
        #expect(store.values.isEmpty)
        model.select(.red)
        #expect(store.string(forKey: "overlayCursorColorHex") == "#FF4C4C")
        #expect(services.colors == ["#FF4C4C"])
    }

    @Test func dockingReadsBackFromService() {
        let services = FakeCursor()
        let model = CursorSettingsModel(store: InMemorySettingsStore(), services: services)
        model.setDocked(true)
        #expect(model.isDocked)
        services.isCursorDocked = false
        services.refuseDocking = true
        model.setDocked(true)
        #expect(!model.isDocked)
    }
}

@MainActor
@Suite struct AgentsTests {
    private func make(_ store: InMemorySettingsStore = InMemorySettingsStore(), services: FakeAgents? = nil, probe: FakeProbe = FakeProbe()) -> AgentsSettingsModel {
        AgentsSettingsModel(store: store, services: services ?? FakeAgents(), inspector: AgentPermissionInspector(probe: probe, timeoutSeconds: 0.2))
    }

    @Test func defaults() {
        let model = make()
        #expect(model.suggestsAgentTasks)
        #expect(model.speaksAnnouncements)
        #expect(model.showsCursorText)
        #expect(model.folderText == "Default")
    }

    @Test func askBeforeDrivingIsOnByDefaultAndSaves() {
        let store = InMemorySettingsStore()
        let model = make(store)
        #expect(model.asksBeforeDriving)
        #expect(SettingsKey.asksBeforeDrivingDefault)
        model.setAsksBeforeDriving(false)
        #expect(!model.asksBeforeDriving)
        #expect(store.bool(forKey: "HeyHelpiiAsksBeforeDriving") == false)
        #expect(!make(store).asksBeforeDriving)
    }

    @Test func askBeforeCommandsIsOnByDefaultAndSaves() {
        let store = InMemorySettingsStore()
        let model = make(store)
        #expect(model.asksBeforeCommands)
        #expect(SettingsKey.asksBeforeCommandsDefault)
        model.setAsksBeforeCommands(false)
        #expect(!model.asksBeforeCommands)
        #expect(store.bool(forKey: "HeyHelpiiAsksBeforeCommands") == false)
        #expect(!make(store).asksBeforeCommands)
    }

    @Test func autoApproveExtraUsageIsOnAndSavesUnderItsKey() {
        let store = InMemorySettingsStore()
        let model = make(store)
        #expect(model.autoApprovesExtraUsage)
        model.setAutoApprovesExtraUsage(false)
        #expect(store.bool(forKey: "HelpiiAgentAutoApproveExtraUsage") == false)
        #expect(!make(store).autoApprovesExtraUsage)
    }

    @Test func splitAnnouncementTogglesUseSeparateKeys() {
        let store = InMemorySettingsStore()
        let model = make(store)
        model.setSpeaksAnnouncements(false)
        #expect(store.bool(forKey: "HelpiiAgentVoiceAnnouncementsEnabled") == false)
        #expect(store.bool(forKey: "HelpiiAgentCursorTextAnnouncementsEnabled") == nil)
        #expect(model.showsCursorText)
    }

    @Test func folderChooseAndReset() async {
        let store = InMemorySettingsStore()
        let services = FakeAgents()
        services.chosen = "/tmp/work"
        let model = make(store, services: services)
        await model.chooseFolder()
        #expect(model.folderText == "/tmp/work")
        #expect(store.string(forKey: "userSelectedAgentWorkingDirectoryPath") == "/tmp/work")
        #expect(services.lastConfiguration?.prompt == "Use Folder")
        #expect(services.lastConfiguration?.title == "Choose Agent Folder")
        #expect(services.lastConfiguration?.canChooseFiles == false)
        #expect(services.lastConfiguration?.canCreateDirectories == true)
        model.resetFolder()
        #expect(store.string(forKey: SettingsKey.agentFolder) == nil)
        #expect(services.changes == ["/tmp/work", nil])
    }

    @Test func cancelledPanelKeepsFolder() async {
        let store = InMemorySettingsStore([SettingsKey.agentFolder: "/a"])
        let services = FakeAgents()
        let model = make(store, services: services)
        await model.chooseFolder()
        #expect(model.folderPath == "/a")
        #expect(services.lastConfiguration?.directoryPath == "/a")
        #expect(services.changes.isEmpty)
    }

    @Test func catalogShape() {
        #expect(AgentPermissionCatalog.dataRows.map(\.id) == ["contacts", "calendar", "reminders", "photos", "files-and-folders"])
        #expect(AgentPermissionCatalog.automationRows.count == 14)
        #expect(AgentPermissionCatalog.automationRows[0].bundleID == "com.apple.Notes")
        #expect(AgentPermissionCatalog.automationRows.allSatisfy { $0.settingsAnchor == "Privacy_Automation" })
    }

    @Test func settingsURL() {
        #expect(AgentPermissionCatalog.dataRows[0].settingsURL?.absoluteString == "x-apple.systempreferences:com.apple.preference.security?Privacy_Contacts")
    }

    @Test func labels() {
        #expect(AgentPermissionStatus.notDetermined.label == "NOT GRANTED")
        #expect(AgentPermissionStatus.unknown.label == "UNKNOWN")
    }

    @Test func visibleRowsKeepGrantedAndFilesFirst() {
        var contacts = AgentPermissionCatalog.dataRows[0]
        contacts.status = .granted
        var calendar = AgentPermissionCatalog.dataRows[1]
        calendar.status = .denied
        let files = AgentPermissionCatalog.dataRows[4]
        #expect(AgentPermissionCatalog.visibleRows([contacts, calendar, files]).map(\.id) == ["files-and-folders", "contacts"])
    }

    @Test func refreshProbesAndRemembers() async {
        let store = InMemorySettingsStore()
        var probe = FakeProbe()
        probe.data["photos"] = .granted
        probe.automation["com.apple.mail"] = .granted
        let model = make(store, probe: probe)
        await model.refreshPermissions()
        #expect(!model.isLoadingPermissions)
        #expect(model.visiblePermissionRows.map(\.id) == ["files-and-folders", "photos", "auto-mail"])
        #expect(model.permissionRows.first { $0.id == "files-and-folders" }?.status == .unknown)
        #expect(store.stringArray(forKey: SettingsKey.observedAutomationTargets) == ["com.apple.mail"])
    }

    @Test func rememberedTargetSurvivesUnknownAndDeniedForgets() async {
        var probe = FakeProbe()
        probe.automation["com.apple.mail"] = .unknown
        probe.automation["com.apple.Music"] = .denied
        let inspector = AgentPermissionInspector(probe: probe, timeoutSeconds: 0.2)
        let result = await inspector.inspect(remembered: ["com.apple.mail", "com.apple.Music"])
        #expect(result.rows.first { $0.id == "auto-mail" }?.status == .granted)
        #expect(result.rows.first { $0.id == "auto-music" }?.status == .denied)
        #expect(result.remembered == ["com.apple.mail"])
    }

    @Test func slowProbeTimesOutAsUnknown() async {
        var probe = FakeProbe()
        probe.slowBundleIDs = ["com.apple.Notes"]
        let result = await AgentPermissionInspector(probe: probe, timeoutSeconds: 0.05).inspect(remembered: [])
        #expect(result.rows.first { $0.id == "auto-notes" }?.status == .unknown)
    }

    @Test func automationTimeoutConstant() {
        #expect(AgentPermissionCatalog.automationTimeoutSeconds == 1.5)
    }
}

@Suite struct RoutineTests {
    private func item(prompt: String = "x", title: String = "T", date: Double = 0) -> RoutineSettingsItem {
        RoutineSettingsItem(id: UUID(), title: title, meta: "m", taskPrompt: prompt, isPaused: false, isRunning: false, sortDate: Date(timeIntervalSince1970: date))
    }

    @Test func expandableAt141OrNewline() {
        #expect(!item(prompt: String(repeating: "a", count: 140)).isDescriptionExpandable)
        #expect(item(prompt: String(repeating: "a", count: 141)).isDescriptionExpandable)
        #expect(item(prompt: "a\nb").isDescriptionExpandable)
        #expect(!item(prompt: "a\n").isDescriptionExpandable)
    }

    @Test func titleFallback() {
        #expect(item(title: "").displayTitle == "Routine")
    }

    @Test func sortAscending() {
        let sorted = RoutinesCopy.sorted([item(title: "b", date: 2), item(title: "a", date: 1)])
        #expect(sorted.map(\.title) == ["a", "b"])
    }

    /// The Suggestions entry reaches the services; a services type without it still builds (default does nothing).
    @MainActor @Test func theSuggestionsEntryReachesTheServices() {
        final class Plain: RoutinesSettingsServices {
            func runNow(_ id: UUID) {}
            func delete(_ id: UUID) {}
            func setPaused(_ paused: Bool, id: UUID) {}
        }
        final class Recording: RoutinesSettingsServices {
            var opened = 0
            func runNow(_ id: UUID) {}
            func delete(_ id: UUID) {}
            func setPaused(_ paused: Bool, id: UUID) {}
            func openSuggestions() { opened += 1 }
        }
        let recording = Recording()
        let services: RoutinesSettingsServices = recording
        services.openSuggestions()
        (Plain() as RoutinesSettingsServices).openSuggestions()
        #expect(recording.opened == 1)
        #expect(RoutinesCopy.suggestionsTitle == "Suggestions")
    }
}

@MainActor
@Suite struct DeveloperTests {
    @Test func defaults() {
        let model = DeveloperSettingsModel(store: InMemorySettingsStore(), models: [], tools: DeveloperTools())
        #expect(model.keepsScreens)
        #expect(!model.skillsInNotch && !model.upcomingMeetings && !model.onboardingLanguageStep)
    }

    @Test func starterCatalog() {
        #expect(DeveloperModelChoice.originalCatalog.count == 12)
        #expect(DeveloperModelChoice.originalCatalog[DeveloperModelChoice.originalDefaultIndex].id == "gpt-6.1-sol-ultrafast-medium")
    }

    @Test func modelSelectionFallsBackToFirstInjected() {
        let models = [DeveloperModelChoice(id: "a", label: "A"), DeveloperModelChoice(id: "b", label: "B")]
        let store = InMemorySettingsStore([SettingsKey.oneBrainModel: "gone"])
        let model = DeveloperSettingsModel(store: store, models: models, tools: DeveloperTools())
        #expect(model.effectiveModel?.id == "a")
        model.selectModel("b")
        #expect(model.effectiveModel?.id == "b")
        #expect(store.string(forKey: "HelpiiOneBrainModelKey") == "b")
    }

    @Test func upcomingRefreshesOnlyWhenTurnedOn() {
        var refreshes = 0
        let model = DeveloperSettingsModel(store: InMemorySettingsStore(), models: [], tools: DeveloperTools(refreshUpcomingMeetings: { refreshes += 1 }))
        model.setUpcomingMeetings(true)
        model.setUpcomingMeetings(false)
        #expect(refreshes == 1)
    }

    @Test func freshSessionStamps() {
        var starts = 0
        let date = Date(timeIntervalSince1970: 100)
        let model = DeveloperSettingsModel(store: InMemorySettingsStore(), models: [], tools: DeveloperTools(startFreshSession: { starts += 1 }), now: { date })
        #expect(model.freshSessionSubtitle { _ in "t" } == nil)
        model.startFreshSession()
        #expect(starts == 1)
        #expect(model.freshSessionSubtitle { _ in "9:41" } == "Started 9:41")
    }

    @Test func toggleKeys() {
        let store = InMemorySettingsStore()
        let model = DeveloperSettingsModel(store: store, models: [], tools: DeveloperTools())
        model.setKeepsScreens(false)
        model.setSkillsInNotch(true)
        model.setOnboardingLanguageStep(true)
        #expect(store.bool(forKey: "HelpiiOneBrainKeepsScreensInHistory") == false)
        #expect(store.bool(forKey: "HelpiiSkillPinnedNotchStateEnabled") == true)
        #expect(store.bool(forKey: "HelpiiOnboardingLanguageStepEnabled") == true)
    }
}

@MainActor
@Suite struct AccountAndEraseTests {
    @Test func accountRefreshAfterKeyRemoval() {
        let services = FakeAccount()
        let model = AccountSettingsModel(services: services)
        #expect(model.isProviderReady)
        #expect(model.avatarInitial == "A")
        model.removeAPIKey()
        #expect(services.removed == 1)
        #expect(!model.isProviderReady)
    }

    @Test func noPlanCopyOnAccount() {
        for text in [AccountCopy.notReadyBody, SettingsInfo.erase, AccountCopy.removeKey] {
            #expect(!text.lowercased().contains("plan"))
        }
    }

    @Test func flowNeedsExactWordAndNothingHappensBeforeTheButton() async {
        let eraser = FakeEraser()
        let model = LocalEraseFlowModel(eraser: eraser)
        #expect(model.step == .warning)
        await model.deleteForever()
        #expect(eraser.calls == 0)
        model.advance()
        for wrong in ["", "delete", "DELETE ", "Delete"] {
            model.typedConfirmation = wrong
            #expect(!model.canDelete)
            await model.deleteForever()
        }
        #expect(eraser.calls == 0)
        model.typedConfirmation = "DELETE"
        #expect(model.canDelete)
        await model.deleteForever()
        #expect(eraser.calls == 1)
        #expect(model.step == .done)
    }

    @Test func goBackClearsTyping() {
        let model = LocalEraseFlowModel(eraser: FakeEraser())
        model.advance()
        model.typedConfirmation = "DELETE"
        model.goBack()
        #expect(model.step == .warning)
        #expect(model.typedConfirmation == "")
    }

    @Test func failureStaysOnConfirmWithCopy() async {
        let eraser = FakeEraser()
        eraser.error = LocalEraseFailure(remainingPaths: ["/x"])
        let model = LocalEraseFlowModel(eraser: eraser)
        model.advance()
        model.typedConfirmation = "DELETE"
        await model.deleteForever()
        #expect(model.step == .confirm)
        #expect(model.errorText == LocalEraseCopy.failed)
        #expect(!model.isWorking)
    }

    private let work = URL(fileURLWithPath: "/w/jobs")
    private let support = URL(fileURLWithPath: "/s/data")
    private let absent = URL(fileURLWithPath: "/s/absent")

    @Test func eraserTrashesWorkRemovesDataThenDefaultsThenKey() async throws {
        let fs = FakeEraseFileSystem(present: [work, support])
        let store = InMemorySettingsStore(["k": true, "other": true])
        var keyRemoved = false
        let eraser = LocalDataEraser(targets: LocalEraseTargets(workFolders: [work], dataPaths: [support, absent], defaultsKeys: ["k"]), fileSystem: fs, store: store) { keyRemoved = true }
        try await eraser.eraseEverything()
        #expect(fs.log == ["trash jobs", "remove data"])
        #expect(store.bool(forKey: "k") == nil)
        #expect(store.bool(forKey: "other") == true)
        #expect(keyRemoved)
    }

    @Test func trashFailureFallsBackToRemoval() async throws {
        let fs = FakeEraseFileSystem(present: [work])
        fs.trashFails = [work]
        let eraser = LocalDataEraser(targets: LocalEraseTargets(workFolders: [work], dataPaths: [], defaultsKeys: []), fileSystem: fs, store: InMemorySettingsStore()) {}
        try await eraser.eraseEverything()
        #expect(fs.log == ["remove jobs"])
    }

    @Test func failedPathKeepsCredentialsAndReportsAll() async {
        let fs = FakeEraseFileSystem(present: [work, support])
        fs.removeFails = [support]
        let store = InMemorySettingsStore(["k": true])
        var keyRemoved = false
        let eraser = LocalDataEraser(targets: LocalEraseTargets(workFolders: [work], dataPaths: [support], defaultsKeys: ["k"]), fileSystem: fs, store: store) { keyRemoved = true }
        await #expect(throws: LocalEraseFailure(remainingPaths: ["/s/data"])) {
            try await eraser.eraseEverything()
        }
        #expect(!keyRemoved)
        #expect(store.bool(forKey: "k") == true)
    }

    @Test func panelConfiguration() {
        #expect(LocalEraseMetrics.panelWidth == 440)
        #expect(LocalEraseMetrics.panelHeight == 320)
        _ = NSApplication.shared
        let panel = LocalErasePanelController.makePanel()
        #expect(panel.isFloatingPanel)
        #expect(panel.level == .normal)
        #expect(!panel.isOpaque)
        #expect(panel.hasShadow)
        #expect(!panel.hidesOnDeactivate)
        #expect(panel.isMovableByWindowBackground)
        #expect(panel.isExcludedFromWindowsMenu)
        #expect(panel.titleVisibility == .hidden)
        #expect(panel.titlebarAppearsTransparent)
        #expect(panel.canBecomeKey)
        #expect(panel.canBecomeMain)
        #expect(!panel.isVisible)
    }
}

@Suite struct DiagnosticsTests {
    @Test func commandShape() {
        let arguments = DiagnosticsLogCommand.arguments(subsystem: "app.example")
        #expect(Array(arguments.prefix(1)) == ["show"])
        #expect(arguments.contains("--info") && arguments.contains("--debug"))
        #expect(arguments[arguments.firstIndex(of: "--style")! + 1] == "ndjson")
        #expect(arguments.last == "subsystem == \"app.example\" OR subsystem == \"com.apple.coreaudio\"")
    }

    @Test func redactsEachShape() {
        #expect(DiagnosticsRedactor.redact("access_token=abc123&x=1") == "access_token=[REDACTED]&x=1")
        #expect(DiagnosticsRedactor.redact("{\"refresh_token\":\"abc\"}") == "{\"refresh_token\":\"[REDACTED]\"}")
        #expect(DiagnosticsRedactor.redact("Authorization: Bearer abc.def") == "Authorization: [REDACTED]")
        #expect(DiagnosticsRedactor.redact("eyJhbGci.eyJzdWIi.sig-x") == "[REDACTED]")
        #expect(DiagnosticsRedactor.redact("key sk-ant-api03-XYZ end") == "key [REDACTED] end")
        #expect(DiagnosticsRedactor.redact("nothing secret") == "nothing secret")
    }

    private final class FakeEnvironment: DiagnosticsEnvironment, @unchecked Sendable {
        var files: [String: String] = [:]
        var logResult: Result<String, Error> = .success("line sk-secret1")
        func runLogShow(arguments: [String]) throws -> String { try logResult.get() }
        func write(_ contents: String, to url: URL) throws { files[url.lastPathComponent] = contents }
        func createDirectory(_ url: URL) throws {}
    }

    @Test func savesRedactedLogsAndState() throws {
        let environment = FakeEnvironment()
        let reporter = LocalBugReporter(environment: environment, subsystem: "app.example", directory: URL(fileURLWithPath: "/d"))
        let folder = try reporter.save(reportID: "r1", state: ["app_version": "0.1", "note": "sk-abc"])
        #expect(folder.lastPathComponent == "bug-report-r1")
        #expect(environment.files["helpii-logs-r1.ndjson"] == "line [REDACTED]")
        let state = try #require(environment.files["state-r1.json"])
        #expect(state.contains("\"report_id\" : \"r1\""))
        #expect(!state.contains("sk-abc"))
    }

    @Test func logFailureStillWritesState() throws {
        let environment = FakeEnvironment()
        environment.logResult = .failure(CocoaError(.fileNoSuchFile))
        let reporter = LocalBugReporter(environment: environment, subsystem: "a", directory: URL(fileURLWithPath: "/d"))
        _ = try reporter.save(reportID: "r2", state: [:])
        #expect(environment.files["helpii-logs-r2.ndjson"] == nil)
        #expect(environment.files["state-r2.json"]?.contains("log_capture_error") == true)
    }
}

@MainActor
@Suite struct ConversationModelTests {
    @Test func theOpenConversationKeepsItsOwnModelAndEffort() {
        let store = InMemorySettingsStore()
        var thread: String? = "T1"
        let tools = DeveloperTools(conversationThread: { thread }, efforts: ["low", "medium", "high"])
        let model = DeveloperSettingsModel(store: store, models: [DeveloperModelChoice(id: "m-a", label: "A"), DeveloperModelChoice(id: "m-b", label: "B")], tools: tools)
        #expect(model.hasConversation)
        #expect(model.conversationModelLabel == "Default" && model.conversationEffortLabel == "Default")
        model.setConversationModel("m-b")
        model.setConversationEffort("high")
        #expect(store.string(forKey: "helpii.developerChat.model.v1.local.T1") == "m-b")
        #expect(store.string(forKey: "helpii.developerChat.effort.v1.local.T1") == "high")
        #expect(model.conversationModelLabel == "B")
        thread = "T2"
        model.refreshConversation()
        #expect(model.conversationModelID.isEmpty && model.conversationEffort.isEmpty)
        thread = "T1"
        model.refreshConversation()
        #expect(model.conversationModelID == "m-b")
        model.setConversationModel("")
        #expect(store.string(forKey: "helpii.developerChat.model.v1.local.T1") == nil)
        thread = nil
        #expect(!model.hasConversation)
    }
}

@Suite struct FactoryResetRowTests {
    @Test func theResetIsAToolWithAConfirmation() {
        var ran = false
        let tools = DeveloperTools(factoryReset: { ran = true })
        tools.factoryReset?()
        #expect(ran)
        #expect(DeveloperTools().factoryReset == nil)
        #expect(DeveloperResetCopy.confirmMessage.contains("can't be undone"))
    }
}

