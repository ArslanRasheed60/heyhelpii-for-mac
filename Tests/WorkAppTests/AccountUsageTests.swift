import Foundation
import SettingsKit
import Testing
@testable import WorkApp

@Suite struct AccountUsageTests {
    @Test func runsAndMessagesAreCountedBesideJobsHelpiisAndChats() {
        let lines = AccountUsage.lines(jobs: 19, jobRuns: 31, helpiis: 4, chats: 31, messages: 438)
        #expect(lines.map(\.label) == ["Jobs", "Job runs", "Helpiis", "Chats", "Messages"])
        #expect(lines.map(\.value) == ["19", "31", "4", "31", "438"])
    }

    @Test func aJobWithNoRunsKeptStillRanOnce() {
        #expect(AccountUsage.runCount([]) == 0)
        #expect(AccountUsage.runCount([nil, 0, 1, 9, 2]) == 14)
    }

    @Test func largeNumbersAreGrouped() {
        #expect(AccountUsage.number(1234567) == "1,234,567")
        #expect(AccountUsage.number(0) == "0")
    }
}
