import Foundation

public struct DeveloperModelChoice: Identifiable, Hashable, Sendable {
    public var id: String
    public var label: String

    public init(id: String, label: String) {
        self.id = id
        self.label = label
    }

    /// A fixed starter list. Most entries need a hosted router, so the app passes models found on the user's key instead.
    public static let originalCatalog: [DeveloperModelChoice] = [
        .init(id: "gpt-6.1-sol", label: "GPT-6.1 Sol"),
        .init(id: "gpt-6.1-sol-medium", label: "GPT-6.1 Sol (medium)"),
        .init(id: "gpt-6.1-sol-fast", label: "GPT-6.1 Sol fast"),
        .init(id: "gpt-6.1-sol-ultrafast", label: "GPT-6.1 Sol Ultrafast (low)"),
        .init(id: "gpt-6.1-sol-ultrafast-medium", label: "GPT-6.1 Sol Ultrafast (medium)"),
        .init(id: "gpt-6.1-sol-ultrafast-high", label: "GPT-6.1 Sol Ultrafast (high)"),
        .init(id: "gpt-6.1-terra-fast-medium", label: "GPT-6.1 Terra fast (medium)"),
        .init(id: "claude-haiku-5-5", label: "Claude Haiku 5.5 (experimental)"),
        .init(id: "claude-sonnet-5-5", label: "Claude Sonnet 5.5 (experimental)"),
        .init(id: "claude-opus-5-5", label: "Claude Opus 5.5 (experimental)"),
        .init(id: "deepseek-v4.1-flash-medium", label: "DeepSeek V4.1 Flash 1017 (medium, experimental)"),
        .init(id: "deepseek-v4.1-flash-high", label: "DeepSeek V4.1 Flash 1017 (high, experimental)"),
    ]
    public static let originalDefaultIndex = 4
}

/// Each nil tool hides its row.
public struct DeveloperTools {
    public var startFreshSession: (() -> Void)?
    public var refreshUpcomingMeetings: (() -> Void)?
    public var factoryReset: (() -> Void)?
    public var conversationThread: (() -> String?)?
    /// The efforts a conversation can ask for, lowest first.
    public var efforts: [String]

    public init(
        startFreshSession: (() -> Void)? = nil,
        refreshUpcomingMeetings: (() -> Void)? = nil,
        factoryReset: (() -> Void)? = nil,
        conversationThread: (() -> String?)? = nil,
        efforts: [String] = []
    ) {
        self.factoryReset = factoryReset
        self.conversationThread = conversationThread
        self.efforts = efforts
        self.startFreshSession = startFreshSession
        self.refreshUpcomingMeetings = refreshUpcomingMeetings
    }
}

@MainActor
public final class DeveloperSettingsModel: ObservableObject {
    @Published public private(set) var selectedModelID: String
    @Published public private(set) var keepsScreens: Bool
    @Published public private(set) var skillsInNotch: Bool
    @Published public private(set) var upcomingMeetings: Bool
    @Published public private(set) var onboardingLanguageStep: Bool
    @Published public private(set) var freshSessionStartedAt: Date?
    @Published public var models: [DeveloperModelChoice]

    public let tools: DeveloperTools
    private let store: SettingsKeyValueStore
    private let now: () -> Date

    public init(store: SettingsKeyValueStore, models: [DeveloperModelChoice], tools: DeveloperTools, now: @escaping () -> Date = Date.init) {
        self.store = store
        self.models = models
        self.tools = tools
        self.now = now
        selectedModelID = store.string(forKey: SettingsKey.oneBrainModel) ?? ""
        keepsScreens = store.bool(forKey: SettingsKey.oneBrainKeepsScreens) ?? true
        skillsInNotch = store.bool(forKey: SettingsKey.skillsInNotch) ?? false
        upcomingMeetings = store.bool(forKey: SettingsKey.upcomingMeetings) ?? false
        onboardingLanguageStep = store.bool(forKey: SettingsKey.onboardingLanguageStep) ?? false
    }

    /// An unparsable stored value reads as the default. The default here is the first injected model.
    public var effectiveModel: DeveloperModelChoice? {
        models.first { $0.id == selectedModelID } ?? models.first
    }

    /// "Started 9:41" once a fresh session was started from here, else nil.
    public func freshSessionSubtitle(formattedTime: (Date) -> String) -> String? {
        freshSessionStartedAt.map { "Started \(formattedTime($0))" }
    }

    public func selectModel(_ id: String) { selectedModelID = id; store.set(id, forKey: SettingsKey.oneBrainModel) }

    // MARK: This conversation

    @Published public private(set) var conversationModelID = ""
    @Published public private(set) var conversationEffort = ""
    public var hasConversation: Bool { tools.conversationThread?() != nil }

    /// The page shows what the conversation open now is set to.
    public func refreshConversation() {
        guard let thread = tools.conversationThread?() else {
            conversationModelID = ""
            conversationEffort = ""
            return
        }
        conversationModelID = store.string(forKey: DeveloperConversationKeys.model(thread: thread)) ?? ""
        conversationEffort = store.string(forKey: DeveloperConversationKeys.effort(thread: thread)) ?? ""
    }

    /// Empty goes back to the default.
    public func setConversationModel(_ id: String) {
        guard let thread = tools.conversationThread?() else { return }
        conversationModelID = id
        let key = DeveloperConversationKeys.model(thread: thread)
        id.isEmpty ? store.remove(forKey: key) : store.set(id, forKey: key)
    }

    public func setConversationEffort(_ effort: String) {
        guard let thread = tools.conversationThread?() else { return }
        conversationEffort = effort
        let key = DeveloperConversationKeys.effort(thread: thread)
        effort.isEmpty ? store.remove(forKey: key) : store.set(effort, forKey: key)
    }

    public var conversationModelLabel: String {
        conversationModelID.isEmpty ? DeveloperConversationKeys.defaultLabel : (models.first { $0.id == conversationModelID }?.label ?? conversationModelID)
    }

    public var conversationEffortLabel: String { conversationEffort.isEmpty ? DeveloperConversationKeys.defaultLabel : conversationEffort }
    public func setKeepsScreens(_ on: Bool) { keepsScreens = on; store.set(on, forKey: SettingsKey.oneBrainKeepsScreens) }
    public func setSkillsInNotch(_ on: Bool) { skillsInNotch = on; store.set(on, forKey: SettingsKey.skillsInNotch) }
    public func setOnboardingLanguageStep(_ on: Bool) { onboardingLanguageStep = on; store.set(on, forKey: SettingsKey.onboardingLanguageStep) }

    /// Turning it on refreshes at once.
    public func setUpcomingMeetings(_ on: Bool) {
        upcomingMeetings = on
        store.set(on, forKey: SettingsKey.upcomingMeetings)
        if on { tools.refreshUpcomingMeetings?() }
    }

    public func startFreshSession() {
        tools.startFreshSession?()
        freshSessionStartedAt = now()
    }
}

public enum DeveloperResetCopy {
    public static let confirmTitle = "Factory reset HeyHelpii?"
    public static let confirmMessage = "Your conversations, agents, settings and saved keys are erased and HeyHelpii's macOS permissions are reset. HeyHelpii then opens as on its first run. This can't be undone."
    public static let confirmButton = "Erase and reset"
}

/// HelpiiModel's `DeveloperThreadModel` reads the same keys.
public enum DeveloperConversationKeys {
    public static let account = "local"
    public static let defaultLabel = "Default"
    public static let sectionTitle = "This conversation"
    public static func model(thread: String) -> String { "helpii.developerChat.model.v1.\(account).\(thread)" }
    public static func effort(thread: String) -> String { "helpii.developerChat.effort.v1.\(account).\(thread)" }
}
