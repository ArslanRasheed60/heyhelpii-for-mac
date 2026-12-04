import AppKit

/// The running app's icon at 64 × 64.
public enum HelpiiAppIcon {
    public static let iconSize = NSSize(width: 64, height: 64)

    public static let image: NSImage = {
        let image = NSWorkspace.shared.icon(forFile: Bundle.main.bundlePath)
        image.size = iconSize
        return image
    }()
}

/// The default browser's icon and name. Nil when no app opens web URLs.
public enum HelpiiDefaultBrowserIcon {
    public struct Browser {
        public let icon: NSImage
        public let name: String
    }

    /// This neutral URL finds the same app.
    public static let probeURL = URL(string: "https://example.com")!

    public static let current: Browser? = {
        guard let url = NSWorkspace.shared.urlForApplication(toOpen: probeURL) else { return nil }
        let icon = NSWorkspace.shared.icon(forFile: url.path)
        icon.size = HelpiiAppIcon.iconSize
        return Browser(icon: icon, name: browserName(displayName: FileManager.default.displayName(atPath: url.path)))
    }()

    static func browserName(displayName: String) -> String {
        displayName.hasSuffix(".app") ? String(displayName.dropLast(4)) : displayName
    }
}
