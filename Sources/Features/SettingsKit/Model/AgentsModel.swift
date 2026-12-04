import Foundation

public enum AgentPermissionStatus: String, Equatable, Sendable {
    case granted, denied, notDetermined, unknown

    public var label: String {
        switch self {
        case .granted: "GRANTED"
        case .denied: "DENIED"
        case .notDetermined: "NOT GRANTED"
        case .unknown: "UNKNOWN"
        }
    }
}

public struct AgentPermissionRow: Identifiable, Equatable, Sendable {
    public enum Section: Equatable, Sendable { case data, automation }

    public var id: String
    public var displayName: String
    public var subtitle: String
    public var systemImage: String
    public var status: AgentPermissionStatus
    public var section: Section
    public var bundleID: String?
    public var settingsAnchor: String

    public var settingsURL: URL? {
        URL(string: "x-apple.systempreferences:com.apple.preference.security?\(settingsAnchor)")
    }

    public init(id: String, displayName: String, subtitle: String, systemImage: String, status: AgentPermissionStatus = .unknown, section: Section, bundleID: String? = nil, settingsAnchor: String) {
        self.id = id
        self.displayName = displayName
        self.subtitle = subtitle
        self.systemImage = systemImage
        self.status = status
        self.section = section
        self.bundleID = bundleID
        self.settingsAnchor = settingsAnchor
    }
}

/// Read-only status queries. An implementation must never prompt.
public protocol AgentPermissionProbing: Sendable {
    func dataStatus(id: String) async -> AgentPermissionStatus
    func automationStatus(bundleID: String) async -> AgentPermissionStatus
}

public enum AgentPermissionCatalog {
    public static let filesAndFoldersID = "files-and-folders"
    public static let automationTimeoutSeconds = 1.5
    public static let calendarSymbol = "calendar"

    public static let dataRows: [AgentPermissionRow] = [
        AgentPermissionRow(id: "contacts", displayName: "Contacts", subtitle: "Look up your contacts", systemImage: "person.2", section: .data, settingsAnchor: "Privacy_Contacts"),
        AgentPermissionRow(id: "calendar", displayName: "Calendar", subtitle: "See and change events", systemImage: calendarSymbol, section: .data, settingsAnchor: "Privacy_Calendars"),
        AgentPermissionRow(id: "reminders", displayName: "Reminders", subtitle: "See and add reminders", systemImage: "checklist", section: .data, settingsAnchor: "Privacy_Reminders"),
        AgentPermissionRow(id: "photos", displayName: "Photos Library", subtitle: "Open your photo library", systemImage: "photo.on.rectangle.angled", section: .data, settingsAnchor: "Privacy_Photos"),
        AgentPermissionRow(id: filesAndFoldersID, displayName: "Files & Folders", subtitle: "Desktop, Documents, Downloads, all files", systemImage: "folder", section: .data, settingsAnchor: "Privacy_FilesAndFolders"),
    ]

    public static let automationRows: [AgentPermissionRow] = [
        ("auto-notes", "Apple Notes", "Write and look up notes", "com.apple.Notes", "note.text"),
        ("auto-mail", "Mail", "Handle your email", "com.apple.mail", "envelope"),
        ("auto-messages", "Messages", "Handle your messages", "com.apple.iChat", "message"),
        ("auto-music", "Music", "Start and line up songs", "com.apple.Music", "music.note"),
        ("auto-safari", "Safari", "Drive Safari's windows and tabs", "com.apple.Safari", "safari"),
        ("auto-chrome", "Google Chrome", "Drive Chrome's windows and tabs", "com.google.Chrome", "globe"),
        ("auto-finder", "Finder", "Drive Finder's windows and files", "com.apple.finder", "folder"),
        ("auto-system-events", "System Events", "Script the interface and send keystrokes", "com.apple.systemevents", "gearshape.2"),
        ("auto-terminal", "Terminal", "Run shell commands", "com.apple.Terminal", "terminal"),
        ("auto-keynote", "Keynote", "Make presentations", "com.apple.iWork.Keynote", "play.rectangle"),
        ("auto-pages", "Pages", "Make documents", "com.apple.iWork.Pages", "doc.text"),
        ("auto-numbers", "Numbers", "Make spreadsheets", "com.apple.iWork.Numbers", "tablecells"),
        ("auto-textedit", "TextEdit", "Edit plain text files", "com.apple.TextEdit", "doc.text"),
        ("auto-preview", "Preview", "Open images and PDFs", "com.apple.Preview", "doc.richtext"),
    ].map {
        AgentPermissionRow(id: $0.0, displayName: $0.1, subtitle: $0.2, systemImage: $0.4, section: .automation, bundleID: $0.3, settingsAnchor: "Privacy_Automation")
    }

    /// Keep granted rows and Files & Folders, with Files & Folders first.
    public static func visibleRows(_ rows: [AgentPermissionRow]) -> [AgentPermissionRow] {
        let kept = rows.filter { $0.status == .granted || $0.id == filesAndFoldersID }
        return kept.filter { $0.id == filesAndFoldersID } + kept.filter { $0.id != filesAndFoldersID }
    }
}

public struct AgentPermissionInspector: Sendable {
    private let probe: any AgentPermissionProbing
    private let timeoutSeconds: Double

    public init(probe: any AgentPermissionProbing, timeoutSeconds: Double = AgentPermissionCatalog.automationTimeoutSeconds) {
        self.probe = probe
        self.timeoutSeconds = timeoutSeconds
    }

    /// `remembered` is `observedGrantedAutomationTargets`. A target that was seen granted stays granted while the probe
    /// cannot tell, for example at the timeout or when the app is not running. Files & Folders is not probed in the
    /// code read, so it stays `.unknown`.
    public func inspect(remembered: [String]) async -> (rows: [AgentPermissionRow], remembered: [String]) {
        var rows: [AgentPermissionRow] = []
        for var row in AgentPermissionCatalog.dataRows {
            if row.id != AgentPermissionCatalog.filesAndFoldersID {
                row.status = await probe.dataStatus(id: row.id)
            }
            rows.append(row)
        }
        var known = remembered
        for var row in AgentPermissionCatalog.automationRows {
            guard let bundleID = row.bundleID else { continue }
            let status = await boundedAutomationStatus(bundleID: bundleID)
            switch status {
            case .granted:
                if !known.contains(bundleID) { known.append(bundleID) }
                row.status = .granted
            case .denied:
                known.removeAll { $0 == bundleID }
                row.status = .denied
            case .notDetermined, .unknown:
                row.status = known.contains(bundleID) ? .granted : status
            }
            rows.append(row)
        }
        return (rows, known)
    }

    private func boundedAutomationStatus(bundleID: String) async -> AgentPermissionStatus {
        let probe = probe
        let timeout = timeoutSeconds
        return await withCheckedContinuation { continuation in
            let gate = OnceGate()
            Task.detached {
                let status = await probe.automationStatus(bundleID: bundleID)
                if gate.claim() { continuation.resume(returning: status) }
            }
            Task.detached {
                try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
                if gate.claim() { continuation.resume(returning: .unknown) }
            }
        }
    }
}

private final class OnceGate: @unchecked Sendable {
    private let lock = NSLock()
    private var claimed = false

    func claim() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if claimed { return false }
        claimed = true
        return true
    }
}

public struct AgentFolderPanelConfiguration: Equatable, Sendable {
    public var prompt = "Use Folder"
    public var message = "Choose the folder HeyHelpii's agents will work in."
    public var title = "Choose Agent Folder"
    public var canChooseFiles = false
    public var canChooseDirectories = true
    public var allowsMultipleSelection = false
    public var canCreateDirectories = true
    public var directoryPath: String?

    public init(directoryPath: String?) {
        self.directoryPath = directoryPath
    }
}

@MainActor
public protocol AgentsSettingsServices: AnyObject {
    func chooseFolder(_ configuration: AgentFolderPanelConfiguration) async -> String?
    func agentFolderDidChange(to path: String?)
    func open(_ url: URL)
}

@MainActor
public final class AgentsSettingsModel: ObservableObject {
    public static let defaultFolderText = "Default"

    @Published public private(set) var folderPath: String?
    @Published public private(set) var suggestsAgentTasks: Bool
    @Published public private(set) var asksBeforeDriving: Bool
    @Published public private(set) var asksBeforeCommands: Bool
    @Published public private(set) var autoApprovesExtraUsage: Bool
    @Published public private(set) var speaksAnnouncements: Bool
    @Published public private(set) var showsCursorText: Bool
    @Published public private(set) var permissionRows: [AgentPermissionRow] = []
    @Published public private(set) var isLoadingPermissions = false

    private let store: SettingsKeyValueStore
    private let services: AgentsSettingsServices
    private let inspector: AgentPermissionInspector

    public init(store: SettingsKeyValueStore, services: AgentsSettingsServices, inspector: AgentPermissionInspector) {
        self.store = store
        self.services = services
        self.inspector = inspector
        folderPath = store.string(forKey: SettingsKey.agentFolder)
        suggestsAgentTasks = store.bool(forKey: SettingsKey.proactiveSuggestions) ?? true
        asksBeforeDriving = store.bool(forKey: SettingsKey.asksBeforeDriving) ?? SettingsKey.asksBeforeDrivingDefault
        asksBeforeCommands = store.bool(forKey: SettingsKey.asksBeforeCommands) ?? SettingsKey.asksBeforeCommandsDefault
        autoApprovesExtraUsage = store.bool(forKey: SettingsKey.autoApproveExtraUsage) ?? SettingsKey.autoApproveExtraUsageDefault
        speaksAnnouncements = store.bool(forKey: SettingsKey.agentVoiceAnnouncements) ?? true
        showsCursorText = store.bool(forKey: SettingsKey.agentCursorTextAnnouncements) ?? true
    }

    public var folderText: String { folderPath ?? Self.defaultFolderText }
    public var visiblePermissionRows: [AgentPermissionRow] { AgentPermissionCatalog.visibleRows(permissionRows) }

    public func chooseFolder() async {
        if let path = await services.chooseFolder(AgentFolderPanelConfiguration(directoryPath: folderPath)) {
            folderPath = path
            store.set(path, forKey: SettingsKey.agentFolder)
            services.agentFolderDidChange(to: path)
        }
    }

    public func resetFolder() {
        folderPath = nil
        store.remove(forKey: SettingsKey.agentFolder)
        services.agentFolderDidChange(to: nil)
    }

    public func setSuggestsAgentTasks(_ on: Bool) { suggestsAgentTasks = on; store.set(on, forKey: SettingsKey.proactiveSuggestions) }
    public func setAsksBeforeDriving(_ on: Bool) { asksBeforeDriving = on; store.set(on, forKey: SettingsKey.asksBeforeDriving) }
    public func setAsksBeforeCommands(_ on: Bool) { asksBeforeCommands = on; store.set(on, forKey: SettingsKey.asksBeforeCommands) }
    public func setAutoApprovesExtraUsage(_ on: Bool) { autoApprovesExtraUsage = on; store.set(on, forKey: SettingsKey.autoApproveExtraUsage) }
    public func setSpeaksAnnouncements(_ on: Bool) { speaksAnnouncements = on; store.set(on, forKey: SettingsKey.agentVoiceAnnouncements) }
    public func setShowsCursorText(_ on: Bool) { showsCursorText = on; store.set(on, forKey: SettingsKey.agentCursorTextAnnouncements) }

    public func refreshPermissions() async {
        isLoadingPermissions = true
        let result = await inspector.inspect(remembered: store.stringArray(forKey: SettingsKey.observedAutomationTargets) ?? [])
        permissionRows = result.rows
        store.set(result.remembered, forKey: SettingsKey.observedAutomationTargets)
        isLoadingPermissions = false
    }

    public func openSettings(for row: AgentPermissionRow) {
        if let url = row.settingsURL { services.open(url) }
    }
}
