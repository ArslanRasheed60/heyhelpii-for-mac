import Testing
@testable import HelpiiSound

@Suite("Drawing sound catalog")
struct DrawingSoundCatalogTests {
    @Test("Known set has the 29 ids of")
    func knownSet() {
        let expected: Set<String> = [
            "pen-screen-bed", "pencil-paper-bed", "handwriting-bed", "eraser-bed",
            "pen-flick", "gel-pop", "badge-pop", "paper-place", "sticky-press", "tape", "photo-drop", "highlighter", "slide",
            "page-clear", "target-ping", "type-keys", "copy-tick", "button-appear", "build-3d", "tada", "ding", "nope",
            "stamp", "sparkle", "whoosh", "boing", "paper-unfold", "page-turn", "scissor-snip",
        ]
        #expect(DrawingSoundCatalog.knownSoundIDs == expected)
        #expect(expected.count == 29)
    }

    @Test("Variant parser on real file names", arguments: [
        ("pen-screen-bed-1.wav", "pen-screen-bed"),
        ("pencil-paper-bed-2.wav", "pencil-paper-bed"),
        ("build-3d-4.wav", "build-3d"),
        ("tape-3.wav", "tape"),
        ("stamp-2.wav", "stamp"),
        ("copy-tick-1.wav", "copy-tick"),
        ("home-reveal.wav", "home-reveal"),
        ("agent-done.wav", "agent-done"),
        ("helpii-text-open.wav", "helpii-text-open"),
        ("hatching.wav", "hatching"),
    ])
    func parsesRealNames(fileName: String, id: String) {
        #expect(DrawingSoundCatalog.soundID(fromClipFileName: fileName) == id)
    }

    @Test("Stems whose last part is not an integer stay whole")
    func nonIntegerSuffix() {
        #expect(DrawingSoundCatalog.soundID(fromClipFileName: "build-3d.wav") == "build-3d")
        #expect(DrawingSoundCatalog.soundID(fromClipFileName: "tape-.wav") == "tape-")
        #expect(DrawingSoundCatalog.soundID(fromClipFileName: "tada.wav") == "tada")
    }

    @Test("Only.wav names yield an id")
    func onlyWav() {
        #expect(DrawingSoundCatalog.soundID(fromClipFileName: "enter.mp3") == nil)
        #expect(DrawingSoundCatalog.soundID(fromClipFileName: "ff.m4a") == nil)
        #expect(DrawingSoundCatalog.soundID(fromClipFileName: "tada-1.WAV") == nil)
    }

    @Test("Every clip file parses to a known id", arguments: SoundResourceCatalog.needed.filter { $0.need != .chime }.map(\.fileName) + ["pen-flick-1.wav", "tape-3.wav", "highlighter-2.wav"])
    func clipFilesParseToKnownIDs(fileName: String) throws {
        let id = try #require(DrawingSoundCatalog.soundID(fromClipFileName: fileName))
        #expect(DrawingSoundCatalog.knownSoundIDs.contains(id))
    }

    @Test("Chime files are not drawing clips", arguments: Chime.allCases)
    func chimesAreNotClips(chime: Chime) {
        let id = DrawingSoundCatalog.soundID(fromClipFileName: chime.fileName)
        #expect(id.map(DrawingSoundCatalog.knownSoundIDs.contains) == false)
    }

    @Test("Six stream ids have no gain, and with the beds and the table they make up the known set")
    func droppedIDs() {
        let dropped = DrawingSoundCatalog.droppedStreamEventIDs
        #expect(dropped == ["gel-pop", "badge-pop", "tape", "highlighter", "slide", "pen-flick"])
        #expect(dropped.allSatisfy { DrawingSoundCatalog.streamGains[$0] == nil })
        let beds = Set(DrawingSoundTexture.allCases.map(\.clipID))
        #expect(DrawingSoundCatalog.knownSoundIDs == dropped.union(beds).union(DrawingSoundCatalog.streamGains.keys))
    }

    @Test("Seven accents; page-turn is not one")
    func accents() {
        #expect(DrawingSoundCatalog.accentSoundIDs == ["tada", "ding", "nope", "stamp", "sparkle", "whoosh", "boing"])
    }

    @Test("Texture constants", arguments: [
        (DrawingSoundTexture.felt, "pen-screen-bed", Float(1.50)),
        (.pencil, "pencil-paper-bed", 1.45),
        (.writing, "handwriting-bed", 1.25),
        (.eraser, "eraser-bed", 0.90),
    ])
    func textures(texture: DrawingSoundTexture, clipID: String, gain: Float) {
        #expect(texture.clipID == clipID)
        #expect(texture.gain == gain)
    }

    @Test("Texture raw values are the bridge's strings")
    func textureRawValues() {
        #expect(DrawingSoundTexture.allCases.map(\.rawValue) == ["felt", "pencil", "writing", "eraser"])
    }

    @Test("Clip bank sorts names, keeps known ids and skips failed loads")
    func bankLoading() {
        let names = ["tada-2.wav", "tada-1.wav", "agent-done.wav", "enter.mp3", "ding-1.wav", "nope-1.wav"]
        let bank = DrawingClipBank(fileNames: names) { name in
            name == "nope-1.wav" ? nil : [Float(name.utf8.count)]
        }
        #expect(bank.clips == [[10], [10], [10]])
        #expect(bank.indexesBySoundID == ["ding": [0], "tada": [1, 2]])
    }

    @Test("Alias is used only when the id has no clips of its own")
    func aliasResolution() {
        let aliased = constantBank(["page-clear", "slide", "paper-place"], length: 2)
        #expect(aliased.variants(forEventSoundID: "paper-unfold") == aliased.indexesBySoundID["page-clear"])
        #expect(aliased.variants(forEventSoundID: "page-turn") == aliased.indexesBySoundID["slide"])
        #expect(aliased.variants(forEventSoundID: "scissor-snip") == aliased.indexesBySoundID["paper-place"])

        let own = constantBank(["slide", "page-turn"], length: 2)
        #expect(own.variants(forEventSoundID: "page-turn") == own.indexesBySoundID["page-turn"])
        #expect(own.variants(forEventSoundID: "page-turn") != own.indexesBySoundID["slide"])

        #expect(aliased.variants(forEventSoundID: "tada") == nil)
    }

    @Test("Direct cue table", arguments: [
        (DrawingSoundCue.tourJobCardShown, "paper-place", Float(0.35), 0.0),
        (.stickyFileCard, "paper-place", 0.14, 0.02),
        (.downloadSaved, "copy-tick", 0.35, 0),
        (.onboardingDriveCheck, "copy-tick", 0.22, 0),
        (.clearButtonOrEscape, "page-clear", 0.55, 0),
        (.userClosedCard, "page-clear", 0.35, 0),
        (.nextQuestionPillsSparkle, "sparkle", 0.35, 0),
        (.tourCardsTucked, "whoosh", 0.40, 0),
        (.cardPinnedToEdge, "whoosh", 0.30, 0),
        (.edgeShelfCardOpening, "gel-pop", 0.20, 0.03),
        (.nextQuestionPills, "badge-pop", 0.55, 0),
        (.cardFullScreenOrRestored, "slide", 0.30, 0),
    ])
    func cues(cue: DrawingSoundCue, soundID: String, gain: Float, delay: Double) {
        #expect(cue.soundID == soundID)
        #expect(cue.gain == gain)
        #expect(cue.delay == delay)
        #expect(DrawingSoundCatalog.knownSoundIDs.contains(soundID))
    }

    @Test("The cue table has no more rows, and the two guarded cues keep their intervals")
    func cueGuards() {
        #expect(DrawingSoundCue.allCases.count == 12)
        #expect(DrawingSoundCue.stickyFileCard.surfaceGuardIntervals == [0.45, 0.12])
        #expect(DrawingSoundCue.edgeShelfCardOpening.surfaceGuardIntervals == [0.12])
        #expect(DrawingSoundCue.allCases.filter { !$0.surfaceGuardIntervals.isEmpty }.count == 2)
    }

    @Test("Preferences: sounds on and pen beds off when unset, pen follows sounds", arguments: [
        (Bool?.none, Bool?.none, true, false),
        (true, nil, true, false),
        (nil, true, true, true),
        (true, true, true, true),
        (false, true, false, false),
        (false, nil, false, false),
        (nil, false, true, false),
    ])
    func preferences(sounds: Bool?, pen: Bool?, soundsEnabled: Bool, penEnabled: Bool) {
        let preferences = DrawingSoundPreferences(soundsValue: sounds, penSoundsValue: pen)
        #expect(preferences.soundsEnabled == soundsEnabled)
        #expect(preferences.penSoundsEnabled == penEnabled)
    }

    @Test("Preference keys are the expected")
    func preferenceKeys() {
        #expect(DrawingSoundPreferences.soundsKey == "HelpiiScreenDrawingSounds")
        #expect(DrawingSoundPreferences.penSoundsKey == "HelpiiScreenDrawingPenSounds")
    }
}
