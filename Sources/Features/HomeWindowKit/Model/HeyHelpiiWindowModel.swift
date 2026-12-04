import Combine
import Foundation

public struct HeyHelpiiWindowPendingSent: Identifiable, Equatable, Sendable {
    public var id: UUID
    public var text: String
    public var files: [String]
    public var sentAt: Date

    public init(id: UUID = UUID(), text: String, files: [String] = [], sentAt: Date) {
        self.id = id
        self.text = text
        self.files = files
        self.sentAt = sentAt
    }

    public func isExpired(now: Date) -> Bool {
        now.timeIntervalSince(sentAt) > HeyHelpiiWindowMetrics.pendingSentExpiry
    }
}

/// The page content belongs to `SettingsKit`.
public enum HomeSpaceSettingsSection: String, CaseIterable, Sendable {
    case account, general, voice, microphone, dictation, shortcuts, cursor, agents, routines, developer
    /// Every `SettingsSection` needs its twin here, or the window falls back to Account when one is picked.
    case apiKeys, models
}

/// State of the window. Mirrors `HeyHelpiiWindowModel`.
@MainActor
public final class HeyHelpiiWindowModel: ObservableObject {
    @Published public private(set) var selectedKey: String?
    @Published public var settingsSection: HomeSpaceSettingsSection = .account
    @Published public private(set) var documentPath: String?
    @Published public private(set) var documentThreadID: String?
    @Published public private(set) var isSidebarShown: Bool
    @Published public private(set) var documentWidth: CGFloat
    @Published public var isFullScreen = false
    @Published public private(set) var droppedFilePaths: [String] = []
    @Published public private(set) var isFileDragOverWindow = false
    @Published public private(set) var pendingSentByAgentKey: [String: [HeyHelpiiWindowPendingSent]] = [:]
    public private(set) var keyBeforeSettings: String?
    /// Set by the controller so a document opened from a view also widens the window.
    public var documentOpener: ((String, String?) -> Void)?

    private let defaults: HeyHelpiiWindowDefaultsStore

    public init(defaults: HeyHelpiiWindowDefaultsStore, selectedKey: String? = HeyHelpiiWindowKey.mainRaw) {
        self.defaults = defaults
        self.selectedKey = selectedKey
        isSidebarShown = (defaults.object(forKey: HeyHelpiiWindowDefaultsKey.sidebarShown) as? Bool) ?? true
        documentWidth = HeyHelpiiWindowGeometry.initialDocumentWidth(
            saved: defaults.object(forKey: HeyHelpiiWindowDefaultsKey.documentWidth) as? Double
        )
    }

    /// The window was closed.
    public func windowClosed() {
        _ = setDocument(path: nil, threadID: nil)
        isFullScreen = false
    }

    /// Entering settings remembers the previous key; leaving it does not overwrite.
    public func select(_ key: String) {
        guard key != selectedKey else { return }
        if key == HeyHelpiiWindowKey.settingsRaw {
            keyBeforeSettings = selectedKey
        }
        selectedKey = key
    }

    /// Back chip: restores the remembered key.
    public func leaveSettings() {
        selectedKey = keyBeforeSettings ?? HeyHelpiiWindowKey.mainRaw
        keyBeforeSettings = nil
    }

    /// Checks that a job or helpii still exists.
    public func validateSelection(exists: (String) -> Bool) {
        guard let key = selectedKey else {
            selectedKey = HeyHelpiiWindowKey.mainRaw
            return
        }
        switch HeyHelpiiWindowKey(rawValue: key) {
        case .main, .settings: return
        case .helpii, .job:
            if !exists(key) { selectedKey = HeyHelpiiWindowKey.mainRaw }
        case nil:
            selectedKey = HeyHelpiiWindowKey.mainRaw
        }
    }

    /// Writes on every set.
    public func setSidebarShown(_ shown: Bool) {
        isSidebarShown = shown
        defaults.set(shown, forKey: HeyHelpiiWindowDefaultsKey.sidebarShown)
    }

    public func toggleSidebar() { setSidebarShown(!isSidebarShown) }

    /// Returns whether a document was already open, which the widening rule needs.
    @discardableResult
    public func setDocument(path: String?, threadID: String?) -> Bool {
        let wasOpen = documentPath != nil
        documentPath = path
        documentThreadID = path == nil ? nil : threadID
        return wasOpen
    }

    /// A refused one (a web page file, a folder, a link, a missing file) opens outside, in its own app.
    public var opensInViewer: (String) -> Bool = { _ in true }
    public var openOutside: ((String) -> Void)?

    /// Views open documents through here.
    public func requestOpenDocument(path: String, threadID: String?) {
        guard opensInViewer(path) else {
            openOutside?(path)
            return
        }
        if let documentOpener {
            documentOpener(path, threadID)
        } else {
            setDocument(path: path, threadID: threadID)
        }
    }

    /// Re-clamps during drag and any window resize.
    public func setDocumentWidth(proposed: CGFloat, windowWidth: CGFloat) {
        documentWidth = HeyHelpiiWindowGeometry.clampedDocumentWidth(
            proposed: proposed,
            windowWidth: windowWidth,
            sidebarShown: isSidebarShown
        )
    }

    /// Resize-handle drag end.
    public func persistDocumentWidth() {
        defaults.set(Double(documentWidth), forKey: HeyHelpiiWindowDefaultsKey.documentWidth)
    }

    /// De-duplicated by path.
    public var canAcceptFileDrop: Bool { !isFullScreen && selectedKey != nil }

    public func setFileDragOverWindow(_ isOver: Bool) {
        if isFileDragOverWindow != isOver { isFileDragOverWindow = isOver }
    }

    public func appendDroppedFiles(_ paths: [String]) {
        for path in paths where !droppedFilePaths.contains(path) {
            droppedFilePaths.append(path)
        }
    }

    /// The composer takes what was dropped.
    public func consumeDroppedFiles() -> [String] {
        defer { droppedFilePaths = [] }
        return droppedFilePaths
    }

    public func appendPendingSent(_ pending: HeyHelpiiWindowPendingSent, forKey key: String, now: Date) {
        var list = pendingSentByAgentKey[key, default: []].filter { !$0.isExpired(now: now) }
        list.append(pending)
        pendingSentByAgentKey[key] = list
    }

    public func pendingSent(forKey key: String, now: Date) -> [HeyHelpiiWindowPendingSent] {
        pendingSentByAgentKey[key, default: []].filter { !$0.isExpired(now: now) }
    }

    public func removePendingSent(id: UUID, forKey key: String) {
        pendingSentByAgentKey[key]?.removeAll { $0.id == id }
    }
}
