import HelpiiModel
import Foundation
import AppCore
import Testing
@testable import CompanionApp

/// The typed answer's picture row through `image_search`.
@MainActor @Suite(.serialized) struct TypedAnswerImagesTests {
    private struct Search: CompanionPhotoSearching {
        func search(query: String) async throws -> [URL] { [] }
        func hits(query: String) async throws -> [CompanionPhotoHit] {
            (1...9).map { CompanionPhotoHit(thumbnail: URL(string: "https://img.example/\(query)/\($0)-small.jpg"), full: URL(string: "https://img.example/\(query)/\($0).jpg")!) }
        }
    }

    private func call(_ query: String) -> StreamedToolCall {
        StreamedToolCall(id: "c1", name: "image_search", input: .object(["query": .string(query)]))
    }

    @Test func theToolIsOfferedOnlyWithAPhotoKey() {
        #expect(VoiceTools.imageSearch.name == "image_search")
        var environment = LaneEnvironment()
        #expect(!LaneBuilder.configuration(for: .voice, environment: environment).tools.contains { $0.name == "image_search" })
        environment.hasPhotoProvider = true
        #expect(LaneBuilder.configuration(for: .voice, environment: environment).tools.contains { $0.name == "image_search" })
    }

    @Test func aTypedAnswerGetsUpToSixPictures() async {
        let rig = CompanionRig(replies: [], configure: { system in
            system.hasPhotoKey = { true }
            system.makePhotoProvider = { CompanionPhotoProvider(search: Search(), loader: FakePhotoLoader(data: Data())) }
        })
        defer { rig.cleanUp() }
        let c = rig.composition!
        var shown: [[CompanionPhotoHit]] = []
        c.shellHooks.showTypedAnswerImages = { shown.append($0) }
        rig.environment.companionState.isTextResponseInProgress = true
        let result = await c.showTypedAnswerImages(call("lighthouse"))
        #expect(shown.count == 1 && shown[0].count == 6)
        #expect(shown[0].first?.full.absoluteString == "https://img.example/lighthouse/1.jpg")
        #expect(result.content["shown"]?.doubleValue == 6)
    }

    @Test func aSpokenTurnOrNoKeyShowsNothing() async {
        let rig = CompanionRig(replies: [], configure: { system in
            system.hasPhotoKey = { true }
            system.makePhotoProvider = { CompanionPhotoProvider(search: Search(), loader: FakePhotoLoader(data: Data())) }
        })
        defer { rig.cleanUp() }
        let c = rig.composition!
        var shown = 0
        c.shellHooks.showTypedAnswerImages = { _ in shown += 1 }
        rig.environment.companionState.isTextResponseInProgress = false
        _ = await c.showTypedAnswerImages(call("lighthouse"))
        rig.environment.companionState.isTextResponseInProgress = true
        _ = await c.showTypedAnswerImages(call("   "))
        #expect(shown == 0)
    }
}
