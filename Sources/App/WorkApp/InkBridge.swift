import HelpiiModel
import Foundation
import InkNotesKit
import InkNotesUI
import JobsKit
import AppCore
import SwiftUI

/// A job's or Helpii's note: pages per message, live files, steps, the note tools, and the paper's actions.
@MainActor
public final class InkBridge {
    public let store: InkNoteStore
    public let files: InkLiveNoteFiles
    public let pages: InkNotePages
    public let steps: InkLiveSteps
    public let connections: InkConnections
    public let sentActions: InkActionsStore
    public let sender: InkActionSender

    let root: URL
    private var clock: () -> Double
    private var guidePath: String?
    private var notePaths: [String: String] = [:]
    /// Whether each note was empty when its turn began.
    private var firstRuns: [String: Bool] = [:]

    /// `InkActions` targets, closed over by the composition.
    var sendToThing: (_ noteID: String, _ message: String) -> Void = { _, _ in }
    var openFile: (String) -> Void = { _ in }
    var isRunning: (String) -> Bool = { _ in false }
    var routineControls: () -> [InkRoutineControl] = { [] }
    var setRoutinePaused: (String, Bool) -> Void = { _, _ in }
    var setRoutineInterval: (String, Int) -> Void = { _, _ in }
    var runRoutineNow: (String) -> Void = { _ in }

    public init(root: URL, scheduler: any InkTimerScheduling, clock: @escaping () -> Double = { InkBridge.noteClock(Date()) }) {
        self.root = root
        self.clock = clock
        store = InkNoteStore(baseDirectory: root, scheduler: scheduler)
        files = InkLiveNoteFiles(scheduler: scheduler)
        pages = InkNotePages()
        steps = InkLiveSteps()
        connections = InkConnections()
        sentActions = InkActionsStore(baseDirectory: root)
        sender = InkActionSender(pages: pages, actions: sentActions)
        sentActions.load()
        files.onSaved = { [weak self] noteID, path, text in _ = self?.store.ingest(noteID: noteID, path: path, text: text) }
        files.onStreamed = { [weak self] noteID, path, text in _ = self?.store.ingest(noteID: noteID, path: path, text: text, isPartial: true) }
        sender.sendToAgent = { [weak self] thing, message in self?.sendToThing(thing, message) }
    }

    /// Opens the fresh page and composes the brief (`InkBrief.compose`). The note writer is the note tools, since file
    /// tools stay confined.
    public func beginTurn(target: InkNoteTarget, folder: String, ask: String, isRoutineRun: Bool, writer: InkBrief.NoteWriter = .noteTools) -> String {
        let noteID = target.noteID
        let path = InkNotePaths.notePath(inFolder: folder)
        notePaths[noteID] = path
        if case .job = target { _ = InkNotePages.setAsidePreviousNote(notePath: path, jobFolder: folder) }
        let page = isRoutineRun
            ? pages.beginRoutineRun(noteID: noteID, notePath: path, store: store, files: files)
            : pages.beginMessage(noteID: noteID, notePath: path, message: ask, store: store, files: files)
        files.watch(noteID: noteID, path: path)
        if guidePath == nil { guidePath = (try? InkBrief.writeGuide(toDirectory: root))?.path }
        let current = try? String(contentsOfFile: path, encoding: .utf8)
        // A turn that starts on an empty note is its first run.
        firstRuns[noteID] = (current ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return InkBrief.compose(.init(target: target, notePath: path, writer: writer, freshPage: page, currentNoteText: current, guidePath: guidePath))
    }

    /// The one time base of a note: what `InkLiveNote` is timed in, so what a host must draw it at.
    public nonisolated static func noteClock(_ date: Date) -> Double { date.timeIntervalSince1970 }

    /// The guide `InkBrief` points at. A job may read it.
    public var guideFile: URL { root.appendingPathComponent("note-guide.md") }

    public func handle(_ event: JobTurnEvent, target: InkNoteTarget, threadKey: String) {
        let now = clock()
        switch event {
        case .commentary(let line):
            if let step = InkStepMapper.step(commentary: line, at: now) { steps.record(step, threadID: threadKey) }
        case .tool(let name, let argument):
            steps.record(InkStepMapper.step(tool: name, argument: argument, at: now), threadID: threadKey)
        case .plan(let plan):
            steps.setPlan(plan.map(\.text), statuses: plan.map(\.status.rawValue), threadID: threadKey)
        case .noteStreamed(let tool, let arguments):
            streamed(tool: tool, arguments: arguments, target: target)
        case .programBatch(let batch):
            steps.recordBatch(kind: Self.kind(of: batch), text: batch.text, icons: Self.icons(of: batch), batchID: batch.id, threadID: threadKey)
        case .thinking, .textDelta, .searchResults, .launchStage, .fileDiffs:
            break
        }
    }

    /// The step kind of a batch line: pages when it reads one, else the web.
    nonisolated static func kind(of batch: HelpiiProgramBatch) -> InkWorkStep.Kind {
        batch.sites.isEmpty ? .search : .read
    }

    /// Site favicons, each once, in the batch's order.
    nonisolated static func icons(of batch: HelpiiProgramBatch) -> [InkLiveLine.Icon] {
        var icons: [InkLiveLine.Icon] = []
        for site in batch.sites {
            let icon = InkLiveLine.Icon.site(host: site.host)
            if !icons.contains(icon) { icons.append(icon) }
        }
        return icons
    }

    /// Finish: the plan comes off the note, the store records the finish, steps clear.
    public func endTurn(target: InkNoteTarget, threadKey: String) {
        let noteID = target.noteID
        files.poll()
        if let path = notePaths[noteID], let text = try? String(contentsOfFile: path, encoding: .utf8) {
            let trimmed = InkPlanOff.removingPlan(from: text)
            if trimmed != text {
                try? trimmed.write(toFile: path, atomically: true, encoding: .utf8)
                _ = store.save(noteID: noteID, path: path, text: trimmed, isEdit: true)
            }
        }
        store.recordFinish(noteID)
        files.unwatch(noteID: noteID)
        steps.clear(threadID: threadKey)
    }

    /// Streamed input is applied to the last saved text and only then becomes a partial version:
    /// only `note`, `note_add` (once `after` is there) and `note_replace` (once `find` is there) preview; the
    /// unfinished last line of `md` is left out and an open fence or `:::` block is closed (`ok`); an edit that fails
    /// shows nothing.
    private func streamed(tool: String, arguments: String, target: InkNoteTarget) {
        let needs = ["note": [String](), "note_add": ["after"], "note_replace": ["find"]]
        guard let needed = needs[tool], let path = notePaths[target.noteID] else { return }
        var input = PartialToolJSON.strings(arguments)
        guard needed.allSatisfy({ input[$0] != nil }), let md = input["md"] else { return }
        let shown = tool == "note" ? md : NoteEditor.previewText(md)
        guard !shown.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        input["md"] = shown
        let current = (try? String(contentsOfFile: path, encoding: .utf8)) ?? ""
        guard let text = try? InkNoteTools.apply(tool: tool, arguments: input, to: current) else { return }
        files.streamed(noteID: target.noteID, text: NoteEditor.scrubbed(text))
    }

    /// `note` refuses to replace a page written earlier in a turn that began on an empty note (`isFirstRun`).
    public func applyTool(_ tool: String, arguments: [String: String], target: InkNoteTarget, folder: String) throws -> String {
        let path = InkNotePaths.notePath(inFolder: folder)
        let current = try? String(contentsOfFile: path, encoding: .utf8)
        let firstRun = firstRuns[target.noteID] ?? true
        let (saved, result) = NoteEditor.apply(tool: tool, arguments: arguments, note: current ?? "", isFirstRun: firstRun)
        guard let next = saved else { return result }
        files.publishStreamed()  // A preview still waiting on its debounce must not land after this save.
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        try next.write(toFile: path, atomically: true, encoding: .utf8)
        _ = store.save(noteID: target.noteID, path: path, text: next, isEdit: current != nil)
        let problemsPath = InkNotePaths.problemsPath(forNote: path)
        if let contents = InkLint.fileContents(for: InkParser.parse(next, isPartial: false)) {
            try? contents.write(toFile: problemsPath, atomically: true, encoding: .utf8)
        } else {
            try? FileManager.default.removeItem(atPath: problemsPath)
        }
        return result
    }

    /// Whether a routine repeats a job, and if so whether it is paused; nil when none does.
    public var routinePausedForJob: (String) -> Bool? = { _ in nil }
    /// The routine's schedule in words.
    public var routineLabelForJob: (String) -> String? = { _ in nil }

    /// Where the paper's photos and thumbnails come from; the shell sets it to the companion's
    /// photo search and local files.
    public var images: (any InkImageLoading)?

    /// The closures of the paper.
    public func actions(noteID: String, notePath: String?) -> InkActions {
        InkActions(
            send: { [weak self] in self?.sendToThing(noteID, $0) },
            open: { [weak self] in self?.openFile($0) },
            resolvePath: { path in notePath.map { InkNoteActions.resolvePath(path, notePath: $0) } ?? path },
            toggle: { [weak self] item, id in
                guard let self, let path = self.notePaths[id] ?? notePath else { return }
                self.pages.stampAction(noteID: id)
                _ = self.store.tick(noteID: id, path: path, itemText: item)
            },
            perform: { [weak self] action in
                guard let self else { return }
                self.sender.perform(action, noteID: noteID, thingID: noteID, isRunning: self.isRunning(noteID))
            },
            feedback: { [weak self] in
                InkActionFeedback.from(sent: self?.sentActions.actions(for: noteID) ?? [], noteChangedAt: self?.noteChangedAt(noteID), now: Date())
            },
            routines: { [weak self] in self?.routineControls() ?? [] },
            setRoutinePaused: { [weak self] in self?.setRoutinePaused($0, $1) },
            setRoutineInterval: { [weak self] in self?.setRoutineInterval($0, $1) },
            runRoutineNow: { [weak self] in self?.runRoutineNow($0) },
            connections: connections,
            images: images,
            noteID: noteID
        )
    }

    /// A pending action lasts until the note changes. A streamed preview isn't a change yet.
    func noteChangedAt(_ noteID: String) -> Date? {
        store.versions(for: noteID).last { !$0.wasPartial }?.at
    }

    /// The top of the note, for a card. Nil until the note has words. Loads the file as `noteHost` does, after a relaunch.
    public func topOfNote(target: InkNoteTarget, path: String, isWorking: Bool) -> AnyView? {
        let noteID = target.noteID
        if store.versions(for: noteID).isEmpty, let text = try? String(contentsOfFile: path, encoding: .utf8) {
            _ = store.ingest(noteID: noteID, path: path, text: text)
        }
        guard !store.versions(for: noteID).isEmpty else { return nil }
        let actions = actions(noteID: noteID, notePath: path)
        let store = store
        return AnyView(
            ScrollView {
                TimelineView(.animation(paused: !isWorking && Self.noteClock(Date()) >= store.liveNote(for: noteID).penFreeAt)) { context in
                    InkTopOfNote(note: store.liveNote(for: noteID), clock: Self.noteClock(context.date), actions: actions, isWorking: isWorking)
                }
            })
    }

    /// A host for the note. Surfaces embed this to show a note.
    public func noteView(noteID: String, notePath: String?, isWorking: Bool, clock: Double, marks: WorkNoteMarks = WorkNoteMarks()) -> AnyView {
        var sheet = InkSheetView(note: store.liveNote(for: noteID), clock: clock, actions: actions(noteID: noteID, notePath: notePath), notePath: notePath, isWorking: isWorking)
        sheet.stamp = marks.stamp
        sheet.sticker = marks.sticker
        sheet.tag = marks.tag.map { (status: $0.status, text: $0.text) }
        sheet.progress = marks.progress
        return AnyView(sheet)
    }
}

/// What the lane's note tools are called with (`HelpiiModel.JobTools`: `md`, `find`, `item`, `line`, `aside`) in `InkNoteTools`' words. Without this every note call was a missing argument.
/// The string fields of a tool's JSON input while it is still arriving: `{"md":"# Ti` reads as md = "# Ti". Anything else in the object is skipped.
enum PartialToolJSON {
    static func strings(_ raw: String) -> [String: String] {
        var found: [String: String] = [:]
        var rest = Substring(raw)
        guard let open = rest.firstIndex(of: "{") else { return [:] }
        rest = rest[rest.index(after: open)...]
        func skipSpace() { rest = rest.drop { $0.isWhitespace || $0 == "," } }
        while true {
            skipSpace()
            guard rest.first == "\"" else { return found }
            guard let key = string(&rest)?.text else { return found }
            skipSpace()
            guard rest.first == ":" else { return found }
            rest = rest.dropFirst()
            skipSpace()
            guard let first = rest.first else { return found }
            if first == "\"" {
                guard let value = string(&rest) else { return found }
                found[key] = value.text
                if !value.closed { return found }
            } else if !skipValue(&rest) {
                return found
            }
        }
    }

    /// One string, closed or cut off. A cut-off escape is dropped.
    private static func string(_ rest: inout Substring) -> (text: String, closed: Bool)? {
        guard rest.first == "\"" else { return nil }
        rest = rest.dropFirst()
        var text = ""
        while let character = rest.first {
            rest = rest.dropFirst()
            if character == "\"" { return (text, true) }
            guard character == "\\" else { text.append(character); continue }
            guard let escape = rest.first else { return (text, false) }
            rest = rest.dropFirst()
            switch escape {
            case "n": text.append("\n")
            case "t": text.append("\t")
            case "r": text.append("\r")
            case "b": text.append("\u{8}")
            case "f": text.append("\u{C}")
            case "u":
                let hex = rest.prefix(4)
                guard hex.count == 4, let code = UInt32(hex, radix: 16) else { return (text, false) }
                rest = rest.dropFirst(4)
                if let scalar = Unicode.Scalar(code) { text.unicodeScalars.append(scalar) }
            default: text.append(escape)
            }
        }
        return (text, false)
    }

    /// A number, literal, array or object. False when it is cut off.
    private static func skipValue(_ rest: inout Substring) -> Bool {
        var depth = 0
        while let character = rest.first {
            if character == "\"" {
                guard let value = string(&rest), value.closed else { return false }
                continue
            }
            if depth == 0, character == "," || character == "}" { return true }
            if character == "{" || character == "[" { depth += 1 }
            if character == "}" || character == "]" { depth -= 1 }
            rest = rest.dropFirst()
        }
        return false
    }
}

/// Working is WRITING with "live"; waiting on them is NEEDS YOU with its sticker; finished and not opened is READY with
/// "new", opened is DONE; a routine's job between runs is WATCHING, or PAUSED while its routine is paused.
public struct WorkNoteMarks: Equatable {
    public struct Tag: Equatable {
        public var status: InkThingStatus
        public var text: String
    }

    public var stamp: InkPaperStatus?
    public var sticker: InkPaperSticker.Kind?
    /// A routine's schedule; the plan's done fraction.
    public var tag: Tag?
    public var progress: Double?

    public init(stamp: InkPaperStatus? = nil, sticker: InkPaperSticker.Kind? = nil, tag: Tag? = nil, progress: Double? = nil) {
        self.stamp = stamp
        self.sticker = sticker
        self.tag = tag
        self.progress = progress
    }

    /// A routine's job shows its schedule as a tag (watching, or paused) rather than a stamp; a plan shows its
    /// progress.
    public static func marks(_ phase: Phase, routineLabel: String?, plan: (done: Int, total: Int)?) -> WorkNoteMarks {
        var marks = marks(phase)
        if case .routine(let paused) = phase, let routineLabel {
            marks.stamp = nil
            marks.tag = Tag(status: paused ? .paused : .watching, text: routineLabel)
        }
        if let plan, plan.total > 0 { marks.progress = Double(plan.done) / Double(plan.total) }
        return marks
    }

    public enum Phase: Equatable { case working, needsYou, finished(seen: Bool), routine(paused: Bool), none }

    /// The job's phase for its marks; `routinePaused` is nil when no routine repeats the job.
    public static func phase(job: HelpiiJob, task: JobTaskSnapshot?, routinePaused: Bool?) -> Phase {
        switch JobRail.phase(job: job, task: task) {
        case .queued, .working: return .working
        case .needsYou: return .needsYou
        case .done, .failed, .stopped:
            if let routinePaused { return .routine(paused: routinePaused) }
            if case .done = JobRail.phase(job: job, task: task) { return .finished(seen: job.isSeen) }
            return .none
        }
    }

    public static func marks(_ phase: Phase) -> WorkNoteMarks {
        switch phase {
        case .working: WorkNoteMarks(stamp: .writing, sticker: .live)
        case .needsYou: WorkNoteMarks(stamp: .needsYou, sticker: .needsYou)
        case .finished(let seen): seen ? WorkNoteMarks(stamp: .done) : WorkNoteMarks(stamp: .ready, sticker: .new)
        case .routine(let paused): WorkNoteMarks(stamp: paused ? .paused : .watching)
        case .none: WorkNoteMarks()
        }
    }
}
