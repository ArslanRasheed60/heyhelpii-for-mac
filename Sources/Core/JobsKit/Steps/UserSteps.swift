import Foundation

/// `<WAIT_FOR>` payloads and the two ways a step continues.
public enum UserSteps {
    /// JSON with capped fields; unparseable text becomes the step alone.
    public static func parse(_ raw: String?, now: Date) -> HelpiiJobUserStep? {
        guard let raw else { return nil }
        let text = JobText.trimmed(raw)
        guard !text.isEmpty else { return nil }
        guard let d = JobText.jsonObject(text) as? [String: Any] else {
            return HelpiiJobUserStep(step: JobText.capped(text, JobLimits.stepCap), askedAt: now)
        }
        func field(_ key: String, _ cap: Int) -> String? {
            JobText.nonEmpty(d[key] as? String).map { JobText.capped($0, cap) }
        }
        guard let step = field("step", JobLimits.stepCap) else { return nil }
        return HelpiiJobUserStep(step: step, page: field("page", JobLimits.stepPageCap), doneWhenURLContains: field("done_when_url_contains", JobLimits.stepNeedleCap), askedAt: now)
    }

    public enum Continuation: Equatable, Sendable {
        case button
        case browser(url: String)
    }

    /// The ask shown on the new run.
    public static func visibleAsk(step: String) -> String {
        "Done: \(step)"
    }

    public static func modelNote(step: String, continuation: Continuation) -> String {
        switch continuation {
        case .button:
            "The user pressed I'm done on the step you gave them: \"\(step)\". Confirm it actually went through, then carry on."
        case .browser(let url):
            "HeyHelpii saw the user's browser arrive at \(url), which is what you said marks this step as done: \"\(step)\". Look at the page to confirm it went through; if it did not, tell them what is left."
        }
    }
}

/// What continuing a waiting step sends. The app routes it (`JobRouting`) and calls `beginNewRun`.
public struct UserStepContinuation: Equatable, Sendable {
    public var jobID: String
    public var visibleAsk: String
    public var modelNote: String

    public init?(job: HelpiiJob, via continuation: UserSteps.Continuation) {
        guard let step = job.waitingStep else { return nil }
        jobID = job.id
        visibleAsk = UserSteps.visibleAsk(step: step.step)
        modelNote = UserSteps.modelNote(step: step.step, continuation: continuation)
    }
}

/// A browser address became the target after being seen elsewhere.
public struct StepWatcherFire: Equatable, Sendable {
    public var jobID: String
    public var url: String
}

/// The pure part of the job step watcher.
public struct StepWatcherState: Equatable, Sendable {
    public static let tickInterval: TimeInterval = 2.5
    public static let tickTolerance: TimeInterval = 0.5
    public static let maximumStepAge: TimeInterval = 21_600

    public private(set) var jobIDsSeenNotDone: Set<String> = []
    public private(set) var jobIDsContinued: Set<String> = []

    public init() {}

    public func isWatchable(_ job: HelpiiJob, now: Date) -> Bool {
        guard !job.isDismissed, let step = job.waitingStep, step.doneWhenURLContains != nil else { return false }
        return now.timeIntervalSince(step.askedAt) < Self.maximumStepAge && !jobIDsContinued.contains(job.id)
    }

    public func watchableJobs(in jobs: [HelpiiJob], now: Date) -> [HelpiiJob] {
        jobs.filter { isWatchable($0, now: now) }
    }

    /// `url` is the frontmost known browser's address, nil when none is readable.
    public mutating func tick(jobs: [HelpiiJob], url: String?, now: Date) -> [StepWatcherFire] {
        guard let url else { return [] }
        let lowered = url.lowercased()
        var fires: [StepWatcherFire] = []
        for job in watchableJobs(in: jobs, now: now) {
            guard let needle = job.waitingStep?.doneWhenURLContains?.lowercased() else { continue }
            if !lowered.contains(needle) {
                jobIDsSeenNotDone.insert(job.id)
            } else if jobIDsSeenNotDone.contains(job.id) {
                jobIDsContinued.insert(job.id)
                fires.append(StepWatcherFire(jobID: job.id, url: url))
            }
        }
        return fires
    }

    /// A new step on the same job must be watched from scratch. The app calls this when a job gets a new step.
    public mutating func forget(jobID: String) {
        jobIDsSeenNotDone.remove(jobID)
        jobIDsContinued.remove(jobID)
    }
}

/// The app supplies this: frontmost app, known browser check and URL read use Accessibility, so it stays out of this
/// package.
public protocol FrontmostBrowserReading: Sendable {
    func frontmostBrowserURL() -> String?
}

/// Runs the repeating timer only while watchable jobs exist.
@MainActor
public final class JobStepWatcher {
    public var onStepDone: ((_ jobID: String, _ url: String) -> Void)?
    public private(set) var state = StepWatcherState()
    private var jobs: [HelpiiJob] = []
    private var timer: Timer?
    private let browser: any FrontmostBrowserReading
    private let now: @Sendable () -> Date

    public init(browser: any FrontmostBrowserReading, now: @escaping @Sendable () -> Date = { Date() }) {
        self.browser = browser
        self.now = now
    }

    public var isTimerRunning: Bool { timer != nil }

    /// Called after every job save.
    public func refresh(jobs: [HelpiiJob]) {
        self.jobs = jobs
        guard !state.watchableJobs(in: jobs, now: now()).isEmpty else {
            stop()
            return
        }
        guard timer == nil else { return }
        let timer = Timer(timeInterval: StepWatcherState.tickInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        timer.tolerance = StepWatcherState.tickTolerance
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    public func stop() {
        timer?.invalidate()
        timer = nil
    }

    public func tick() {
        for fire in state.tick(jobs: jobs, url: browser.frontmostBrowserURL(), now: now()) {
            onStepDone?(fire.jobID, fire.url)
        }
        refresh(jobs: jobs)
    }

    public func forget(jobID: String) {
        state.forget(jobID: jobID)
    }
}
