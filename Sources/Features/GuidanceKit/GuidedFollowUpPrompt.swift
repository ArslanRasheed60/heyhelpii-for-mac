import Foundation

/// A JSON-representable value of `wirePayload`.
public enum GuidedWireValue: Sendable, Equatable {
    case int(Int)
    case bool(Bool)
    case string(String)
}

/// `GuidedFollowUpRequestContext`: wire keys plus the plain query.
public struct GuidedFollowUpContext: Sendable, Equatable {
    public var followUpRound: Int
    public var completedByHoverRest: Bool
    public var userActedWhileWaiting: Bool
    public var targetLabel: String
    public var priorInstruction: String?
    public var sessionGoal: String
    public var completedSteps: String
    /// `max(0, maximumRounds − followUpRound)`, the supplied budget.
    public var remainingTurns: Int

    public static let defaultSessionGoal = "Carry on with the guided task already on screen."
    public static let defaultCompletedSteps = "No guided steps completed yet."
    public static let historyHeading = "Steps in this walkthrough, oldest first:"

    public init(
        target: GuidedClickTarget, followUpRound: Int, maximumRounds: Int, hoverRest: Bool, userActed: Bool,
        log: GuidedWalkthroughLog
    ) {
        self.followUpRound = followUpRound
        completedByHoverRest = hoverRest
        userActedWhileWaiting = userActed
        targetLabel = target.promptLabel
        priorInstruction = target.spokenInstruction
        sessionGoal = log.latestTask ?? Self.defaultSessionGoal
        completedSteps = log.entries.isEmpty
            ? Self.defaultCompletedSteps : log.entries.map(\.line).joined(separator: "\n")
        remainingTurns = max(0, maximumRounds - followUpRound)
    }

    public var wirePayload: [String: GuidedWireValue] {
        var payload: [String: GuidedWireValue] = [
            "follow_up_round": .int(followUpRound),
            "completed_by_hover_rest": .bool(completedByHoverRest),
            "user_acted_while_waiting": .bool(userActedWhileWaiting),
            "target_label": .string(targetLabel),
            "session_goal": .string(sessionGoal),
            "completed_steps": .string(completedSteps),
        ]
        if let priorInstruction { payload["prior_instruction"] = .string(priorInstruction) }
        return payload
    }

    public var fallbackQuery: String {
        let action = completedByHoverRest
            ? "rested the cursor on the current hover target" : "clicked within the current target"
        let kind = completedByHoverRest ? "hover/rest" : "click"
        var parts = [
            "Keep going with this guided walkthrough. The user \(action) labelled \"\(targetLabel)\". "
                + "This is guided step \(followUpRound)."
        ]
        if completedSteps != Self.defaultCompletedSteps {
            parts.append(
                "\(Self.historyHeading)\n\(completedSteps)\nUse what the earlier steps found, and send the user back to "
                    + "a point in this history only when the new screenshot shows it is necessary.")
        }
        if userActedWhileWaiting {
            parts.append(
                "While you were thinking, the user acted again after completing \"\(targetLabel)\". Trust only the new "
                    + "screenshot. They may already be further along, so never have them redo something that looks done.")
        }
        parts.append(
            "Count the \(kind) as done unless the screenshot plainly shows otherwise. Carry on with the current task; "
                + "do not start over in a generic way. Do not point at \"\(targetLabel)\" again, nor at the same control "
                + "under a vaguer label. Answer with one new next target, one plain nudge without a target, or a finish. "
                + "If nothing seems to have changed or a menu just opened, that click only revealed or toggled something: "
                + "go to the nested item that commits, and never point at an opener again.")
        parts.append(
            "After this response you have \(remainingTurns) click-to-advance turns left. At 0, send no [TARGET], "
                + "only one short sentence that wraps up or hands off.")
        parts.append(
            "If you were asked to stay hands-off, send one warm sentence without a tag. Put a single leading "
                + "[TARGET:x,y,r:label] or [HOVER:x,y,r:label] only on one immediate action whose completion the app "
                + "can see. For manual work it cannot detect, like typing, dragging or picking by taste, use "
                + "[HIGHLIGHT], [POINT] and [SHAPE] and tell them how to resume, e.g. \"When it looks right, say "
                + "continue.\" Once the task is done, send one short sentence without a tag. Never emit [POINT:none].")
        parts.append("Current task: \(sessionGoal)")
        parts.append("Previous instruction: \(priorInstruction ?? "none")")
        return parts.joined(separator: "\n\n")
    }

    /// `[App]` line of the realtime next step. Wire type `clicked_target`.
    public static let realtimeMessageType = "clicked_target"

    public static func realtimeMessage(label: String, hoverRest: Bool) -> String {
        let verb = hoverRest ? "rested the cursor on" : "clicked"
        return "[App] The user \(verb) \"\(label)\" as your drawing asked, and the screen changed."
    }
}
