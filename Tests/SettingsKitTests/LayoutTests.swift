import AppKit
import HelpiiDesign
import SwiftUI
import Testing
@testable import SettingsKit

/// Offscreen measurement only.
@MainActor
@Suite struct LayoutTests {
    private func models(store: InMemorySettingsStore = InMemorySettingsStore()) -> SettingsPageModels {
        let tools = DeveloperTools(startFreshSession: {})
        return SettingsPageModels(
            account: AccountSettingsModel(services: retain(FakeAccount())),
            general: GeneralSettingsModel(store: store, services: retain(FakeGeneral()), footerText: "HeyHelpii 1.1.2 (69)"),
            voice: VoiceSettingsModel(store: store, services: retain(FakeVoice()), languages: sampleLanguages, sections: sampleVoiceSections),
            microphone: MicrophoneSettingsModel(store: store, services: retain(FakeMicrophone())),
            dictation: DictationPageModel(store: store, languages: sampleLanguages),
            cursor: CursorSettingsModel(store: store, services: retain(FakeCursor())),
            agents: AgentsSettingsModel(store: store, services: retain(FakeAgents()), inspector: AgentPermissionInspector(probe: FakeProbe())),
            developer: DeveloperSettingsModel(store: store, models: [DeveloperModelChoice(id: "a", label: "A")], tools: tools)
        )
    }

    nonisolated(unsafe) private static var keepAlive: [AnyObject] = []
    private func retain<T: AnyObject>(_ object: T) -> T {
        Self.keepAlive.append(object)
        return object
    }

    @Test(arguments: SettingsSection.allCases)
    func everySectionBuilds(section: SettingsSection) {
        let selection = Binding.constant(section)
        let page = HomeSpaceSettingsPage(
            selection: selection,
            developerVisible: true,
            footerText: "HeyHelpii 1.1.2 (69)",
            models: models(),
            slots: SettingsPageSlots(routines: [
                RoutineSettingsItem(id: UUID(), title: "R", meta: "Next 9 AM", taskPrompt: String(repeating: "a", count: 200), isPaused: false, isRunning: false, sortDate: Date()),
            ])
        )
        _ = NSApplication.shared
        let host = NSHostingView(rootView: page.frame(width: 900, height: 700))
        host.frame = NSRect(x: 0, y: 0, width: 900, height: 700)
        host.layoutSubtreeIfNeeded()
        #expect(host.bounds.width == 900)
    }

    @Test func levelBarsWidth() {
        let size = fittingSize(MicrophoneLevelBarsView(level: 0.5).fixedSize(), width: 300)
        #expect(size.height >= 16)
        let bars = NSHostingView(rootView: MicrophoneLevelBarsView(level: 0.5)).fittingSize
        #expect(bars.width == 141)
        #expect(bars.height == 16)
    }

    @Test func sidebarRowHeight() {
        // Vertical padding 12 on both sides around an 18 icon box.
        let row = HomeSpaceSettingsSidebarRow(section: .general, isSelected: true, avatarURL: nil, action: {})
        #expect(NSHostingView(rootView: row.frame(width: 200)).fittingSize.height == 42)
    }

    @Test func sidebarWidthFollowsMetrics() {
        let compact = HomeSpaceSurfaceMetrics.compact.settingsSidebarWidth
        let expanded = HomeSpaceSurfaceMetrics.expanded.settingsSidebarWidth
        #expect(compact == 180)
        #expect(expanded == 228)
    }

    @Test func languageCellMinimumHeight() {
        let cell = SettingsLanguageCell(title: "French", subtitle: "Français", isSelected: false, onSelect: {})
        #expect(NSHostingView(rootView: cell.frame(width: 140)).fittingSize.height >= 54)
    }

    @Test func voiceTileFillsItsColumn() {
        let voice = sampleVoiceSections[0].voices[0]
        let tile = VoiceTile(voice: voice, isSelected: true, isMakingPreview: false, onSelect: {})
        // `fittingSize` compresses to a zero-height proposal, which an aspect-fit view honors. Propose the grid's width.
        let size = NSHostingController(rootView: tile).sizeThatFits(in: CGSize(width: 110, height: 10_000))
        #expect(abs(size.width - 110) < 1)
        #expect(size.height > 60 && size.height <= 110)
    }

    @Test func eraseFlowFitsThePanelAtEveryStep() async {
        let eraser = FakeEraser()
        let model = LocalEraseFlowModel(eraser: eraser)
        func height() -> CGFloat { NSHostingView(rootView: LocalEraseFlowView(model: model, onClose: {})).fittingSize.height }
        #expect(height() == 320)
        model.advance()
        #expect(height() == 320)
        model.typedConfirmation = "DELETE"
        await model.deleteForever()
        #expect(height() == 320)
    }
}
