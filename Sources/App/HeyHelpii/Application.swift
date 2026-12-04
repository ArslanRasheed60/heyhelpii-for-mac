import AppKit
import HelpiiDesign
import CompanionApp
import HomeWindowKit
import SystemContext

@main
struct HeyHelpiiApplication {
    @MainActor static func main() {
        ignoreBrokenPipes()
        let application = NSApplication.shared
        let delegate = ApplicationDelegate()
        application.delegate = delegate
        application.setActivationPolicy(.accessory)
        application.run()
        withExtendedLifetime(delegate) {}
    }
}

extension HeyHelpiiApplication {
    static func ignoreBrokenPipes() { signal(SIGPIPE, SIG_IGN) }
}

/// Starts the composed app. Everything else lives in the packages and `AppShell`.
@MainActor
final class ApplicationDelegate: NSObject, NSApplicationDelegate {
    private var shell: AppShell?
    /// AppKit delivers a launch URL before `applicationDidFinishLaunching`, when no shell exists yet.
    private var urlsBeforeShell: [URL] = []
    private var lastBecameActiveAt: Date?

    func applicationDidFinishLaunching(_ notification: Notification) {
        if LiveSingleInstance.anotherInstanceIsRunning() {
            NSApp.terminate(nil)
            return
        }
        // Steps 2 and 4: it runs with no windows, and tooltips show at once.
        ProcessInfo.processInfo.automaticTerminationSupportEnabled = true
        ProcessInfo.processInfo.disableAutomaticTermination("HeyHelpii keeps working in the background without any window")
        Self.registerLaunchDefaults(UserDefaults.standard)
        NSApp.mainMenu = Self.makeMainMenu()
        HelpiiSiteIconStore.shared.loader = { host in await CompanionSiteIcons.data(forHost: host, loader: BoundedPhotoLoader()) }
        // The file cards a job made (`HelpiiFileCardRow`) take their pictures from the Home window's loader.
        HelpiiFileCardThumbnails.provider = { path, scale in await HeyHelpiiThumbnailLoader.shared.thumbnail(path: path, scale: scale) }
        let shell = AppShell.live()
        self.shell = shell
        Task {
            await shell.launch()
            for url in urlsBeforeShell { _ = shell.open(url: url) }
            urlsBeforeShell = []
        }

        if CommandLine.arguments.contains("--smoke-test") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                print("SMOKE_OK windows=\(NSApp.windows.count)")
                NSApp.terminate(nil)
            }
        }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        guard let shell, shell.isLaunched else {
            urlsBeforeShell += urls
            return
        }
        for url in urls { _ = shell.open(url: url) }
    }

    /// Acts, then always returns false.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        shell?.handleReopen(activeFor: lastBecameActiveAt.map { Date().timeIntervalSince($0) } ?? 0)
        return false
    }

    func applicationWillBecomeActive(_ notification: Notification) { lastBecameActiveAt = Date() }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    /// Hide does not stick.
    func applicationDidHide(_ notification: Notification) {
        NSApp.unhideWithoutActivation()
    }

    static func registerLaunchDefaults(_ defaults: UserDefaults) {
        defaults.register(defaults: ["NSInitialToolTipDelay": 0])
    }

    /// The process exits right after `applicationWillTerminate`, so a task queued there never runs.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let shell else { return .terminateNow }
        Self.stopThenReply(stop: { await shell.stop() }, limit: Self.shutdownLimit) { sender.reply(toApplicationShouldTerminate: true) }
        return .terminateLater
    }

    static let shutdownLimit: TimeInterval = 3

    /// Replies once, when `stop` ends or at `limit`, whichever comes first.
    static func stopThenReply(stop: @escaping @MainActor () async -> Void, limit: TimeInterval, reply: @escaping @MainActor () -> Void) {
        var replied = false
        let once: @MainActor () -> Void = {
            guard !replied else { return }
            replied = true
            reply()
        }
        Task { @MainActor in
            await stop()
            once()
        }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(limit * 1_000_000_000))
            once()
        }
    }

    @objc func openSettingsFromMenu(_ sender: Any?) {
        shell?.environment.features.work?.openSettings(section: nil)
    }

    /// The diagnostics folder follows in Finder (`ShellBugReport`).
    @objc func reportBugFromMenu(_ sender: Any?) {
        HelpMailDraft.open(triggeredFrom: "menu_bar_help")
        guard let shell else { return }
        ShellBugReport.run(environment: shell.environment, voiceState: shell.companion.voiceStateLabel, lastTranscript: nil)
    }
    @objc func requestFeatureFromMenu(_ sender: Any?) { HelpMailDraft.open(triggeredFrom: "menu_bar_help") }

    static func makeMainMenu() -> NSMenu {
        let main = NSMenu()
        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(NSMenuItem(title: "Settings…", action: #selector(ApplicationDelegate.openSettingsFromMenu(_:)), keyEquivalent: ","))
        appMenu.addItem(.separator())
        appMenu.addItem(NSMenuItem(title: "Quit HeyHelpii", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        appItem.submenu = appMenu
        main.addItem(appItem)
        let editItem = NSMenuItem()
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(NSMenuItem(title: "Undo", action: Selector(("undo:")), keyEquivalent: "z"))
        editMenu.addItem(NSMenuItem(title: "Redo", action: Selector(("redo:")), keyEquivalent: "Z"))
        editMenu.addItem(.separator())
        editMenu.addItem(NSMenuItem(title: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x"))
        editMenu.addItem(NSMenuItem(title: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c"))
        editMenu.addItem(NSMenuItem(title: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v"))
        editMenu.addItem(NSMenuItem(title: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a"))
        editItem.submenu = editMenu
        main.addItem(editItem)
        let helpItem = NSMenuItem()
        let helpMenu = NSMenu(title: "Help")
        helpMenu.addItem(NSMenuItem(title: "Report a Bug…", action: #selector(ApplicationDelegate.reportBugFromMenu(_:)), keyEquivalent: ""))
        helpMenu.addItem(NSMenuItem(title: "Request a Feature…", action: #selector(ApplicationDelegate.requestFeatureFromMenu(_:)), keyEquivalent: ""))
        helpItem.submenu = helpMenu
        main.addItem(helpItem)
        NSApp?.helpMenu = helpMenu
        return main
    }
}

/// A mail draft for the Help items: a short greeting, a placeholder and the diagnostics lines.
enum HelpMailDraft {
    static func body(version: String, build: String, macOS: String, mac: String, screens: Int, triggeredFrom: String) -> String {
        "Hey team,\n\n<describe the bug or the feature you want>\n\n--\n\n"
            + "App: HeyHelpii \(version)\nBuild: \(build)\nmacOS: \(macOS)\nMac: \(mac)\nNumber of screens: \(screens)\nTriggered from: \(triggeredFrom)"
    }

    static func url(body: String) -> URL? {
        var parts = URLComponents()
        parts.scheme = "mailto"
        parts.queryItems = [URLQueryItem(name: "body", value: body)]
        return parts.url
    }

    @MainActor static func open(triggeredFrom: String) {
        let info = Bundle.main.infoDictionary
        var size = 0
        sysctlbyname("hw.model", nil, &size, nil, 0)
        var model = [CChar](repeating: 0, count: max(size, 1))
        sysctlbyname("hw.model", &model, &size, nil, 0)
        let text = body(
            version: info?["CFBundleShortVersionString"] as? String ?? "", build: info?["CFBundleVersion"] as? String ?? "",
            macOS: ProcessInfo.processInfo.operatingSystemVersionString, mac: String(cString: model), screens: NSScreen.screens.count, triggeredFrom: triggeredFrom)
        if let target = url(body: text) { NSWorkspace.shared.open(target) }
    }
}
