import Foundation
import Testing
@testable import SettingsKit

@Suite struct SectionTests {
    @Test func rawOrderMatchesTheEnum() {
        #expect(SettingsSection.allCases.map(\.rawValue) == ["account", "general", "voice", "microphone", "dictation", "shortcuts", "cursor", "agents", "routines", "developer", "apiKeys", "models"])
    }

    @Test func titlesAndSymbols() {
        #expect(SettingsSection.microphone.systemImage == "mic.fill")
        #expect(SettingsSection.agents.systemImage == "circle.hexagongrid.fill")
        #expect(SettingsSection.routines.systemImage == "repeat")
        #expect(SettingsSection.voice.title == "Voice")
    }

    @Test func sidebarOrderAndWorkGroup() {
        let groups = SettingsSidebar.groups(developerVisible: false)
        #expect(groups.map(\.headerText) == [nil, "HEYHELPII", "WORK"])
        #expect(groups[0].sections == [.account, .apiKeys, .models, .general])
        #expect(groups[1].sections == [.voice, .microphone, .dictation, .shortcuts, .cursor])
        #expect(groups[2].sections == [.agents, .routines])
    }

    @Test func developerGroupAppearsLast() {
        let groups = SettingsSidebar.groups(developerVisible: true)
        #expect(groups.last == SettingsSidebarGroup(headerText: "INTERNAL", sections: [.developer]))
    }

    @Test func gateIsLocalAndOffByDefault() {
        let store = InMemorySettingsStore()
        #expect(!DeveloperSectionGate.isVisible(store: store))
        store.set(true, forKey: SettingsKey.localDeveloperSection)
        #expect(DeveloperSectionGate.isVisible(store: store))
    }

    @Test func footerFormat() {
        #expect(SettingsSidebar.footerText(shortVersion: "1.1.2", build: "69") == "HeyHelpii 1.1.2 (69)")
    }
}

@Suite struct HiddenPreferenceTests {
    @Test func absentKeysGiveTheDefaults() {
        let prefs = HiddenPreferences(store: InMemorySettingsStore())
        #expect(!prefs.isStreamModeEnabled)
        #expect(prefs.areDrawingSoundsEnabled)
        #expect(!prefs.areDrawingPenSoundsEnabled)
        #expect(prefs.areTransparentPanesEnabled)
        #expect(!prefs.showsAgentLabelsInActivityStrip)
        #expect(!prefs.isShakeToDetachEnabled)
        #expect(!prefs.isMorningPaperEnabled)
    }

    @Test func penSoundsAreOffWhenSoundsAreOff() {
        let store = InMemorySettingsStore([SettingsKey.drawingPenSounds: true])
        #expect(HiddenPreferences(store: store).areDrawingPenSoundsEnabled)
        store.set(false, forKey: SettingsKey.drawingSounds)
        #expect(!HiddenPreferences(store: store).areDrawingPenSoundsEnabled)
    }

    @Test func overridesAreRead() {
        let store = InMemorySettingsStore([SettingsKey.streamMode: true, SettingsKey.transparentPanes: false, SettingsKey.shakeToDetach: true, SettingsKey.morningPaper: true])
        let prefs = HiddenPreferences(store: store)
        #expect(prefs.isStreamModeEnabled && !prefs.areTransparentPanesEnabled && prefs.isShakeToDetachEnabled && prefs.isMorningPaperEnabled)
    }

    @Test func userDefaultsStoreTellsAbsentFromFalse() throws {
        let suite = "SettingsKitTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = UserDefaultsSettingsStore(defaults: defaults)
        #expect(store.bool(forKey: "x") == nil)
        store.set(false, forKey: "x")
        #expect(store.bool(forKey: "x") == false)
        store.remove(forKey: "x")
        #expect(store.bool(forKey: "x") == nil)
    }
}

@MainActor
@Suite struct GeneralTests {
    private func make(store: InMemorySettingsStore = InMemorySettingsStore(), services: FakeGeneral? = nil) -> GeneralSettingsModel {
        GeneralSettingsModel(store: store, services: services ?? FakeGeneral(), footerText: "HeyHelpii 1.1.2 (69)")
    }

    @Test func openAtLoginReadsBackWhatTheSystemDid() {
        let services = FakeGeneral()
        services.launchesAtLogin = true
        let model = make(services: services)
        #expect(model.launchesAtLogin)
        model.setLaunchesAtLogin(false)
        #expect(!model.launchesAtLogin)
        services.refusesLogin = true
        model.setLaunchesAtLogin(true)
        #expect(!model.launchesAtLogin)
    }

    @Test func defaultsDockOnContentProtected() {
        let model = make()
        #expect(model.isDockIconEnabled)
        #expect(!model.showsInScreenRecordings)
        #expect(model.isContentProtected)
    }

    @Test func turningProtectionOffLetsCaptureSeeHeyHelpii() {
        let store = InMemorySettingsStore()
        let services = FakeGeneral()
        let model = make(store: store, services: services)
        model.setContentProtection(false)
        #expect(model.showsInScreenRecordings)
        #expect(store.bool(forKey: SettingsKey.showInScreenRecordings) == true)
        #expect(services.sharing.last == true)
        model.setContentProtection(true)
        #expect(services.sharing.last == false)
    }

    @Test func dockNoOpWhenUnchanged() {
        let store = InMemorySettingsStore()
        let services = FakeGeneral()
        let model = make(store: store, services: services)
        model.setDockIcon(true)
        #expect(store.values.isEmpty)
        #expect(services.policySets.isEmpty)
    }

    @Test func dockAppliesPolicyOnlyIfDifferent() {
        let store = InMemorySettingsStore()
        let services = FakeGeneral()
        let model = make(store: store, services: services)
        model.setDockIcon(false)
        #expect(services.policySets == [false])
        #expect(store.bool(forKey: "isHelpiiDockIconEnabled") == false)

        let already = FakeGeneral()
        already.isRegularActivationPolicy = false
        let second = make(services: already)
        second.setDockIcon(false)
        #expect(already.policySets.isEmpty)
    }

    @Test func recordingsWritesAndUpdatesSharing() {
        let store = InMemorySettingsStore()
        let services = FakeGeneral()
        make(store: store, services: services).setShowsInScreenRecordings(true)
        #expect(store.bool(forKey: "screenShareDemoModeEnabled") == true)
        #expect(services.sharing == [true])
    }

    @Test func replayRemovesCompletionKeyOnlyWhenAllowed() {
        let store = InMemorySettingsStore([SettingsKey.tutorialCompletedAt: 5.0])
        let services = FakeGeneral()
        services.canReplayWelcomeTour = false
        let model = make(store: store, services: services)
        model.replayWelcomeTour()
        #expect(store.double(forKey: SettingsKey.tutorialCompletedAt) == 5)
        #expect(services.replays == 0)
        services.canReplayWelcomeTour = true
        model.replayWelcomeTour()
        #expect(store.double(forKey: SettingsKey.tutorialCompletedAt) == nil)
        #expect(services.replays == 1)
    }

    @Test func updateRowStates() {
        let footer = "HeyHelpii 1.1.2 (69)"
        let idle = UpdateRowPresentation(status: UpdateStatus(), footerText: footer)
        #expect(idle.title == "App updates")
        #expect(idle.subtitle == nil)
        #expect(idle.versionText == "1.1.2 (69)")
        #expect(idle.buttonTitle == "Check for updates")

        let checking = UpdateRowPresentation(status: UpdateStatus(manualCheck: .checking), footerText: footer)
        #expect(checking.subtitle == nil)  // The button says it.
        #expect(checking.buttonTitle == "Checking…")

        #expect(UpdateRowPresentation(status: UpdateStatus(manualCheck: .upToDate), footerText: footer).subtitle == "Up to date")
        #expect(UpdateRowPresentation(status: UpdateStatus(manualCheck: .failed), footerText: footer).subtitle == "Couldn't check. Try again later.")

        let available = UpdateRowPresentation(status: UpdateStatus(availableVersion: "2.0"), footerText: footer)
        #expect(available.title == "Update available")
        #expect(available.subtitle == "Version 2.0")
        #expect(available.versionText == "1.1.2 (69)")
        #expect(available.buttonTitle == "Update app")

        let ready = UpdateRowPresentation(status: UpdateStatus(isReadyToInstall: true, availableVersion: "2.0"), footerText: footer)
        #expect(ready.title == "Update ready to install")
        #expect(ready.subtitle == "Version 2.0")
        #expect(ready.buttonTitle == "Install & Relaunch")
    }
}

@Suite struct DictationPageOrderTests {
    @Test func dictionaryComesAboveLanguageOnTheSettingsPage() {
        #expect(DictationSettingsPageContent.groupOrder == [.dictionary, .language])
    }
}

/// Rows keep a short title and at most a few words under it; anything longer belongs behind an info button.
@Suite struct ShortRowCopyTests {
    static let subtitleLimit = 45

    @MainActor @Test func everyKeptRowSubtitleIsShort() {
        let footer = "HeyHelpii 1.1.2 (69)"
        let statuses = [
            UpdateStatus(), UpdateStatus(manualCheck: .checking), UpdateStatus(manualCheck: .upToDate), UpdateStatus(manualCheck: .failed),
            UpdateStatus(availableVersion: "12.10.3"), UpdateStatus(isReadyToInstall: true, availableVersion: "12.10.3"),
        ]
        var subtitles = statuses.compactMap { UpdateRowPresentation(status: $0, footerText: footer).subtitle }
        subtitles += (AgentPermissionCatalog.dataRows + AgentPermissionCatalog.automationRows).map(\.subtitle)
        let developer = DeveloperSettingsModel(store: InMemorySettingsStore(), models: [], tools: DeveloperTools(startFreshSession: {}))
        developer.startFreshSession()
        subtitles += [developer.freshSessionSubtitle { _ in "12:59 PM" }].compactMap { $0 }
        let voice = VoiceSettingsModel(store: InMemorySettingsStore(), services: FakeVoice(), languages: [], sections: [])
        voice.setAutomatic(false)
        voice.toggleLanguage("fr")
        voice.toggleLanguage("en")
        subtitles += [voice.disclosureLine].compactMap { $0 }
        for subtitle in subtitles {
            #expect(subtitle.count <= Self.subtitleLimit, "\(subtitle)")
        }
    }

    @Test func infoTextsStayToThreeShortSentences() {
        for text in SettingsInfo.all {
            let sentences = text.split { ".?".contains($0) }.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            #expect(!text.isEmpty && sentences.count <= 3, "\(text)")
            #expect(!text.contains("!"), "\(text)")
        }
    }
}
