import HelpiiModel
import SkillsKit
import SettingsKit
import Foundation
import JobsKit
import AppCore
import Testing
@testable import WorkApp

/// Audit round 1, completeness list, over fakes.
@MainActor
@Suite(.serialized)
struct CompletenessFixTests {
    @Test func developerRowsAreOffered() {
        let h = WorkHarness(); defer { h.cleanUp() }
        let tools = h.work.settings.models.developer.tools
        // "Start a fresh session" reaches the voice lane and stamps its time.
        var freshSessions = 0
        h.work.late.startFreshVoiceSession = { freshSessions += 1 }
        #expect(tools.startFreshSession != nil)
        h.work.settings.models.developer.startFreshSession()
        #expect(freshSessions == 1)
        #expect(h.work.settings.models.developer.freshSessionStartedAt != nil)
    }

    @Test func spotifyScriptsOnlyCarrySafeText() {
        #expect(SpotifyPlayback.script(query: "x", spotifyURI: "spotify:track:bad\" & do") == nil)
        #expect(SpotifyPlayback.script(query: "  ", spotifyURI: nil) == nil)
        let uri = "spotify:track:" + String(repeating: "a", count: 22)
        #expect(SpotifyPlayback.script(query: "", spotifyURI: uri)?.contains("play track \"\(uri)\"") == true)
        let search = SpotifyPlayback.script(query: "a\"b", spotifyURI: nil)
        #expect(search?.contains("open location \"spotify:search:a%22b\"") == true)
        #expect(SpotifyPlayback.summary(query: "q", played: true, output: "Song\n") == "Now playing Song on Spotify.")
        #expect(SpotifyPlayback.summary(query: "q", played: true, output: "") == "Started Spotify playback.")
    }

    @Test func spotifyToolIsOfferedAndAsksFirst() async throws {
        let h = WorkHarness(); defer { h.cleanUp() }
        #expect(h.work.toolDefinitions.contains { $0.name == "play_on_spotify" })
        h.environment.approvals.surfaceAppeared()
        let run = Task { await h.work.execute(StreamedToolCall(id: "1", name: "play_on_spotify", input: .object(["query": .string("Song")])), threadKey: nil) }
        #expect(await h.wait { !h.environment.approvals.pending.isEmpty })
        let pending = try #require(h.environment.approvals.pending.first)
        h.environment.approvals.resolve(pending.id, .decline)
        let result = await run.value
        #expect(result?.content["status"]?.stringValue == "declined")
    }
}
