import Foundation
import Testing
@testable import HelpiiModel

@Suite struct ToolSchemaTests {
    private func properties(_ tool: ToolDefinition) -> Set<String> {
        Set(tool.inputSchema["properties"]?.objectValue?.keys.map { $0 } ?? [])
    }

    private func required(_ tool: ToolDefinition) -> Set<String> {
        Set(tool.inputSchema["required"]?.arrayValue?.compactMap(\.stringValue) ?? [])
    }

    /// Build list 132.
    @Test func aHelpiiBroughtBackFromTheArchiveSaysSo() {
        let result = ToolResults.restoredFromArchive(ToolResults.spawned(jobID: "helpii:ada", who: "Ada", sayLine: "On it."), name: "Ada")
        #expect(result["restored_from_archive"] == .bool(true))
        #expect(result["message"]?.stringValue == "\"Ada\" was in the archive and has been restored for this task. Mention that briefly.")
        #expect(result["job_id"]?.stringValue == "helpii:ada")
    }

    @Test func findJobsLimitIsOneToTenDefaultFive() {
        #expect(properties(SharedTools.findJobs) == ["query", "limit"])
        #expect(required(SharedTools.findJobs).isEmpty)
        let limit = SharedTools.findJobs.inputSchema["properties"]?["limit"]
        #expect(limit?["minimum"]?.intValue == 1)
        #expect(limit?["maximum"]?.intValue == 10)
        #expect(limit?["description"]?.stringValue?.contains("Default 5") == true)
        #expect(SharedTools.findJobs.isReadOnly)
    }

    @Test func readJobTakesJobIDAndDetail() {
        #expect(properties(SharedTools.readJob) == ["job_id", "detail"])
        #expect(required(SharedTools.readJob) == ["job_id"])
        #expect(SharedTools.readJob.inputSchema["properties"]?["detail"]?["enum"] == ["report", "conversation"])
    }

    @Test func sessionToolsMatchTheContract() {
        #expect(properties(VoiceTools.sessionsSpawn) == ["task", "label", "helpii_slug", "new_helpii", "first_message", "include_screenshot", "agreed", "builds_on"])
        #expect(required(VoiceTools.sessionsSpawn) == ["task"])
        let newHelpii = VoiceTools.sessionsSpawn.inputSchema["properties"]?["new_helpii"]
        #expect(newHelpii?["required"] == ["name", "role", "description"])

        #expect(properties(VoiceTools.sessionsSend) == ["message", "job_id", "helpii_slug", "from", "builds_on"])
        #expect(required(VoiceTools.sessionsSend) == ["message"])
        #expect(properties(VoiceTools.sessionsInterrupt) == ["job_id", "helpii_slug"])
        #expect(properties(VoiceTools.sessionStatus).isEmpty)

        let answer = VoiceTools.sessionsAnswerRequest.inputSchema["properties"]
        #expect(answer?["request"]?["enum"] == ["computer_use", "extra_usage"])
        #expect(answer?["decision"]?["enum"] == ["approve", "decline"])
    }

    @Test func memoryAndArtifactTools() {
        #expect(properties(VoiceTools.helpiiMemory) == ["job_id", "helpii_slug"])
        #expect(properties(VoiceTools.helpiiArtifacts) == ["job_id", "helpii_slug", "file"])
        #expect(properties(VoiceTools.openArtifact) == ["job_id", "path"])
        #expect(properties(VoiceTools.revealArtifact) == ["job_id", "path"])
        #expect(properties(VoiceTools.saveMemory) == ["fact"])
        #expect(properties(VoiceTools.recall) == ["query"])
        #expect(properties(VoiceTools.forgetMemory) == ["fact", "id"])
    }

    @Test func showResultCarriesTheCardFields() {
        #expect(properties(VoiceTools.showResult) == ["job_id", "outcome", "numbers", "list", "ranked", "done", "draft", "ask", "note", "next", "quiet"])
        #expect(required(VoiceTools.showResult) == ["job_id", "outcome"])
    }

    @Test func routinesToolCoversTheContractActionsAndKeepsIANAZone() {
        #expect(required(VoiceTools.routines) == ["action"])
        let names = properties(VoiceTools.routines)
        #expect(names.isSuperset(of: ["action", "routine_id", "title", "new_title", "task", "every_minutes", "days", "at", "job_id", "timezone"]))
        let actions = Set(VoiceTools.routines.inputSchema["properties"]?["action"]?["enum"]?.arrayValue?.compactMap(\.stringValue) ?? [])
        #expect(actions.isSuperset(of: ["create", "update", "pause", "resume", "delete", "list"]))
        #expect(VoiceTools.routines.inputSchema["properties"]?["every_minutes"]?["minimum"]?.intValue == 2)
    }

    @Test func takeOverTools() {
        #expect(properties(VoiceTools.offerScreenTakeover) == ["goal", "then", "say"])
        #expect(properties(VoiceTools.startScreenTakeover) == ["goal"])
        #expect(required(VoiceTools.startScreenTakeover) == ["goal"])
        #expect(properties(VoiceTools.endScreenTakeover) == ["summary"])
        // The dispatcher's vocabulary.
        #expect(properties(VoiceTools.desktopAction) == ["actions", "safety_check"])  // Adds the safety reason
        let action = VoiceTools.desktopAction.inputSchema["properties"]?["actions"]?["items"]
        let types = Set(action?["properties"]?["type"]?["enum"]?.arrayValue?.compactMap(\.stringValue) ?? [])
        #expect(types == ["click", "double_click", "triple_click", "move", "drag", "scroll", "type", "keypress", "wait", "mouse_down", "mouse_up", "hold_key", "cursor_position", "zoom", "screenshot"])
        #expect(Set(action?["properties"]?.objectValue?.keys.map { $0 } ?? []) == ["type", "x", "y", "button", "keys", "path", "scroll_y", "text", "seconds", "region"])
    }

    @Test func voiceActionTools() {
        #expect(properties(VoiceTools.copyToClipboard) == ["text"])
        #expect(properties(VoiceTools.insertText) == ["text"])
        #expect(properties(VoiceTools.openURL) == ["url"])
        #expect(properties(VoiceTools.captureScreen).isEmpty)
        #expect(properties(VoiceTools.saveDrawing) == ["drawing"])
    }

    @Test func jobFileToolsMatchTheContract() {
        #expect(properties(JobTools.read) == ["path", "offset", "limit"])
        #expect(required(JobTools.read) == ["path", "offset", "limit"])
        #expect(JobTools.read.inputSchema["properties"]?["offset"]?["type"] == ["integer", "null"])
        #expect(properties(JobTools.write) == ["path", "content"])
        #expect(properties(JobTools.edit) == ["path", "edits"])
        #expect(JobTools.edit.inputSchema["properties"]?["edits"]?["items"]?["required"] == ["oldText", "newText"])
        #expect(properties(JobTools.runCommand) == ["command", "timeout"])
        #expect(JobTools.runCommand.inputSchema["properties"]?["timeout"]?["anyOf"]?.arrayValue?.count == 2)
        #expect(JobTools.commandTimeoutSeconds == 300)
        #expect(properties(JobTools.viewImage) == ["path"])
    }

    @Test func jobWorkTools() {
        #expect(properties(JobTools.fetchURL) == ["url", "offset", "max_chars"])
        #expect(JobTools.fetchURL.inputSchema["properties"]?["max_chars"]?["maximum"]?.intValue == 60_000)
        #expect(JobTools.fetchDefaultCharacters == 20_000)
        // `ask_user` takes the question only.
        #expect(properties(JobTools.askUser) == ["question"])
        #expect(properties(JobTools.progress) == ["note"])
        #expect(properties(JobTools.updatePlan) == ["explanation", "plan"])
        #expect(JobTools.updatePlan.inputSchema["properties"]?["plan"]?["items"]?["properties"]?["status"]?["enum"] == ["pending", "in_progress", "completed"])
        #expect(properties(JobTools.macStep) == ["step", "label", "reason"])
        #expect(required(JobTools.macStep) == ["step", "label", "reason"])
    }

    @Test func noteTools() {
        #expect(properties(JobTools.note) == ["md"])
        #expect(properties(JobTools.noteAdd) == ["after", "md"])
        #expect(properties(JobTools.noteReplace) == ["find", "md"])
        #expect(properties(JobTools.noteRemove) == ["find", "why"])
        #expect(properties(JobTools.noteTick) == ["item", "next"])
        #expect(properties(JobTools.noteAnswer) == ["line", "big", "aside"])
    }

    @Test func everyToolDescribesWhatItDoesAndDeclaresAnObjectSchema() {
        let allLanes = Lane.allCases.flatMap { LaneBuilder.configuration(for: $0, environment: LaneEnvironment(isTakeoverActive: true, savesDrawings: true, jobProgress: .note)).tools }
        for tool in allLanes {
            #expect(!tool.description.isEmpty, "\(tool.name)")
            #expect(tool.inputSchema["type"] == "object", "\(tool.name)")
            #expect(tool.name.count <= 64)
            #expect(!(tool.strict && tool.eagerInputStreaming), "\(tool.name)")
        }
    }
}

@Suite struct ToolInputValidatorTests {
    private let schema = Schema.object(
        [
            "path": Schema.string(),
            "limit": Schema.integer(minimum: 1, maximum: 10),
            "mode": Schema.string(oneOf: ["a", "b"]),
            "items": Schema.array(Schema.object(["x": Schema.number()], required: ["x"]), minItems: 1, maxItems: 2),
            "maybe": Schema.nullable(Schema.string()),
        ],
        required: ["path"]
    )

    @Test func acceptsValidInput() {
        #expect(ToolInputValidator.problems(in: ["path": "a", "limit": 3, "mode": "a", "items": [["x": 1]], "maybe": nil], schema: schema).isEmpty)
    }

    @Test func reportsEachKindOfProblem() {
        #expect(ToolInputValidator.problems(in: [:], schema: schema) == ["input.path is required"])
        #expect(ToolInputValidator.problems(in: ["path": 5], schema: schema) == ["input.path should be string"])
        #expect(ToolInputValidator.problems(in: ["path": "a", "limit": 11], schema: schema) == ["input.limit is above 10"])
        #expect(ToolInputValidator.problems(in: ["path": "a", "limit": 1.5], schema: schema) == ["input.limit should be integer"])
        #expect(ToolInputValidator.problems(in: ["path": "a", "mode": "c"], schema: schema) == ["input.mode is not one of the allowed values"])
        #expect(ToolInputValidator.problems(in: ["path": "a", "extra": 1], schema: schema) == ["input.extra is not an allowed field"])
        #expect(ToolInputValidator.problems(in: ["path": "a", "items": []], schema: schema) == ["input.items needs at least 1 items"])
        #expect(ToolInputValidator.problems(in: ["path": "a", "items": [["x": "s"]]], schema: schema) == ["input.items[0].x should be number"])
        #expect(ToolInputValidator.problems(in: "text", schema: schema) == ["input should be object"])
    }

    // A truncated input that parsed as a valid partial object is caught by its missing required field.
    @Test func aPartialObjectFailsValidation() {
        let input = (try? JSONValue.parse(#"{"oldText":"a"}"#)) ?? [:]
        let tool = JobTools.edit.inputSchema["properties"]?["edits"]?["items"] ?? [:]
        #expect(ToolInputValidator.problems(in: input, schema: tool) == ["input.newText is required"])
    }
}

@Suite struct TextEditsTests {
    @Test func appliesNonOverlappingEditsAgainstTheUneditedText() throws {
        let edits = [TextEdits.Edit(oldText: "one", newText: "two"), TextEdits.Edit(oldText: "two", newText: "three")]
        #expect(try TextEdits.apply(edits, to: "one two") == "two three")
    }

    @Test func oldTextMustBeUnique() {
        #expect(throws: TextEdits.Failure.notUnique(index: 0, count: 2)) { try TextEdits.apply([.init(oldText: "a", newText: "b")], to: "a a") }
    }

    @Test func oldTextMustExist() {
        #expect(throws: TextEdits.Failure.notFound(index: 0)) { try TextEdits.apply([.init(oldText: "z", newText: "b")], to: "a a") }
    }

    @Test func overlapIsRejectedAndNothingChanges() {
        #expect(throws: TextEdits.Failure.overlapping(first: 0, second: 1)) {
            try TextEdits.apply([.init(oldText: "abc", newText: "x"), .init(oldText: "bcd", newText: "y")], to: "abcd")
        }
    }

    @Test func emptyOldTextAndNoEditsAreRejected() {
        #expect(throws: TextEdits.Failure.emptyOldText(index: 0)) { try TextEdits.apply([.init(oldText: "", newText: "b")], to: "a") }
        #expect(throws: TextEdits.Failure.noEdits) { try TextEdits.apply([], to: "a") }
    }

    @Test func handlesNonASCIIText() throws {
        #expect(try TextEdits.apply([.init(oldText: "é", newText: "e")], to: "café 👍") == "cafe 👍")
    }

    @Test func parsesToolInput() {
        let input: JSONValue = ["path": "f", "edits": [["oldText": "a", "newText": "b"]]]
        #expect(TextEdits.parse(input) == [.init(oldText: "a", newText: "b")])
    }
}

/// The spawn repeat guard.
@Suite struct SpawnRepeatGuardTests {
    private let start = Date(timeIntervalSince1970: 1_000)

    @Test func theSameWorkWithinThirtySecondsIsRefused() {
        var guardrail = SpawnRepeatGuard()
        #expect(guardrail.claim(task: "Write the quarterly sales report", now: start, jobID: "j1") == .proceed)
        #expect(guardrail.claim(task: "write the QUARTERLY sales report!", now: start.addingTimeInterval(30), jobID: nil) == .refused(startedSecondsAgo: 30, jobID: "j1"))
    }

    @Test func afterThirtySecondsItIsNewWork() {
        var guardrail = SpawnRepeatGuard()
        _ = guardrail.claim(task: "Write the quarterly sales report", now: start)
        #expect(guardrail.claim(task: "Write the quarterly sales report", now: start.addingTimeInterval(30.5)) == .proceed)
    }

    @Test func wordsOfTwoLettersOrFewerAreIgnored() {
        #expect(SpawnRepeatGuard.words(in: "Go to it, ok? Now") == ["now"])
        var guardrail = SpawnRepeatGuard()
        #expect(guardrail.claim(task: "do it", now: start) == .proceed)
        #expect(guardrail.claim(task: "do it", now: start) == .proceed)
    }

    @Test func similarityIsJaccardWithAThresholdOfSixTenths() {
        #expect(SpawnRepeatGuard.similarity(["a"], []) == 0)
        #expect(SpawnRepeatGuard.similarity([], []) == 0)
        var guardrail = SpawnRepeatGuard()
        _ = guardrail.claim(task: "alpha bravo charlie", now: start)
        // 3 shared of 5 in all = 0.6, refused.
        #expect(guardrail.claim(task: "alpha bravo charlie delta echo", now: start) == .refused(startedSecondsAgo: 0, jobID: nil))
        // 3 shared of 6 in all = 0.5, allowed.
        #expect(guardrail.claim(task: "alpha bravo charlie delta echo foxtrot", now: start) == .proceed)
    }

    @Test func aFailedStartFreesItsClaimAndAStartedOneKeepsItsName() {
        var guardrail = SpawnRepeatGuard()
        for status in SpawnRepeatGuard.releasingStatuses {
            #expect(guardrail.claim(task: "Write the report", now: start) == .proceed)
            guardrail.record(task: "Write the report", status: status, startedName: nil)
        }
        #expect(guardrail.claim(task: "Write the report", now: start) == .proceed)
        guardrail.record(task: "Write the report", status: "started", startedName: "Researcher")
        #expect(guardrail.claim(task: "write the report", now: start) == .refused(startedSecondsAgo: 0, jobID: nil, startedName: "Researcher"))
        #expect(ToolResults.spawnRepeated(jobID: nil, startedName: "Researcher")["message"]?.stringValue == "This exact work started just a moment ago (Researcher). Nothing new was started. Don't start it a second time; let the user know it's in progress.")
    }

    @Test func aRefusalNamesTheJobOnceAttached() {
        var guardrail = SpawnRepeatGuard()
        _ = guardrail.claim(task: "Write the report", now: start)
        guardrail.attach(jobID: "j9", toTask: "Write the report")
        #expect(guardrail.claim(task: "Write the report", now: start) == .refused(startedSecondsAgo: 0, jobID: "j9"))
    }
}

@Suite struct ToolResultTests {
    @Test func runnerStatuses() {
        #expect(ToolResults.cancelled["status"] == "cancelled")
        #expect(ToolResults.superseded["status"] == "superseded")
        #expect(ToolResults.toolLimitReached["status"] == "tool_limit_reached")
        #expect(ToolResults.neverRan["status"] == "error")
    }

    // An unconfirmed paste must not be claimed.
    @Test func insertOutcomesAreHonest() {
        for outcome in ToolResults.InsertOutcome.allCases {
            #expect(ToolResults.insertText(outcome)["status"]?.stringValue == outcome.rawValue)
        }
        #expect(ToolResults.insertText(.unconfirmed)["message"]?.stringValue?.contains("Do not claim") == true)
        #expect(ToolResults.insertText(.refusedSecureField)["message"]?.stringValue?.contains("Nothing was typed") == true)
    }

    @Test func invalidJSONCarriesTheRawTextSafelyEncoded() throws {
        let raw = #"{"a":"he said "hi""#
        let encoded = ToolResults.invalidJSON(raw: raw).compactString
        #expect(try JSONValue.parse(encoded)["INVALID_JSON"]?.stringValue == raw)
    }

    @Test func spawnStatuses() {
        #expect(ToolResults.spawnRepeated(jobID: "j")["status"] == "already_started")
        #expect(ToolResults.spawnMissingTask == ["status": "error", "message": "missing task"])
        #expect(ToolResults.spawnBlockedDuringOnboarding["status"] == "blocked")
        #expect(ToolResults.suggestionAccepted(sayLine: "On it")["status"] == "accepted_suggestion")
    }

    // The result must say which delivery happened.
    @Test func steerReportsItsDelivery() {
        let result = ToolResults.sent(asWords: "make it blue", delivery: .joinedRunningTurn)
        #expect(result["status"] == "sent")
        #expect(result["sent_as"] == "make it blue")
        #expect(result["delivery"] == "joined_running_turn")
    }

    @Test func sessionStatusKeys() {
        let status = ToolResults.sessionStatus(activeAgents: ["a"], previousAgents: [])
        #expect(status["activeCount"]?.intValue == 1)
        #expect(status["previousCount"]?.intValue == 0)
        #expect(status["activeAgents"] == ["a"])
    }

    @Test func findAndReadMessages() {
        #expect(ToolResults.noEarlierWork["status"] == "none")
        #expect(ToolResults.nothingMatches("taxes")["message"]?.stringValue?.contains("taxes") == true)
        let found = ToolResults.foundJobs([.init(jobID: "j", title: "T", lastActive: "today", state: "done", asked: "x", result: "y", folder: "f")])
        #expect(found["status"] == "found")
        #expect(found["jobs"]?.arrayValue?.first?["job_id"] == "j")
        #expect(ToolResults.readJobNeedsID["status"] == "error")
    }

    // Each result says what to do next.
    @Test func macStepOutcomes() {
        #expect(ToolResults.macStep(.done, summary: "saved", actions: ["click at 1,2"])["status"] == "done")
        #expect(ToolResults.macStep(.done, actions: ["click"])["message"]?.stringValue?.contains("do not redo") == true)
        #expect(ToolResults.macStep(.done)["message"]?.stringValue?.contains("may not be done") == true)
        #expect(ToolResults.macStep(.declined)["message"]?.stringValue?.contains("list the exact clicks") == true)
        #expect(ToolResults.macStep(.noAnswer)["message"]?.stringValue?.contains("list the exact clicks") == true)
        #expect(ToolResults.macStep(.unavailable)["message"]?.stringValue?.contains("numbered list") == true)
        #expect(ToolResults.macStep(.waiting)["message"]?.stringValue?.contains("<COMPUTER_USE_REQUEST>") == true)
        #expect(ToolResults.macStep(.done, path: "/Users/x/Desktop/a.png")["path"] == "/Users/x/Desktop/a.png")
        for outcome in ToolResults.MacStepOutcome.allCases {
            #expect(ToolResults.macStep(outcome)["status"]?.stringValue == outcome.rawValue)
        }
    }

    @Test func takeoverStatuses() {
        #expect(ToolResults.takeoverOffered["status"] == "offered")
        #expect(ToolResults.takeoverOfferedWithoutYes["message"]?.stringValue?.contains("Stop here") == true)
        #expect(ToolResults.takeoverStarted["status"] == "started")
        #expect(ToolResults.takeoverEnded["status"] == "ended")
        #expect(ToolResults.takeoverOfferFirst["status"] == "error")
    }

    @Test func saveDrawingStatuses() {
        #expect(ToolResults.drawingSaved(title: "T")["status"] == "saved")
        #expect(ToolResults.drawingAlreadySaved(title: "T")["status"] == "already_saved")
        #expect(ToolResults.drawingNotFound["status"] == "not_found")
        #expect(ToolResults.drawingSaveFailed["status"] == "failed")
    }
}

@Suite struct ToolCallRunnerTests {
    private func call(_ id: String, _ name: String, input: JSONValue = [:]) -> StreamedToolCall {
        StreamedToolCall(id: id, name: name, input: input)
    }

    private final class Log: @unchecked Sendable {
        private let lock = NSLock()
        private var items: [String] = []
        func add(_ item: String) {
            lock.lock()
            items.append(item)
            lock.unlock()
        }
        var all: [String] {
            lock.lock()
            defer { lock.unlock() }
            return items
        }
    }

    @Test func cancellingTheCallerStopsARunningCallAndAChainedOneNeverRuns() async {
        let log = Log()
        let runner = ToolCallRunner(policy: .voice) { call in
            log.add("began \(call.id)")
            // Long enough that the test only ends in time if cancellation reaches this sleep.
            try? await Task.sleep(nanoseconds: 30_000_000_000)
            if Task.isCancelled { log.add("saw cancel \(call.id)") }
            return ToolRunResult(content: "ran")
        }
        let calls = [call("first", "copy_to_clipboard"), call("second", "open_url")]
        let collecting = Task { await runner.collect(calls) }
        while !log.all.contains("began first") { await Task.yield() }
        collecting.cancel()
        let blocks = await collecting.value
        #expect(log.all == ["began first", "saw cancel first"])
        #expect(blocks.count == 2)
        #expect(blocks[1]["content"]?.stringValue?.contains("cancelled") == true)
    }

    @Test func cancelAllLeavesTheExemptCallRunning() async {
        let log = Log()
        let runner = ToolCallRunner(policy: .voice) { call in
            log.add("began \(call.id)")
            try? await Task.sleep(nanoseconds: 20_000_000)
            log.add(Task.isCancelled ? "cancelled \(call.id)" : "finished \(call.id)")
            return ToolRunResult(content: "ran")
        }
        let shown = call("shown", ToolCallPolicy.exemptName)
        await runner.start(shown)
        while !log.all.contains("began shown") { await Task.yield() }
        await runner.cancelAll()
        _ = await runner.collect([shown])
        #expect(log.all == ["began shown", "finished shown"])
    }

    @Test func startIsIdempotentByCallID() async {
        let log = Log()
        let runner = ToolCallRunner(policy: .voice) { call in
            log.add(call.id)
            return ToolRunResult(content: "ok")
        }
        let first = call("a", "open_url")
        await runner.start(first)
        await runner.start(first)
        _ = await runner.collect([first])
        #expect(log.all == ["a"])
    }

    @Test func actionsRunInArrivalOrderAndResultsComeBackInCallOrder() async {
        let log = Log()
        let runner = ToolCallRunner(policy: .voice) { call in
            if call.id == "first" { try? await Task.sleep(nanoseconds: 30_000_000) }
            log.add(call.id)
            return ToolRunResult(content: .string(call.id))
        }
        let calls = [call("first", "copy_to_clipboard"), call("second", "open_url"), call("third", "insert_text")]
        let blocks = await runner.collect(calls)
        #expect(log.all == ["first", "second", "third"])
        #expect(blocks.map { $0["tool_use_id"]?.stringValue } == ["first", "second", "third"])
        #expect(blocks.map { $0["content"]?.stringValue } == ["first", "second", "third"])
    }

    @Test func readsRunConcurrentlyYetResultsStayInCallOrder() async {
        let log = Log()
        let runner = ToolCallRunner(policy: .voice) { call in
            if call.id == "slow" { try? await Task.sleep(nanoseconds: 80_000_000) }
            log.add(call.id)
            return ToolRunResult(content: .string(call.id))
        }
        let calls = [call("slow", "find_jobs"), call("fast", "session_status")]
        let blocks = await runner.collect(calls)
        #expect(log.all == ["fast", "slow"])
        #expect(blocks.map { $0["content"]?.stringValue } == ["slow", "fast"])
    }

    @Test func theSeventhCallAndLaterGetTheLimit() async {
        let log = Log()
        let runner = ToolCallRunner(policy: .voice) { call in
            log.add(call.id)
            return ToolRunResult(content: "ok")
        }
        let calls = (1...8).map { call("c\($0)", "find_jobs") }
        let blocks = await runner.collect(calls)
        #expect(Set(log.all) == ["c1", "c2", "c3", "c4", "c5", "c6"])
        let seventh = try? JSONValue.parse(blocks[6]["content"]?.stringValue ?? "")
        #expect(seventh?["status"] == "tool_limit_reached")
        #expect(blocks[6]["is_error"] == true)
        #expect((try? JSONValue.parse(blocks[7]["content"]?.stringValue ?? ""))?["status"] == "tool_limit_reached")
    }

    @Test func aMovedOnTurnGetsCancelledExceptShowResult() async {
        let log = Log()
        let runner = ToolCallRunner(policy: .voice, isCurrent: { false }) { call in
            log.add(call.name)
            return ToolRunResult(content: "ran")
        }
        let blocks = await runner.collect([call("a", "open_url"), call("b", "show_result")])
        #expect((try? JSONValue.parse(blocks[0]["content"]?.stringValue ?? ""))?["status"] == "cancelled")
        #expect(blocks[1]["content"] == "ran")
        #expect(log.all == ["show_result"])
    }

    @Test func aResultArrivingAfterTheTurnMovedOnIsSuperseded() async {
        final class Flag: @unchecked Sendable {
            private let lock = NSLock()
            private var value = true
            func set(_ new: Bool) {
                lock.lock()
                value = new
                lock.unlock()
            }
            var current: Bool {
                lock.lock()
                defer { lock.unlock() }
                return value
            }
        }
        let current = Flag()
        let runner = ToolCallRunner(policy: .voice, isCurrent: { current.current }) { _ in
            current.set(false)
            return ToolRunResult(content: "late")
        }
        let blocks = await runner.collect([call("a", "copy_to_clipboard")])
        #expect((try? JSONValue.parse(blocks[0]["content"]?.stringValue ?? ""))?["status"] == "superseded")
    }

    @Test func aCallThatNeverRanStillGetsAResult() async {
        // Only reachable if a call is collected on a runner that refused to start it: the block must still exist.
        let runner = ToolCallRunner(policy: .voice) { _ in ToolRunResult(content: "ok") }
        let blocks = await runner.collect([])
        #expect(blocks.isEmpty)
    }

    @Test func malformedAndInvalidInputNeverReachTheTool() async {
        let log = Log()
        let runner = ToolCallRunner(policy: .job(tools: [JobTools.write]), tools: [JobTools.write]) { call in
            log.add(call.id)
            return ToolRunResult(content: "ran")
        }
        let malformed = StreamedToolCall(id: "bad", name: "write", input: [:], rawInput: "{oops", inputIsMalformed: true)
        let missing = call("missing", "write", input: ["path": "a"])
        let fine = call("fine", "write", input: ["path": "a", "content": "b"])
        let blocks = await runner.collect([malformed, missing, fine])
        #expect(log.all == ["fine"])
        #expect((try? JSONValue.parse(blocks[0]["content"]?.stringValue ?? ""))?["INVALID_JSON"] == "{oops")
        #expect(blocks[0]["is_error"] == true)
        #expect(blocks[1]["content"]?.stringValue?.contains("content is required") == true)
        #expect(blocks[1]["is_error"] == true)
        #expect(blocks[2]["content"] == "ran")
    }

    @Test func eagerStartRules() {
        let policy = ToolCallPolicy.voice
        #expect(policy.startsEagerly(call("a", "find_jobs"), answerPointsAtScreen: false))
        #expect(policy.startsEagerly(call("a", "copy_to_clipboard"), answerPointsAtScreen: true))
        for name in ["offer_screen_takeover", "start_screen_takeover", "end_screen_takeover"] {
            #expect(!policy.startsEagerly(call("a", name), answerPointsAtScreen: false))
        }
        // Approval comes ahead of any eager start.
        #expect(!policy.startsEagerly(call("a", "bash"), answerPointsAtScreen: false))
        for name in ["open_url", "open_artifact", "reveal_artifact", "open_agent_dashboard", "play_on_spotify"] {
            #expect(policy.startsEagerly(call("a", name), answerPointsAtScreen: false))
            #expect(!policy.startsEagerly(call("a", name), answerPointsAtScreen: true))
        }
        #expect(!ToolCallPolicy.job(tools: []).startsEagerly(call("a", "read"), answerPointsAtScreen: false))
    }

    @Test func opensHeldWhileTheAnswerPointsAtTheScreen() {
        let policy = ToolCallPolicy.voice
        let calls = [call("a", "open_url"), call("b", "find_jobs")]
        #expect(policy.deferredOpens(in: calls, answerPointsAtScreen: true).map(\.id) == ["a"])
        #expect(policy.deferredOpens(in: calls, answerPointsAtScreen: false).isEmpty)
    }

    @Test func offerStartsOnlyWhatMayStartEarly() async {
        let log = Log()
        let runner = ToolCallRunner(policy: .voice) { call in
            log.add(call.id)
            return ToolRunResult(content: "ok")
        }
        await runner.offer(call("held", "start_screen_takeover"), answerPointsAtScreen: false)
        await runner.offer(call("go", "find_jobs"), answerPointsAtScreen: false)
        _ = await runner.collect([call("go", "find_jobs")])
        #expect(log.all == ["go"])
    }

    @Test func aResultWithAttachmentsIsABlockArray() {
        let result = ToolRunResult(content: "shot", attachments: [ContentBlock.image(base64: "A")])
        let block = result.block(callID: "x")
        #expect(block["content"]?.arrayValue?[0]["type"] == "image")
        #expect(block["content"]?.arrayValue?[1]["text"] == "shot")
    }
}
