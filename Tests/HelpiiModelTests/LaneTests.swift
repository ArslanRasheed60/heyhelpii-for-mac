import Foundation
import Testing
@testable import HelpiiModel

/// Each lane offers exactly its tools.
@Suite struct LaneToolSetTests {
    private func names(_ lane: Lane, _ environment: LaneEnvironment = LaneEnvironment()) -> Set<String> {
        Set(LaneBuilder.configuration(for: lane, environment: environment).toolNames)
    }

    private let voiceBase: Set<String> = [
        "web_search", "sessions_spawn", "sessions_send", "sessions_interrupt", "session_status", "sessions_yield", "view_image", "sessions_answer_request", "helpii_memory", "helpii_artifacts",
        "open_artifact", "reveal_artifact", "find_jobs", "routines", "show_result", "save_memory", "recall", "forget_memory", "copy_to_clipboard", "insert_text",
        "open_url", "capture_screen", "offer_screen_takeover", "start_screen_takeover", "end_screen_takeover",
        "open_agent_dashboard",
    ]

    /// Page reading and `mac_step` are offered only inside `exec`.
    private let jobBase: Set<String> = [
        // A job's turn has its plan and no `progress`.
        "read", "write", "edit", "bash", "view_image", "web_search", "ask_user", "update_plan", "find_jobs", "read_job",
        "repeat_this_job",
        "exec",
    ]
    private let jobProgramBase: Set<String> = ["fetch_url", "mac_step"]

    private func programNames(_ lane: Lane, _ environment: LaneEnvironment = LaneEnvironment()) -> Set<String> {
        Set(LaneBuilder.configuration(for: lane, environment: environment).programTools.map(\.name))
    }

    private let drawingTools: Set<String> = ["present_visual", "edit_visual", "show_screen_marks", "show_explanation_card", "show_3d_figure", "save_lesson", "desktop_action"]

    @Test func voice() {
        #expect(names(.voice) == voiceBase)
    }

    /// With Settings' "Ask before driving" off, the voice lane has no offer and its start drives at once, with `then`.
    @Test func askingOffLeavesOutTheOfferAndStartsAtOnce() {
        var environment = LaneEnvironment()
        environment.asksBeforeDriving = false
        #expect(names(.voice, environment) == voiceBase.subtracting(["offer_screen_takeover"]))
        let configuration = LaneBuilder.configuration(for: .voice, environment: environment)
        let start = configuration.tools.first { $0.name == "start_screen_takeover" }
        #expect(start?.description.contains("It starts at once, with no card") == true)
        #expect(start?.inputSchema["properties"]?["then"] != nil)
        #expect(configuration.system.contains("They turned off asking first"))
        #expect(!configuration.system.contains("offer_screen_takeover"))
        let asking = LaneBuilder.configuration(for: .voice)
        #expect(asking.tools.first { $0.name == "start_screen_takeover" }?.description == VoiceTools.startScreenTakeover.description)
        #expect(asking.system.contains("offer with offer_screen_takeover"))
    }

    @Test func desktopActionOnlyDuringATakeOver() {
        #expect(!names(.voice).contains("desktop_action"))
        #expect(names(.voice, LaneEnvironment(isTakeoverActive: true)) == voiceBase.union(["desktop_action"]))
    }

    @Test func voiceOptionalToolsFollowTheirFlags() {
        #expect(!names(.voice).contains("save_drawing"))
        #expect(names(.voice, LaneEnvironment(savesDrawings: true)).contains("save_drawing"))
    }

    @Test func jobLanesHaveNoDrawingToolsAndNoRoutinesTool() {
        for lane in [Lane.job, .helpii, .routineRun] {
            #expect(names(lane) == jobBase)
            #expect(programNames(lane) == jobProgramBase)
            #expect(names(lane).isDisjoint(with: drawingTools))
            #expect(!names(lane).contains("routines"))
        }
    }

    @Test func noteToolsJoinJobLanes() {
        var environment = LaneEnvironment()
        #expect(names(.job, environment) == jobBase)
        #expect(programNames(.job, environment) == jobProgramBase)
        // A turn with no job (a Helpii's) writes its note with the note tools, with no plan and no `progress`; with the
        // note tools off it has `progress`.
        environment.hasJob = false
        environment.jobProgress = .note
        let notes: Set<String> = ["note", "note_add", "note_replace", "note_remove", "note_tick", "note_answer"]
        #expect(names(.helpii, environment) == jobBase.subtracting(["update_plan"]).union(notes))
        environment.noteToolsOff = true
        #expect(names(.helpii, environment) == jobBase.subtracting(["update_plan"]).union(["progress"]))
        // Off, a job calls them directly, as before.
        environment = LaneEnvironment()
        environment.toolsThroughExec = false
        #expect(names(.job, environment) == jobBase.subtracting(["exec"]).union(jobProgramBase))
        #expect(programNames(.job, environment).isEmpty)
    }

    @Test func macStepCanGo() {
        #expect(!programNames(.job, LaneEnvironment(offersMacStep: false)).contains("mac_step"))
    }

    @Test func interviewHasOnlyTheSkipTool() {
        #expect(names(.interview) == ["skip_onboarding_interview"])
    }

    @Test func toolFreeLanes() {
        for lane in [Lane.relay, .starterPlan, .dictationCleanup, .labels, .morningInvitation, .compaction] {
            #expect(names(lane).isEmpty)
        }
    }

    @Test func sweepHasOnlyTheSaveTool() {
        #expect(names(.sweep) == ["save_task_suggestions"])
    }

    @Test func researchHasSearchFetchAndTheDraftTool() {
        #expect(names(.research) == ["save_researched_skill_draft", "web_search", "web_fetch"])
    }

    @Test func webSearchCanBeTurnedOff() {
        #expect(!names(.voice, LaneEnvironment(webSearchEnabled: false)).contains("web_search"))
        #expect(!names(.job, LaneEnvironment(webSearchEnabled: false)).contains("web_search"))
    }
}

@Suite struct LaneLimitTests {
    @Test func jobLimits() {
        for lane in [Lane.job, .helpii, .routineRun] {
            let configuration = LaneBuilder.configuration(for: lane)
            #expect(configuration.stepLimit == 120)
            #expect(configuration.wallLimit == 1_800)
            #expect(configuration.maxTokens == 128_000)
            #expect(configuration.effort == .medium)
            #expect(configuration.thinking == .adaptive(display: "summarized"))
            #expect(configuration.toolCallCap == nil)
            #expect(configuration.firstTokenTimeout == nil)
        }
    }

    @Test func voiceLimits() {
        let configuration = LaneBuilder.configuration(for: .voice)
        #expect(configuration.effort == .low)
        #expect(configuration.toolCallCap == 7)
        #expect(configuration.requestTimeout == 120)
        #expect(configuration.firstTokenTimeout != nil)
        #expect(configuration.keepsPastScreens)
    }

    @Test func jobSearchBudgetIsTenWithTwoReservedAndThreePerStep() {
        let budget = LaneBuilder.configuration(for: .job).webSearchBudget
        #expect(budget?.total == 10)
        #expect(budget?.reservedForVerify == 2)
        #expect(budget?.perStep == 3)
        #expect(LaneBuilder.configuration(for: .job).serverTools == [.webSearch(maxUses: 3)])
    }

    @Test func noToolLanesTakeOneRequestAndStructuredOnesAskForJSON() {
        for lane in [Lane.relay, .starterPlan, .dictationCleanup, .labels, .morningInvitation, .compaction] {
            #expect(LaneBuilder.configuration(for: lane).stepLimit == 1)
        }
        for lane in [Lane.starterPlan, .dictationCleanup, .labels] {
            #expect(LaneBuilder.configuration(for: lane).outputSchema != nil)
        }
        #expect(LaneBuilder.configuration(for: .relay).outputSchema == nil)
    }

    @Test func onlyLabelsPrefersACheapDiscoveredModel() {
        for lane in Lane.allCases {
            let expected: ModelPreference = lane == .labels ? .cheapestDiscovered(family: "haiku") : .userChoice
            #expect(LaneBuilder.configuration(for: lane).modelPreference == expected)
        }
    }

    // No forced tool_choice.
    @Test func noLaneForcesAToolAndNoneSendsSampling() {
        for lane in Lane.allCases {
            var thread = ConversationThread()
            thread.appendUser(text: "hi")
            let body = RequestComposer.body(for: LaneBuilder.configuration(for: lane).request(model: sampleModel(), thread: thread))
            let choice = body["tool_choice"]?["type"]?.stringValue
            #expect(choice != "any")
            #expect(choice != "tool")
            #expect(body["temperature"] == nil)
        }
    }

    @Test func eachLaneSystemIsByteStableAcrossBuilds() {
        for lane in Lane.allCases {
            #expect(LaneBuilder.configuration(for: lane).system == LaneBuilder.configuration(for: lane).system)
            #expect(!LaneBuilder.configuration(for: lane).system.isEmpty)
        }
        // A take-over adds a tool, not a change to the instructions.
        #expect(LaneBuilder.configuration(for: .voice).system == LaneBuilder.configuration(for: .voice, environment: LaneEnvironment(isTakeoverActive: true)).system)
    }

    @Test func eagerStreamingCanBeTurnedOffForAProxy() {
        let configuration = LaneBuilder.configuration(for: .voice, environment: LaneEnvironment(eagerInputStreaming: false))
        #expect(configuration.tools.allSatisfy { !$0.eagerInputStreaming })
        #expect(LaneBuilder.configuration(for: .voice).tools.allSatisfy { $0.eagerInputStreaming })
    }

    @Test func fileToolsAreStrictAndLargeInputsStream() {
        let tools = LaneBuilder.configuration(for: .job).tools
        let named = Dictionary(uniqueKeysWithValues: tools.map { ($0.name, $0) })
        #expect(named["read"]?.strict == true)
        #expect(named["bash"]?.strict == true)
        #expect(named["write"]?.strict == false)
        #expect(named["write"]?.eagerInputStreaming == true)
        #expect(named["edit"]?.eagerInputStreaming == true)
    }
}

@Suite(.serialized) struct DefaultsKeyTests {
    private func withDefaults(_ body: (UserDefaults) -> Void) {
        let name = "HelpiiModelTests-\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: name) else {
            Issue.record("no defaults suite")
            return
        }
        body(defaults)
        defaults.removePersistentDomain(forName: name)
    }

    @Test func missingKeysKeepTheDefaults() {
        withDefaults { defaults in
            var environment = LaneEnvironment()
            environment.apply(defaults: defaults)
            #expect(environment.keepsScreensInHistory)
        }
    }

    @Test func originalKeysApply() {
        withDefaults { defaults in
            defaults.set(false, forKey: "HelpiiOneBrainKeepsScreensInHistory")
            defaults.set(true, forKey: "HelpiiAgentHarnessNoteToolsOff")
            var environment = LaneEnvironment(jobProgress: .note)
            environment.apply(defaults: defaults)
            #expect(!environment.keepsScreensInHistory)
            // The key only takes the note tools away.
            #expect(environment.noteToolsOff && environment.jobProgress == .note)
            #expect(!LaneBuilder.configuration(for: .voice, environment: environment).keepsPastScreens)
        }
    }

    @Test func modelKeysOnlyOverrideWithClaudeModels() {
        withDefaults { defaults in
            var roster = ModelRoster(defaultModelID: "claude-sonnet-5-5")
            defaults.set("gpt-6.1-sol-ultrafast-medium", forKey: "HelpiiOneBrainModelKey")
            defaults.set("default", forKey: "HelpiiAgentHarnessModel")
            roster.apply(defaults: defaults)
            #expect(roster.laneOverrides.isEmpty)

            defaults.set("claude-opus-5-5", forKey: "HelpiiOneBrainModelKey")
            defaults.set("claude-haiku-5-5", forKey: "HelpiiAgentHarnessModel")
            roster.apply(defaults: defaults)
            #expect(roster.laneOverrides[.voice] == "claude-opus-5-5")
            #expect(roster.laneOverrides[.job] == "claude-haiku-5-5")
            #expect(roster.laneOverrides[.routineRun] == "claude-haiku-5-5")
            #expect(roster.laneOverrides[.relay] == nil)
        }
    }
}

@Suite struct BudgetTests {
    // At 80% of steps one wrap-up message is added: before request n + 1 once n >= ceil(0.8 * steps).
    @Test func wrapUpArrivesOnceAtEightyPercentOfSteps() {
        var budget = TurnBudget(stepLimit: 120, wallLimit: nil)
        var wrapUps: [Int] = []
        for step in 0..<120 {
            if case .proceedWithWrapUp = budget.beginStep(elapsed: 0) { wrapUps.append(step) }
        }
        #expect(wrapUps == [96])
    }

    // A drive's wrap-up speaks of the screen and the take-over's end, not of a report, and its limit tells the next
    // turn the screen is theirs.
    @Test func aDriveWrapUpSaysToFinishOnScreenAndEndTheTakeOver() {
        var budget = TurnBudget(stepLimit: 10, wallLimit: 100, copy: .drive)
        for _ in 0..<8 { #expect(budget.beginStep(elapsed: 0) == .proceed) }
        // Step and time both at 80% on the same request: one note carrying both.
        guard case .proceedWithWrapUp(let note) = budget.beginStep(elapsed: 90) else {
            Issue.record("expected the drive's wrap-up")
            return
        }
        #expect(note.text.contains("8 of 10 screen steps for this drive"))
        #expect(note.text.contains("end_screen_takeover"))
        #expect(note.text.contains("time for this drive"))
        #expect(!note.text.contains("required format"))
        // Helpii has just asked "Want me to keep going?"; a yes carries on through start (rule c, no card), never a new
        // offer.
        let limit = TurnLimitCopy.driveLine(for: .overStepLimit(limit: 10)) ?? ""
        #expect(limit.contains("screen is theirs again"))
        #expect(limit.contains("call start_screen_takeover with the goal"))
        #expect(limit.contains("Do not call offer_screen_takeover"))
        #expect(limit.contains("within thirty minutes"))  // A yes lasts 30 minutes
        #expect(TurnLimitCopy.driveLine(for: .overWallLimit(seconds: 60))?.contains("call start_screen_takeover with the goal") == true)
        #expect(TurnLimitCopy.driveLine(for: .truncated) == TurnLimitCopy.line(for: .truncated))
        #expect(LaneLimits.driveSteps >= 200)
    }

    /// A job that keeps going in segments is never told to wrap up; the limit still ends the segment.
    @Test func aJobThatKeepsGoingIsNeverToldToWrapUp() {
        var budget = TurnBudget(stepLimit: 120, wallLimit: 1_800, copy: .keepsGoing)
        for step in 0..<120 {
            #expect(budget.beginStep(elapsed: Double(step) * 14) == .proceed, "step \(step)")
        }
        #expect(budget.beginStep(elapsed: 0) == .overStepLimit(limit: 120))
        var timed = TurnBudget(stepLimit: nil, wallLimit: 1_800, copy: .keepsGoing)
        #expect(timed.beginStep(elapsed: 1_500) == .proceed)
        #expect(timed.beginStep(elapsed: 1_800) == .overWallLimit(seconds: 1_800))
    }

    @Test func overTheStepLimitStops() {
        var budget = TurnBudget(stepLimit: 2, wallLimit: nil)
        _ = budget.beginStep(elapsed: 0)
        _ = budget.beginStep(elapsed: 0)
        #expect(budget.beginStep(elapsed: 0) == .overStepLimit(limit: 2))
    }

    @Test func wrapUpArrivesOnceAtEightyPercentOfTimeAndTheWallStops() {
        var budget = TurnBudget(stepLimit: nil, wallLimit: 1_800)
        #expect(budget.beginStep(elapsed: 1_439) == .proceed)
        guard case .proceedWithWrapUp(let note) = budget.beginStep(elapsed: 1_440) else {
            Issue.record("expected the wrap-up at 80%")
            return
        }
        #expect(note.text.contains("80%"))
        #expect(budget.beginStep(elapsed: 1_500) == .proceed)
        #expect(budget.beginStep(elapsed: 1_800) == .overWallLimit(seconds: 1_800))
    }

    // Per step first, then total, then the find reserve.
    @Test func searchBudgetChecksStepTotalThenReserve() {
        var budget = WebSearchBudget()
        #expect(budget.admit(purpose: .find) == nil)
        #expect(budget.admit(purpose: .find) == nil)
        #expect(budget.admit(purpose: .find) == nil)
        #expect(budget.admit(purpose: .find)?.contains("3 searches in one step") == true)

        budget.beginStep()
        for _ in 0..<3 { #expect(budget.admit(purpose: .find) == nil) }
        budget.beginStep()
        for _ in 0..<2 { #expect(budget.admit(purpose: .find) == nil) }
        #expect(budget.used == 8)

        // The last two are for verifying only.
        #expect(budget.admit(purpose: .find)?.contains("No find searches left") == true)
        #expect(budget.admit(purpose: .verify) == nil)
        #expect(budget.admit(purpose: .verify)?.contains("3 searches in one step") == true)
        budget.beginStep()
        #expect(budget.admit(purpose: .verify) == nil)
        #expect(budget.used == 10)
        budget.beginStep()
        #expect(budget.admit(purpose: .verify)?.contains("whole search budget (10 of 10)") == true)
    }

    @Test func hostedSearchMaxUsesShrinksOnlyNearTheEnd() {
        var budget = WebSearchBudget()
        #expect(budget.hostedMaxUses == 3)
        budget.recordHostedSearches(7)
        #expect(budget.hostedMaxUses == 3)
        budget.recordHostedSearches(1)
        #expect(budget.hostedMaxUses == 2)
        #expect(budget.verifyOnlyNote != nil)
        budget.recordHostedSearches(2)
        #expect(budget.hostedMaxUses == nil)
        #expect(budget.verifyOnlyNote == nil)
    }

    @Test func hostedSearchesAreCountedFromBlocks() {
        let blocks: [JSONValue] = [
            ["type": "server_tool_use", "name": "web_search"], ["type": "server_tool_use", "name": "web_fetch"], ["type": "text", "text": "x"],
            ["type": "server_tool_use", "name": "web_search"],
        ]
        #expect(WebSearchBudget.hostedSearchCount(in: blocks) == 2)
    }

    // Fixed lists and round-robin by one counter.
    @Test func fillersRoundRobin() {
        #expect(SpokenFillers.firstLineWait == 1.4)
        #expect(SpokenFillers.waiting == ["One sec.", "Sure, one sec.", "Mm, let me see.", "Okay."])
        #expect(SpokenFillers.webSearch == ["Let me look that up.", "Let me check online.", "Let me search for that."])
        #expect(SpokenFillers.pacing == "Almost there.")

        var fillers = SpokenFillers()
        #expect(fillers.next(searchingTheWeb: false) == "One sec.")
        #expect(fillers.next(searchingTheWeb: false) == "Sure, one sec.")
        #expect(fillers.next(searchingTheWeb: true) == "Let me search for that.")
        #expect(fillers.next(searchingTheWeb: false) == "Okay.")
        #expect(fillers.next(searchingTheWeb: false) == "One sec.")
    }

    @Test func preambleRule() {
        #expect(ToolPreamble.rule(drawingMode: true, secondsSinceDelegation: 10, turnCounter: 2) == .none)
        #expect(ToolPreamble.rule(drawingMode: false, secondsSinceDelegation: nil, turnCounter: 0) == .warmBeat)
        #expect(ToolPreamble.rule(drawingMode: false, secondsSinceDelegation: 600, turnCounter: 0) == .warmBeat)
        #expect(ToolPreamble.rule(drawingMode: false, secondsSinceDelegation: 599, turnCounter: 0) == .none)
        #expect(ToolPreamble.rule(drawingMode: false, secondsSinceDelegation: 599, turnCounter: 1) == .none)
        #expect(ToolPreamble.rule(drawingMode: false, secondsSinceDelegation: 599, turnCounter: 2) == .word("One sec."))
        #expect(ToolPreamble.rule(drawingMode: false, secondsSinceDelegation: 599, turnCounter: 5) == .word("Mm-hm."))
    }
}

@Suite struct DeveloperThreadModelTests {
    @Test func aConversationsModelAndEffortComeFromDefaults() throws {
        let suite = "heyhelpii.tests.devmodel.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = sampleModel()
        #expect(DeveloperThreadModel.modelKey(thread: "t1") == "helpii.developerChat.model.v1.local.t1")
        #expect(DeveloperThreadModel.model(thread: "t1", defaults: defaults, available: [model]) == nil)
        defaults.set(model.id, forKey: DeveloperThreadModel.modelKey(thread: "t1"))
        defaults.set("HIGH", forKey: DeveloperThreadModel.effortKey(thread: "t1"))
        #expect(DeveloperThreadModel.model(thread: "t1", defaults: defaults, available: [model]) == model)
        #expect(DeveloperThreadModel.effort(thread: "t1", defaults: defaults) == .high)
        #expect(DeveloperThreadModel.model(thread: "t2", defaults: defaults, available: [model]) == nil)
        defaults.set("not-a-model", forKey: DeveloperThreadModel.modelKey(thread: "t1"))
        #expect(DeveloperThreadModel.model(thread: "t1", defaults: defaults, available: [model]) == nil)
    }
}
