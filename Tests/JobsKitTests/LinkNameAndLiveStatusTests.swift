import Foundation
import Testing
@testable import JobsKit

@Suite struct HelpiiLinkNameTests {
    private func name(_ url: String) -> HelpiiLinkName? { HelpiiLinkName(urlString: url) }

    @Test func hostTableFromTheContract() {
        #expect(name("https://docs.google.com/spreadsheets/d/x")?.thing == "Google Sheet")
        #expect(name("https://github.com/o/r/pull/3")?.thing == "pull request")
        #expect(name("https://github.com/o/r")?.thing == "GitHub repo")
        #expect(name("https://github.com/o")?.thing == nil)
        #expect(name("https://youtu.be/abc")?.thing == "YouTube video")
        #expect(name("https://demo.vercel.app/")?.thing == "website")
        #expect(name("https://linear.app/t/issue/A-1")?.thing == "Linear issue")
    }

    @Test func pathTableUsesTheSiteName() {
        #expect(name("https://www.amazon.co.uk/dp/B0")?.thing == "Amazon product")
        #expect(name("https://www.ebay.com/itm/1")?.thing == "eBay product")
        #expect(name("https://www.airbnb.com/rooms/1")?.thing == "Airbnb listing")
        #expect(name("https://example.com/x?q=a")?.thing == "Example search")
    }

    @Test func copyFollowsTheName() {
        #expect(name("https://example.com/a")?.readyTitle == "Your Example link is ready")
        #expect(name("https://example.com/a")?.buttonTitle == "Open link")
        #expect(name("https://example.com/a")?.chipTitle == "Example")
        #expect(name("https://github.com/o/r")?.readyTitle == "Your GitHub repo is ready")
        #expect(name("https://github.com/o/r")?.buttonTitle == "Open repo")
        #expect(name("https://github.com/o/r/pull/3")?.buttonTitle == "Open PR")
        #expect(name("not a url") == nil)
    }
}

@Suite struct HelpiiAppLiveStatusTests {
    private let job = sampleJob()

    private func status(_ change: (inout JobTaskSnapshot) -> Void) -> HelpiiAppLiveStatus {
        var task = JobTaskSnapshot(jobIdentifier: job.id, threadID: "t", lifecycle: .running)
        change(&task)
        return HelpiiAppLiveStatus(job: job, task: task)
    }

    @Test func linesFromTheBuilder() {
        #expect(HelpiiAppLiveStatus(job: job, task: nil).phase == .idle)
        #expect(status { $0.pendingComputerUseRequest = "x" }.line == "I need a yes to use your Mac")
        #expect(status { $0.requiresExtraEffortApproval = true }.line == "I need your OK to keep going")
        #expect(status { _ in }.line == "Working on it")
        #expect(status { $0.lifecycle = .interrupted }.line == "Stopped before I finished")
        #expect(status { $0.lifecycle = .failed }.line == "Something went wrong")
        #expect(status { $0.lifecycle = .failed }.phase == .failed)
    }

    @Test func homeStatusCountsHelpiisAndJobsTogether() {
        typealias E = HomeStatusCount.Entry
        let none = HomeStatusCount.counts(helpiis: [], jobs: [])
        #expect(none.working == 0)
        #expect(none.needsYou == 0)

        let mixed = HomeStatusCount.counts(
            helpiis: [E(phase: .working), E(phase: .needsYou), E(phase: .done), E(phase: .done, isPresentingReport: true)],
            jobs: [E(phase: .queued), E(phase: .working), E(phase: .needsYou), E(phase: .needsYou), E(phase: .failed), E(phase: .stopped), E(phase: .done)])
        #expect(mixed.working == 4)  // one Helpii working, one reporting, one job queued, one working
        #expect(mixed.needsYou == 3)

        let reporting = HomeStatusCount.counts(helpiis: [], jobs: [E(phase: .done, isPresentingReport: true), E(phase: .failed, isPresentingReport: true)])
        #expect(reporting.working == 1)
        #expect(reporting.needsYou == 0)
    }
}
