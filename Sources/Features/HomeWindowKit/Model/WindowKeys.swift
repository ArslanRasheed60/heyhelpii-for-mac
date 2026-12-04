import Foundation

public enum HeyHelpiiWindowKey: Hashable, Sendable {
    case main
    case settings
    case helpii(slug: String)
    case job(id: String)

    public static let mainRaw = "heyhelpii:main"
    public static let settingsRaw = "heyhelpii:settings"
    static let helpiiPrefix = "helpii:"
    static let jobPrefix = "job:"

    public init?(rawValue: String) {
        switch rawValue {
        case Self.mainRaw: self = .main
        case Self.settingsRaw: self = .settings
        default:
            if rawValue.hasPrefix(Self.helpiiPrefix) {
                self = .helpii(slug: String(rawValue.dropFirst(Self.helpiiPrefix.count)))
            } else if rawValue.hasPrefix(Self.jobPrefix) {
                self = .job(id: String(rawValue.dropFirst(Self.jobPrefix.count)))
            } else {
                return nil
            }
        }
    }

    public var rawValue: String {
        switch self {
        case .main: Self.mainRaw
        case .settings: Self.settingsRaw
        case .helpii(let slug): Self.helpiiPrefix + slug
        case .job(let id): Self.jobPrefix + id
        }
    }
}

public enum HeyHelpiiWindowDefaultsKey {
    public static let frame = "helpii.heyHelpiiWindow.frame.v1"
    public static let sidebarShown = "helpii.heyHelpiiWindow.sidebarShown.v1"
    public static let documentWidth = "helpii.heyHelpiiWindow.documentWidth.v1"
}

/// What the model and controller need from `UserDefaults`, so tests use a dictionary.
public protocol HeyHelpiiWindowDefaultsStore: AnyObject {
    func object(forKey key: String) -> Any?
    func set(_ value: Any?, forKey key: String)
}

extension UserDefaults: HeyHelpiiWindowDefaultsStore {}

/// Analytics surface. The app decides whether anything is recorded.
public protocol HeyHelpiiWindowAnalytics: Sendable {
    func record(action: String, properties: [String: String])
}

public struct HeyHelpiiWindowNoAnalytics: HeyHelpiiWindowAnalytics {
    public init() {}
    public func record(action: String, properties: [String: String]) {}
}

/// Action names of the surface `heyHelpiiWindow`.
public enum HeyHelpiiWindowAnalyticsAction {
    public static let surface = "heyHelpiiWindow"
    public static let opened = "window_opened"
    public static let closed = "window_closed"
    public static let messageSent = "window_message_sent"
    public static let documentOpenInApp = "window_document_open_in_app"
    public static let chatEarlier = "window_chat_earlier"
    public static let sentAttachmentOpened = "window_sent_attachment_opened"
    public static let chatScrollToBottom = "window_chat_scroll_to_bottom"
    public static let copyReply = "copy_reply"
    public static let revealInFinder = "reveal_in_finder"
}
