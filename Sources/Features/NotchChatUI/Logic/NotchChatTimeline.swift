import Foundation

public struct HeyHelpiiConversationMessage: Codable, Equatable, Identifiable, Sendable {
    public enum Role: String, Codable, Sendable { case user, assistant }

    public var id: String
    public var serverID: Int?
    public var role: Role
    public var content: String
    public var source: String
    public var createdAt: Date
    public var attachmentPaths: [String]?
    public var bubbleSegments: [String]?
    public var replacedLocalID: String?
    public var sentToAgentName: String?
    public var sentToAgentTargetKey: String?

    public init(id: String, serverID: Int? = nil, role: Role, content: String, source: String = "text", createdAt: Date,
                attachmentPaths: [String]? = nil, bubbleSegments: [String]? = nil, replacedLocalID: String? = nil,
                sentToAgentName: String? = nil, sentToAgentTargetKey: String? = nil) {
        self.id = id; self.serverID = serverID; self.role = role; self.content = content; self.source = source
        self.createdAt = createdAt; self.attachmentPaths = attachmentPaths; self.bubbleSegments = bubbleSegments
        self.replacedLocalID = replacedLocalID; self.sentToAgentName = sentToAgentName; self.sentToAgentTargetKey = sentToAgentTargetKey
    }

    public var hasAttachments: Bool { attachmentPaths?.isEmpty == false }
}

public enum NotchChatRow: Equatable, Identifiable, Sendable {
    case separator(Date)
    case message(HeyHelpiiConversationMessage, isLastOfRun: Bool, isFirstOfRun: Bool)
    case handOff(HeyHelpiiChatHandOff)
    case typing(status: String?)
    case status(String, key: String)
    case liveWork(targetKey: String, key: String)

    public var id: String {
        switch self {
        case .separator(let date): "separator-\(Int(date.timeIntervalSince1970))"
        case .message(let message, _, _): message.id
        case .handOff(let entry): "handoff-\(entry.id)"
        case .typing: "typing"
        case .status(_, let key): key
        case .liveWork(_, let key): key
        }
    }
}

public enum NotchLiveReply: Equatable, Sendable {
    case thinking(status: String?)
    case streaming(HeyHelpiiConversationMessage)

    /// A trailing paragraph break is trimmed and segments join with a space.
    public static func resolve(streamingText: String?, thinkingStatus: String?, now: Date) -> NotchLiveReply? {
        if let streamingText, !streamingText.isEmpty {
            var text = streamingText
            while text.hasSuffix("\n") { text.removeLast() }
            let joined = text.components(separatedBy: "\n\n").joined(separator: " ")
            return .streaming(.init(id: "live-reply", role: .assistant, content: joined, source: "text", createdAt: now))
        }
        if let status = thinkingStatus?.trimmingCharacters(in: .whitespacesAndNewlines), !status.isEmpty {
            return .thinking(status: status)
        }
        return nil
    }
}

public enum NotchChatTimeline {
    public static let separatorGap: TimeInterval = 3600
    public static let deliveredStatusAge: TimeInterval = 86_400
    public static let typingAge: TimeInterval = 90
    public static let mergeWindow: TimeInterval = 5

    public enum Item: Equatable, Sendable {
        case message(HeyHelpiiConversationMessage)
        case handOff(HeyHelpiiChatHandOff)

        var date: Date {
            switch self {
            case .message(let m): m.createdAt
            case .handOff(let h): h.createdAt
            }
        }
    }

    /// Merge read partly. The attachment branches are unreached.
    public static func merge(
        messages: [HeyHelpiiConversationMessage],
        handOffs: [HeyHelpiiChatHandOff],
        anchorID: (HeyHelpiiChatHandOff) -> String? = { $0.id }
    ) -> [Item] {
        var attached: [String: [HeyHelpiiChatHandOff]] = [:]
        var unanchored: [HeyHelpiiChatHandOff] = []
        for entry in handOffs {
            guard let key = anchorID(entry), let index = messages.firstIndex(where: { $0.id == key }) else {
                unanchored.append(entry)
                continue
            }
            attached[attachmentHost(for: entry, anchorIndex: index, messages: messages), default: []].append(entry)
        }
        var anchoredItems: [Item] = []
        for message in messages {
            anchoredItems.append(.message(message))
            anchoredItems.append(contentsOf: (attached[message.id] ?? []).map(Item.handOff))
        }
        let loose = unanchored.sorted { $0.createdAt < $1.createdAt }
        var result: [Item] = []
        var next = 0
        for item in anchoredItems {
            if case .message = item {
                while next < loose.count, loose[next].createdAt < item.date {
                    result.append(.handOff(loose[next]))
                    next += 1
                }
            }
            result.append(item)
        }
        result.append(contentsOf: loose[next...].map(Item.handOff))
        return result
    }

    private static func attachmentHost(for entry: HeyHelpiiChatHandOff, anchorIndex: Int, messages: [HeyHelpiiConversationMessage]) -> String {
        let anchor = messages[anchorIndex]
        let next = messages.indices.contains(anchorIndex + 1) ? messages[anchorIndex + 1] : nil
        switch entry.kind {
        case .cameBack, .drawing:
            return anchor.id
        case .started, .text:
            guard let next, next.role == .assistant else { return anchor.id }
            if anchor.role == .user { return next.id }
            return next.createdAt.timeIntervalSince(anchor.createdAt) < mergeWindow ? next.id : anchor.id
        }
    }

    public struct Input: Sendable {
        public var messages: [HeyHelpiiConversationMessage]
        public var handOffs: [HeyHelpiiChatHandOff]
        public var live: NotchLiveReply?
        /// Work running now (`job:<id>`, `helpii:<slug>`).
        public var activeAgentTargetKeys: Set<String>
        public var now: Date

        public init(messages: [HeyHelpiiConversationMessage], handOffs: [HeyHelpiiChatHandOff] = [], live: NotchLiveReply? = nil, activeAgentTargetKeys: Set<String> = [], now: Date) {
            self.messages = messages; self.handOffs = handOffs; self.live = live
            self.activeAgentTargetKeys = activeAgentTargetKeys; self.now = now
        }
    }

    public static func rows(_ input: Input) -> [NotchChatRow] {
        let items = merge(messages: input.messages, handOffs: input.handOffs)
        let statusMessage = deliveredStatus(messages: input.messages, now: input.now)
        var rows: [NotchChatRow] = []
        var previousDate: Date?
        for (index, item) in items.enumerated() {
            if let previousDate, item.date.timeIntervalSince(previousDate) > separatorGap { rows.append(.separator(item.date)) }
            previousDate = item.date
            switch item {
            case .handOff(let entry):
                rows.append(.handOff(entry))
            case .message(let message):
                let previous = index > 0 ? items[index - 1] : nil
                let next = index + 1 < items.count ? items[index + 1] : nil
                rows.append(.message(
                    message,
                    isLastOfRun: !continuesRun(message, with: next, gapFrom: message.createdAt),
                    isFirstOfRun: !continuesRun(message, with: previous, gapFrom: message.createdAt)
                ))
                if statusMessage?.id == message.id, let word = statusMessage?.word {
                    rows.append(.status(word, key: "sent-status"))
                }
            }
        }
        rows = insertingSentToRows(rows, activeAgentTargetKeys: input.activeAgentTargetKeys)
        switch input.live {
        case .thinking(let status):
            rows.append(.typing(status: status))
        case .streaming(let message):
            let continues = input.messages.last?.role == .assistant
            rows.append(.message(message, isLastOfRun: true, isFirstOfRun: !continues))
        case nil:
            if let last = input.messages.last, last.role == .user, input.now.timeIntervalSince(last.createdAt) < typingAge {
                rows.append(.typing(status: nil))
            }
        }
        return rows
    }

    private static func continuesRun(_ message: HeyHelpiiConversationMessage, with neighbor: Item?, gapFrom date: Date) -> Bool {
        guard case .message(let other) = neighbor, other.role == message.role else { return false }
        return abs(other.createdAt.timeIntervalSince(date)) <= separatorGap
    }

    /// Walking the rows newest first, every message sent to an agent gets `Sent to <name>`
    /// (`sent-to-<id>`); the newest such message per target key also gets the live work row after it
    /// (`sent-to-live-<id>`) unless a hand-off row for that work is newer, since a hand-off row marks its work key as
    /// seen. The id is the message's `replacedLocalID ?? id`. A message with a name and no key gets the status row
    /// only.
    static func insertingSentToRows(_ rows: [NotchChatRow], activeAgentTargetKeys: Set<String>) -> [NotchChatRow] {
        var result = rows
        var seen = Set<String>()
        for index in rows.indices.reversed() {
            switch rows[index] {
            case .message(let message, _, _):
                guard let name = message.sentToAgentName else { continue }
                let rowID = message.replacedLocalID ?? message.id
                var inserted: [NotchChatRow] = [.status("Sent to \(name)", key: "sent-to-\(rowID)")]
                if let target = message.sentToAgentTargetKey, seen.insert(target).inserted, activeAgentTargetKeys.contains(target) {
                    inserted.append(.liveWork(targetKey: target, key: "sent-to-live-\(rowID)"))
                }
                result.insert(contentsOf: inserted, at: index + 1)
            case .handOff(let entry):
                if let key = entry.workKey { seen.insert(key) }
            default:
                continue
            }
        }
        return result
    }

    /// The last user message, unless it was sent to an agent, younger than a day.
    private static func deliveredStatus(messages: [HeyHelpiiConversationMessage], now: Date) -> (id: String, word: String)? {
        guard let index = messages.lastIndex(where: { $0.role == .user }), messages[index].sentToAgentName == nil,
              now.timeIntervalSince(messages[index].createdAt) < deliveredStatusAge else { return nil }
        let answered = messages[(index + 1)...].contains { $0.role == .assistant }
        return (messages[index].id, answered ? "Read" : "Delivered")
    }
}

public struct NotchChatWindow: Equatable, Sendable {
    public static let pageSize = 40
    public static let slack = 80

    public var shownRowCount = NotchChatWindow.pageSize
    public var topRowID: String?

    public init(shownRowCount: Int = NotchChatWindow.pageSize, topRowID: String? = nil) {
        self.shownRowCount = shownRowCount
        self.topRowID = topRowID
    }

    public func startIndex(rowIDs: [String]) -> Int {
        let fallback = max(0, rowIDs.count - shownRowCount)
        guard let topRowID, let index = rowIDs.firstIndex(of: topRowID) else { return fallback }
        return rowIDs.count - index <= shownRowCount + Self.slack ? index : fallback
    }

    public enum EarlierSource: String, Equatable, Sendable { case heldRows = "held_rows", server }

    public mutating func loadEarlier(rowCount: Int) -> EarlierSource {
        if rowCount > shownRowCount {
            shownRowCount += Self.pageSize
            return .heldRows
        }
        return .server
    }
}

public enum NotchChatScrollRules {
    public static func isAwayFromBottom(contentHeight: CGFloat, bottomInset: CGFloat, offsetY: CGFloat, containerHeight: CGFloat) -> Bool {
        contentHeight + bottomInset - offsetY - containerHeight > 120
    }

    public static func isNearTop(offsetY: CGFloat, topInset: CGFloat) -> Bool { offsetY + topInset < 240 }

    public static let focusRetries: [TimeInterval] = [0.05, 0.3, 0.65, 1.1]
    public static let focusClear: TimeInterval = 2.6
}

/// Sizes for the peek shell that NotchCore does not hold.
public enum NotchPeekRules {
    public static let telemetryMinimumOpenSeconds: TimeInterval = 3

    public static func closeTelemetry(openedOnTab: String, openSeconds: TimeInterval) -> (action: String, openSeconds: Double)? {
        guard openSeconds >= telemetryMinimumOpenSeconds else { return nil }
        return ("opened_\(openedOnTab)", (openSeconds * 10).rounded() / 10)
    }
}
