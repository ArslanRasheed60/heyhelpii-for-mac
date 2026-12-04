import Foundation
import Testing
@testable import HelpiiDesign

/// Glass on a Mac that has it unless switched off; the black look everywhere else.
@MainActor @Suite struct HelpiiGlassTests {
    private func defaults() -> UserDefaults {
        let name = "glass-tests-\(UUID().uuidString)"
        let store = UserDefaults(suiteName: name)!
        store.removePersistentDomain(forName: name)
        return store
    }

    @Test func theRule() {
        #expect(HelpiiGlass.resolve(isSupported: true, stored: nil))
        #expect(HelpiiGlass.resolve(isSupported: true, stored: true))
        #expect(!HelpiiGlass.resolve(isSupported: true, stored: false))
        #expect(!HelpiiGlass.resolve(isSupported: false, stored: nil))
        #expect(!HelpiiGlass.resolve(isSupported: false, stored: true))
    }

    @Test func offUntilConfiguredSoOfflineViewsDrawAsBefore() {
        let glass = HelpiiGlass()
        #expect(!glass.isActive && !glass.isSupported)
        #expect(!HelpiiGlass.shared.isActive)
    }

    @Test func aSupportedMacGetsGlassAndTheSwitchTurnsItOffAndIsRemembered() {
        let store = defaults()
        let glass = HelpiiGlass()
        glass.configure(defaults: store, isSupported: true)
        #expect(glass.isActive && glass.isEnabled && glass.isSupported)
        glass.setEnabled(false)
        #expect(!glass.isActive && !glass.isEnabled)
        #expect(store.object(forKey: HelpiiGlass.defaultsKey) as? Bool == false)
        let again = HelpiiGlass()
        again.configure(defaults: store, isSupported: true)
        #expect(!again.isActive)
        again.setEnabled(true)
        #expect(again.isActive)
    }

    @Test func anOlderMacKeepsTheBlackLookWhateverIsStored() {
        let store = defaults()
        store.set(true, forKey: HelpiiGlass.defaultsKey)
        let glass = HelpiiGlass()
        glass.configure(defaults: store, isSupported: false)
        #expect(!glass.isActive && !glass.isSupported)
        glass.setEnabled(true)
        #expect(!glass.isActive)
    }
}

@MainActor @Suite struct GlassTextColourTests {
    private func luminance(_ value: HelpiiColorValue) -> Double { 0.2126 * value.red + 0.7152 * value.green + 0.0722 * value.blue }

    @Test func dimTextIsBrighterOnGlassAndUnchangedWithoutIt() {
        for token in [HomeSpaceTheme.Token.secondary, HomeSpaceTheme.Token.tertiary] {
            let glass = try? #require(token.glassDark)
            #expect(token.value(isDark: true, glassIsDrawn: false) == token.dark)
            #expect(token.value(isDark: true, glassIsDrawn: true) == glass)
            // Light mode never changes, glass or not.
            #expect(token.value(isDark: false, glassIsDrawn: true) == token.light)
            #expect(luminance(glass ?? token.dark) > luminance(token.dark) + 0.2)
        }
        // The order of importance is kept: primary, then secondary, then tertiary.
        let primary = luminance(HomeSpaceTheme.Token.primary.dark)
        let secondary = luminance(HomeSpaceTheme.Token.secondary.glassDark ?? .black)
        let tertiary = luminance(HomeSpaceTheme.Token.tertiary.glassDark ?? .black)
        #expect(primary > secondary && secondary > tertiary && tertiary > 0.6)
    }

    @Test func theDarkValuesAreKept() {
        #expect(HomeSpaceTheme.Token.tertiary.dark == HelpiiColorValue(red: 0.361, green: 0.369, blue: 0.416))
        #expect(HomeSpaceTheme.Token.secondary.dark == HelpiiColorValue(red: 0.565, green: 0.576, blue: 0.627))
        #expect(DS.Values.textTertiary == HelpiiColorValue(hex: "#5C5E6A"))
        // A token with no glass value draws its dark value on glass too.
        #expect(HomeSpaceTheme.Token.primary.value(isDark: true, glassIsDrawn: true) == HomeSpaceTheme.Token.primary.dark)
    }

    @Test func theSharedGreysPickTheirGlassValueOnlyOnGlass() {
        let plain = DS.Values.textTertiary, glass = DS.Values.textTertiaryOnGlass
        #expect(HelpiiGlassAwareColor.value(plain, onGlass: glass, glassIsDrawn: false) == plain)
        #expect(HelpiiGlassAwareColor.value(plain, onGlass: glass, glassIsDrawn: true) == glass)
        #expect(luminance(DS.Values.textSecondaryOnGlass) > luminance(DS.Values.textTertiaryOnGlass))
    }

    @Test func aSwitchMadeInATestDoesNotChangeWhatTheAppDraws() {
        let before = HelpiiGlass.isDrawnNow
        let own = HelpiiGlass()
        own.configure(defaults: UserDefaults(suiteName: "glass-text-\(UUID().uuidString)") ?? .standard, isSupported: true)
        #expect(own.isActive)
        #expect(HelpiiGlass.isDrawnNow == before)
    }
}

@Suite struct SettingsDropdownTests {
    private let options = [
        HomeSpaceSettingsDropdown.Option(id: "anthropic", label: "Anthropic"),
        HomeSpaceSettingsDropdown.Option(id: "openai", label: "OpenAI"),
    ]

    @Test func theClosedControlShowsTheChosenLabelOrThePlaceholder() {
        #expect(HomeSpaceSettingsDropdown.shownLabel(options: options, selectedID: "openai", placeholder: "Choose") == "OpenAI")
        #expect(HomeSpaceSettingsDropdown.shownLabel(options: options, selectedID: nil, placeholder: "Choose") == "Choose")
        #expect(HomeSpaceSettingsDropdown.shownLabel(options: options, selectedID: "gone", placeholder: "Choose") == "Choose")
        #expect(HomeSpaceSettingsDropdown.shownLabel(options: [], selectedID: nil, placeholder: "Add a key") == "Add a key")
    }

    @Test func itsCapsuleIsAChipsAndFainterWhenOff() {
        #expect(HomeSpaceSettingsDropdown.fillOpacity(isHovered: false, isEnabled: true) == HomeSpaceSettingsChip.restingInkOpacity(isHovered: false))
        #expect(HomeSpaceSettingsDropdown.fillOpacity(isHovered: true, isEnabled: true) == HomeSpaceSettingsChip.restingInkOpacity(isHovered: true))
        #expect(HomeSpaceSettingsDropdown.fillOpacity(isHovered: true, isEnabled: false) < HomeSpaceSettingsChip.restingInkOpacity(isHovered: false))
    }
}

