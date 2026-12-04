import Foundation
import Testing
@testable import HelpiiSound

@Suite("Resource list")
struct SoundResourceCatalogTests {
    private var neededNames: Set<String> { Set(SoundResourceCatalog.needed.map(\.fileName)) }

    @Test("Counts by need")
    func counts() {
        let needed = SoundResourceCatalog.needed
        #expect(needed.count == 70)
        #expect(needed.filter { $0.need == .streamEvent }.count == 40)
        #expect(needed.filter { $0.need == .directInterfaceEvent }.count == 7)
        #expect(needed.filter { $0.need == .penBed }.count == 7)
        #expect(needed.filter { $0.need == .chime }.count == 16)
        #expect(SoundResourceCatalog.toAdmit.count == 54)
        #expect(Set(needed.map(\.fileName)).count == 70)
    }

    @Test("Already admitted files are the names", arguments: [
        "agent-done.wav", "agent-launch.wav", "agent-needs-you.wav",
        "helpii-text-open.wav", "helpii-text-send.wav", "helpii-text-receive.wav", "helpii-text-close.wav",
        "home-reveal.wav", "pen-screen-bed-1.wav", "pencil-paper-bed-1.wav", "handwriting-bed-1.wav", "eraser-bed-1.wav",
        "build-3d-1.wav", "build-3d-2.wav", "build-3d-3.wav", "build-3d-4.wav",
    ])
    func admitted(fileName: String) throws {
        #expect(try #require(SoundResourceCatalog.needed.first { $0.fileName == fileName }).isAdmitted)
    }

    /// The real closure check: with exactly these files on disk, everything the catalogs can play resolves.
    @Test("Every stream gain id resolves to a clip with only the needed files")
    func streamIDsResolve() {
        let bank = DrawingClipBank(fileNames: Array(neededNames)) { _ in [0, 0] }
        for id in DrawingSoundCatalog.streamGains.keys {
            #expect(bank.variants(forEventSoundID: id) != nil, "\(id)")
        }
    }

    @Test("Every direct cue and texture resolves")
    func cuesAndTexturesResolve() {
        let bank = DrawingClipBank(fileNames: Array(neededNames)) { _ in [0, 0] }
        for cue in DrawingSoundCue.allCases {
            #expect(bank.variants(forEventSoundID: cue.soundID) != nil, "\(cue)")
        }
        for texture in DrawingSoundTexture.allCases {
            #expect(bank.variants(for: texture) != nil, "\(texture)")
        }
    }

    @Test("Second bed variants give the random pick its two files")
    func bedVariants() {
        let bank = DrawingClipBank(fileNames: Array(neededNames)) { _ in [0, 0] }
        #expect(bank.variants(for: .felt)?.count == 1)
        #expect(bank.variants(for: .pencil)?.count == 2)
        #expect(bank.variants(for: .writing)?.count == 2)
        #expect(bank.variants(for: .eraser)?.count == 2)
    }

    @Test("Every triggered chime has a file, directly or by fallback")
    func triggeredChimesResolve() {
        for chime in Set(ChimeTrigger.allCases.map(\.chime)) {
            let file = neededNames.contains(chime.fileName) ? chime : chime.missingFileFallback
            #expect(file.map { neededNames.contains($0.fileName) } == true, "\(chime)")
        }
    }

    @Test("Not-needed files stay out, and they are the ones with no audible path")
    func notNeeded() {
        #expect(neededNames.isDisjoint(with: SoundResourceCatalog.notNeeded))
        #expect(neededNames.isDisjoint(with: SoundResourceCatalog.absentFromOriginal))
        let ids = Set(SoundResourceCatalog.notNeeded.compactMap(DrawingSoundCatalog.soundID(fromClipFileName:)))
        #expect(ids == ["pen-flick", "tape", "highlighter", "reveal-boot"])
        #expect(ChimeTrigger.allCases.allSatisfy { $0.chime != .revealBoot })
        #expect(DrawingSoundCue.allCases.allSatisfy { !["pen-flick", "tape", "highlighter"].contains($0.soundID) })
    }

    @Test("Digest prefixes are 16 hex digits")
    func digests() {
        let hex = CharacterSet(charactersIn: "0123456789abcdef")
        #expect(SoundResourceCatalog.needed.allSatisfy { $0.sha256Prefix.count == 16 && $0.sha256Prefix.unicodeScalars.allSatisfy(hex.contains) })
    }
}
