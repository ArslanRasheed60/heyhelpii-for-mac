import Foundation

/// settings "Types and fields": raw order is the enum case order.
public enum SettingsSection: String, CaseIterable, Identifiable, Sendable {
    case account, general, voice, microphone, dictation, shortcuts, cursor, agents, routines, developer
    /// Last, so index-based selections keep their places.
    case apiKeys
    /// After API Keys for the same reason.
    case models

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .account: "Account"
        case .general: "General"
        case .voice: "Voice"
        case .microphone: "Microphone"
        case .dictation: "Dictation"
        case .shortcuts: "Shortcuts"
        case .cursor: "Cursor"
        case .agents: "Agents"
        case .routines: "Routines"
        case .developer: "Developer"
        case .apiKeys: "API Keys"
        case .models: "Models"
        }
    }

    public var systemImage: String {
        switch self {
        case .account: "person.fill"
        case .general: "gearshape.fill"
        case .voice: "waveform"
        case .microphone: "mic.fill"
        case .dictation: "text.cursor"
        case .shortcuts: "command"
        case .cursor: "cursorarrow"
        case .agents: "circle.hexagongrid.fill"
        case .routines: "repeat"
        case .developer: "hammer.fill"
        case .apiKeys: "key.fill"
        case .models: "cpu"
        }
    }
}

public struct SettingsSidebarGroup: Equatable, Sendable {
    public var headerText: String?
    public var sections: [SettingsSection]

    public init(headerText: String?, sections: [SettingsSection]) {
        self.headerText = headerText
        self.sections = sections
    }
}

public enum SettingsSidebar {
    public static func groups(developerVisible: Bool) -> [SettingsSidebarGroup] {
        var groups = [
            SettingsSidebarGroup(headerText: nil, sections: [.account, .apiKeys, .models, .general]),
            SettingsSidebarGroup(headerText: "HEYHELPII", sections: [.voice, .microphone, .dictation, .shortcuts, .cursor]),
            SettingsSidebarGroup(headerText: "WORK", sections: [.agents, .routines]),
        ]
        if developerVisible {
            groups.append(SettingsSidebarGroup(headerText: "INTERNAL", sections: [.developer]))
        }
        return groups
    }

    public static func footerText(appName: String = "HeyHelpii", shortVersion: String, build: String) -> String {
        "\(appName) \(shortVersion) (\(build))"
    }
}

/// Developer model access: one defaults switch, no account and no expiry.
public enum DeveloperSectionGate {
    public static func isVisible(store: SettingsKeyValueStore) -> Bool {
        store.bool(forKey: SettingsKey.localDeveloperSection) ?? false
    }
}
