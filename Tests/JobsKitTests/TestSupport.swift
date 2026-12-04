import Foundation
@testable import JobsKit

let referenceDate = Date(timeIntervalSince1970: 1_790_000_000)
let utc = TimeZone(identifier: "UTC")!

func utcCalendar() -> Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = utc
    return calendar
}

func testEnvironment(now: Date = referenceDate, uuid: UUID = UUID(uuidString: "ABCDEF01-2345-6789-ABCD-EF0123456789")!, index: Int = 0) -> JobEnvironment {
    JobEnvironment(now: { now }, makeUUID: { uuid }, randomIndex: { min(index, $0 - 1) }, randomUnit: { 0.5 }, calendar: utcCalendar(), timeZone: utc)
}

final class TestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Date
    private var counter = 0
    init(_ value: Date = referenceDate) { self.value = value }
    var now: Date { lock.withLock { value } }
    func advance(_ seconds: TimeInterval) { lock.withLock { value += seconds } }
    func nextUUID() -> UUID {
        lock.withLock {
            counter += 1
            return UUID(uuidString: String(format: "%08X-0000-0000-0000-000000000000", counter))!
        }
    }
}

func environment(clock: TestClock) -> JobEnvironment {
    JobEnvironment(now: { clock.now }, makeUUID: { clock.nextUUID() }, randomIndex: { _ in 0 }, randomUnit: { 0.5 }, calendar: utcCalendar(), timeZone: utc)
}

func sampleJob(id: String = "aaaaaaaaaa", title: String = "Sample", prompt: String = "Do the thing", createdAt: Date = referenceDate, folder: String = "/root/jobs/sample-aaaaaaaaaa") -> HelpiiJob {
    HelpiiJob(id: id, title: title, prompt: prompt, folderPath: folder, createdAt: createdAt, runs: [HelpiiJob.Run(startedAt: createdAt, ask: prompt)])
}

@MainActor
struct StoreFixture {
    let files = InMemoryJobFileAccess()
    let clock = TestClock()
    let documents: JobDocumentStore
    let root: JobRootResolver
    let work: WorkFolderFiles
    let store: HelpiiJobStore

    init(ownerUserID: String? = "local-user") {
        documents = JobDocumentStore(directory: "/support/JobState", files: files)
        let clock = clock
        root = JobRootResolver(paths: JobPaths(support: "/support"), files: files, now: { clock.now })
        work = WorkFolderFiles(files: files, ownerUserID: ownerUserID, timeZone: utc)
        store = HelpiiJobStore(documents: documents, root: root, environment: environment(clock: clock), workFolder: work, learnedHowTos: LearnedHowToStore(documents: documents))
    }
}
