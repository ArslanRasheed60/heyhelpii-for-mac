import Foundation

public enum DeveloperThreadModel {
    public static let account = "local"

    public static func modelKey(thread: String) -> String { "helpii.developerChat.model.v1.\(account).\(thread)" }
    public static func effortKey(thread: String) -> String { "helpii.developerChat.effort.v1.\(account).\(thread)" }

    /// The model id set for this conversation, if it is one the key can use.
    public static func model(thread: String, defaults: UserDefaults, available: [ModelInfo]) -> ModelInfo? {
        guard let id = defaults.string(forKey: modelKey(thread: thread))?.trimmingCharacters(in: .whitespacesAndNewlines), !id.isEmpty else { return nil }
        return available.first { $0.id == id }
    }

    public static func effort(thread: String, defaults: UserDefaults) -> Effort? {
        defaults.string(forKey: effortKey(thread: thread)).flatMap { Effort(rawValue: $0.lowercased()) }
    }
}
