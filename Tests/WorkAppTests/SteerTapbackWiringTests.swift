import Foundation
import JobsKit
import Testing

@testable import WorkApp

@MainActor @Suite(.serialized) struct SteerTapbackWiringTests {
    @Test func anAcknowledgedSteerPlaysTheTapbackChime() {
        let h = WorkHarness()
        defer { h.cleanUp() }
        h.work.jobs.tapbacks.onAcknowledged?("thread", 1)
        #expect(h.chimes.jobs == [.steerTapback])
    }
}
