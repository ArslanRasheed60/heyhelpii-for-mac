import Foundation

public enum DrawingStopReason: String, Sendable, Equatable, CaseIterable {
    case clicked = "the user clicked"
    case scrolled = "the user scrolled"
    case switchedApps = "the user switched apps"
    case switchedSpaces = "the user switched Spaces"
    case windowMoved = "the window under it moved"
    case windowClosed = "the window under it closed"
    case windowCovered = "another window covered it"
    case screenChanged = "the screen changed"
}

public enum NarrationOutcome: Sendable, Equatable {
    case droppedBeforeFirstLine(DrawingStopReason)
    case stoppedMidway(DrawingStopReason, heard: [String], unheard: [String])
    case completed
    case targetArmed(label: String?)
    case failed
    case superseded
}

/// What the person did after a step.
public enum UserAction: Sendable, Equatable {
    case clicked(onTarget: Bool, label: String?)
    case dragged
    case scrolled
    case saidContinue
}

/// Notes that tell the model what happened after a turn, so the next answer knows.
public enum TurnFeedback {
    /// The person cut in. Keeps what was heard and names what was still to come, so going on can continue from what is
    /// on screen.
    public static func cutOff(heard: [String], unheard: [String]) -> ContextNote {
        var parts = ["They cut this answer off here."]
        if !heard.isEmpty { parts.append("They heard: " + quoted(heard)) }
        if !unheard.isEmpty { parts.append("Still to come when they cut in: " + quoted(unheard)) }
        parts.append("If they ask you to go on, continue from what is on the screen and do not repeat what they heard.")
        return ContextNote(prefix: "[App]", body: parts.joined(separator: " "))
    }

    public static func screenChangedBeforeShowing() -> ContextNote {
        ContextNote(prefix: "[App]", body: "The screen moved before that answer showed, so none of it was drawn or said. They are probably ahead of it.")
    }

    public static func userActed(_ action: UserAction) -> ContextNote {
        switch action {
        case .clicked(let onTarget, let label):
            if onTarget {
                let what = label.map { "\"\($0)\"" } ?? "the thing you pointed at"
                return ContextNote(prefix: "[App]", body: "They clicked \(what). Say so briefly and give the next step, or finish.")
            }
            return ContextNote(prefix: "[App]", body: "They clicked somewhere else after your step. If that did the step, say so briefly and give the next one; otherwise help.")
        case .dragged:
            return ContextNote(prefix: "[App]", body: "They dragged something after your step. If that did the step, say so briefly and give the next one; otherwise help.")
        case .scrolled:
            return ContextNote(prefix: "[App]", body: "They scrolled after your step. If that did the step, say so briefly and give the next one; otherwise help.")
        case .saidContinue:
            return ContextNote(prefix: "[App]", body: "They said to continue after the manual step. Check the fresh screen and give the next step.")
        }
    }

    public static func actedOnScreen(scrolled: Bool) -> ContextNote {
        ContextNote(
            prefix: "[App]",
            body: "The user did something on their screen after your last step (\(scrolled ? "they scrolled" : "they clicked or dragged")). If they completed the step, say so briefly and give the next one; if they didn't, help them with it.")
    }

    public static func actionFailed(_ action: String, reason: String) -> ContextNote {
        ContextNote(prefix: "[App]", body: "After that answer, \(action) failed: \(reason). Tell them in a few words.")
    }

    public static func narration(_ outcome: NarrationOutcome) -> ContextNote? {
        switch outcome {
        case .droppedBeforeFirstLine(let reason):
            return ContextNote(prefix: "[helpii drawing]", body: "Nothing was drawn or said, because \(reason.rawValue).")
        case .stoppedMidway(let reason, let heard, let unheard):
            var body = "The drawing stopped partway, because \(reason.rawValue)."
            if !heard.isEmpty { body += " They heard: " + quoted(heard) }
            if !unheard.isEmpty { body += " Not reached: " + quoted(unheard) }
            return ContextNote(prefix: "[helpii drawing]", body: body)
        case .completed:
            return nil
        case .targetArmed(let label):
            let what = label.map { " on \"\($0)\"" } ?? ""
            return ContextNote(prefix: "[helpii drawing]", body: "The last step is waiting for their click\(what).")
        case .failed:
            return ContextNote(prefix: "[helpii drawing]", body: "The drawing failed and nothing showed up. Say sorry in one short line and suggest giving it another try.")
        case .superseded:
            return nil
        }
    }

    public static func drawingCanBeSaved(id: String) -> ContextNote {
        ContextNote(prefix: "[helpii drawing]", body: "This drawing can go in their Drawings if they ask, with save_drawing and id \(id).")
    }

    /// The tool result a drawing lane gives a voice model: the app speaks it, so add nothing.
    public static let drawingIsBeingSpoken = "HeyHelpii is already drawing this on screen and narrating each line aloud. Add nothing further about it."

    public static let drawingHandled = ToolResults.status(
        "ok",
        message: drawingIsBeingSpoken,
        extra: ["answer": "", "app_spoken_guidance": true, "visual_guidance_shown": true]
    )

    private static func quoted(_ lines: [String]) -> String {
        lines.map { "\"\($0)\"" }.joined(separator: " ")
    }
}

/// Notes for the moments the app knows about.
public enum AppMomentNotes {
    public static let conversationOnly = ContextNote(prefix: "[App]", body: "They are inside the app, with nothing to point at. Use say lines only, one sentence each, and draw nothing.")
    public static let goodMorning = ContextNote(prefix: "[App]", body: "It is the first moment of their day. Draw the good morning the flow note describes.")
    public static let tourFinale = ContextNote(prefix: "[App]", body: "The tour is over. Draw the welcome the flow note describes.")
    public static let windowMessage = ContextNote(prefix: "[App]", body: "They sent that directly to an agent. It is that agent's to handle, and you did not answer it.")
    public static let jobRunning = ContextNote(prefix: "[App]", body: "That job is running now. Never start it again.")
    public static let newHelpiiInterviewEnded = ContextNote(prefix: "[New Helpii interview]", body: "They left. Drop it and do not found a Helpii.")

    public static func attachedFiles(names: [String], hasMessage: Bool) -> ContextNote {
        let list = names.joined(separator: ", ")
        if hasMessage {
            return ContextNote(
                prefix: "[The user attached files]",
                body: "\(list). The files and their words are the subject; the screen is secondary. Two small images can get a quick visual answer. Anything else needs a background job."
            )
        }
        return ContextNote(
            prefix: "[No message came with these files]",
            body: "\(list). Work out what they likely want from the files themselves. Two small images can get a quick visual answer. Anything else needs a background job."
        )
    }

    public static func openDocument(name: String, fullTextCaptured: Bool) -> ContextNote {
        ContextNote(
            prefix: "[open document]",
            body: fullTextCaptured
                ? "The user has the file \"\(name)\" open. HeyHelpii captured this document's full text, given below; the screenshot only shows the currently visible part. For any question about its content, including parts scrolled out of view, answer from the full text."
                : "\(name) is in front. Only what shows on the screen is available."
        )
    }

    public static func activeDocument(kind: String, reference: String, text: String?, truncated: Bool, pageCount: Int?, accessDenied: Bool) -> ContextNote {
        var object: [String: Any] = ["kind": kind, "reference": reference]
        if let text, !text.isEmpty {
            object["text"] = text
            object["truncated"] = truncated
        }
        if let pageCount { object["page_count"] = pageCount }
        if accessDenied { object["access_denied"] = true }
        let data = (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])) ?? Data()
        return ContextNote(prefix: "[active_document]", body: String(decoding: data, as: UTF8.self))
    }

    /// A next-question pill with a plan. Its plan comes from `nextQuestions`, which is never shown.
    public static func pill(_ label: String, plan: String) -> ContextNote {
        ContextNote(prefix: "[Pill]", body: "They tapped your pill \"\(label)\". When you wrote it, you planned to answer it this way: \(plan) Do that, unless the screen or what they said since points somewhere better.")
    }

    /// A walkthrough follow-up. The app supplies the budget; at zero the model finishes in one sentence.
    public static func walkthroughStep(remaining: Int) -> ContextNote {
        remaining > 0
            ? ContextNote(prefix: "[App]", body: "This is a walkthrough follow-up with a fresh screenshot. \(remaining) click-to-advance turn\(remaining == 1 ? "" : "s") left.")
            : ContextNote(prefix: "[App]", body: "This is a walkthrough follow-up with a fresh screenshot and no click-to-advance turns left. Use no target. Finish in one sentence.")
    }

    // MARK: Screen take-over.

    public static func takeoverYes(goal: String, jobName: String? = nil) -> ContextNote {
        var body = "They agreed. You're now in control of their screen, working toward: \(goal)."
        if let jobName {
            body += " This is one step for \(jobName): do only this step, and put what you made with its full path in end_screen_takeover's summary."
        }
        body += " Use desktop_action, with one short spoken sentence before each group of actions. The first one also asks them to leave the mouse alone and mentions that they can stop you with the escape key (say \"the escape key\", never \"esc\"). Once it's finished, say so in one line and stop taking actions."
        return ContextNote(prefix: "[Take-over]", body: body)
    }

    public static let takeoverDeclined = ContextNote(prefix: "[Take-over]", body: "They said no. Keep guiding them instead.")

    public static func takeoverFinished(summary: String, then: String?) -> ContextNote {
        var body = "The screen step is done: \(summary)."
        if then != nil { body += " The rest goes to background work now, without asking again." }
        return ContextNote(prefix: "[App]", body: body)
    }

    // MARK: Jobs coming back.

    public static func jobReady(title: String, jobID: String, report: String) -> ContextNote {
        ContextNote(
            prefix: "[Job ready]",
            body:
                "\"\(title)\" job_id \(jobID) came back. Show its card with show_result, then say one or two short lines. Use only these facts.\n<report>\n\(report)\n</report>"
        )
    }

    public static func jobResult(asked: String, answer: String?, reply: String?, made: [String]) -> ContextNote {
        var lines = ["Asked: \(asked)"]
        if let answer { lines.append("Its answer in one line: \(answer)") }
        if let reply { lines.append("Its reply: \(reply)") }
        if !made.isEmpty { lines.append("Files it made (open one with open_artifact if they ask): \(made.joined(separator: ", "))") }
        lines.append(
            "They asked to see this. Lead with the answer. Scale the drawing to the content: one card for one figure or choice, rows or a small chart for comparing or planning, a timeline for dates. Add no facts beyond these. Keep it to a few beats, and close by asking what to do with it."
        )
        return ContextNote(prefix: "[Job result]", body: lines.joined(separator: "\n"))
    }
}
