import Foundation

/// Exact numbers of the job domain.
public enum JobLimits {
    public static let idLength = 10
    public static let fallbackTitleLimit = 48
    public static let fallbackTitleCut = 46
    public static let slugStopLength = 40
    public static let promptCap = 2000
    public static let replyCap = 1200
    public static let runSummaryCap = 400
    public static let retentionThreshold = 80
    public static let sameThreadResumeWindow: TimeInterval = 86_400
    public static let stepCap = 160
    public static let stepPageCap = 600
    public static let stepNeedleCap = 200
    public static let workingDirectoryCacheSeconds: TimeInterval = 5
}

/// Each is a file name in `JobDocumentStore`.
public enum JobKeys {
    public static let jobs = "helpii.jobs.v1"
    public static let learnedHowTos = "helpii.jobs.learnedHowTos.v1"
    public static let pendingRequests = "helpii.agent.pendingRequests.v1"
    public static let standingContext = "helpii.codexAgent.standingContextCarried.v1"
    public static let threadsStartedWithInstructions = "helpii.codexAgent.threadsStartedWithInstructions.v2"
    public static let roster = "helpii.roster.v1"
    public static let starterCastUnlocked = "helpii.starterCast.unlockedByOnboarding.v1"
    public static let turnCosts = "helpii.debug.agentTurnCosts.v1"
    public static let reportsBackfilledPrefix = "helpii.work.reportsBackfilled.v2."
    public static let runningTurns = "helpii.helpiis.runningTurns.v1"
}

/// JSON keys equal the field names.
public struct HelpiiJob: Codable, Equatable, Identifiable, Sendable {
    public enum Outcome: String, Codable, CaseIterable, Sendable {
        case working, done, failed, stopped
    }

    public struct Run: Codable, Equatable, Sendable {
        public var threadID: String?
        public var startedAt: Date
        public var ask: String
        public var finishedAt: Date?
        public var outcome: Outcome
        public var summary: String?

        public init(threadID: String? = nil, startedAt: Date, ask: String, finishedAt: Date? = nil, outcome: Outcome = .working, summary: String? = nil) {
            self.threadID = threadID
            self.startedAt = startedAt
            self.ask = String(ask.prefix(JobLimits.promptCap))
            self.finishedAt = finishedAt
            self.outcome = outcome
            self.summary = summary
        }
    }

    public var id: String
    public var title: String
    public var prompt: String
    public var threadID: String?
    public var folderPath: String
    public var createdAt: Date
    public var finishedAt: Date?
    public var outcome: Outcome
    public var summary: String?
    public var replyText: String?
    public var artifactEntries: [String]
    public var latestReplyArtifactEntries: [String]?
    public var isSeen: Bool
    public var isDismissed: Bool
    public var followedUpOnLaterDay: Bool?
    public var isArchived: Bool?
    public var cloudColorName: String?
    public var suggestionCardID: UUID?
    public var nickname: String?
    public var runs: [Run]?
    public var waitingStep: HelpiiJobUserStep?
    public var answer: HelpiiAnswer?

    public init(
        id: String,
        title: String,
        prompt: String,
        threadID: String? = nil,
        folderPath: String,
        createdAt: Date,
        finishedAt: Date? = nil,
        outcome: Outcome = .working,
        summary: String? = nil,
        replyText: String? = nil,
        artifactEntries: [String] = [],
        latestReplyArtifactEntries: [String]? = nil,
        isSeen: Bool = false,
        isDismissed: Bool = false,
        followedUpOnLaterDay: Bool? = nil,
        isArchived: Bool? = nil,
        cloudColorName: String? = nil,
        suggestionCardID: UUID? = nil,
        nickname: String? = nil,
        runs: [Run]? = nil,
        waitingStep: HelpiiJobUserStep? = nil,
        answer: HelpiiAnswer? = nil
    ) {
        self.id = id
        self.title = title
        self.prompt = prompt
        self.threadID = threadID
        self.folderPath = folderPath
        self.createdAt = createdAt
        self.finishedAt = finishedAt
        self.outcome = outcome
        self.summary = summary
        self.replyText = replyText
        self.artifactEntries = artifactEntries
        self.latestReplyArtifactEntries = latestReplyArtifactEntries
        self.isSeen = isSeen
        self.isDismissed = isDismissed
        self.followedUpOnLaterDay = followedUpOnLaterDay
        self.isArchived = isArchived
        self.cloudColorName = cloudColorName
        self.suggestionCardID = suggestionCardID
        self.nickname = nickname
        self.runs = runs
        self.waitingStep = waitingStep
        self.answer = answer
    }

    /// nickname when non-empty after trim, else title.
    public var displayName: String {
        JobText.nonEmpty(nickname) ?? title
    }

    public var isOffered: Bool {
        suggestionCardID != nil && threadID == nil
    }

    /// Last activity date used by WORK.md and find_jobs: finished, else last run start, else created.
    public var lastActive: Date {
        finishedAt ?? runs?.last?.startedAt ?? createdAt
    }

    public var latestAsk: String {
        runs?.last?.ask ?? prompt
    }
}

/// Coding keys equal field names.
public struct HelpiiJobUserStep: Codable, Equatable, Sendable {
    public var step: String
    public var page: String?
    public var doneWhenURLContains: String?
    public var askedAt: Date

    public init(step: String, page: String? = nil, doneWhenURLContains: String? = nil, askedAt: Date) {
        self.step = step
        self.page = page
        self.doneWhenURLContains = doneWhenURLContains
        self.askedAt = askedAt
    }
}

public enum HelpiiJobRailPhase: String, Codable, CaseIterable, Sendable {
    case queued, working, needsYou, done, failed, stopped
}

/// The value is `targetThreadID` nil and `newRunFollowsThreadID` nil for a brand new thread.
public struct HelpiiJobMessageRoute: Equatable, Sendable {
    public var targetThreadID: String?
    public var newRunFollowsThreadID: String?
    public var resumesFinishedRun: Bool

    public init(targetThreadID: String?, newRunFollowsThreadID: String? = nil, resumesFinishedRun: Bool = false) {
        self.targetThreadID = targetThreadID
        self.newRunFollowsThreadID = newRunFollowsThreadID
        self.resumesFinishedRun = resumesFinishedRun
    }
}

/// `cloudColorName` values.
public enum HelpiiCloudColor: String, CaseIterable, Codable, Sendable {
    case red, blue, yellow, green

    public static let fallback = HelpiiCloudColor.blue
}

/// Symbols in the same order.
public enum HelpiiJobKind: String, Codable, CaseIterable, Sendable {
    case pdf, document, sheet, slides, image, video, page, code, message, research

    public var symbolName: String {
        switch self {
        case .pdf: "doc.richtext.fill"
        case .document: "doc.text.fill"
        case .sheet: "tablecells.fill"
        case .slides: "rectangle.on.rectangle.angled.fill"
        case .image: "photo.fill"
        case .video: "play.rectangle.fill"
        case .page: "globe"
        case .code: "chevron.left.forwardslash.chevron.right"
        case .message: "paperplane.fill"
        case .research: "magnifyingglass"
        }
    }

    private static let extensionMap: [(Set<String>, HelpiiJobKind)] = [
        (["pdf"], .pdf),
        (["doc", "docx", "md", "txt", "rtf", "pages"], .document),
        (["xls", "xlsx", "csv", "numbers", "tsv"], .sheet),
        (["ppt", "pptx", "key"], .slides),
        (["png", "jpg", "jpeg", "gif", "heic", "webp", "svg"], .image),
        (["mp4", "mov", "m4v", "webm", "mkv", "avi"], .video),
        (["html", "htm"], .page),
        (["swift", "py", "js", "ts", "tsx", "json", "sh", "rb", "go", "rs", "app"], .code),
    ]

    private static let textRules: [([String], HelpiiJobKind)] = [
        (["pdf"], .pdf),
        (["spreadsheet", "sheet", "csv", "table"], .sheet),
        (["slide", "deck", "presentation"], .slides),
        (["website", "landing page", "web page", "site"], .page),
        (["video", "clip", "reel", "movie"], .video),
        (["image", "logo", "photo", "picture", "poster"], .image),
        (["code", "script", "app", "bug", "repo"], .code),
        (["message", "email", "text ", "whatsapp", "reply", "send"], .message),
        (["doc", "essay", "report", "write", "draft", "notes"], .document),
    ]

    public static func classify(artifact: String?, prompt: String, title: String) -> HelpiiJobKind {
        if let artifact {
            let lowered = artifact.lowercased()
            if lowered.hasPrefix("http://") || lowered.hasPrefix("https://") { return .page }
            let ext = (lowered as NSString).pathExtension
            return extensionMap.first { $0.0.contains(ext) }?.1 ?? .document
        }
        let text = (prompt + " " + title).lowercased()
        for (words, kind) in textRules where words.contains(where: text.contains) {
            return kind
        }
        return .research
    }
}
