import Combine
import Foundation

/// A tap on the note, on its way back to the agent.
public struct InkNoteAction: Sendable, Equatable {
    public enum Kind: String, Sendable, Equatable, Codable, CaseIterable {
        case ask, answer, send, review
    }

    public var kind: Kind
    public var objectKey: String
    public var message: String
    public var launchContext: String?
    public var marginWords: String
    public var helpiiLine: String
    public var reviewedItems: [String]?
    public var analyticsAction: String
    public var analyticsMethod: String?
    public var analyticsCounts: [String: Int]

    public init(kind: Kind, objectKey: String, message: String, launchContext: String? = nil, marginWords: String, helpiiLine: String, reviewedItems: [String]? = nil, analyticsAction: String, analyticsMethod: String? = nil, analyticsCounts: [String: Int] = [:]) {
        self.kind = kind
        self.objectKey = objectKey
        self.message = message
        self.launchContext = launchContext
        self.marginWords = marginWords
        self.helpiiLine = helpiiLine
        self.reviewedItems = reviewedItems
        self.analyticsAction = analyticsAction
        self.analyticsMethod = analyticsMethod
        self.analyticsCounts = analyticsCounts
    }
}

public enum InkObjectKey {
    public static func key(for block: InkDocument.Block) -> String {
        switch block.kind {
        case .letter:
            return "letter|\(block.attributes["to"] ?? "")|\(block.attributes["subject"] ?? "")"
        case .question:
            return "question|\(InkInlineMarker.strip(block.text))"
        case .review:
            return "review|\(InkInlineMarker.strip(block.text))|\(block.items.map { InkInlineMarker.strip($0.text) }.joined(separator: "|"))"
        case .ask:
            return "ask"
        default:
            return "\(block.kind.rawValue)|\(InkInlineMarker.strip(block.text))"
        }
    }
}

/// The message builders.
public enum InkNoteActions {
    public static let duplicateWindow = 3.0
    public static let pendingLifetime = 900.0
    public static let answeredWindow = 5.0

    private static func plain(_ text: String) -> String { InkInlineMarker.strip(text) }

    public static func ask(block: InkDocument.Block) -> InkNoteAction {
        let label = plain(block.text)
        let say = block.attributes["say"] ?? label
        return InkNoteAction(
            kind: .ask, objectKey: InkObjectKey.key(for: block),
            message: "I tapped \"\(label)\" on the note. Do what it asks: \(say). Put a ::note beside what you change.",
            marginWords: "you asked: \(label)", helpiiLine: "On it.", analyticsAction: "ask_tapped")
    }

    public static func question(block: InkDocument.Block, label: String, value: String) -> InkNoteAction {
        let asked = plain(block.text)
        return InkNoteAction(
            kind: .answer, objectKey: InkObjectKey.key(for: block),
            message: "I answered \"\(asked)\": I tapped \"\(label)\", which means: \(value). Act on that, take the question off the note, and put a ::note beside the change.",
            marginWords: "you said: \(label)", helpiiLine: "Got it.", analyticsAction: "question_answered")
    }

    /// An option picked or an answer typed.
    public static func option(block: InkDocument.Block, chosen: String, wasTyped: Bool) -> InkNoteAction {
        let asked = plain(block.text)
        let how = wasTyped ? "typed" : "chose"
        return InkNoteAction(
            kind: .answer, objectKey: InkObjectKey.key(for: block),
            message: "I answered \"\(asked)\": I \(how) \"\(chosen)\". Act on that, take the question off the note, and put a ::note beside the change.",
            marginWords: "you said: \(chosen)", helpiiLine: "Got it.", analyticsAction: "question_answered",
            analyticsMethod: wasTyped ? "typed" : "option")
    }

    public static func letterSend(block: InkDocument.Block) -> InkNoteAction {
        let send = block.attributes["send"] ?? "Send this message"
        return InkNoteAction(
            kind: .send, objectKey: InkObjectKey.key(for: block),
            message: "I tapped Send: that is the go-ahead for this one message only. \(send). Send it exactly as note.md has it, then rewrite the letter on the note as one line saying it was sent, or why it failed. Keep every other line.",
            marginWords: "you said: send it", helpiiLine: "Okay, I'll send it.", analyticsAction: "letter_send")
    }

    public static func letterRetone(block: InkDocument.Block, tone: String) -> InkNoteAction {
        InkNoteAction(
            kind: .ask, objectKey: InkObjectKey.key(for: block),
            message: "Make this draft \(tone.lowercased()). Rewrite only the letter's text on the note. Do not send it.",
            marginWords: "you asked: \(tone.lowercased())", helpiiLine: "Rewriting it.", analyticsAction: "letter_retone")
    }

    public static func review(block: InkDocument.Block, ticked: [String], total: Int) -> InkNoteAction {
        let go = block.attributes["go"] ?? "Go ahead with these"
        let list = ticked.map { "- \($0)" }.joined(separator: "\n")
        return InkNoteAction(
            kind: .review, objectKey: InkObjectKey.key(for: block),
            message: "I reviewed the list and ticked \(ticked.count) of \(total). \(go):\n\(list)\nDo exactly those. Mark each {done} or {out} with why, keep the unticked lines as they are, and put a ::note beside the change.",
            marginWords: "you said: go ahead with \(ticked.count)",
            helpiiLine: ticked.count == 1 ? "Okay, that one." : "Okay, those \(ticked.count).",
            reviewedItems: ticked, analyticsAction: "review_go_ahead", analyticsCounts: ["ticked": ticked.count, "total": total])
    }

    public static func reviewSkipped(block: InkDocument.Block) -> InkNoteAction {
        InkNoteAction(
            kind: .review, objectKey: InkObjectKey.key(for: block),
            message: "I reviewed the list and said not now. Do none of them, and turn the list into one line on the note.",
            marginWords: "you said: not now", helpiiLine: "Okay, none of them.", reviewedItems: [], analyticsAction: "review_skipped")
    }

    public static func form(block: InkDocument.Block, answers: [(field: String, value: String)], usedBestGuess: Bool) -> InkNoteAction {
        let filled = answers.filter { !$0.value.inkTrimmedWhitespace.isEmpty }
        let list = filled.map { "\($0.field): \($0.value)" }.joined(separator: "\n")
        var message = "I filled the form \"\(plain(block.text))\":\n\(list)\nUse these answers and take the form off the note."
        if usedBestGuess { message += " Use your best guess for anything I left out." }
        let words = usedBestGuess && filled.isEmpty
            ? "you said: use your best guess"
            : "you sent \(filled.count) answer\(filled.count == 1 ? "" : "s")"
        return InkNoteAction(
            kind: .answer, objectKey: InkObjectKey.key(for: block), message: message,
            marginWords: words, helpiiLine: "Thanks, carrying on.", analyticsAction: "form_sent",
            analyticsMethod: usedBestGuess ? "best_guess" : nil,
            analyticsCounts: ["fields_filled": filled.count, "fields_total": answers.count])
    }

    public static func connect(block: InkDocument.Block, app: String) -> InkNoteAction {
        InkNoteAction(
            kind: .answer, objectKey: InkObjectKey.key(for: block),
            message: "I connected \(app). Try again, and take the ::connect off the note. If it still fails, say so plainly on the note.",
            marginWords: "you said: \(app) is connected", helpiiLine: "Trying again.", analyticsAction: "connect_confirmed")
    }

    public static func item(block: InkDocument.Block, action: String, row: String) -> InkNoteAction {
        InkNoteAction(
            kind: .ask, objectKey: InkObjectKey.key(for: block),
            message: "I tapped \"\(action)\" on this row of \"\(plain(block.text))\": \(plain(row)). Do it for that row only, then mark it {done} or {out} with why. A draft goes on the note as a :::letter.",
            marginWords: "you said: \(action)", helpiiLine: "On it.", analyticsAction: "item_action")
    }

    public static func quizScore(block: InkDocument.Block, right: Int, total: Int, misses: [String]) -> InkNoteAction {
        let list = misses.map { "- \($0)" }.joined(separator: "\n")
        return InkNoteAction(
            kind: .ask, objectKey: InkObjectKey.key(for: block),
            message: "My score on \"\(plain(block.text))\": \(right) of \(total). Explain the ones I missed and make a new :::quiz on them.\n\(list)",
            marginWords: "you sent your score: \(right)/\(total)", helpiiLine: "Nice work.", analyticsAction: "quiz_score_sent",
            analyticsCounts: ["right": right, "total": total, "cards": total])
    }

    public static func galleryPick(block: InkDocument.Block, pick: String) -> InkNoteAction {
        let instruction = block.attributes["pick"] ?? "Go with this one"
        return InkNoteAction(
            kind: .ask, objectKey: InkObjectKey.key(for: block),
            message: "I picked \"\(pick)\". \(instruction). Mark it {pick} on the note and the rest {out}.",
            marginWords: "you picked: \(pick)", helpiiLine: "Good pick.", analyticsAction: "gallery_pick")
    }

    public static func criteria(block: InkDocument.Block, changed: [(key: String, value: String)]) -> InkNoteAction {
        let list = changed.map { "\($0.key): \($0.value)" }.joined(separator: "\n")
        return InkNoteAction(
            kind: .ask, objectKey: InkObjectKey.key(for: block),
            message: "I edited what you look for:\n\(list)\nUpdate the routine with a <ROUTINE> update block and change the :::criteria on the note.",
            marginWords: "you changed \(changed.count) criteria", helpiiLine: "Updated.", analyticsAction: "criteria_saved",
            analyticsCounts: ["changed": changed.count])
    }

    /// `/` and `~` paths expand, `://` stays, anything else resolves against the note's folder.
    public static func resolvePath(_ path: String, notePath: String) -> String {
        if path.contains("://") { return path }
        if path.hasPrefix("/") || path.hasPrefix("~") { return (path as NSString).expandingTildeInPath }
        let folder = (notePath as NSString).deletingLastPathComponent
        return ((folder as NSString).appendingPathComponent(path) as NSString).expandingTildeInPath
    }

    /// `link_opened` for web addresses, otherwise `file_opened`.
    public static func openEventName(for target: String) -> String {
        target.hasPrefix("http://") || target.hasPrefix("https://") ? "link_opened" : "file_opened"
    }
}

public struct InkSentAction: Sendable, Equatable, Codable {
    public var kind: InkNoteAction.Kind
    public var objectKey: String
    public var marginWords: String
    public var sentAt: Date
    public var wasSentWhileRunning: Bool
    public var reviewedItems: [String]?

    public init(kind: InkNoteAction.Kind, objectKey: String, marginWords: String, sentAt: Date, wasSentWhileRunning: Bool, reviewedItems: [String]? = nil) {
        self.kind = kind
        self.objectKey = objectKey
        self.marginWords = marginWords
        self.sentAt = sentAt
        self.wasSentWhileRunning = wasSentWhileRunning
        self.reviewedItems = reviewedItems
    }
}

/// What drives the slips.
public struct InkActionFeedback: Sendable, Equatable {
    public var pending: InkSentAction?
    public var answered: [String: InkSentAction]

    public init(pending: InkSentAction? = nil, answered: [String: InkSentAction] = [:]) {
        self.pending = pending
        self.answered = answered
    }

    /// Sent actions newest last, against when the note last changed. Actions sent before the last
    /// change are answered; the newest one sent after it is pending until the note changes or 900 s pass.
    public static func from(sent: [InkSentAction], noteChangedAt: Date?, now: Date) -> InkActionFeedback {
        let ordered = sent.sorted { $0.sentAt < $1.sentAt }
        var feedback = InkActionFeedback()
        for action in ordered {
            if let noteChangedAt, action.sentAt <= noteChangedAt {
                feedback.answered[action.objectKey] = action
            }
        }
        if let last = ordered.last, (noteChangedAt.map { last.sentAt > $0 } ?? true),
           now.timeIntervalSince(last.sentAt) < InkNoteActions.pendingLifetime {
            feedback.pending = last
        }
        return feedback
    }
}

@MainActor
public final class InkActionsStore: ObservableObject {
    private struct File: Codable {
        var version: Int
        var actionsByThingID: [String: [InkSentAction]]
    }

    @Published public private(set) var actionsByThingID: [String: [InkSentAction]] = [:]
    private var loadedScopeKey: String?
    private let baseDirectory: URL
    private let writeQueue = DispatchQueue(label: "heyhelpii.ink.actions.write", qos: .utility)
    public var log: @Sendable (String) -> Void = { _ in }

    public init(baseDirectory: URL? = nil) {
        self.baseDirectory = baseDirectory ?? InkNotePaths.defaultBaseDirectory()
    }

    /// Reloads when the scope changes.
    public func load(scopeKey: String = "local") {
        guard loadedScopeKey != scopeKey else { return }
        loadedScopeKey = scopeKey
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        if let data = try? Data(contentsOf: fileURL(scopeKey)),
           let file = try? decoder.decode(File.self, from: data) {
            actionsByThingID = file.actionsByThingID
        } else {
            actionsByThingID = [:]
        }
    }

    public func actions(for thingID: String) -> [InkSentAction] { actionsByThingID[thingID] ?? [] }

    public func record(_ action: InkSentAction, thingID: String) {
        load(scopeKey: loadedScopeKey ?? "local")
        actionsByThingID[thingID, default: []].append(action)
        persist()
    }

    public func clear(thingID: String) {
        actionsByThingID[thingID] = nil
        persist()
    }

    private func fileURL(_ scopeKey: String) -> URL {
        baseDirectory.appendingPathComponent(scopeKey, isDirectory: true).appendingPathComponent("note-actions.json")
    }

    private func persist() {
        let url = fileURL(loadedScopeKey ?? "local")
        let file = File(version: 1, actionsByThingID: actionsByThingID)
        let log = self.log
        writeQueue.async {
            do {
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                let encoder = JSONEncoder()
                encoder.dateEncodingStrategy = .secondsSince1970
                try encoder.encode(file).write(to: url, options: .atomic)
            } catch {
                log("[ink] failed to write note actions: \(error)")
            }
        }
    }

    public func flushDiskWork() { writeQueue.sync {} }
}

/// What sending an action does, minus the host's sound and thread.
@MainActor
public final class InkActionSender {
    private var lastSent: [String: (key: String, at: Double)] = [:]
    private let clock: any InkClock
    private let pages: InkNotePages?
    private let actions: InkActionsStore?

    /// The app's agent thread.
    public var sendToAgent: (_ thingID: String, _ message: String) -> Void = { _, _ in }
    /// The app's analytics. Called with `note_<action>`, `action`, `method`, `was_running`. The app may drop it.
    public var track: (_ event: String, _ properties: [String: String]) -> Void = { _, _ in }
    /// Supplied by the app.
    public var playSound: (_ volume: Float) -> Void = { _ in }

    public init(clock: any InkClock = InkSystemClock(), pages: InkNotePages? = nil, actions: InkActionsStore? = nil) {
        self.clock = clock
        self.pages = pages
        self.actions = actions
    }

    /// Ignores a duplicate under 3 s, stamps the page, records the action, plays the sound, sends the message.
    @discardableResult
    public func perform(_ action: InkNoteAction, noteID: String, thingID: String, isRunning: Bool) -> Bool {
        let now = clock.now()
        if let last = lastSent[thingID], last.key == action.objectKey + action.message, now - last.at < InkNoteActions.duplicateWindow {
            return false
        }
        lastSent[thingID] = (action.objectKey + action.message, now)
        pages?.stampAction(noteID: noteID)
        actions?.record(InkSentAction(
            kind: action.kind, objectKey: action.objectKey, marginWords: action.marginWords,
            sentAt: Date(timeIntervalSince1970: now), wasSentWhileRunning: isRunning, reviewedItems: action.reviewedItems),
            thingID: thingID)
        playSound(0.2)
        sendToAgent(thingID, action.message)
        var properties = ["action": action.analyticsAction, "was_running": String(isRunning)]
        if let method = action.analyticsMethod { properties["method"] = method }
        for (key, value) in action.analyticsCounts { properties[key] = String(value) }
        track("note_\(action.analyticsAction)", properties)
        return true
    }
}
