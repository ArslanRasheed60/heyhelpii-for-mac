import Foundation
import Testing
@testable import TakeoverKit

@Suite struct MacStepJobIdentityTests {
    @Test func aJobIDRoundTrips() throws {
        let uuid = try #require(MacStepJobIdentity.uuid(jobID: "9e795ed0ad"))
        #expect(MacStepJobIdentity.jobID(uuid: uuid) == "9e795ed0ad")
    }

    @Test func aRealUUIDStaysItself() throws {
        let text = "AE331CCB-ED2D-41A1-9115-3016093B46A8"
        let uuid = try #require(MacStepJobIdentity.uuid(jobID: text))
        #expect(MacStepJobIdentity.jobID(uuid: uuid) == text)
        #expect(MacStepJobIdentity.uuid(jobID: "not a job") == nil)
    }
}
