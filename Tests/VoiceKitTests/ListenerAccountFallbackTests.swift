import Foundation
import Testing

@testable import VoiceKit

@Suite struct ListenerAccountFallbackTests {
    @Test func theSixWordsMarkAnAccountRefusal() {
        for message in ["Insufficient CREDIT", "billing issue", "Quota exceeded", "balance exhausted", "Prepayment required", "Payment Required"] {
            #expect(ListenerAccountFallback.isAccountRefusal(message))
        }
        #expect(!ListenerAccountFallback.isAccountRefusal("Deepgram didn't accept that key. Unauthorized"))
        #expect(ListenerAccountFallback.words == ["credit", "billing", "quota", "exhausted", "prepayment", "payment"])
    }

    @Test func aRefusalSkipsTheHostedEarsForTenMinutes() {
        let fallback = ListenerAccountFallback()
        let now = Date(timeIntervalSince1970: 0)
        #expect(!fallback.noteFailure(message: "Can't reach Deepgram right now.", now: now))
        #expect(!fallback.isSkipping(now: now))
        #expect(fallback.noteFailure(message: "Deepgram returned an error (402). payment required", now: now))
        #expect(fallback.isSkipping(now: now.addingTimeInterval(599)))
        #expect(!fallback.isSkipping(now: now.addingTimeInterval(600)))
        #expect(ListenerAccountFallback.logLine(service: "Deepgram") == "Deepgram rejected this account; switching to the backup listener for 10 minutes")
    }
}
