import Foundation

/// Why a card exists.
public enum ProactiveAgentCheckReason: String, Codable, CaseIterable, Sendable {
    case morning
    case debug
    case homeSpace = "agent_space"
    case onboarding
    case conversation
}

/// A Helpii a card proposes to found. Carried on the card; founding is unreachable from approval in this build.
public struct ProactiveSuggestedNewHelpii: Codable, Equatable, Sendable {
    public var name: String
    public var role: String
    public var description: String

    public init(name: String, role: String, description: String) {
        self.name = name
        self.role = role
        self.description = description
    }
}

public struct ProactiveSuggestedRoutine: Codable, Equatable, Sendable {
    public var everyMinutes: Int
    public var title: String

    public init(everyMinutes: Int, title: String) {
        self.everyMinutes = everyMinutes
        self.title = title
    }

    enum CodingKeys: String, CodingKey {
        case everyMinutes = "every_minutes"
        case title
    }
}

public struct ProactiveSuggestedAgentCard: Identifiable, Equatable, Sendable {
    public var id: UUID
    public var title: String
    public var description: String
    public var agentPrompt: String
    public var checkReason: ProactiveAgentCheckReason
    public var serverSuggestionID: Int?
    public var helpiiSlug: String?
    public var newHelpii: ProactiveSuggestedNewHelpii?
    public var routine: ProactiveSuggestedRoutine?
    public var createdAt: Date
    public var viewedAt: Date?

    public init(
        id: UUID = UUID(),
        title: String,
        description: String,
        agentPrompt: String,
        checkReason: ProactiveAgentCheckReason,
        serverSuggestionID: Int? = nil,
        helpiiSlug: String? = nil,
        newHelpii: ProactiveSuggestedNewHelpii? = nil,
        routine: ProactiveSuggestedRoutine? = nil,
        createdAt: Date,
        viewedAt: Date? = nil
    ) {
        self.id = id
        self.title = title
        self.description = description
        self.agentPrompt = agentPrompt
        self.checkReason = checkReason
        self.serverSuggestionID = serverSuggestionID
        self.helpiiSlug = helpiiSlug
        self.newHelpii = newHelpii
        self.routine = routine
        self.createdAt = createdAt
        self.viewedAt = viewedAt
    }
}

/// On-disk form of a card. A restored card fills the two defaults.
public struct PersistedHomeSpaceSuggestedCard: Codable, Equatable, Sendable {
    public var cardID: UUID?
    public var title: String
    public var description: String
    public var agentPrompt: String
    public var serverSuggestionID: Int?
    public var fetchedAt: Date
    public var helpiiSlug: String?
    public var newHelpii: ProactiveSuggestedNewHelpii?
    public var routine: ProactiveSuggestedRoutine?
    public var checkReason: ProactiveAgentCheckReason?
    public var viewedAt: Date?

    public init(_ card: ProactiveSuggestedAgentCard) {
        cardID = card.id
        title = card.title
        description = card.description
        agentPrompt = card.agentPrompt
        serverSuggestionID = card.serverSuggestionID
        fetchedAt = card.createdAt
        helpiiSlug = card.helpiiSlug
        newHelpii = card.newHelpii
        routine = card.routine
        checkReason = card.checkReason
        viewedAt = card.viewedAt
    }

    /// Absent `cardID` gets a new UUID; absent `checkReason` becomes `agent_space`.
    public func restored() -> ProactiveSuggestedAgentCard {
        ProactiveSuggestedAgentCard(
            id: cardID ?? UUID(),
            title: title,
            description: description,
            agentPrompt: agentPrompt,
            checkReason: checkReason ?? .homeSpace,
            serverSuggestionID: serverSuggestionID,
            helpiiSlug: helpiiSlug,
            newHelpii: newHelpii,
            routine: routine,
            createdAt: fetchedAt,
            viewedAt: viewedAt
        )
    }
}

public struct HomeSpaceSuggestionSelection: Equatable, Sendable {
    public var cardIDs: [UUID]
    public var selectedCardID: UUID?

    public init(cardIDs: [UUID] = [], selectedCardID: UUID? = nil) {
        self.cardIDs = cardIDs
        self.selectedCardID = selectedCardID
    }

    /// Otherwise the first remaining id after the old position, then the nearest before it, then first.
    public mutating func update(cardIDs newIDs: [UUID]) {
        defer { cardIDs = newIDs }
        guard let selected = selectedCardID else {
            selectedCardID = newIDs.first
            return
        }
        if newIDs.contains(selected) { return }
        guard let oldIndex = cardIDs.firstIndex(of: selected) else {
            selectedCardID = newIDs.first
            return
        }
        let remaining = Set(newIDs)
        if let next = cardIDs[cardIDs.index(after: oldIndex)...].first(where: remaining.contains) {
            selectedCardID = next
        } else if let previous = cardIDs[..<oldIndex].last(where: remaining.contains) {
            selectedCardID = previous
        } else {
            selectedCardID = newIDs.first
        }
    }
}

/// Parsed form of the spoken action protocol.
public enum ProactiveSuggestionVoiceAction {
    public enum Request: Equatable, Sendable {
        case approve(cardID: UUID, adjustmentText: String?)
        case skip(cardID: UUID, reason: String?)
        case notSuggestionAction
        case invalid
    }

    private static let skipStem = "[Skip suggested task"
    private static let approveStem = "[Approve suggested task"

    public static func approveReference(_ id: UUID) -> String { "\(approveStem) \(id.uuidString)]" }

    public static func skipReference(_ id: UUID) -> String { "\(skipStem) \(id.uuidString)]" }

    /// First line must start with a stem and space, end with `]`, and hold a UUID in the middle. The remaining lines,
    /// trimmed, are the reason or adjustment; empty is nil. A stem without that shape is `invalid`.
    public static func parse(task: String) -> Request {
        let lines = task.trimmingCharacters(in: .whitespacesAndNewlines).components(separatedBy: "\n")
        guard let first = lines.first?.trimmingCharacters(in: .whitespacesAndNewlines) else {
            return .notSuggestionAction
        }
        let isSkip = first.hasPrefix(skipStem)
        guard isSkip || first.hasPrefix(approveStem) else { return .notSuggestionAction }

        let prefix = (isSkip ? skipStem : approveStem) + " "
        guard first.hasPrefix(prefix), first.hasSuffix("]") else { return .invalid }
        let middle = first.dropFirst(prefix.count).dropLast()
        guard let id = UUID(uuidString: String(middle)) else { return .invalid }

        let rest = lines.dropFirst().joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        let detail = rest.isEmpty ? nil : rest
        return isSkip ? .skip(cardID: id, reason: detail) : .approve(cardID: id, adjustmentText: detail)
    }
}
