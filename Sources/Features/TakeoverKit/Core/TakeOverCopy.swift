import Foundation

public enum TakeOverCopy {
    public static let consentDefaultTitle = "Want me to do it?"
    public static let consentHandsOff = "Leave the mouse to me while I work. Esc stops me."
    public static let consentYes = "Go ahead"
    public static let consentNo = "Not now"
    public static let defaultGoal = "do these steps for you"

    public static let driveTitle = "HeyHelpii is driving"
    public static let gettingStarted = "Getting started"
    public static let userMovedMouse = "You moved the mouse. I'm still driving."
    public static let escKeyCap = "esc"
    public static let escToStop = "to stop"
    public static let escToTakeOver = "to take over"

    public static let offerFallback = "Want me to just do it? I'll drive, you watch."
    public static let allYours = "Okay, it's all yours."
    public static let cannotSeeScreen = "Your screen isn't visible to me at the moment."
    public static let lostConnection = "The connection dropped midway, so I stopped."
    public static let stoppedShort = "That took more steps than I had, so I stopped there. Want me to keep going?"
    public static let outOfMessages = "No agent messages left for now, so I stopped."
    public static let defaultSafetyReason = "something on screen is your call"

    public static func safetyStopLine(reason: String) -> String {
        "I stopped there: \(reason). It's yours."
    }

    public static let alreadyDriving = "You are already driving."
    public static let offerShown = "A card now asks them to say yes. Pause here and take no steps until they agree."
    public static let offerWithoutYes =
        "They haven't said yes to a take-over, so a card now asks them. Pause here and take no steps until they agree."
    public static let offerFirst = "Call offer_screen_takeover first; start driving only once they say yes."
    /// To a model that is mid-drive that reads as "ask again", which raised the consent card over a running drive.
    public static let startWhileDriving = "You are already driving. Keep going with desktop_action, and call end_screen_takeover when the work is done."
    public static let startedWithoutAsking = "Asking first is off in their settings, so you are driving now. Say nothing more in this turn."
    public static let unknownTool = "Unknown take-over tool."
    public static let defaultEndSummary = "done"

    public static let declinedMessage =
        "[App] The user turned down the take-over and will do it on their own. Keep guiding them."

    public static func driveInstruction(goal: String, jobName: String?) -> String {
        var text = "[Take-over] They agreed: you now control their screen, working toward: \(goal)."
        if let jobName {
            text +=
                " A background job, \"\(jobName)\", requested just this one step on their Mac; do that step only, then end the take-over so the job can continue. In the end_screen_takeover summary, state what you produced and where it lives (the full path of any saved file) so the job can use it."
        }
        text +=
            " Work with the desktop_action tool and speak one short sentence before each batch of actions; in the first, also ask them to keep their hands off the mouse while you work (the escape key stops you; call it \"the escape key\", never \"esc\"). Once finished, say so in one line and stop taking actions."
        return text
    }

    public static func screenStepDoneMessage(summary: String?, then: String) -> String {
        var text = "[App] The step on the screen is finished."
        if let summary, !summary.isEmpty {
            text += " What you said at the end: \"\(summary)\"."
        }
        text +=
            " Still to do from their request: \(then). Launch it right away as background work (sessions_spawn), passing along what the drive produced (the file name and its location, the names, the link), in one short line and without asking again."
        return text
    }

    public static func unknownKeyPressed(_ joined: String) -> String { "Unknown key: \(joined). Nothing was pressed." }
    public static func unknownKeyHeld(_ joined: String) -> String { "Unknown key: \(joined). Nothing was held." }
    public static let zoomNeedsRegion = "Zoom needs [x1, y1, x2, y2]."
    public static func zoomFailed(_ error: String) -> String { "Zoom failed: \(error)" }
    public static let zoomImagePrefix = "data:image/jpeg;base64,"
    public static let offThisScreenSuffix = " (off this screen)"

    public static let workMovedLog = "[take-over] work switched to a different screen"
}

extension String {
    var trimmedForTakeOver: String { trimmingCharacters(in: .whitespacesAndNewlines) }

    /// nil when empty after trimming. Every take-over tool argument passes through this.
    var nonEmptyTrimmed: String? {
        let trimmed = trimmedForTakeOver
        return trimmed.isEmpty ? nil : trimmed
    }
}
