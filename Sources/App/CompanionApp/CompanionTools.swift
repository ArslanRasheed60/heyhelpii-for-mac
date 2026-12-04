import HelpiiModel
import DictationKit
import Foundation
import AppCore
import TakeoverKit

/// `TurnHooks.execute`. Work's tools go through the interface; the Companion runs drawing, voice and take-over ones.
/// Approval is asked here for what the Companion runs outside a consented drive.
extension CompanionFeature {
    func execute(_ call: StreamedToolCall, threadKey: String, turnID: String) async -> ToolRunResult {
        if let locked = shellHooks.toolLockResult?() { return ToolRunResult(content: ToolResults.status(locked)) }
        // In a report turn the user hasn't said anything, so nothing is started or sent.
        if voiceExtras.turnIsReport, Self.refusedInReportTurn.contains(call.name) { return ToolRunResult(content: Self.reportTurnRefusal) }
        noteToolForChat(call)
        if call.name == "sessions_answer_request", let answered = answerMacStep(call) { return answered }
        if let result = await environment.features.work?.execute(withHandedOffTurnWords(await withHandedOffOpenDocument(withHandedOffAttachments(withHandedOffHighlight(call)))), threadKey: threadKey) {
            return result
        }
        switch call.name {
        case TakeOverController.offerToolName, TakeOverController.startToolName, TakeOverController.endToolName:
            let arguments = Self.takeoverObject(call.input)
            let result = takeOver.handleTool(name: call.name, arguments: arguments)
            // When the turn was silent. Guided follow-ups don't track it.
            if voiceExtras.turnReplyStreamed == false, !takeOver.currentTurnProgramSpoke { takeOver.silentTurnFallback(toolName: call.name, arguments: arguments) }
            return ToolRunResult(content: Self.jsonValue(.object(result)), endsTurn: result["status"]?.stringValue == "started")
        case VoiceTools.desktopAction.name:
            return await runDesktopAction(call)
        case VoiceTools.copyToClipboard.name:
            guard let text = call.input["text"]?.stringValue else { return Self.failure("copy_to_clipboard needs text.") }
            system.writeClipboard(text)
            return ToolRunResult(content: ToolResults.copied)
        case VoiceTools.insertText.name:
            return await insertText(call, threadKey: threadKey, turnID: turnID)
        case VoiceTools.openURL.name:
            return await openURL(call, threadKey: threadKey, turnID: turnID)
        case VoiceTools.captureScreen.name:
            return await captureScreen()
        case VoiceTools.recall.name:
            // `recall` searches saved facts and past conversations.
            let memory = CompanionMemory(file: environment.paths.support.appendingPathComponent("memory.json"))
            let query = call.input["query"]?.stringValue ?? ""
            return ToolRunResult(content: ToolResults.status("ok", extra: [
                "memories": .array(memory.matching(query).map { .object(["id": .string($0.id), "fact": .string($0.fact)]) }),
                "earlier_chats": .array(CompanionRecall.search(query, in: environment.conversations.all(), excluding: threadKey).map { hit in
                    .object(["date": .string(ISO8601DateFormatter().string(from: hit.date)), "who": .string(hit.role), "text": .string(hit.text)])
                }),
            ]))
        case VoiceTools.saveMemory.name, VoiceTools.forgetMemory.name:
            return CompanionMemory(file: environment.paths.support.appendingPathComponent("memory.json")).run(call)
        case VoiceTools.imageSearch.name:
            return await showTypedAnswerImages(call)
        case VoiceTools.openAgentDashboard.name:
            environment.features.work?.openHomeWindow(key: nil)
            return ToolRunResult(content: ToolResults.shown)
        default:
            // A call to a tool that doesn't exist did nothing, so the reply's captions don't list it (seen live: "Used say", from a
            // program statement called as a tool).
            voiceExtras.turnToolNames.removeAll { $0 == call.name }
            return Self.failure("\(call.name) isn't available right now.")
        }
    }

    /// The tools a report turn refuses; `sessions_spawn` gets the turn's files.
    static let refusedInReportTurn: Set<String> = ["sessions_spawn", "sessions_send", "sessions_answer_request"]
    static let reportTurnRefusal: JSONValue = [
        "status": "refused",
        "message": "Not in a report turn: the user hasn't spoken yet. Nothing was sent. Share what came back and what remains, then ask if it should continue; their reply sends it.",
    ]

    /// `sessions_send` gets this turn's words of theirs, whether typed, and (with words) the turn's files.
    func withHandedOffTurnWords(_ call: StreamedToolCall) -> StreamedToolCall {
        guard call.name == "sessions_send", case .object(var fields) = call.input else { return call }
        fields[CompanionHighlightInput.turnWords] = .string(voiceExtras.turnUserWords)
        fields[CompanionHighlightInput.turnTyped] = .bool(voiceExtras.turnIsTyped)
        if !voiceExtras.turnUserWords.isEmpty, !voiceExtras.turnAttachmentPaths.isEmpty {
            fields[CompanionHighlightInput.attachmentPaths] = .array(voiceExtras.turnAttachmentPaths.map { .string($0) })
        }
        var handed = call
        handed.input = .object(fields)
        return handed
    }

    func withHandedOffAttachments(_ call: StreamedToolCall) -> StreamedToolCall {
        guard call.name == "sessions_spawn", !voiceExtras.turnAttachmentPaths.isEmpty, case .object(var fields) = call.input else { return call }
        fields[CompanionHighlightInput.attachmentPaths] = .array(voiceExtras.turnAttachmentPaths.map { .string($0) })
        var handed = call
        handed.input = .object(fields)
        return handed
    }

    /// A job started from a turn with a mark gets the sentence, and the marked screen [I on the image]. The file stays
    /// with the job's message.
    func withHandedOffHighlight(_ call: StreamedToolCall) -> StreamedToolCall {
        guard call.name == "sessions_spawn", let highlight = voiceExtras.lastSubmittedHighlight, case .object(var fields) = call.input, let task = fields["task"]?.stringValue else { return call }
        fields["task"] = .string(AnnotationTurnText.jobBrief(task, gesture: highlight.gesture, elements: highlight.elements))
        if let jpeg = highlight.markedJPEG {
            let folder = environment.paths.support.appendingPathComponent("HighlightHandOffs", isDirectory: true)
            let file = folder.appendingPathComponent(UUID().uuidString + ".jpg")
            if (try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)) != nil, (try? jpeg.write(to: file, options: .atomic)) != nil {
                fields[CompanionHighlightInput.imagePath] = .string(file.path)
            }
        }
        var marked = call
        marked.input = .object(fields)
        return marked
    }

    /// A new job is told the file or page open on screen. With a mark, the one at that press
    /// (`lastSubmittedActiveDocumentReference`); without, the one open now.
    func withHandedOffOpenDocument(_ call: StreamedToolCall) async -> StreamedToolCall {
        // Only a fresh job is told; a message to a Helpii is not (`sendToHelpii`).
        guard call.name == "sessions_spawn", case .object(var fields) = call.input, fields["helpii_slug"] == nil, fields["new_helpii"] == nil else { return call }
        let reference = voiceExtras.lastSubmittedHighlight != nil ? voiceExtras.lastSubmittedDocument : await system.readOpenDocument()
        guard let reference else { return call }
        fields[CompanionHighlightInput.openContext] = .string(HandOffNote.openContext(reference))
        var told = call
        told.input = .object(fields)
        return told
    }

    nonisolated static func failure(_ message: String) -> ToolRunResult {
        ToolRunResult(content: ToolResults.status("error", message: message), isError: true)
    }

    func runDesktopAction(_ call: StreamedToolCall) async -> ToolRunResult {
        guard takeOver.isDriving else {
            return Self.failure(
                "Desktop actions run only during a take-over the person agreed to. "
                    + (asksBeforeDriving ? "Use offer_screen_takeover." : "Use start_screen_takeover."))
        }
        // A safety warning stops the drive before anything runs ("I stopped there: <reason>.
        if let reason = call.input["safety_check"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines), !reason.isEmpty {
            _ = await takeOver.runCall(ComputerCall(callID: call.id, actions: [], pendingSafetyChecks: [ComputerSafetyCheck(message: reason)]), audioBaseline: mouth.playbackBeganCount)
            return ToolRunResult(content: ToolResults.status("safety_check", message: "The take-over stopped and the Mac is theirs again."))
        }
        let computer = ComputerCall(callID: call.id, toolInput: Self.takeoverObject(call.input))
        // The dispatcher skips an unknown type silently.
        guard !computer.actions.isEmpty, computer.actions.allSatisfy({ ComputerActionKind(action: $0) != nil }) else {
            return Self.failure("desktop_action needs actions, each with a known type.")
        }
        // The baseline predates the line spoken for this batch, so a fast synthesizer cannot make the narration wait
        // sit out its 1.6 s.
        let baseline = voiceExtras.driveAudioBaseline ?? mouth.playbackBeganCount
        voiceExtras.driveAudioBaseline = nil
        let fresh = await takeOver.runCall(computer, audioBaseline: baseline)
        let results = takeOver.lastCallResults
        // The fresh screen goes back with the results: the next step of a drive looks at it.
        var images = fresh?.imageData.map { [ContentBlock.image(base64: $0.base64EncodedString())] } ?? []
        // A zoom's picture goes as an image, not as text: the data URL would be tens of thousands of characters of tokens.
        var reported = results
        for index in reported.indices {
            guard let url = reported[index].imageURL, url.hasPrefix(TakeOverCopy.zoomImagePrefix) else { continue }
            images.append(ContentBlock.image(base64: String(url.dropFirst(TakeOverCopy.zoomImagePrefix.count))))
            reported[index].imageURL = nil
            reported[index].text = "zoomed"
        }
        return ToolRunResult(
            content: reported.isEmpty ? ToolResults.status("completed") : .array(reported.map { Self.jsonValue(.object($0.json)) }),
            isError: results.contains(where: \.isError), attachments: images)
    }

    func insertText(_ call: StreamedToolCall, threadKey: String, turnID: String) async -> ToolRunResult {
        guard let text = call.input["text"]?.stringValue else { return Self.failure("insert_text needs text.") }
        let decision = await environment.approvals.request(
            ApprovalRequest(kind: .desktopAction, title: "Type this into the front app", payload: text, threadKey: threadKey, turnID: turnID))
        guard decision != .decline else { return ToolRunResult(content: ToolResults.status("declined", message: "They declined, so nothing was typed.")) }
        let place = typedDeliveryContext()
        switch dictation.deliverTyped(text, imagePoint: place.point, capture: place.capture) {
        case .typed: return ToolRunResult(content: ToolResults.insertText(.inserted))
        case .copiedToClipboard: return ToolRunResult(content: ToolResults.insertText(.clipboardFallback))
        case .failed(let reason): return Self.failure(reason)
        case .refusedSecureField: return ToolRunResult(content: ToolResults.insertText(.refusedSecureField))
        case .refusedAddressBar: return ToolRunResult(content: ToolResults.insertText(.refusedAddressBar))
        case .refusedNoTextInput: return ToolRunResult(content: ToolResults.insertText(.noFocusedField))
        default: return ToolRunResult(content: ToolResults.insertText(.unconfirmed))
        }
    }

    func openURL(_ call: StreamedToolCall, threadKey: String, turnID: String) async -> ToolRunResult {
        guard let text = call.input["url"]?.stringValue, let url = URL(string: text), let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme) else {
            return Self.failure("open_url needs an http or https address.")
        }
        let decision = await environment.approvals.request(
            ApprovalRequest(kind: .externalTool, title: "Open this page", payload: text, threadKey: threadKey, turnID: turnID))
        guard decision != .decline else { return ToolRunResult(content: ToolResults.status("declined", message: "They declined, so it did not open.")) }
        return system.openURL(url) ? ToolRunResult(content: ToolResults.status("opened")) : Self.failure("It would not open.")
    }

    /// High resolution: this tool exists to read fine detail.
    func captureScreen() async -> ToolRunResult {
        guard screenSharingEnabled else { return Self.failure("Screen sharing is off in Settings.") }
        let captures = await capture.captureAllOrEmpty(highResolution: true)
        guard !captures.isEmpty else { return Self.failure("The screen isn't visible to me at the moment.") }
        return ToolRunResult(content: ToolResults.status("captured"), attachments: captures.map { ContentBlock.image(base64: $0.imageData.base64EncodedString()) })
    }

    static func takeoverObject(_ value: JSONValue) -> TakeoverJSONObject {
        guard case .object(let fields) = takeover(value) else { return [:] }
        return fields
    }

    static func takeover(_ value: JSONValue) -> TakeoverJSON {
        switch value {
        case .null: .null
        case .bool(let b): .bool(b)
        case .number(let n): .number(n)
        case .string(let s): .string(s)
        case .array(let a): .array(a.map(takeover))
        case .object(let o): .object(o.mapValues(takeover))
        }
    }

    static func jsonValue(_ value: TakeoverJSON) -> JSONValue {
        switch value {
        case .null: .null
        case .bool(let b): .bool(b)
        case .number(let n): .number(n)
        case .string(let s): .string(s)
        case .array(let a): .array(a.map(jsonValue))
        case .object(let o): .object(o.mapValues(jsonValue))
        }
    }
}

/// Plain local memory for the voice lane's memory tools. `UserMemory` in HelpiiModel holds prompts, not a store. Never
/// written to anywhere else.
struct CompanionMemory {
    let file: URL

    struct Entry: Codable { var id: String; var fact: String; var date: Date }

    func load() -> [Entry] {
        guard let data = try? Data(contentsOf: file) else { return [] }
        return (try? JSONDecoder().decode([Entry].self, from: data)) ?? []
    }

    func save(_ entries: [Entry]) -> Bool {
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(entries).write(to: file, options: .atomic)
            return true
        } catch { return false }
    }

    func matching(_ query: String) -> [Entry] {
        let terms = CompanionRecall.terms(query)
        return load().filter { entry in terms.isEmpty || terms.contains { entry.fact.lowercased().contains($0) } }
    }

    func run(_ call: StreamedToolCall) -> ToolRunResult {
        var entries = load()
        switch call.name {
        case VoiceTools.saveMemory.name:
            guard let fact = call.input["fact"]?.stringValue, !fact.isEmpty else { return CompanionFeature.failure("save_memory needs a fact.") }
            let entry = Entry(id: UUID().uuidString, fact: fact, date: Date())
            entries.append(entry)
            return save(entries) ? ToolRunResult(content: ToolResults.status("saved", extra: ["id": .string(entry.id)])) : CompanionFeature.failure("It would not save.")
        case VoiceTools.forgetMemory.name:
            let id = call.input["id"]?.stringValue
            let fact = call.input["fact"]?.stringValue
            let before = entries.count
            entries.removeAll { ($0.id == id) || ($0.fact == fact) }
            return before != entries.count && save(entries) ? ToolRunResult(content: ToolResults.status("forgotten")) : CompanionFeature.failure("Nothing saved matches that.")
        default:
            let query = call.input["query"]?.stringValue?.lowercased() ?? ""
            let matches = entries.filter { query.isEmpty || $0.fact.lowercased().contains(query) }
            return ToolRunResult(content: ToolResults.status("ok", extra: ["memories": .array(matches.map { .object(["id": .string($0.id), "fact": .string($0.fact)]) })]))
        }
    }
}

extension CompanionFeature {
    /// What the text thread shows of a tool call: its name in the reply's captions, and for agent tools who got the words.
    func noteToolForChat(_ call: StreamedToolCall) {
        if !voiceExtras.turnToolNames.contains(call.name) { voiceExtras.turnToolNames.append(call.name) }
        guard call.name == VoiceTools.sessionsSpawn.name || call.name == VoiceTools.sessionsSend.name else { return }
        let slug = call.input["helpii_slug"]?.stringValue
        let job = call.input["job_id"]?.stringValue
        let founded = call.input["new_helpii"]?.objectValue?["name"]?.stringValue
        let key = slug.map { "helpii:\($0)" } ?? job.map { "job:\($0)" }
        voiceExtras.turnSentTo = (founded ?? (key == nil ? call.input["label"]?.stringValue : nil), key)
    }

    func noteServerToolForChat(_ name: String) {
        if !voiceExtras.turnToolNames.contains(name) { voiceExtras.turnToolNames.append(name) }
    }

    /// The sites a web search drew on, by host without `www.`, once each.
    func noteSourcesForChat(_ hits: [WebSearchHit]) {
        for site in Self.sourceSites(hits) where !voiceExtras.turnSourceSites.contains(site) {
            voiceExtras.turnSourceSites.append(site)
        }
    }

    nonisolated static func sourceSites(_ hits: [WebSearchHit]) -> [String] {
        var seen: [String] = []
        for hit in hits {
            guard var host = URL(string: hit.url)?.host?.lowercased(), !host.isEmpty else { continue }
            if host.hasPrefix("www.") { host.removeFirst(4) }
            if !seen.contains(host) { seen.append(host) }
        }
        return seen
    }

    /// The reply's action summary in the form the chat's captions read: `called a, b`, then `; sources: x, y` when a
    /// search drew on sites. HeyHelpii writes it itself.
    static func actionSummary(toolNames: [String], sources: [String] = []) -> String? {
        guard !toolNames.isEmpty || !sources.isEmpty else { return nil }
        var parts: [String] = []
        if !toolNames.isEmpty { parts.append("called " + toolNames.joined(separator: ", ")) }
        if !sources.isEmpty { parts.append("sources: " + sources.joined(separator: ", ")) }
        return parts.joined(separator: "; ")
    }
}

enum CompanionRecall {
    struct Hit: Equatable { var date: Date; var role: String; var text: String; var score: Int }

    static let maxHits = 8
    static let snippetCap = 600
    private static let stopWords: Set<String> = ["the", "a", "an", "and", "or", "of", "to", "in", "on", "for", "is", "it", "that", "what", "did", "i", "you", "we", "my", "me", "about", "with", "was", "were", "do"]

    static func terms(_ query: String) -> [String] {
        query.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init).filter { $0.count > 1 && !stopWords.contains($0) }
    }

    static func search(_ query: String, in records: [ConversationRecord], excluding threadKey: String?) -> [Hit] {
        let words = terms(query)
        guard !words.isEmpty else { return [] }
        var hits: [Hit] = []
        for record in records where record.threadKey != threadKey {
            for message in record.messages where message.role == .user || message.role == .assistant {
                let text = message.text.lowercased()
                let score = words.reduce(0) { $0 + (text.contains($1) ? 1 : 0) }
                guard score > 0 else { continue }
                hits.append(Hit(date: message.date, role: message.role == .user ? "user" : "heyhelpii", text: String(message.text.prefix(snippetCap)), score: score))
            }
        }
        return Array(hits.sorted { ($0.score, $0.date) > ($1.score, $1.date) }.prefix(maxHits))
    }
}

extension CompanionFeature {
    static let typedAnswerImageLimit = 6

    /// `image_search`: photos for the typed answer's picture row. The row belongs to the typed answer, so a spoken turn
    /// gets none.
    func showTypedAnswerImages(_ call: StreamedToolCall) async -> ToolRunResult {
        let query = (call.input["query"]?.stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return Self.failure("image_search needs a query.") }
        guard environment.companionState.isTextResponseInProgress else { return Self.failure("Pictures show only under a typed answer.") }
        // With no key the provider searches the keyless web source, so only a missing provider refuses.
        guard let photoProvider else { return Self.failure("No photo search is available.") }
        let hits = Array(((try? await photoProvider.hits(query: query)) ?? []).prefix(Self.typedAnswerImageLimit))
        guard !hits.isEmpty else { return ToolRunResult(content: ToolResults.status("none", extra: ["shown": .number(0)])) }
        shellHooks.showTypedAnswerImages?(hits)
        return ToolRunResult(content: ToolResults.status("ok", extra: ["shown": .number(Double(hits.count))]))
    }
}
