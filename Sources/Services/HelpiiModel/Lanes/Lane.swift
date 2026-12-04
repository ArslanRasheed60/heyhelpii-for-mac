import Foundation

/// One kind of model turn, with its own prompt, tools and limits.
public enum Lane: String, Sendable, Equatable, Hashable, CaseIterable, Codable {
    case voice
    case job
    case helpii
    case routineRun = "routine_run"
    case sweep
    case research
    case interview
    case relay
    case starterPlan = "starter_plan"
    case dictationCleanup = "dictation_cleanup"
    case labels
    case morningInvitation = "morning_invitation"
    case compaction
}

public enum LaneGroup: String, Sendable, CaseIterable, Codable {
    /// Spoken turns and drives.
    case voice
    /// Jobs, Helpiis and routine runs.
    case agents
    /// Sweeps, research, summaries, labels and the other one-request lanes.
    case background

    public var lanes: [Lane] {
        switch self {
        case .voice: return [.voice]
        case .agents: return [.job, .helpii, .routineRun]
        case .background: return Lane.allCases.filter { !LaneGroup.voice.lanes.contains($0) && !LaneGroup.agents.lanes.contains($0) }
        }
    }

    public static func of(_ lane: Lane) -> LaneGroup {
        allCases.first { $0.lanes.contains(lane) } ?? .background
    }

    public var title: String {
        switch self {
        case .voice: return "Voice"
        case .agents: return "Agents"
        case .background: return "Background tasks"
        }
    }

    /// The effort each part is built with, which the page marks as recommended.
    public var recommendedEffort: Effort {
        LaneBuilder.configuration(for: lanes[0]).effort
    }
}

/// The Models page's efforts for every lane, including those built without an environment. The app loads it at launch and after
/// each change on the page.
public enum LaneEffortOverrides {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var stored: [Lane: Effort] = [:]

    public static var current: [Lane: Effort] { lock.withLock { stored } }

    public static func load(from defaults: UserDefaults) {
        var environment = LaneEnvironment()
        environment.apply(defaults: defaults)
        lock.withLock { stored = environment.effortOverrides }
    }
}

/// Named limits.
public enum LaneLimits {
    public static let jobMaxTokens = 128_000
    public static let jobSteps = 120
    public static let jobWallSeconds: TimeInterval = 1_800
    public static let jobRequestTimeout: TimeInterval = 300

    // Voice lane.
    public static let voiceToolCallCap = ToolCallPolicy.consecutiveCallCap
    public static let voiceRequestTimeout: TimeInterval = 120  // ClaudeAPI request timeout
    /// This is the first-line patience of the narration loop.
    public static let voiceFirstTokenSeconds: TimeInterval = SpokenFillers.firstLinePatience
    /// Holds a capped tool loop plus its answer.
    public static let voiceSteps = 12
    public static let voiceMaxTokens = 32_000
    public static let voiceSearchesPerRequest = 3
    public static let voiceWallSeconds: TimeInterval = 300
    /// A safety net only: generous, so a long drive is not cut while the person watches it work.
    public static let driveSteps = 240
    public static let driveWallSeconds: TimeInterval = 1_800
    /// A drive returns one per step. Applied to every request of the voice thread, so the turn after a drive does not
    /// send them all again and every render of the thread agrees.
    public static let voiceResultScreenshotsKept = 3

    // Sweep and research keep today's step limit.
    public static let backgroundSteps = 24
    public static let backgroundWallSeconds: TimeInterval = 1_800
    public static let backgroundMaxTokens = 32_000
    public static let researchSearchBudget = BackgroundPrompts.searchBudget

    // No-tool lanes: one request each.
    public static let interviewMaxTokens = 16_000
    public static let interviewSteps = 2  // a line, then the skip tool's result
    public static let relayMaxTokens = 16_000
    public static let starterPlanMaxTokens = 16_000
    public static let dictationCleanupMaxTokens = 16_000
    public static let labelsMaxTokens = 16_000
    public static let morningInvitationMaxTokens = 16_000
    public static let compactionMaxTokens = 16_000
    public static let shortRequestTimeout: TimeInterval = 60
}

/// Everything a lane needs from the app. Off by default where the app must supply something.
public struct LaneEnvironment: Sendable, Equatable {
    public var assistantName: String
    public var hasPhotoProvider: Bool
    /// `helpii.screenDrawing.3dUnavailableBuild.v1` flips this off.
    public var canDraw3D: Bool
    /// A take-over is running, so `desktop_action` is offered.
    public var isTakeoverActive: Bool
    /// Off by default, and on only if the lessons feature ships.
    public var savesDrawings: Bool
    public var keepsScreensInHistory: Bool
    /// Is undecided, so plan mode. `HelpiiAgentHarnessNoteToolsOff` true forces plan mode anyway.
    public var jobProgress: JobProgressStyle
    /// `mac_step` needs a take-over controller. Without one the job gives a numbered list of clicks.
    public var offersMacStep: Bool
    public var effortOverrides: [Lane: Effort] = [:]
    /// Hosted search on this model. A rejected version falls back when the request is sent.
    public var webSearchEnabled: Bool
    /// Runs `eager_input_streaming` on client tools. Off only behind a proxy that rejects the field.
    public var eagerInputStreaming: Bool
    public var refusalFallback: RefusalFallback
    /// Off, the voice lane gets no offer and a start that drives at once.
    public var asksBeforeDriving: Bool = true
    /// Page reading and `mac_step` are called only from an `exec` program. Off, a job calls them directly.
    public var toolsThroughExec: Bool = true
    /// The app's own job tools (the research draft tool), offered directly in either mode.
    public var jobOwnTools: [ToolDefinition] = []
    /// The turn belongs to a job. A job shows its plan (`update_plan`, no `progress`); a turn with no job (a Helpii's)
    /// writes its live note.
    public var hasJob: Bool = true
    /// `HelpiiAgentHarnessNoteToolsOff`: a note is written with file tools instead of the note tools.
    public var noteToolsOff: Bool = false

    public init(
        assistantName: String = "Helpii", hasPhotoProvider: Bool = false, canDraw3D: Bool = true, isTakeoverActive: Bool = false,
        savesDrawings: Bool = false, keepsScreensInHistory: Bool = true, jobProgress: JobProgressStyle = .plan,
        offersMacStep: Bool = true, webSearchEnabled: Bool = true, eagerInputStreaming: Bool = true, refusalFallback: RefusalFallback = .serverDefault
    ) {
        self.assistantName = assistantName
        self.hasPhotoProvider = hasPhotoProvider
        self.canDraw3D = canDraw3D
        self.isTakeoverActive = isTakeoverActive
        self.savesDrawings = savesDrawings
        self.keepsScreensInHistory = keepsScreensInHistory
        self.jobProgress = jobProgress
        self.offersMacStep = offersMacStep
        self.webSearchEnabled = webSearchEnabled
        self.eagerInputStreaming = eagerInputStreaming
        self.refusalFallback = refusalFallback
    }
}

/// Defaults names of the lane settings and hidden features.
public enum ModelDefaultsKeys {
    public static let oneBrainModel = "HelpiiOneBrainModelKey"
    public static let keepsScreensInHistory = "HelpiiOneBrainKeepsScreensInHistory"
    public static let agentHarnessModel = "HelpiiAgentHarnessModel"
    public static let noteToolsOff = "HelpiiAgentHarnessNoteToolsOff"
    public static func chosenModel(_ provider: LLMProvider) -> String { "heyhelpii.llm.model." + provider.rawValue }
    /// Missing or empty means the chosen model.
    public static func groupModel(_ provider: LLMProvider, _ group: LaneGroup) -> String {
        "heyhelpii.llm.groupModel." + provider.rawValue + "." + group.rawValue
    }
    /// Missing means the part's own.
    public static func groupEffort(_ group: LaneGroup) -> String { "heyhelpii.llm.groupEffort." + group.rawValue }
    public static let savesDrawings = "HelpiiScreenDrawingSavesLessons"
    public static let liveNotesEnabled = "HelpiiLiveNotesEnabled"
}

extension LaneEnvironment {
    public mutating func apply(defaults: UserDefaults) {
        if defaults.object(forKey: ModelDefaultsKeys.keepsScreensInHistory) != nil {
            keepsScreensInHistory = defaults.bool(forKey: ModelDefaultsKeys.keepsScreensInHistory)
        }
        // The key only takes the note tools away; the note is then written with file tools.
        if defaults.bool(forKey: ModelDefaultsKeys.noteToolsOff) { noteToolsOff = true }
        for group in LaneGroup.allCases {
            guard let raw = defaults.string(forKey: ModelDefaultsKeys.groupEffort(group)), let effort = Effort(rawValue: raw) else { continue }
            for lane in group.lanes { effortOverrides[lane] = effort }
        }
    }
}

extension ModelRoster {
    /// Only an id the person actually chose counts, and `default` never names a model.
    ///
    /// The Developer overrides name Claude models, so they apply only while Anthropic is the provider.
    public mutating func apply(defaults: UserDefaults, provider: LLMProvider = .anthropic) {
        // A custom endpoint's model may be typed by hand, so it need not be in the list the server gave.
        if let chosen = defaults.string(forKey: ModelDefaultsKeys.chosenModel(provider)), !chosen.isEmpty,
            provider == .custom || discovered.isEmpty || discovered.contains(where: { $0.id == chosen })
        {
            defaultModelID = chosen
        }
        defer {
            for group in LaneGroup.allCases {
                guard let id = defaults.string(forKey: ModelDefaultsKeys.groupModel(provider, group)), !id.isEmpty,
                    discovered.isEmpty || discovered.contains(where: { $0.id == id })
                else { continue }
                for lane in group.lanes { laneOverrides[lane] = id }
            }
        }
        guard provider == .anthropic else { return }
        if let brain = defaults.string(forKey: ModelDefaultsKeys.oneBrainModel), brain.hasPrefix("claude-") { laneOverrides[.voice] = brain }
        if let harness = defaults.string(forKey: ModelDefaultsKeys.agentHarnessModel), harness.hasPrefix("claude-") {
            for lane in [Lane.job, .helpii, .routineRun] { laneOverrides[lane] = harness }
        }
    }
}

/// What a lane asks of a request.
public struct LaneConfiguration: Sendable, Equatable {
    public var lane: Lane
    public var system: String
    public var tools: [ToolDefinition]
    public var serverTools: [ServerTool]
    public var effort: Effort
    public var thinking: ThinkingMode
    public var maxTokens: Int
    public var stepLimit: Int?
    public var wallLimit: TimeInterval?
    public var toolCallCap: Int?
    public var webSearchBudget: WebSearchBudget?
    public var firstTokenTimeout: TimeInterval?
    public var requestTimeout: TimeInterval
    public var outputSchema: JSONValue?
    public var modelPreference: ModelPreference
    public var cachesThreadTail: Bool
    public var keepsPastScreens: Bool
    public var refusalFallback: RefusalFallback
    public var retryPolicy: RetryPolicy
    /// Screenshots kept in tool results, newest first; nil keeps every one. The voice lane sets `LaneLimits.voiceResultScreenshotsKept`.
    public var resultImagesKept: Int? = nil
    /// The words of the 80% wrap-up note. A drive's say to finish the screen work, not to file a report.
    public var wrapUpCopy: TurnBudget.WrapUpCopy = .job
    /// A first answer fetched ahead: the turn plays it instead of its first request.
    public var prefilledFirstResponse: PrefetchedResponse? = nil
    /// What an `exec` program may call (`tools.NAME`), beside `update_plan`. Empty where the lane has no `exec`.
    public var programTools: [ToolDefinition] = []

    /// A request for this lane on a discovered model.
    public func request(model: ModelInfo, thread: ConversationThread, toolChoice: ToolChoice = .auto) -> ModelRequest {
        var request = ModelRequest(
            model: model, system: system, thread: thread, tools: tools, serverTools: serverTools, maxTokens: maxTokens, effort: effort, thinking: thinking,
            toolChoice: toolChoice, outputSchema: outputSchema, cachesThreadTail: cachesThreadTail, keepsPastScreens: keepsPastScreens,
            refusalFallback: refusalFallback, requestTimeout: requestTimeout, firstTokenTimeout: firstTokenTimeout, retryPolicy: retryPolicy
        )
        request.resultImagesKept = resultImagesKept
        return request
    }

    public var toolNames: [String] {
        tools.map(\.name) + serverTools.map(\.name)
    }
}

public enum LaneBuilder {
    public static func configuration(for lane: Lane, environment: LaneEnvironment = LaneEnvironment()) -> LaneConfiguration {
        var configuration = builtConfiguration(for: lane, environment: environment)
        if let effort = environment.effortOverrides[lane] ?? LaneEffortOverrides.current[lane] { configuration.effort = effort }
        return configuration
    }

    private static func builtConfiguration(for lane: Lane, environment: LaneEnvironment) -> LaneConfiguration {
        switch lane {
        case .voice: return voice(environment)
        case .job: return jobLane(.job, system: JobPrompt.system(format: .report, progress: environment.jobProgress), environment)
        case .helpii:
            return jobLane(.helpii, system: JobPrompt.system(format: .reply, progress: environment.jobProgress) + "\n\n" + HelpiiPrompt.systemAddition, environment)
        case .routineRun: return jobLane(.routineRun, system: JobPrompt.system(format: .report, progress: environment.jobProgress), environment)
        case .sweep: return sweep(environment)
        case .research: return research(environment)
        case .interview:
            return small(
                .interview, system: InterviewPrompt.system, effort: .low, maxTokens: LaneLimits.interviewMaxTokens, steps: LaneLimits.interviewSteps,
                tools: [VoiceTools.skipOnboardingInterview], environment
            )
        case .relay:
            return small(.relay, system: RelayPrompt.system, effort: .low, maxTokens: LaneLimits.relayMaxTokens, environment)
        case .starterPlan:
            return small(
                .starterPlan, system: StarterPlanPrompt.system, effort: .medium, maxTokens: LaneLimits.starterPlanMaxTokens, schema: StarterPlanPrompt.outputSchema,
                environment
            )
        case .dictationCleanup:
            return small(
                .dictationCleanup, system: DictationCleanupPrompt.system, effort: .low, maxTokens: LaneLimits.dictationCleanupMaxTokens,
                schema: DictationCleanupPrompt.outputSchema, environment
            )
        case .labels:
            var configuration = small(
                .labels, system: LabelsPrompt.system, effort: .low, maxTokens: LaneLimits.labelsMaxTokens, schema: LabelsPrompt.outputSchema, environment
            )
            // Only a discovered model is used.
            configuration.modelPreference = .cheapestDiscovered(family: "haiku")
            return configuration
        case .morningInvitation:
            return small(.morningInvitation, system: MorningInvitation.system, effort: .low, maxTokens: LaneLimits.morningInvitationMaxTokens, environment)
        case .compaction:
            return small(.compaction, system: JobPrompt.compactionSystem, effort: .medium, maxTokens: LaneLimits.compactionMaxTokens, environment)
        }
    }

    private static func voice(_ environment: LaneEnvironment) -> LaneConfiguration {
        var tools = [
            VoiceTools.sessionsSpawn, VoiceTools.sessionsSend, VoiceTools.sessionsInterrupt, VoiceTools.sessionStatus, VoiceTools.sessionsYield, VoiceTools.viewImage, VoiceTools.sessionsAnswerRequest,
            VoiceTools.helpiiMemory, VoiceTools.helpiiArtifacts, VoiceTools.openArtifact, VoiceTools.revealArtifact, SharedTools.findJobs, VoiceTools.routines,
            VoiceTools.showResult, VoiceTools.saveMemory, VoiceTools.recall, VoiceTools.forgetMemory, VoiceTools.copyToClipboard, VoiceTools.insertText,
            VoiceTools.openURL, VoiceTools.captureScreen,
        ]
        // With asking off there is no card to offer, and a start drives at once.
        tools += environment.asksBeforeDriving
            ? [VoiceTools.offerScreenTakeover, VoiceTools.startScreenTakeover, VoiceTools.endScreenTakeover]
            : [VoiceTools.startScreenTakeoverWithoutAsking, VoiceTools.endScreenTakeover]
        tools.append(VoiceTools.openAgentDashboard)
        if environment.savesDrawings { tools.append(VoiceTools.saveDrawing) }
        if environment.isTakeoverActive { tools.append(VoiceTools.desktopAction) }
        if environment.hasPhotoProvider { tools.append(VoiceTools.imageSearch) }

        let options = VoicePromptOptions(
            assistantName: environment.assistantName, hasPhotoProvider: environment.hasPhotoProvider, canDraw3D: environment.canDraw3D,
            offersWebSearch: environment.webSearchEnabled, asksBeforeDriving: environment.asksBeforeDriving
        )
        var configuration = LaneConfiguration(
            lane: .voice, system: VoicePrompt.system(options), tools: withEager(tools, environment),
            serverTools: environment.webSearchEnabled ? [.webSearch(maxUses: LaneLimits.voiceSearchesPerRequest)] : [],
            effort: .low,
            thinking: .adaptive(display: nil), maxTokens: LaneLimits.voiceMaxTokens, stepLimit: LaneLimits.voiceSteps, wallLimit: LaneLimits.voiceWallSeconds,
            toolCallCap: LaneLimits.voiceToolCallCap, webSearchBudget: nil, firstTokenTimeout: LaneLimits.voiceFirstTokenSeconds,
            requestTimeout: LaneLimits.voiceRequestTimeout, outputSchema: nil, modelPreference: .userChoice, cachesThreadTail: true,
            keepsPastScreens: environment.keepsScreensInHistory, refusalFallback: environment.refusalFallback, retryPolicy: RetryPolicy(maxRetries: 1)
        )
        configuration.resultImagesKept = LaneLimits.voiceResultScreenshotsKept
        return configuration
    }

    /// `helpii` and `routine_run` take the same tools as `job`.
    private static func jobLane(_ lane: Lane, system: String, _ environment: LaneEnvironment) -> LaneConfiguration {
        var tools: [ToolDefinition]
        var programTools: [ToolDefinition] = []
        if environment.toolsThroughExec {
            // Page reading leaves the direct tools, and the device tool is offered only inside `exec`,
            // whose description lists them (page tools, the device tool, then the plan).
            let appTools = environment.offersMacStep ? [JobTools.macStep] : []
            programTools = [JobTools.fetchURL] + appTools
            tools = [
                JobTools.read, JobTools.write, JobTools.edit, JobTools.runCommand, JobTools.viewImage, JobTools.askUser,
                SharedTools.findJobs, SharedTools.readJob, JobTools.repeatThisJob,
            ]
            tools += progressTools(environment)
            tools += environment.jobOwnTools
            tools.append(JobTools.exec(pageTools: [JobTools.fetchURL], appTools: appTools, plan: environment.hasJob ? JobTools.updatePlan : nil))
        } else {
            tools = [
                JobTools.read, JobTools.write, JobTools.edit, JobTools.runCommand, JobTools.viewImage, JobTools.fetchURL, JobTools.askUser,
                SharedTools.findJobs, SharedTools.readJob, JobTools.repeatThisJob,
            ]
            if environment.offersMacStep { tools.append(JobTools.macStep) }
            tools += progressTools(environment)
            tools += environment.jobOwnTools
        }

        let budget = WebSearchBudget()
        var configuration = LaneConfiguration(
            lane: lane, system: system, tools: withEager(tools, environment),
            serverTools: environment.webSearchEnabled ? [.webSearch(maxUses: budget.hostedMaxUses)] : [],
            effort: .medium,
            thinking: .adaptive(display: "summarized"),  // Reasoning summary on
            maxTokens: LaneLimits.jobMaxTokens, stepLimit: LaneLimits.jobSteps, wallLimit: LaneLimits.jobWallSeconds, toolCallCap: nil,
            webSearchBudget: environment.webSearchEnabled ? budget : nil, firstTokenTimeout: nil, requestTimeout: LaneLimits.jobRequestTimeout, outputSchema: nil,
            modelPreference: .userChoice, cachesThreadTail: true, keepsPastScreens: true, refusalFallback: environment.refusalFallback, retryPolicy: RetryPolicy()
        )
        configuration.programTools = programTools
        return configuration
    }

    /// The tool set for a lane, with the app's context: a job gets `update_plan` and no `progress` (`planTool`,
    /// `noProgressTool`); a turn with no job gets the note tools and no `progress` while they are on (`noteTools`),
    /// else `progress`.
    static func progressTools(_ environment: LaneEnvironment) -> [ToolDefinition] {
        if environment.hasJob { return [JobTools.updatePlan] }
        if environment.jobProgress == .note && !environment.noteToolsOff { return JobTools.noteTools }
        return [JobTools.progress]
    }

    private static func sweep(_ environment: LaneEnvironment) -> LaneConfiguration {
        LaneConfiguration(
            lane: .sweep, system: BackgroundPrompts.sweep, tools: withEager([BackgroundTools.saveTaskSuggestions], environment),
            serverTools: [], effort: .medium, thinking: .adaptive(display: nil), maxTokens: LaneLimits.backgroundMaxTokens, stepLimit: LaneLimits.backgroundSteps,
            wallLimit: LaneLimits.backgroundWallSeconds, toolCallCap: nil, webSearchBudget: nil, firstTokenTimeout: nil, requestTimeout: LaneLimits.jobRequestTimeout,
            outputSchema: nil, modelPreference: .userChoice, cachesThreadTail: true, keepsPastScreens: true, refusalFallback: environment.refusalFallback,
            retryPolicy: RetryPolicy()
        )
    }

    private static func research(_ environment: LaneEnvironment) -> LaneConfiguration {
        let budget = WebSearchBudget(total: LaneLimits.researchSearchBudget, reservedForVerify: 0, perStep: 5)
        return LaneConfiguration(
            lane: .research, system: BackgroundPrompts.research(budget: budget.total), tools: withEager([BackgroundTools.saveResearchedSkillDraft], environment),
            serverTools: [.webSearch(maxUses: budget.hostedMaxUses), .webFetch(maxUses: nil)], effort: .medium, thinking: .adaptive(display: nil),
            maxTokens: LaneLimits.backgroundMaxTokens, stepLimit: LaneLimits.backgroundSteps, wallLimit: LaneLimits.backgroundWallSeconds, toolCallCap: nil,
            webSearchBudget: budget, firstTokenTimeout: nil, requestTimeout: LaneLimits.jobRequestTimeout, outputSchema: nil, modelPreference: .userChoice,
            cachesThreadTail: true, keepsPastScreens: true, refusalFallback: environment.refusalFallback, retryPolicy: RetryPolicy()
        )
    }

    private static func small(
        _ lane: Lane, system: String, effort: Effort, maxTokens: Int, steps: Int = 1, tools: [ToolDefinition] = [], schema: JSONValue? = nil, _ environment: LaneEnvironment
    ) -> LaneConfiguration {
        LaneConfiguration(
            lane: lane, system: system, tools: withEager(tools, environment), serverTools: [], effort: effort, thinking: .adaptive(display: nil), maxTokens: maxTokens,
            stepLimit: steps, wallLimit: LaneLimits.shortRequestTimeout * Double(steps), toolCallCap: nil, webSearchBudget: nil, firstTokenTimeout: nil,
            requestTimeout: LaneLimits.shortRequestTimeout, outputSchema: schema, modelPreference: .userChoice, cachesThreadTail: false, keepsPastScreens: true,
            refusalFallback: environment.refusalFallback, retryPolicy: RetryPolicy()
        )
    }

    private static func withEager(_ tools: [ToolDefinition], _ environment: LaneEnvironment) -> [ToolDefinition] {
        guard !environment.eagerInputStreaming else { return tools }
        return tools.map { tool in
            var changed = tool
            changed.eagerInputStreaming = false
            return changed
        }
    }
}
