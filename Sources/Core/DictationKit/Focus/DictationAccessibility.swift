import CoreGraphics
import Foundation

/// Attribute and role names dictation reads.
public enum DictationAXAttribute {
    public static let role = "AXRole"
    public static let subrole = "AXSubrole"
    public static let value = "AXValue"
    public static let focused = "AXFocused"
    public static let focusedUIElement = "AXFocusedUIElement"
    public static let selectedText = "AXSelectedText"
    public static let selectedTextRange = "AXSelectedTextRange"
    public static let numberOfCharacters = "AXNumberOfCharacters"
    public static let parent = "AXParent"
    public static let description = "AXDescription"
    public static let title = "AXTitle"
    public static let identifier = "AXIdentifier"
    public static let manualAccessibility = "AXManualAccessibility"
    public static let enhancedUserInterface = "AXEnhancedUserInterface"
}

public enum DictationAXRole {
    public static let textField = "AXTextField"
    public static let textArea = "AXTextArea"
    public static let comboBox = "AXComboBox"
    public static let searchField = "AXSearchField"
    public static let secureTextField = "AXSecureTextField"

    public static let textInputs: Set<String> = [textField, textArea, comboBox, searchField]
    public static let singleLine: Set<String> = [textField, comboBox, searchField]
}

/// AX messaging timeouts.
public enum DictationAXTimeout {
    public static let standard: Float = 0.25
    public static let insertion: Float = 1.0
}

/// One accessibility element. The system adapter wraps `AXUIElement`; tests use an in-memory tree.
public protocol DictationAXElement: AnyObject {
    var processIdentifier: Int32? { get }
    func setMessagingTimeout(_ seconds: Float)
    func stringValue(_ attribute: String) -> String?
    func boolValue(_ attribute: String) -> Bool?
    func intValue(_ attribute: String) -> Int?
    /// UTF-16 offsets, as `AXSelectedTextRange` reports them.
    func rangeValue(_ attribute: String) -> NSRange?
    func elementValue(_ attribute: String) -> (any DictationAXElement)?
    /// `AXPosition` and `AXSize`, in top-left-origin screen coordinates.
    func frame() -> CGRect?
    func attributeNames() -> [String]
    func isAttributeSettable(_ attribute: String) -> Bool
    @discardableResult func setBool(_ value: Bool, for attribute: String) -> Bool
    func isSameElement(as other: any DictationAXElement) -> Bool
}

public protocol DictationAccessibility: AnyObject {
    var isProcessTrusted: Bool { get }
    var systemWideElement: any DictationAXElement { get }
    func applicationElement(pid: Int32) -> any DictationAXElement
    /// `AXUIElementCopyElementAtPosition`, in top-left-origin coordinates.
    func element(atPosition point: CGPoint) -> (any DictationAXElement)?
}

public struct DictationRunningApp: Sendable, Equatable {
    public var processIdentifier: Int32
    public var bundleIdentifier: String?
    public var localizedName: String?
    public var hasRegularActivationPolicy: Bool
    public var isTerminated: Bool

    public init(processIdentifier: Int32, bundleIdentifier: String?, localizedName: String?, hasRegularActivationPolicy: Bool = true, isTerminated: Bool = false) {
        self.processIdentifier = processIdentifier
        self.bundleIdentifier = bundleIdentifier
        self.localizedName = localizedName
        self.hasRegularActivationPolicy = hasRegularActivationPolicy
        self.isTerminated = isTerminated
    }
}

public protocol DictationWorkspace: AnyObject {
    var ownProcessIdentifier: Int32 { get }
    var ownBundleIdentifier: String? { get }
    func frontmostApplication() -> DictationRunningApp?
    func runningApplication(pid: Int32) -> DictationRunningApp?
    @discardableResult func activate(pid: Int32) -> Bool
    func onScreenLayerZeroWindowOwnerPIDs() -> [Int32]
    /// `maxY` of the first screen's AppKit frame, for flipping coordinates. Nil when there is no screen.
    func firstScreenMaxY() -> CGFloat?
}

/// The host of the page in a browser. Read through Accessibility by the system adapter, nil anywhere else.
public protocol DictationSiteHostResolving: AnyObject {
    func siteHost(for app: DictationRunningApp) -> String?
}

/// Bundle lists.
public enum DictationAppLists {
    public static let browsers: Set<String> = [
        "com.apple.safari",
        "com.apple.safaritechnologypreview",
        "com.microsoft.edgemac",
        "company.thebrowser.browser",
        "company.thebrowser.dia",
        "com.brave.browser",
        "com.brave.browser.beta",
        "org.mozilla.firefox",
        "org.mozilla.firefoxdeveloperedition",
        "com.operasoftware.opera",
        "com.operasoftware.operagx",
        "com.vivaldi.vivaldi",
        "app.zen-browser.zen",
        "at.studio.asidebrowser",
        "ai.perplexity.comet",
        "com.openai.atlas",
        "com.openai.chatgpt.atlas",
    ]
    public static let browserPrefixes = ["com.google.chrome"]

    public static let terminals: Set<String> = [
        "com.apple.terminal",
        "com.googlecode.iterm2",
        "dev.warp.warp-stable",
        "com.mitchellh.ghostty",
        "net.kovidgoyal.kitty",
        "org.alacritty",
        "com.github.wez.wezterm",
    ]

    /// No verification and no pasteboard restore for these.
    public static let blindPaste: Set<String> = [
        "com.tencent.xinwechat",
        "com.tencent.wework",
        "com.tencent.weworkmac",
        "com.bot.pc.doubao",
        "com.microsoft.teams2",
        "com.openai.chat",
        "com.openai.codex",
        "com.sublimetext.4",
        "com.sublimetext.3",
    ]

    public static let frontmostExclusions: Set<String> = ["com.electron.wispr-flow"]

    public static func isBrowser(bundleIdentifier: String?) -> Bool {
        guard let bundle = bundleIdentifier?.lowercased() else { return false }
        return browsers.contains(bundle) || browserPrefixes.contains { bundle.hasPrefix($0) }
    }

    public static func allowsBlindPaste(bundleIdentifier: String?) -> Bool {
        guard let bundle = bundleIdentifier?.lowercased() else { return false }
        return blindPaste.contains(bundle)
    }

    public static func isTerminal(bundleIdentifier: String?) -> Bool {
        guard let bundle = bundleIdentifier?.lowercased() else { return false }
        return terminals.contains(bundle)
    }
}
