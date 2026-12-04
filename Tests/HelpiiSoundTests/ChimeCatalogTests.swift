import Foundation
import Testing
@testable import HelpiiSound

@Suite("Chime catalog")
struct ChimeCatalogTests {
    @Test("Missing-file fallback map", arguments: Chime.allCases)
    func fallbacks(chime: Chime) {
        switch chime {
        case .homeReveal: #expect(chime.missingFileFallback == .hatching)
        case .helpiiReveal, .integrationPop: #expect(chime.missingFileFallback == .skillUp)
        default: #expect(chime.missingFileFallback == nil)
        }
    }

    @Test("Volumes stay inside the expected range, and each chime has at least one trigger or is documented as unplayed")
    func coverage() {
        #expect(ChimeTrigger.allCases.allSatisfy { $0.volume >= 0.18 && $0.volume <= 0.95 })
        #expect(ChimeTrigger.allCases.map(\.volume).min() == 0.18)
        #expect(ChimeTrigger.allCases.map(\.volume).max() == 0.95)
        let triggered = Set(ChimeTrigger.allCases.map(\.chime))
        #expect(Set(Chime.allCases).subtracting(triggered) == [.helpiiReveal, .revealBoot])
    }

    @Test("Spot checks of named triggers", arguments: [
        (ChimeTrigger.typedTextSubmitted, Chime.textSend, Float(0.70), ChimeEntryPoint.b),
        (.replyTextArrived, .textReceive, 0.70, .b),
        (.controlDoubleTapOpenedTextInput, .textOpen, 0.70, .b),
        (.notchClosed, .textClose, 0.70, .b),
        (.pushToTalkStarted, .textOpen, 0.35, .c),
        (.dictationSessionStarted, .textOpen, 0.35, .c),
        (.dictationKeyPressed, .textOpen, 0.22, .a),
        (.dictationTranscribing, .textReceive, 0.60, .a),
        (.dictationEndedQuietly, .textClose, 0.50, .a),
        (.jobReportWithChime, .agentDone, 0.70, .b),
        (.macStepRequested, .agentNeedsYou, 0.80, .b),
        (.launchingAgentMode, .agentLaunch, 0.55, .b),
        (.userStoppedAgent, .agentClose, 0.35, .b),
        (.tourRevealNotchOpenedOnHome, .homeReveal, 0.70, .a),
        (.drawnTourIntegrationPop, .integrationPop, 0.30, .a),
        (.paywallCardToggledOff, .skillDown, 0.18, .a),
        (.preSignInQuestion, .helpiiQuestion, 0.95, .b),
        (.steerAcknowledged, .steerTapback, 0.60, .a),
        (.preSignInHatch, .hatching, 0.85, .b),
    ])
    func spotChecks(trigger: ChimeTrigger, chime: Chime, volume: Float, entry: ChimeEntryPoint) {
        #expect(trigger.chime == chime)
        #expect(trigger.volume == volume)
        #expect(trigger.entry == entry)
    }

    @Test("Only the mic cues go through entry C")
    func microphoneCues() {
        let cues = Set(ChimeTrigger.allCases.filter { $0.entry == .c })
        #expect(cues == [.pushToTalkStarted, .jobCardVoiceFollowUpStarted, .dictationSessionStarted])
        #expect(cues.allSatisfy { $0.chime == .textOpen && $0.volume == 0.35 })
    }

    @Test("Every trigger names a context")
    func contexts() {
        #expect(ChimeTrigger.allCases.allSatisfy { !$0.context.isEmpty })
    }

    @Test("Preparation sites of entry D")
    func preparationSites() {
        #expect(ChimePreparationSite.skillToggle.chimes == [.skillUp, .skillDown])
        #expect(ChimePreparationSite.textInputOpening.chimes == [.textOpen])
        #expect(ChimePreparationSite.voicePaths.chimes.isEmpty)
    }
}

@Suite("Chime lead-in decision")
struct ChimeLeadInTests {
    @Test("Base lead-in depends on the transport")
    func base() {
        #expect(ChimeLeadIn.base(outputIsBluetooth: false) == 0.09)
        #expect(ChimeLeadIn.base(outputIsBluetooth: true) == 0.5)
    }

    @Test("Decision table", arguments: [
        // rendering, base, warm-up age, needs warm-up, result
        (true, 0.09, Double?.none, false, Double?.none),
        (true, 0.09, nil, true, nil),
        (true, 0.5, 10, true, nil),
        (false, 0.09, nil, false, 0.09),
        (false, 0.09, nil, true, 0.09),
        (false, 0.5, nil, false, 0.5),
        (false, 0.09, 3.01, false, 0.09),
        (false, 0.09, 3.01, true, 0.09),
        (false, 0.5, 100, false, 0.5),
        (false, 0.5, 0.125, false, 0.375),
        (false, 0.5, 0.125, true, 0.375),
        (false, 0.5, 0, false, 0.5),
        (false, 0.09, 0.09, false, nil),
        (false, 0.09, 0.09, true, 0.09),
        (false, 0.09, 1, false, nil),
        (false, 0.09, 1, true, 0.09),
        (false, 0.09, 3, false, nil),
        (false, 0.09, 3, true, 0.09),
    ])
    func table(rendering: Bool, base: Double, age: Double?, needsWarmUp: Bool, expected: Double?) {
        #expect(ChimeLeadIn.delay(alreadyRendering: rendering, base: base, warmupAge: age, needsWarmUp: needsWarmUp) == expected)
    }
}

@Suite("Silent warm-up file")
struct ChimeSilenceTests {
    @Test("0.75 s of 48 kHz mono 16-bit silence with a canonical header")
    func header() {
        let wav = ChimeSilence.warmupWAV
        let frames = 36_000
        #expect(wav.count == 44 + frames * 2)
        #expect(String(decoding: wav[0..<4], as: UTF8.self) == "RIFF")
        #expect(String(decoding: wav[8..<16], as: UTF8.self) == "WAVEfmt ")
        #expect(String(decoding: wav[36..<40], as: UTF8.self) == "data")
        func uint32(_ offset: Int) -> UInt32 { wav[offset..<(offset + 4)].reversed().reduce(0) { $0 << 8 | UInt32($1) } }
        func uint16(_ offset: Int) -> UInt16 { wav[offset..<(offset + 2)].reversed().reduce(0) { $0 << 8 | UInt16($1) } }
        #expect(uint32(4) == UInt32(frames * 2 + 36))
        #expect(uint32(16) == 16)
        #expect(uint16(20) == 1)
        #expect(uint16(22) == 1)
        #expect(uint32(24) == 48_000)
        #expect(uint32(28) == 96_000)
        #expect(uint16(32) == 2)
        #expect(uint16(34) == 16)
        #expect(uint32(40) == UInt32(frames * 2))
        #expect(wav[44...].allSatisfy { $0 == 0 })
    }
}
