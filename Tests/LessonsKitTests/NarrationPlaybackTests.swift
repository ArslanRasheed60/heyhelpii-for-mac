import Foundation
import Testing
@testable import LessonsKit

/// The replay's audio path reads the file the store writes.
@Suite("Narration playback")
struct NarrationPlaybackTests {
    private func temporaryURL() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("lessonskit-narration-\(UUID().uuidString).caf")
    }

    @Test func aWrittenNarrationFileLoadsAndSeeks() throws {
        let url = temporaryURL()
        defer { try? FileManager.default.removeItem(at: url) }
        let oneSecond = [Int16](repeating: 1000, count: Int(HelpiiLessonRecorder.sampleRate))
        try LessonNarrationFile.write(samples: oneSecond, sampleRate: HelpiiLessonRecorder.sampleRate, to: url)

        let player = try #require(AVLessonAudioPlayer(url: url))
        #expect(player.prepareToPlay())
        player.currentTime = 0.5
        #expect(abs(player.currentTime - 0.5) < 0.01)
    }

    @Test func aMissingFileGivesNoPlayer() {
        #expect(AVLessonAudioPlayer(url: temporaryURL()) == nil)
    }
}
