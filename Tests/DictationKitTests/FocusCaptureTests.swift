import CoreGraphics
import Foundation
import Testing
@testable import DictationKit

@Suite @MainActor struct FocusCaptureTests {
    @MainActor private final class World {
        let clock: ManualClock
        let accessibility = FakeAccessibility()
        let workspace = FakeWorkspace()
        let capturer: DictationFocusCapturer

        init(siteHost: (any DictationSiteHostResolving)? = nil) {
            clock = ManualClock()
            workspace.add(200, bundle: "com.example.notes", name: "Notes", frontmost: true)
            capturer = DictationFocusCapturer(accessibility: accessibility, workspace: workspace, clock: clock, siteHostResolver: siteHost)
        }
    }

    @Test func noAccessibilityMeansNilAndNoAttributeWrites() {
        let world = World()
        world.accessibility.isProcessTrusted = false
        world.accessibility.focus(FakeElement(pid: 200, role: DictationAXRole.textArea))
        #expect(world.capturer.capture() == nil)
        #expect(world.accessibility.applications.isEmpty)
    }

    @Test func manualAccessibilityIsSetOnTheFrontmostAppOnEveryCapture() {
        let world = World()
        world.accessibility.focus(FakeElement(pid: 200, role: DictationAXRole.textArea))
        _ = world.capturer.capture()
        let app = world.accessibility.applications[200]
        #expect(app?.boolWrites.map(\.attribute) == ["AXManualAccessibility"])
        #expect(app?.boolWrites.first?.value == true)
        #expect(app?.timeouts == [0.25])
    }

    @Test func theSystemWideLookupUsesTheShortTimeout() {
        let world = World()
        world.accessibility.focus(FakeElement(pid: 200, role: DictationAXRole.textArea))
        _ = world.capturer.capture()
        #expect(world.accessibility.systemWide.timeouts.first == 0.25)
    }

    @Test(arguments: [DictationAXRole.textField, DictationAXRole.textArea, DictationAXRole.comboBox, DictationAXRole.searchField])
    func eachTextRoleMatches(role: String) {
        let world = World()
        let field = FakeElement(pid: 200, role: role)
        world.accessibility.focus(field)
        #expect(world.capturer.capture()?.element === field)
    }

    @Test func aSettableValueWithAFocusedAttributeMatches() {
        let world = World()
        let field = FakeElement(pid: 200, role: "AXWebArea")
        field.settable = ["AXValue"]
        field.names = ["AXValue", "AXFocused"]
        world.accessibility.focus(field)
        #expect(world.capturer.capture()?.element === field)
    }

    @Test func aSettableValueWithoutAFocusedAttributeDoesNotMatch() {
        let world = World()
        let field = FakeElement(pid: 200, role: "AXWebArea")
        field.settable = ["AXValue"]
        field.names = ["AXValue"]
        world.accessibility.focus(field)
        #expect(world.capturer.capture() == nil)
    }

    @Test func theWalkLooksAtMost6ElementsUp() {
        func chain(_ depth: Int) -> FakeElement {
            var current = FakeElement(pid: 200, role: DictationAXRole.textArea)
            for _ in 0..<depth {
                current = FakeElement(pid: 200, role: "AXGroup").parented(by: current)
            }
            return current
        }
        let found = World()
        found.accessibility.focus(chain(5))
        #expect(found.capturer.capture()?.role == DictationAXRole.textArea, "The sixth element checked is the text area")

        let tooFar = World()
        tooFar.accessibility.focus(chain(6))
        #expect(tooFar.capturer.capture() == nil, "The seventh is never checked")
    }

    @Test func aMissThenAHitRetriesOnceAfter0Point1Seconds() {
        let world = World()
        world.accessibility.focus(FakeElement(pid: 200, role: "AXGroup"))
        #expect(world.capturer.capture() == nil)
        #expect(world.clock.blockingSleeps == [0.1])
    }

    @Test func noRetryWhenTheFirstLookFindsAField() {
        let world = World()
        world.accessibility.focus(FakeElement(pid: 200, role: DictationAXRole.textArea))
        _ = world.capturer.capture()
        #expect(world.clock.blockingSleeps.isEmpty)
    }

    @Test func aMissInABrowserTurnsOnEnhancedUserInterface() {
        let world = World()
        world.workspace.add(300, bundle: "com.apple.Safari", name: "Safari", frontmost: true)
        #expect(world.capturer.capture() == nil)
        let writes = world.accessibility.applications[300]?.boolWrites.map(\.attribute)
        #expect(writes == ["AXManualAccessibility", "AXEnhancedUserInterface"])
    }

    @Test func aMissOutsideABrowserDoesNot() {
        let world = World()
        #expect(world.capturer.capture() == nil)
        #expect(world.accessibility.applications[200]?.boolWrites.map(\.attribute) == ["AXManualAccessibility"])
    }

    @Test func theContextDescribesTheField() {
        let world = World()
        let field = FakeElement(pid: 200, role: DictationAXRole.textField)
        field.rect = CGRect(x: 10, y: 20, width: 300, height: 24)
        world.accessibility.focus(field)
        let context = world.capturer.capture()
        #expect(context?.processIdentifier == 200)
        #expect(context?.appName == "Notes")
        #expect(context?.role == DictationAXRole.textField)
        #expect(context?.elementFrame == CGRect(x: 10, y: 20, width: 300, height: 24))
        #expect(context?.isSecure == false)
        #expect(context?.isSingleLine == true)
    }

    @Test func anUnnamedAppIsCalledApp() {
        let world = World()
        world.workspace.add(200, bundle: "x", name: nil, frontmost: true)
        world.accessibility.focus(FakeElement(pid: 200, role: DictationAXRole.textArea))
        #expect(world.capturer.capture()?.appName == "App")
    }

    @Test func secureByRoleOrSubrole() {
        let bySubrole = FakeElement(pid: 200, role: DictationAXRole.textField)
        bySubrole.strings[DictationAXAttribute.subrole] = "AXSecureTextField"
        #expect(DictationFocusCapturer.isSecure(bySubrole))
        #expect(DictationFocusCapturer.isSecure(FakeElement(pid: 200, role: "AXSecureTextField")))
        #expect(!DictationFocusCapturer.isSecure(FakeElement(pid: 200, role: DictationAXRole.textField)))
    }

    @Test func aSecureFieldsTextIsNeverRead() {
        let world = World()
        let field = FakeElement(pid: 200, role: DictationAXRole.textField)
        field.strings[DictationAXAttribute.subrole] = "AXSecureTextField"
        field.value = "hunter2"
        world.accessibility.focus(field)
        let context = world.capturer.capture()
        #expect(context?.isSecure == true)
        #expect(context?.beforeText == "")
        #expect(context?.afterText == "")
        #expect(!field.stringReads.contains("AXValue"))
        #expect(!field.stringReads.contains("AXSelectedText"))
    }

    @Test func singleLineIsTextFieldComboBoxOrSearchField() {
        func isSingle(_ role: String?) -> Bool {
            DictationFocusContext(element: FakeElement(), processIdentifier: 1, appName: "A", role: role).isSingleLine
        }
        #expect(isSingle("AXTextField"))
        #expect(isSingle("AXComboBox"))
        #expect(isSingle("AXSearchField"))
        #expect(!isSingle("AXTextArea"))
        #expect(!isSingle(nil))
    }

    @Test func noRangeTakesTheEndOfTheValueAsBefore() {
        let text = DictationSurroundingText.from(value: "hello", selectedText: nil, selectedRange: nil)
        #expect(text == DictationSurroundingText(before: "hello", selected: "", after: ""))
    }

    @Test func aRangeSplitsTheValue() {
        let text = DictationSurroundingText.from(value: "one two three", selectedText: nil, selectedRange: NSRange(location: 4, length: 3))
        #expect(text == DictationSurroundingText(before: "one ", selected: "two", after: " three"))
    }

    @Test func aReportedSelectionWinsOverTheSubstring() {
        let text = DictationSurroundingText.from(value: "one two", selectedText: "SEL", selectedRange: NSRange(location: 4, length: 3))
        #expect(text.selected == "SEL")
    }

    @Test func anEmptyRangeSelectsNothing() {
        let text = DictationSurroundingText.from(value: "abcd", selectedText: "", selectedRange: NSRange(location: 2, length: 0))
        #expect(text == DictationSurroundingText(before: "ab", selected: "", after: "cd"))
    }

    @Test func rangesAreUTF16Offsets() {
        let text = DictationSurroundingText.from(value: "🙂ab", selectedText: nil, selectedRange: NSRange(location: 2, length: 1))
        #expect(text == DictationSurroundingText(before: "🙂", selected: "a", after: "b"))
    }

    @Test func aRangePastTheEndIsClamped() {
        let text = DictationSurroundingText.from(value: "abc", selectedText: nil, selectedRange: NSRange(location: 2, length: 50))
        #expect(text == DictationSurroundingText(before: "ab", selected: "c", after: ""))
        let beyond = DictationSurroundingText.from(value: "abc", selectedText: nil, selectedRange: NSRange(location: 99, length: 1))
        #expect(beyond == DictationSurroundingText(before: "abc", selected: "", after: ""))
    }

    @Test func contextIsLimitedTo2000CharactersEachSide() {
        let before = String(repeating: "b", count: 2500)
        let after = String(repeating: "a", count: 2500)
        let value = "OLD" + before + "|" + after + "NEW"
        let text = DictationSurroundingText.from(value: value, selectedText: nil, selectedRange: NSRange(location: 3 + 2500, length: 1))
        #expect(text.before.count == 2000)
        #expect(text.after.count == 2000)
        #expect(!text.before.contains("O"))
        #expect(!text.after.contains("N"))
        #expect(DictationSurroundingText.from(value: before, selectedText: nil, selectedRange: nil).before.count == 2000)
    }

    @Test func surroundingTextJoinsWithSpaces() {
        let context = DictationFocusContext(element: FakeElement(), processIdentifier: 1, appName: "A", beforeText: "a", selectedText: "b", afterText: "c")
        #expect(context.surroundingText == "a b c")
    }

    @Test func theSiteHostComesFromTheResolver() {
        final class Resolver: DictationSiteHostResolving {
            func siteHost(for app: DictationRunningApp) -> String? { "example.com" }
        }
        let world = World(siteHost: Resolver())
        world.accessibility.focus(FakeElement(pid: 200, role: DictationAXRole.textArea))
        #expect(world.capturer.capture()?.siteHost == "example.com")
    }

    @Test func theFrontmostRegularAppIsTheWorkApp() {
        let world = World()
        #expect(world.capturer.frontmostWorkApp()?.processIdentifier == 200)
    }

    @Test(arguments: ["com.electron.wispr-flow", "com.devfamz.helpii"])
    func excludedFrontmostAppsFallBackToTheTopWindowOwner(bundle: String) {
        let world = World()
        world.workspace.add(300, bundle: bundle, name: "Excluded", frontmost: true)
        world.workspace.windowOwners = [300, 200]
        #expect(world.capturer.frontmostWorkApp()?.processIdentifier == 200)
    }

    @Test func anAccessoryFrontmostAppFallsBackToo() {
        let world = World()
        world.workspace.add(300, bundle: "com.example.menubar", name: "Menu", regular: false, frontmost: true)
        world.workspace.windowOwners = [300, 200]
        #expect(world.capturer.frontmostWorkApp()?.processIdentifier == 200)
    }

    @Test func withoutAnyEligibleAppThereIsNoWorkApp() {
        let world = World()
        world.workspace.add(300, bundle: "com.electron.wispr-flow", name: "Wispr", frontmost: true)
        world.workspace.windowOwners = [300]
        #expect(world.capturer.frontmostWorkApp() == nil)
    }

    @Test func theKeyDownAppCarriesTheBlindPasteAnswer() {
        let world = World()
        world.workspace.add(300, bundle: "com.OpenAI.Chat", name: "ChatGPT", frontmost: true)
        #expect(world.capturer.keyDownApp() == DictationKeyDownApp(processIdentifier: 300, name: "ChatGPT", allowsBlindPaste: true))
        world.workspace.frontmostPID = 200
        #expect(world.capturer.keyDownApp()?.allowsBlindPaste == false)
    }

    @Test func theContextWithoutACaptureUsesTheFrontmostName() {
        let world = World()
        #expect(world.capturer.contextWithoutCapture().appName == "Notes")
        world.workspace.frontmostPID = nil
        #expect(world.capturer.contextWithoutCapture().appName == "App")
    }
}

@Suite struct AppListTests {
    @Test func everyListedBrowserMatchesLowercased() {
        for bundle in [
            "com.apple.safari", "com.apple.safaritechnologypreview", "com.microsoft.edgemac", "company.thebrowser.browser",
            "company.thebrowser.dia", "com.brave.browser", "com.brave.browser.beta", "org.mozilla.firefox",
            "org.mozilla.firefoxdeveloperedition", "com.operasoftware.opera", "com.operasoftware.operagx", "com.vivaldi.vivaldi",
            "app.zen-browser.zen", "at.studio.asidebrowser", "ai.perplexity.comet", "com.openai.atlas", "com.openai.chatgpt.atlas",
        ] {
            #expect(DictationAppLists.isBrowser(bundleIdentifier: bundle))
            #expect(DictationAppLists.isBrowser(bundleIdentifier: bundle.uppercased()))
        }
        #expect(DictationAppLists.browsers.count == 17)
    }

    @Test func chromeMatchesByPrefix() {
        #expect(DictationAppLists.isBrowser(bundleIdentifier: "com.google.Chrome"))
        #expect(DictationAppLists.isBrowser(bundleIdentifier: "com.google.Chrome.canary"))
        #expect(!DictationAppLists.isBrowser(bundleIdentifier: "com.google.drive"))
        #expect(!DictationAppLists.isBrowser(bundleIdentifier: nil))
    }

    @Test func theBlindPasteListHasItsNineBundles() {
        let bundles = ["com.tencent.xinwechat", "com.tencent.wework", "com.tencent.weworkmac", "com.bot.pc.doubao", "com.microsoft.teams2", "com.openai.chat", "com.openai.codex", "com.sublimetext.4", "com.sublimetext.3"]
        #expect(DictationAppLists.blindPaste == Set(bundles))
        #expect(DictationAppLists.allowsBlindPaste(bundleIdentifier: "com.microsoft.Teams2"))
        #expect(!DictationAppLists.allowsBlindPaste(bundleIdentifier: "com.apple.notes"))
        #expect(!DictationAppLists.allowsBlindPaste(bundleIdentifier: nil))
    }

    @Test func theTerminalListHasItsSevenBundles() {
        let bundles = ["com.apple.terminal", "com.googlecode.iterm2", "dev.warp.warp-stable", "com.mitchellh.ghostty", "net.kovidgoyal.kitty", "org.alacritty", "com.github.wez.wezterm"]
        #expect(DictationAppLists.terminals == Set(bundles))
        #expect(DictationAppLists.isTerminal(bundleIdentifier: "com.apple.Terminal"))
    }

    @Test func siteHostsComeFromAddressText() {
        #expect(DictationSiteHost.host(fromAddressText: "https://www.Example.com/a?b=c") == "www.example.com")
        #expect(DictationSiteHost.host(fromAddressText: "  example.com/path  ") == "example.com")
        #expect(DictationSiteHost.host(fromAddressText: "example.com.") == "example.com")
        #expect(DictationSiteHost.host(fromAddressText: "search for cats") == nil)
        #expect(DictationSiteHost.host(fromAddressText: "") == nil)
    }
}
