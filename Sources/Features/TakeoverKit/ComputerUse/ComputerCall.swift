import CoreGraphics
import Foundation

/// A pending decision the model's provider attached to a computer call.
public struct ComputerSafetyCheck: Sendable, Equatable {
    public var message: String?
    public init(message: String?) { self.message = message }
}

/// One group of computer actions from the brain. `actions` keep the raw JSON because each carries a call index back to
/// the model.
public struct ComputerCall: Sendable, Equatable {
    public var callID: String
    public var actions: [TakeoverJSONObject]
    public var pendingSafetyChecks: [ComputerSafetyCheck]

    public init(callID: String, actions: [TakeoverJSONObject], pendingSafetyChecks: [ComputerSafetyCheck] = []) {
        self.callID = callID
        self.actions = actions
        self.pendingSafetyChecks = pendingSafetyChecks
    }

    /// Actions without a call index get their array position so results can be matched up.
    public init(callID: String, toolInput: TakeoverJSONObject, pendingSafetyChecks: [ComputerSafetyCheck] = []) {
        let raw: [TakeoverJSONObject]
        if let list = toolInput[ComputerActionKey.actions]?.arrayValue {
            raw = list.compactMap(\.objectValue)
        } else {
            raw = [toolInput]
        }
        actions = raw.enumerated().map { index, action in
            var tagged = action
            if tagged[ComputerActionKey.claudeCallIndex] == nil {
                tagged[ComputerActionKey.claudeCallIndex] = .number(Double(index))
            }
            return tagged
        }
        self.callID = callID
        self.pendingSafetyChecks = pendingSafetyChecks
    }
}

/// Argument names of the `computer` tool.
public enum ComputerActionKey {
    public static let actions = "actions"
    public static let type = "type"
    public static let x = "x"
    public static let y = "y"
    public static let button = "button"
    public static let keys = "keys"
    public static let path = "path"
    public static let scrollY = "scroll_y"
    public static let text = "text"
    public static let seconds = "seconds"
    public static let region = "region"
    public static let claudeCallIndex = "claude_call_index"
    public static let callIndex = "call_index"
    public static let error = "error"
    public static let imageURL = "image_url"
}

/// The action vocabulary.
public enum ComputerActionKind: String, Sendable, CaseIterable {
    case click
    case doubleClick = "double_click"
    case tripleClick = "triple_click"
    case move
    case drag
    case scroll
    case type
    case keypress
    case wait
    case mouseDown = "mouse_down"
    case mouseUp = "mouse_up"
    case holdKey = "hold_key"
    case cursorPosition = "cursor_position"
    case zoom
    case screenshot

    /// `type` is matched case-insensitively. An unknown type is not an action.
    public init?(action: TakeoverJSONObject) {
        guard let raw = action[ComputerActionKey.type]?.stringValue else { return nil }
        self.init(rawValue: raw.lowercased())
    }

    public var isReadOnly: Bool {
        switch self {
        case .screenshot, .zoom, .cursorPosition: true
        default: false
        }
    }

    public var clickCount: Int? {
        switch self {
        case .click: 1
        case .doubleClick: 2
        case .tripleClick: 3
        default: nil
        }
    }
}

public enum ComputerBatch {
    /// The read-only partition test. A missing or unknown type counts as acting.
    public static func isAllReadOnly(_ actions: [TakeoverJSONObject]) -> Bool {
        actions.allSatisfy { ComputerActionKind(action: $0)?.isReadOnly == true }
    }

    /// Scroll ticks from `scroll_y`: 0 at 0, otherwise signed with magnitude `max(1, trunc(|y| / 50))`.
    public static func scrollTicks(scrollY: Double) -> Int {
        guard scrollY != 0 else { return 0 }
        let magnitude = max(1, Int(abs(scrollY) / TakeOverConstants.scrollUnitsPerTick))
        return scrollY > 0 ? magnitude : -magnitude
    }

    public static func button(named name: String?) -> SyntheticMouseButton {
        switch name {
        case "right": .right
        case "middle": .other
        default: .left
        }
    }

    /// The text of a `cursor_position` result.
    public static func cursorPositionText(imagePoint: CGPoint, isOnScreen: Bool) -> String {
        let text = "X=\(Int(imagePoint.x.rounded())), Y=\(Int(imagePoint.y.rounded()))"
        return isOnScreen ? text : text + TakeOverCopy.offThisScreenSuffix
    }
}

/// A result for one call index. Actions that succeed with nothing to say have none: their text goes to the action log
/// instead.
public struct ComputerCallResult: Sendable, Equatable {
    public var callIndex: Int
    public var text: String?
    public var imageURL: String?
    public var isError: Bool

    public init(callIndex: Int, text: String? = nil, imageURL: String? = nil, isError: Bool = false) {
        self.callIndex = callIndex
        self.text = text
        self.imageURL = imageURL
        self.isError = isError
    }

    public var json: TakeoverJSONObject {
        var object: TakeoverJSONObject = [ComputerActionKey.callIndex: .number(Double(callIndex))]
        if let text { object[ComputerActionKey.text] = .string(text) }
        if let imageURL { object[ComputerActionKey.imageURL] = .string(imageURL) }
        if isError { object[ComputerActionKey.error] = .bool(true) }
        return object
    }
}
