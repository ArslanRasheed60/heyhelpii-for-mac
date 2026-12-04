import SwiftUI
import Foundation

/// One routines row. `meta` comes from ProactiveKit's `RoutineRowViewModel`, which owns status order and cadence copy.
public struct RoutineSettingsItem: Identifiable, Equatable, Sendable {
    public enum MetaTone: Equatable, Sendable { case normal, failed }

    public var id: UUID
    public var title: String
    public var meta: String
    public var metaTone: MetaTone
    public var taskPrompt: String
    public var isPaused: Bool
    public var isRunning: Bool
    /// Ascending sort key.
    public var sortDate: Date

    public init(id: UUID, title: String, meta: String, metaTone: MetaTone = .normal, taskPrompt: String, isPaused: Bool, isRunning: Bool, sortDate: Date) {
        self.id = id
        self.title = title
        self.meta = meta
        self.metaTone = metaTone
        self.taskPrompt = taskPrompt
        self.isPaused = isPaused
        self.isRunning = isRunning
        self.sortDate = sortDate
    }

    public var displayTitle: String { title.isEmpty ? "Routine" : title }

    public var isDescriptionExpandable: Bool {
        let trimmed = taskPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.count >= 141 || trimmed.contains("\n")
    }
}

public enum RoutinesCopy {
    public static let listTitle = "Your routines"
    public static let sample = "“Every morning at 9, sum up my inbox.”"
    public static let instructionCreate = "and say what to do, and when."
    public static let instructionManage = "to create, edit, pause or remove a routine."
    public static let confirmDelete = "Delete it? Earlier runs remain in the chat."
    public static let suggestionsTitle = "Suggestions"

    public static func sorted(_ items: [RoutineSettingsItem]) -> [RoutineSettingsItem] {
        items.sorted { $0.sortDate < $1.sortDate }
    }
}

@MainActor
public protocol RoutinesSettingsServices: AnyObject {
    func runNow(_ id: UUID)
    func delete(_ id: UUID)
    func setPaused(_ paused: Bool, id: UUID)
    /// The Suggestions entry at the top of the page.
    func openSuggestions()
    /// Nil with none.
    func suggestionsPresenter() -> AnyView?
}

public extension RoutinesSettingsServices {
    func openSuggestions() {}
    func suggestionsPresenter() -> AnyView? { nil }
}
