import Foundation
import Testing

@testable import VoiceKit

@Suite("Audio topology")
struct AudioTopologyTests {
    @Test func transportCodesMapToTheirCategories() {
        #expect(AudioTopologyRules.transportCategory(kCode("bltn")) == "built_in")
        #expect(AudioTopologyRules.transportCategory(kCode("blue")) == "bluetooth")
        #expect(AudioTopologyRules.transportCategory(kCode("blea")) == "bluetooth")
        #expect(AudioTopologyRules.transportCategory(kCode("usb ")) == "usb")
        #expect(AudioTopologyRules.transportCategory(kCode("hdmi")) == "hdmi")
        #expect(AudioTopologyRules.transportCategory(kCode("dprt")) == "displayport")
        #expect(AudioTopologyRules.transportCategory(kCode("airp")) == "airplay")
        #expect(AudioTopologyRules.transportCategory(kCode("virt")) == "virtual")
        #expect(AudioTopologyRules.transportCategory(kCode("grup")) == "aggregate")
        #expect(AudioTopologyRules.transportCategory(kCode("thun")) == "thunderbolt")
        #expect(AudioTopologyRules.transportCategory(kCode("pci ")) == "pci")
        #expect(AudioTopologyRules.transportCategory(kCode("1394")) == "firewire")
        #expect(AudioTopologyRules.transportCategory(kCode("eavb")) == "avb")
        #expect(AudioTopologyRules.transportCategory(kCode("ccwd")) == "continuity_capture")
        #expect(AudioTopologyRules.transportCategory(kCode("ccwl")) == "continuity_capture")
        #expect(AudioTopologyRules.transportCategory(0) == "unknown")
    }

    @Test func aHeadsetPassesAndAPlainSpeakerDoesNot() {
        func check(_ transport: String, _ name: String, _ inputs: Set<String>, _ source: UInt32? = nil) -> Bool {
            AudioTopologyRules.outputIsHeadphones(
                transportCategory: transport, outputName: name, inputDeviceNames: inputs, builtInDataSource: source)
        }
        #expect(check("bluetooth", "AirPods", ["AirPods", "MacBook Mic"]))
        #expect(check("usb", "Headset", ["Headset"]))
        #expect(!check("bluetooth", "Speaker", ["MacBook Mic"]))
        #expect(!check("usb", "unknown", ["unknown"]))
        #expect(!check("bluetooth", "", [""]))
    }

    @Test func builtInCountsOnlyOnTheHeadphoneDataSource() {
        func check(_ source: UInt32?) -> Bool {
            AudioTopologyRules.outputIsHeadphones(
                transportCategory: "built_in", outputName: "MacBook Speakers", inputDeviceNames: ["MacBook Speakers"],
                builtInDataSource: source)
        }
        #expect(check(kCode("hdpn")))
        #expect(!check(kCode("ispk")))
        #expect(!check(nil))
    }

    @Test func otherTransportsAreNeverHeadphones() {
        for transport in ["hdmi", "displayport", "airplay", "virtual", "aggregate", "unknown"] {
            #expect(
                !AudioTopologyRules.outputIsHeadphones(
                    transportCategory: transport, outputName: "X", inputDeviceNames: ["X"],
                    builtInDataSource: AudioTopologyRules.headphoneDataSource))
        }
    }

    @Test func startGateReadsTheSnapshot() {
        let speakers = AudioTopologySnapshot(outputIsHeadphones: false)
        let phones = AudioTopologySnapshot(outputIsHeadphones: true)
        #expect(HandsFreeGate.decideStart(experimentEnabled: true, topology: phones) == .start)
        #expect(HandsFreeGate.decideStart(experimentEnabled: false, topology: phones) == .flagOff)
        #expect(
            HandsFreeGate.decideStart(experimentEnabled: true, topology: speakers)
                == .refused(message: VoiceCopy.alwaysOnNeedsHeadphones))
    }

    @Test func onlyBuiltInOutputIsTrusted() {
        #expect(AudioTopologySnapshot(defaultOutputTransportCategory: "built_in").outputIsBuiltIn)
        #expect(!AudioTopologySnapshot(defaultOutputTransportCategory: "bluetooth").outputIsBuiltIn)
    }

    @Test func fingerprintNamesMissingDevices() {
        #expect(AudioTopologySnapshot().duplexFingerprint == "no_default_input|no_default_output")
        #expect(AudioTopologySnapshot(defaultInputUID: "a", defaultOutputUID: "b").duplexFingerprint == "a|b")
    }

    @Test func verdictsPersistUnderTheirKeyAndStillExpire() throws {
        let suite = try #require(UserDefaults(suiteName: "voicekit.tests.\(UUID().uuidString)"))
        let preferences = VoicePreferences(defaults: suite)
        #expect(preferences.duplexVerdicts == DuplexTopologyVerdicts())
        var verdicts = DuplexTopologyVerdicts()
        verdicts.record(.zombie, for: "a|b", now: 1_000)
        preferences.duplexVerdicts = verdicts
        #expect(suite.data(forKey: "RealtimeDuplexAECTopologyVerdicts") != nil)
        let read = preferences.duplexVerdicts
        #expect(read.verdict(for: "a|b", now: 1_000 + 1_209_599) == .zombie)
        #expect(read.verdict(for: "a|b", now: 1_000 + 1_209_600) == nil)
    }

    @Test func aCorruptVerdictStoreReadsAsEmpty() throws {
        let suite = try #require(UserDefaults(suiteName: "voicekit.tests.\(UUID().uuidString)"))
        suite.set(Data([1, 2, 3]), forKey: VoiceDefaultsKey.duplexVerdicts)
        #expect(VoicePreferences(defaults: suite).duplexVerdicts == DuplexTopologyVerdicts())
    }

    private func kCode(_ text: String) -> UInt32 {
        text.utf8.reduce(0) { $0 << 8 | UInt32($1) }
    }
}

@Suite("Notes on a voice turn")
struct VoiceNotesTests {
    @Test func announcementIsPrefixed() {
        #expect(VoiceAnnouncement.message("done") == "[helpii update] done")
    }

    @Test func timeNoteGoesAtMostEvery600Seconds() {
        var gate = CurrentTimeNoteGate()
        let answers = [100, 699.9, 700, 701].map { gate.shouldSend(now: $0) }
        #expect(answers == [true, false, true, false])
    }

    @Test func screenLongEdgeFollowsTheScreenCount() {
        #expect(VoiceScreenAttachment.longEdge(screenCount: 1, drawingMode: false) == 768)
        #expect(VoiceScreenAttachment.longEdge(screenCount: 2, drawingMode: false) == 640)
        #expect(VoiceScreenAttachment.longEdge(screenCount: 5, drawingMode: false) == 640)
        #expect(VoiceScreenAttachment.longEdge(screenCount: 1, drawingMode: true) == nil)
        #expect(VoiceScreenAttachment.longEdge(screenCount: 0, drawingMode: false) == nil)
    }

    @Test func earsLineUsesFixedNamesAndSkipsMissingMoments() {
        var line = EarsTimingLine(warm: true, outcome: "heard")
        line.heldMilliseconds = 900
        line.releaseToWordsMilliseconds = 120
        #expect(line.text == "[one brain ears] warm=true outcome=heard held_ms=900 release_to_words_ms=120")
    }

    @Test func fixedLinesAreVerbatim() {
        #expect(
            VoiceCopy.alwaysOnCouldNotConnect
                == "always-on failed to connect. make sure you're online, then triple-tap control to retry.")
        #expect(
            VoiceCopy.draftCopiedToClipboard
                == "I drafted that for you, but I couldn't drop it straight into the field — I've copied it to your clipboard, so just press Command-V to paste it in.")
        #expect(
            VoiceCopy.draftFieldUnsafe
                == "Your draft is ready, but that field didn't look safe to fill automatically, so I didn't touch it. Should I put it on your clipboard?")
        #expect(
            VoiceCopy.draftClipboardFailedSuffix
                == "Note: copying to the clipboard failed, so ask again if you still want the text.")
    }
}
