/// Why a resource file is needed.
public enum SoundResourceNeed: String, Sendable, CaseIterable {
    /// Stream events audible by default.
    case streamEvent
    /// Direct UI events, needed only if the edge shelf and next-question pills are built.
    case directInterfaceEvent
    /// Stroke beds, heard only with pen sounds on. Second variants matter only for the random variant pick.
    case penBed
    case chime
}

public struct SoundResourceFile: Sendable, Equatable {
    public let fileName: String
    public let need: SoundResourceNeed
    public let byteCount: Int
    public let sha256Prefix: String
    /// Already present in `Resources/Fonts`. Nothing in this package copies an asset.
    public let isAdmitted: Bool
}

/// Exactly which resource files the sound catalogs need, for admission with provenance.
public enum SoundResourceCatalog {
    public static var toAdmit: [SoundResourceFile] { needed.filter { !$0.isAdmitted } }

    public static let notNeeded: [String] = [
        "pen-flick-1.wav", "pen-flick-2.wav", "pen-flick-3.wav",
        "tape-1.wav", "tape-2.wav", "tape-3.wav",
        "highlighter-1.wav", "highlighter-2.wav", "highlighter-3.wav",
        "reveal-boot.wav",
    ]

    public static let absentFromOriginal: [String] = ["helpii-reveal.wav", "integration-pop.wav"]

    public static let needed: [SoundResourceFile] = [
        file("photo-drop-1.wav", .streamEvent, 43278, "710989f7a061af5a"),
        file("photo-drop-2.wav", .streamEvent, 43278, "73c2ae3073375927"),
        file("photo-drop-3.wav", .streamEvent, 43278, "a9cbdae5922aea8c"),
        file("paper-place-1.wav", .streamEvent, 67278, "9f0ead82cdc130fc"),
        file("paper-place-2.wav", .streamEvent, 67278, "a9ac56d2c7874bb5"),
        file("paper-place-3.wav", .streamEvent, 67278, "7bc2b6887262cde0"),
        file("sticky-press-1.wav", .streamEvent, 38478, "a4acb818a451c7d6"),
        file("sticky-press-2.wav", .streamEvent, 38478, "ea594bf6fbb0fb49"),
        file("sticky-press-3.wav", .streamEvent, 38478, "86893c1206bc1a27"),
        file("button-appear-1.wav", .streamEvent, 38478, "e88bc129759bafdc"),
        file("button-appear-2.wav", .streamEvent, 38478, "7c545da60f2cb45c"),
        file("target-ping-1.wav", .streamEvent, 67278, "bc9c2bc67e291461"),
        file("target-ping-2.wav", .streamEvent, 67278, "a64649034d4c2b93"),
        file("type-keys-1.wav", .streamEvent, 86478, "99b1b2c64324e3cd"),
        file("type-keys-2.wav", .streamEvent, 86478, "866c8e7a3e4b0903"),
        file("copy-tick-1.wav", .streamEvent, 28878, "634d227050c2b2b1"),
        file("copy-tick-2.wav", .streamEvent, 28878, "5d662f89cbe7ee9b"),
        file("page-clear-1.wav", .streamEvent, 72078, "d8bdb8de7ef1e440"),
        file("page-clear-2.wav", .streamEvent, 72078, "8d7c0a62cdd5cfd3"),
        file("build-3d-1.wav", .streamEvent, 28878, "a2ebf2bb7ef6c0b9", admitted: true),
        file("build-3d-2.wav", .streamEvent, 28878, "c2b62849314d83aa", admitted: true),
        file("build-3d-3.wav", .streamEvent, 28878, "2f22ccd82eb66f6c", admitted: true),
        file("build-3d-4.wav", .streamEvent, 28878, "5bd4e043186aca76", admitted: true),
        file("boing-1.wav", .streamEvent, 43278, "3951c2d43a937976"),
        file("boing-2.wav", .streamEvent, 43278, "16d9bdf2a8794c7a"),
        file("tada-1.wav", .streamEvent, 96078, "0cd788f3dfbdea1e"),
        file("tada-2.wav", .streamEvent, 96078, "0aa2a1be7b0d7721"),
        file("ding-1.wav", .streamEvent, 76878, "17921625ff5aecff"),
        file("ding-2.wav", .streamEvent, 76878, "6d1d82bc411ed402"),
        file("nope-1.wav", .streamEvent, 52878, "5bb271080619e104"),
        file("nope-2.wav", .streamEvent, 52878, "9663cc4bcd6a77c6"),
        file("stamp-1.wav", .streamEvent, 31500, "ab9f480b0786cb0f"),
        file("stamp-2.wav", .streamEvent, 38478, "7a4d82209c8fa07c"),
        file("sparkle-1.wav", .streamEvent, 76878, "48186133be8d8694"),
        file("sparkle-2.wav", .streamEvent, 76878, "36d3c476802f0ca4"),
        file("whoosh-1.wav", .streamEvent, 57678, "26f89e94bc8d1a20"),
        file("whoosh-2.wav", .streamEvent, 57678, "c21b3aaf8c2d6f4d"),
        file("slide-1.wav", .streamEvent, 43278, "15b51fd3001b3e3e"),
        file("slide-2.wav", .streamEvent, 43278, "b295f51cf64f4a93"),
        file("slide-3.wav", .streamEvent, 43278, "186761754fe4da26"),
        file("gel-pop-1.wav", .directInterfaceEvent, 33678, "e5f1ca36845ecbd0"),
        file("gel-pop-2.wav", .directInterfaceEvent, 33678, "292b228b2d9e5e4a"),
        file("gel-pop-3.wav", .directInterfaceEvent, 33678, "7afd94a89fd30319"),
        file("gel-pop-4.wav", .directInterfaceEvent, 33678, "8f5e547ce6eea57b"),
        file("badge-pop-1.wav", .directInterfaceEvent, 28878, "fa0e42bca6e56f27"),
        file("badge-pop-2.wav", .directInterfaceEvent, 28878, "dd026b4f1b9db631"),
        file("badge-pop-3.wav", .directInterfaceEvent, 28878, "8170cfb7685d9a3d"),
        file("pen-screen-bed-1.wav", .penBed, 285674, "c4c6ead4f5dac3d4", admitted: true),
        file("pencil-paper-bed-1.wav", .penBed, 285674, "dc2b17aefa2ab5e3", admitted: true),
        file("handwriting-bed-1.wav", .penBed, 285674, "66793ca7443e8c08", admitted: true),
        file("eraser-bed-1.wav", .penBed, 285674, "04b4047d2c11388e", admitted: true),
        file("pencil-paper-bed-2.wav", .penBed, 285674, "2a43f0ea47f90da1"),
        file("handwriting-bed-2.wav", .penBed, 285674, "cac6c1f2e76c36a7"),
        file("eraser-bed-2.wav", .penBed, 285674, "fc467e2cd2384c2b"),
        file("helpii-text-open.wav", .chime, 134444, "9d2bcc88adf9cb7f", admitted: true),
        file("helpii-text-send.wav", .chime, 96044, "9d6904aaca2daea6", admitted: true),
        file("helpii-text-receive.wav", .chime, 134444, "0d4e76bddc8c48e8", admitted: true),
        file("helpii-text-close.wav", .chime, 163244, "7a905a8d9731de45", admitted: true),
        file("agent-done.wav", .chime, 199758, "f3afa785277babbd", admitted: true),
        file("agent-launch.wav", .chime, 153678, "20d525b387508fe5", admitted: true),
        file("agent-needs-you.wav", .chime, 207438, "5896ca2a0a165f9c", admitted: true),
        file("home-reveal.wav", .chime, 337998, "e64238ef9b73c2c4", admitted: true),
        file("agent-close.wav", .chime, 215118, "35dfa883c53a911d"),
        file("helpii-question.wav", .chime, 163244, "f5803c8bb99c56fe"),
        file("helpii-surprised.wav", .chime, 96044, "43a4b8bcf2cb22af"),
        file("connection-question.wav", .chime, 288044, "0a208fa2a9c4a0ce"),
        file("hatching.wav", .chime, 1141588, "ff88e52c78a9a316"),
        file("skill-up.wav", .chime, 151724, "53ab5104d4e0376b"),
        file("skill-down.wav", .chime, 217588, "3fc2c30357a91ee6"),
        file("tapback-thumbs-up.wav", .chime, 99468, "44549ca08adab680"),
    ]

    private static func file(_ fileName: String, _ need: SoundResourceNeed, _ byteCount: Int, _ sha256Prefix: String, admitted: Bool = false) -> SoundResourceFile {
        SoundResourceFile(fileName: fileName, need: need, byteCount: byteCount, sha256Prefix: sha256Prefix, isAdmitted: admitted)
    }
}
