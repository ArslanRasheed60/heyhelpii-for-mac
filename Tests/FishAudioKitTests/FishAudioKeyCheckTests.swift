import Foundation
import Testing
@testable import FishAudioKit

/// A saved key is checked against the account's credit, which needs a working key; the voice list needs none.
@Suite struct FishAudioKeyCheckTests {
    @Test func theCheckAsksForTheCreditWithTheKeyOnlyInTheHeader() throws {
        let request = FishAudioAPI.keyCheckRequest(key: "secret-key")
        #expect(request.url?.absoluteString == "https://api.fish.audio/wallet/self/api-credit")
        #expect(request.httpMethod == "GET")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer secret-key")
        #expect(request.httpBody == nil)
        #expect(request.url?.absoluteString.contains("secret") == false)
        #expect(request.timeoutInterval == FishAudioAPI.keyCheckTimeout)
        // Only the Authorization header carries it.
        let others = (request.allHTTPHeaderFields ?? [:]).filter { $0.key != "Authorization" }
        #expect(!others.values.contains { $0.contains("secret") })
    }

    @Test func onlyA401Or403IsARefusalAndOnlyA200AnAcceptance() {
        #expect(FishAudioKeyCheck(status: 200) == .accepted)
        #expect(FishAudioKeyCheck(status: 401) == .rejected)
        #expect(FishAudioKeyCheck(status: 403) == .rejected)
        for status: Int? in [nil, 0, 402, 404, 429, 500, 502, 503] {
            #expect(FishAudioKeyCheck(status: status) == .unknown)
        }
    }
}
