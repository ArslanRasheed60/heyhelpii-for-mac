import Foundation
import Testing

@testable import VoiceKit

@MainActor @Suite struct WarmListenerTests {
    private final class Listener {}

    @Test func aKeptListenerComesBackForTheSameRequestWithin120Seconds() {
        let holder = WarmListenerHolder<Listener>()
        let listener = Listener()
        let request = EarsRequest(language: "en", keyterms: ["HeyHelpii"])
        #expect(holder.take(for: request, now: 0) == nil)
        holder.keep(listener, for: request, now: 10)
        #expect(holder.take(for: request, now: 129) === listener)
        #expect(holder.take(for: request, now: 130) == nil)
        #expect(WarmEarsState.warmSeconds == 120)
    }

    @Test func aChangedLanguageOrWordListOrAWakeGetsAFreshOne() {
        let holder = WarmListenerHolder<Listener>()
        holder.keep(Listener(), for: EarsRequest(language: "en", keyterms: ["a"]), now: 0)
        #expect(holder.take(for: EarsRequest(language: "fr", keyterms: ["a"]), now: 1) == nil)
        #expect(holder.take(for: EarsRequest(language: "en", keyterms: ["b"]), now: 1) == nil)
        holder.invalidate()
        #expect(holder.take(for: EarsRequest(language: "en", keyterms: ["a"]), now: 1) == nil)
    }
}
