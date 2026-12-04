import Foundation
import Testing
@testable import FishAudioKit

/// Every Fish Audio voice can be found and used, and a paid model is the person's choice.
@Suite struct FishAudioLibraryTests {
    private let id = "0123456789abcdef0123456789abcdef"
    /// The two voices the app does not offer.
    private let blockedIDs = ["933563129e564b19a115bedd57b7406a", "ca3007f96ae7499ab87d27ea3599956a"]

    private func defaults() -> UserDefaults {
        let name = "fish-tests-\(UUID().uuidString)"
        let store = UserDefaults(suiteName: name)!
        store.removePersistentDomain(forName: name)
        return store
    }

    @Test func aLibraryIdIsReadFromAnIdAVoiceIdOrALink() {
        #expect(FishAudioAPI.libraryID(id) == id)
        #expect(FishAudioAPI.libraryID("  \(id.uppercased()) ") == id)
        #expect(FishAudioAPI.libraryID("fish-\(id)") == id)
        #expect(FishAudioAPI.libraryID("https://fish.audio/m/\(id)/") == id)
        #expect(FishAudioAPI.libraryID("https://example.com/m/\(id)") == nil)
        #expect(FishAudioAPI.libraryID("morgan freeman") == nil)
        #expect(FishAudioAPI.libraryID("fish-other") == nil)
    }

    @Test func aWellFormedVoiceGivesItsLibraryIdAndAnythingElseGivesNone() {
        #expect(FishAudioAPI.referenceID(voice: "fish-\(id)") == id)
        #expect(FishAudioAPI.referenceID(voice: "fish-\(id.uppercased())") == id)
        // An unknown or foreign id never reaches a request.
        #expect(FishAudioAPI.referenceID(voice: "fish-other") == nil)
        #expect(FishAudioAPI.referenceID(voice: "aura-2-thalia-en") == nil)
        #expect(FishAudioAPI.referenceID(voice: id) == nil)  // No `fish-` prefix: not a Fish voice id.
        #expect(FishAudioAPI.referenceID(voice: nil) == nil)
        // Nor does a voice the app does not offer, however it is written.
        for blocked in blockedIDs {
            #expect(FishAudioAPI.referenceID(voice: "fish-\(blocked)") == nil)
            #expect(FishAudioAPI.referenceID(voice: "fish-\(blocked.uppercased())") == nil)
        }
    }

    @Test func twoVoicesAreNotOfferedByTheAppHoweverTheyAreNamed() {
        #expect(FishAudioAPI.blockedLibraryIDs == Set(blockedIDs))
        for blocked in blockedIDs {
            for name in [blocked, blocked.uppercased(), "fish-\(blocked)", " fish-\(blocked) ", "https://fish.audio/m/\(blocked)/"] {
                #expect(FishAudioAPI.isBlocked(name), "\(name)")
            }
        }
        for name in ["fish-\(id)", id, "fish-other", "aura-2-thalia-en", FishAudioAPI.firstVoice, ""] { #expect(!FishAudioAPI.isBlocked(name), "\(name)") }
        #expect(!FishAudioAPI.isBlocked(nil))
    }

    @Test func theFreeModelIsTheDefaultAndAPaidOneIsAChoice() throws {
        let store = defaults()
        #expect(FishAudioAPI.chosenModel(defaults: store) == "s2.1-pro-free")
        store.set("nonsense", forKey: FishAudioAPI.modelDefaultsKey)
        #expect(FishAudioAPI.chosenModel(defaults: store) == "s2.1-pro-free")
        store.set("s2.1-pro", forKey: FishAudioAPI.modelDefaultsKey)
        #expect(FishAudioAPI.chosenModel(defaults: store) == "s2.1-pro")
        #expect(FishAudioAPI.modelChoices.map(\.id) == ["s2.1-pro-free", "s2.1-pro", "s2-pro", "drama-3"])
        // A request with no model named is the free one; a named one is sent.
        #expect(try FishAudioAPI.speakRequest(text: "Hi", voice: "fish-\(id)", key: "k").value(forHTTPHeaderField: "model") == "s2.1-pro-free")
        #expect(try FishAudioAPI.speakRequest(text: "Hi", voice: "fish-\(id)", key: "k", model: "s2.1-pro").value(forHTTPHeaderField: "model") == "s2.1-pro")
    }

    @Test func onlyTheFreeModelIsNotAPaidOne() {
        #expect(!FishAudioAPI.isPaidModel("s2.1-pro-free"))
        #expect(FishAudioAPI.isPaidModel("s2.1-pro") && FishAudioAPI.isPaidModel("s2-pro") && FishAudioAPI.isPaidModel("drama-3"))
    }

    @Test func aSearchAsksFishByTitleAndAnIdAsksForThatVoice() {
        let search = FishAudioLibrary.searchRequest(query: "calm narrator", key: "secret")
        #expect(search.url?.host == "api.fish.audio" && search.url?.path == "/model")
        let items = URLComponents(url: search.url!, resolvingAgainstBaseURL: false)?.queryItems ?? []
        #expect(items.first { $0.name == "title" }?.value == "calm narrator")
        #expect(items.first { $0.name == "sort_by" }?.value == "task_count")
        #expect(search.value(forHTTPHeaderField: "Authorization") == "Bearer secret")
        #expect(search.url?.absoluteString.contains("secret") == false)
        #expect(FishAudioLibrary.voiceRequest(libraryID: id, key: "secret").url?.absoluteString == "https://api.fish.audio/model/\(id)")
    }

    @Test func onlyVoicesThatCanSpeakAndThatTheAppOffersAreListed() {
        let json = """
        {"total":4,"items":[
          {"_id":"\(id)","type":"tts","state":"trained","title":" Calm Narrator ","languages":["en","ja","zh"],"author":{"_id":"a","nickname":"mira","avatar":""},
           "tags":["female","young","narration"],"samples":[{"title":"s","text":"t","task_id":"x","audio":"https://cdn.example/sample.mp3"}]},
          {"_id":"11111111111111111111111111111111","type":"svc","state":"trained","title":"A singing model"},
          {"_id":"22222222222222222222222222222222","type":"tts","state":"training","title":"Not ready"},
          {"_id":"33333333333333333333333333333333","type":"tts","state":"trained","title":"Taken down","dmca_taken_down":true},
          {"_id":"\(blockedIDs[0])","type":"tts","state":"trained","title":"Sarah","tags":["female","young","conversational","narration"]},
          {"_id":"\(blockedIDs[1].uppercased())","type":"tts","state":"trained","title":"E-girl"},
          {"_id":"not-an-id","type":"tts","state":"trained","title":"Odd id"}
        ]}
        """
        let voices = FishAudioLibrary.parseList(Data(json.utf8))
        #expect(voices.map(\.id) == ["fish-\(id)"])
        #expect(voices[0].name == "Calm Narrator" && voices[0].subtitle == "Female · EN, JA · by mira" && voices[0].gender == .female)
        #expect(voices[0].sampleURL?.absoluteString == "https://cdn.example/sample.mp3")
        #expect(FishAudioLibrary.parseList(Data("nonsense".utf8)).isEmpty)
        #expect(FishAudioLibrary.parseVoice(Data(#"{"_id":"\#(id)","type":"tts","state":"trained","title":"Solo"}"#.utf8))?.subtitle == "Fish Audio voice")
        // A single voice the app does not offer is not found either.
        for blocked in blockedIDs {
            #expect(FishAudioLibrary.parseVoice(Data(#"{"_id":"\#(blocked)","type":"tts","state":"trained","title":"Gone","tags":["female"]}"#.utf8)) == nil)
        }
    }

    /// A voice's gender is one of its tags; the subtitle says it first, then its languages, then who made it.
    @Test func aVoicesGenderComesFromItsTagsAndItsSubtitleSaysWhatIsKnown() {
        #expect(FishAudioLibrary.gender(tags: ["female", "young", "conversational"]) == .female)
        #expect(FishAudioLibrary.gender(tags: ["middle-aged", "Male", "calm"]) == .male)
        #expect(FishAudioLibrary.gender(tags: ["narration", "warm"]) == nil)
        #expect(FishAudioLibrary.gender(tags: ["female", "male"]) == nil)  // Both is neither.
        #expect(FishAudioLibrary.gender(tags: []) == nil)

        func parsed(_ fields: String) -> FishAudioVoice? {
            FishAudioLibrary.parseVoice(Data(#"{"_id":"\#(id)","type":"tts","state":"trained","title":"Voice"\#(fields)}"#.utf8))
        }
        let full = parsed(#","tags":["female","calm"],"languages":["en"],"author":{"nickname":" mira "}"#)
        #expect(full?.gender == .female && full?.subtitle == "Female · EN · by mira")
        #expect(parsed(#","tags":["male"],"author":{"nickname":"noor"}"#)?.subtitle == "Male · by noor")
        #expect(parsed(#","tags":["male"]"#)?.subtitle == "Male")
        #expect(parsed(#","languages":["en","ja","zh"]"#)?.subtitle == "EN, JA")
        #expect(parsed(#","author":{"nickname":"mira"}"#)?.subtitle == "by mira")
        #expect(parsed(#","tags":"female""#)?.gender == nil)  // Tags that are not a list are no tags.
        #expect(parsed("")?.gender == nil && parsed("")?.subtitle == "Fish Audio voice")
        #expect(FishAudioGender.female.label == "Female" && FishAudioGender.male.label == "Male")
    }

    /// The voices kept as labels, and the loaded list's cache, were written before voices had a gender. They still read.
    @Test func aVoiceSavedWithoutAGenderStillReadsAndOneWithAGenderKeepsIt() throws {
        let old = Data(#"{"id":"fish-\#(id)","name":"Calm Narrator","subtitle":"by mira · EN","sampleURL":"https://cdn.example/s.mp3"}"#.utf8)
        let voice = try JSONDecoder().decode(FishAudioVoice.self, from: old)
        #expect(voice == FishAudioVoice(id: "fish-\(id)", name: "Calm Narrator", subtitle: "by mira · EN", sampleURL: URL(string: "https://cdn.example/s.mp3")))
        #expect(voice.gender == nil)
        let tagged = FishAudioVoice(id: "fish-\(id)", name: "Calm Narrator", subtitle: "Female", gender: .female)
        let encoded = try JSONEncoder().encode(tagged)
        #expect(try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])["gender"] as? String == "female")
        #expect(try JSONDecoder().decode(FishAudioVoice.self, from: encoded) == tagged)
    }

    /// Words and pasted ids go through the same reading of Fish's answers, so neither finds a voice the app does not
    /// offer. No request leaves the process.
    @Test func aSearchOrALookupNeverFindsAVoiceTheAppDoesNotOffer() async throws {
        let key = "test-key-\(UUID().uuidString)"
        defer { CannedFishLists.forget(key: key) }
        let blocked = blockedIDs
        let found = id
        CannedFishLists.serve(key: key) { request in
            let path = request.url?.path ?? ""
            if path == "/model" {
                let items = ([found] + blocked).map { #"{"_id":"\#($0)","type":"tts","state":"trained","title":"Calm \#($0)","tags":["female"]}"# }
                return (200, Data(#"{"total":3,"items":[\#(items.joined(separator: ","))]}"#.utf8))
            }
            let asked = String(path.split(separator: "/").last ?? "")
            return (200, Data(#"{"_id":"\#(asked)","type":"tts","state":"trained","title":"One voice"}"#.utf8))
        }
        let session = CannedFishLists.session()
        #expect(try await FishAudioLibrary.find("calm", key: key, session: session).map(\.id) == ["fish-\(id)"])
        #expect(try await FishAudioLibrary.find("fish-\(id)", key: key, session: session).map(\.id) == ["fish-\(id)"])
        let askedBefore = CannedFishLists.requests(key: key).count
        for blockedID in blockedIDs {
            #expect(try await FishAudioLibrary.find(blockedID, key: key, session: session).isEmpty)
            #expect(try await FishAudioLibrary.find("https://fish.audio/m/\(blockedID)", key: key, session: session).isEmpty)
            #expect(try await FishAudioLibrary.find("fish-\(blockedID.uppercased())", key: key, session: session).isEmpty)
        }
        // Not one of those lookups reached Fish.
        let asked = CannedFishLists.requests(key: key)
        #expect(asked.count == askedBefore)
        #expect(!asked.contains { request in blockedIDs.contains { request.url?.absoluteString.lowercased().contains($0) == true } })
    }

    /// The list the app loads by itself: one page of Fish's own ranking, narrowed to licensed voices or to a language
    /// only when asked.
    @Test func theLoadedListAsksForOnePageWithOrWithoutLicensedAndLanguage() {
        func items(_ request: URLRequest) -> [String: String] {
            let all = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems ?? []
            return Dictionary(uniqueKeysWithValues: all.map { ($0.name, $0.value ?? "") })
        }
        let plain = FishAudioLibrary.listRequest(key: "secret")
        #expect(plain.url?.scheme == "https" && plain.url?.host == "api.fish.audio" && plain.url?.path == "/model")
        #expect(items(plain) == ["page_size": "24", "page_number": "1", "sort_by": "score"])
        #expect(plain.value(forHTTPHeaderField: "Authorization") == "Bearer secret")
        #expect(plain.url?.absoluteString.contains("secret") == false)
        #expect(plain.httpMethod == "GET" && plain.httpBody == nil)

        let licensed = FishAudioLibrary.listRequest(key: "secret", licensed: true)
        #expect(items(licensed) == ["page_size": "24", "page_number": "1", "sort_by": "score", "licensed": "true"])
        let inLanguage = FishAudioLibrary.listRequest(key: "secret", language: "de")
        #expect(items(inLanguage) == ["page_size": "24", "page_number": "1", "sort_by": "score", "language": "de"])
        let both = FishAudioLibrary.listRequest(key: "secret", licensed: true, language: "en", pageSize: 500)
        #expect(items(both) == ["page_size": "100", "page_number": "1", "sort_by": "score", "licensed": "true", "language": "en"])
        #expect(items(FishAudioLibrary.listRequest(key: "secret", language: ""))["language"] == nil)
        // A tag asks for one gender's voices.
        let women = FishAudioLibrary.listRequest(key: "secret", licensed: true, language: "en", tag: "female")
        #expect(items(women) == ["page_size": "24", "page_number": "1", "sort_by": "score", "licensed": "true", "language": "en", "tag": "female"])
        #expect(items(FishAudioLibrary.listRequest(key: "secret", tag: "male"))["tag"] == "male")
        #expect(items(FishAudioLibrary.listRequest(key: "secret", tag: ""))["tag"] == nil)
        #expect(women.value(forHTTPHeaderField: "Authorization") == "Bearer secret" && women.url?.absoluteString.contains("secret") == false)
    }

    @Test func addedVoicesAreKeptAsLabelsNewestFirst() {
        let store = defaults()
        let saved = FishAudioSavedVoices(defaults: store)
        #expect(saved.voices.isEmpty && saved.all.isEmpty)
        let narrator = FishAudioVoice(id: "fish-\(id)", name: "Calm Narrator", subtitle: "by mira", sampleURL: URL(string: "https://cdn.example/s.mp3"))
        let teacher = FishAudioVoice(id: "fish-11111111111111111111111111111111", name: "Warm Teacher", subtitle: "by noor")
        saved.add(narrator)
        saved.add(narrator)  // Once only.
        saved.add(FishAudioVoice(id: FishAudioAPI.firstVoice, name: "No voice", subtitle: ""))
        saved.add(FishAudioVoice(id: "aura-2-thalia-en", name: "Not Fish", subtitle: ""))
        #expect(FishAudioSavedVoices(defaults: store).voices == [narrator])
        saved.add(teacher)
        #expect(saved.all.map(\.name) == ["Warm Teacher", "Calm Narrator"])
        #expect(saved.voice(id: narrator.id)?.sampleURL != nil)
        saved.remove(id: teacher.id)
        saved.remove(id: narrator.id)
        #expect(saved.voices.isEmpty && store.object(forKey: FishAudioSavedVoices.defaultsKey) == nil)
    }

    /// A voice the app does not offer is never kept, and one kept before is gone from the list.
    @Test func voicesTheAppDoesNotOfferAreNeverKept() throws {
        let store = defaults()
        let saved = FishAudioSavedVoices(defaults: store)
        for blocked in blockedIDs { saved.add(FishAudioVoice(id: "fish-\(blocked)", name: "Blocked", subtitle: "")) }
        #expect(saved.voices.isEmpty && store.object(forKey: FishAudioSavedVoices.defaultsKey) == nil)

        // A list stored by an earlier version holds one between two others.
        let narrator = FishAudioVoice(id: "fish-\(id)", name: "Calm Narrator", subtitle: "by mira")
        let teacher = FishAudioVoice(id: "fish-11111111111111111111111111111111", name: "Warm Teacher", subtitle: "by noor")
        let sarah = FishAudioVoice(id: "fish-\(blockedIDs[0])", name: "Sarah", subtitle: "by someone")
        store.set(try JSONEncoder().encode([narrator, sarah, teacher]), forKey: FishAudioSavedVoices.defaultsKey)
        #expect(saved.voices == [narrator, teacher] && saved.all == [narrator, teacher])
        #expect(saved.voice(id: sarah.id) == nil && FishAudioSavedVoices(defaults: store).voice(id: narrator.id) == narrator)
        // The next change writes the list without it.
        saved.remove(id: teacher.id)
        let stored = try JSONDecoder().decode([FishAudioVoice].self, from: try #require(store.data(forKey: FishAudioSavedVoices.defaultsKey)))
        #expect(stored == [narrator])
    }

    /// A voice kept before subtitles put the languages first reads in the same shape as a voice found today.
    @Test func aVoiceKeptWithAnOlderSubtitleReadsInTodaysShape() throws {
        let store = defaults()
        let older = [
            FishAudioVoice(id: "fish-\(id)", name: "Calm Narrator", subtitle: "by mira · EN, JA"),
            FishAudioVoice(id: "fish-11111111111111111111111111111111", name: "Warm Teacher", subtitle: "by noor"),
            FishAudioVoice(id: "fish-22222222222222222222222222222222", name: "Bright Host", subtitle: "EN"),
            FishAudioVoice(id: "fish-33333333333333333333333333333333", name: "Quiet Reader", subtitle: "Female · EN · by ana", gender: .female),
        ]
        store.set(try JSONEncoder().encode(older), forKey: FishAudioSavedVoices.defaultsKey)
        let saved = FishAudioSavedVoices(defaults: store)
        #expect(saved.voices.map(\.subtitle) == ["EN, JA · by mira", "by noor", "EN", "Female · EN · by ana"])
        // Reading it twice changes nothing more.
        #expect(saved.voices.map(FishAudioLibrary.reshaped) == saved.voices)
    }
}
