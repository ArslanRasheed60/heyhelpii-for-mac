import Foundation
import Testing

@Suite struct VoiceLanguageNativeNameTests {
    /// Uses the Mac's own locale data.
    @Test func nativeNames() {
        #expect(VoiceLanguageCatalog.nativeName(code: "fr", englishName: "French") == "Français")
        #expect(VoiceLanguageCatalog.nativeName(code: "ru", englishName: "Russian") == "Русский")
        #expect(VoiceLanguageCatalog.nativeName(code: "ja", englishName: "Japanese") == "日本語")
        #expect(VoiceLanguageCatalog.nativeName(code: "en", englishName: "English") == nil)
    }
}

@testable import VoiceKit

/// Item 1 lists these vectors.
@Suite("Voice math")
struct VoiceMathTests {
    @Test func levelVectors() {
        expectClose(VoiceAudioMath.level(rms: 0.05), 0.51)
        expectClose(VoiceAudioMath.level(rms: 0.1), 1.0, "clamped")
        expectClose(VoiceAudioMath.level(rms: 0), 0)
    }

    @Test func levelFromSamplesIsTheRmsFormula() {
        expectClose(VoiceAudioMath.level(pcm16: constantPCM16(frames: 2400, amplitude: 0.05)), 0.51, tolerance: 0.0005)
        expectClose(VoiceAudioMath.level(pcm16: constantPCM16(frames: 2400, amplitude: 0.5)), 1.0)
        // rms of a square wave of ±0.05 is 0.05.
        var square = Data()
        for index in 0..<2400 {
            let sample = Int16((index % 2 == 0 ? 0.05 : -0.05) * 32768)
            withUnsafeBytes(of: sample.littleEndian) { square.append(contentsOf: $0) }
        }
        expectClose(VoiceAudioMath.level(pcm16: square), 0.51, tolerance: 0.0005)
    }

    @Test func anEmptyChunkMeansNoUpdate() {
        #expect(VoiceAudioMath.level(pcm16: Data()) == nil)
        #expect(VoiceAudioMath.level(pcm16: Data([0])) == nil)
    }

    @Test func levelDecay() {
        expectClose(VoiceAudioMath.decayedLevel(0.1, previous: 0.5), 0.36)
        expectClose(VoiceAudioMath.decayedLevel(0.9, previous: 0.5), 0.9)
        var model = VoiceLevelModel()
        model.update(1)
        model.update(0)
        expectClose(model.level, 0.72)
        model.update(0)
        expectClose(model.level, 0.72 * 0.72)
        model.reset()
        #expect(model.level == 0)
    }

    @Test func lineAudioSeconds() {
        expectClose(VoiceAudioMath.lineAudioSeconds(bytes: 48000, localRate: 1.25), 0.8)
        expectClose(VoiceAudioMath.lineAudioSeconds(bytes: 48000), 1.0)
        expectClose(VoiceAudioMath.lineAudioSeconds(bytes: 48000, localRate: 0.5), 2.0)
    }

    @Test func truncationArithmetic() {
        #expect(VoiceAudioMath.playedMilliseconds(playedFrames: 12000) == 500)
        #expect(VoiceAudioMath.playedMilliseconds(playedFrames: -5) == 0)
        #expect(VoiceAudioMath.receivedMilliseconds(bytes: 48000) == 1000)
        #expect(VoiceAudioMath.truncationEndMilliseconds(playedFrames: 12000, receivedBytes: 48000) == 500)
        #expect(VoiceAudioMath.truncationEndMilliseconds(playedFrames: 0, receivedBytes: 48000) == nil)
        #expect(VoiceAudioMath.truncationEndMilliseconds(playedFrames: 24000, receivedBytes: 48000) == nil)
        #expect(VoiceAudioMath.truncationEndMilliseconds(playedFrames: 30000, receivedBytes: 48000) == nil)
    }

    @Test func lineEstimate() {
        expectClose(VoiceAudioMath.lineEstimateSeconds(words: 13), 4.44)
        expectClose(VoiceAudioMath.lineEstimateSeconds(words: 25), 6.0)
        expectClose(VoiceAudioMath.lineEstimateSeconds(words: 1), 1.6)
        expectClose(VoiceAudioMath.lineEstimateSeconds(words(13)), 4.44)
        expectClose(VoiceAudioMath.lineEstimateSeconds("  two   words \n"), 1.6)
    }

    @Test func textOnlyCaption() {
        // min(max(0.6, 0.24·w), 0.8·estimate)
        expectClose(VoiceAudioMath.textOnlyCaptionSeconds(words: 1), 0.6)
        expectClose(VoiceAudioMath.textOnlyCaptionSeconds(words: 13), min(3.12, 0.8 * 4.44))
        expectClose(VoiceAudioMath.textOnlyCaptionSeconds(words: 100), 0.8 * 6)
    }

    @Test func voiceCaption() {
        expectClose(VoiceAudioMath.voiceCaptionSeconds(characters: 58, speed: 1), 4.0)
        expectClose(VoiceAudioMath.voiceCaptionSeconds(characters: 1, speed: 1), 0.8)
        // Speed floors at 0.5 in this formula.
        expectClose(VoiceAudioMath.voiceCaptionSeconds(characters: 58, speed: 0.1), 58 / (0.5 * 14.5))
    }

    @Test func lineGapIsThirtyFiveHundredths() {
        #expect(VoiceAudioMath.lineGapBytes == 16_800)
        expectClose(VoiceAudioMath.lineAudioSeconds(bytes: VoiceAudioMath.lineGapBytes), 0.35)
        #expect(VoiceAudioMath.silence(seconds: 0.3).count == 14_400)
    }

    @Test func floatConversionFactor() {
        let samples = VoiceAudioMath.floatSamples(pcm16: constantPCM16(frames: 2, amplitude: 0.5))
        #expect(samples.count == 2)
        expectClose(Double(samples[0]), 0.5, tolerance: 0.0001)
    }

    @Test func playbackRate() {
        #expect(VoicePlaybackRate.clamped(0.1) == 0.5)
        #expect(VoicePlaybackRate.clamped(3) == 2)
        #expect(VoicePlaybackRate.clamped(1.25) == 1.25)
        #expect(VoicePlaybackRate.isBypassed(1.005))
        #expect(VoicePlaybackRate.isBypassed(1))
        #expect(!VoicePlaybackRate.isBypassed(1.25))
        #expect(!VoicePlaybackRate.isBypassed(1.01))
    }
}

@Suite("Speech-like accumulators")
struct TurnAudioAuditTests {
    @Test func oneChunkAtTheContractsExample() {
        var audit = TurnAudioAudit()
        // 0.1 s of 0.05 rms is level 0.51: speech-like in every tier.
        audit.add(chunk: constantPCM16(frames: 2400, amplitude: 0.05), at: 7)
        expectClose(audit.capturedSeconds, 0.1)
        expectClose(audit.speechLikeSeconds, 0.1)
        expectClose(audit.alwaysOnSpeechLikeSeconds, 0.1)
        expectClose(audit.bargeInSpeechLikeSeconds, 0.1)
        expectClose(audit.peakLevel, 0.51, tolerance: 0.0005)
        #expect(audit.lastSpeechLikeCaptureAt == 7)
        #expect(audit.nonSilentChunkCount == 1)
    }

    @Test func tiersAreInclusive() {
        var audit = TurnAudioAudit()
        audit.add(chunkBytes: 4800, level: 0.045, at: 1)
        expectClose(audit.speechLikeSeconds, 0.1)
        #expect(audit.alwaysOnSpeechLikeSeconds == 0)
        #expect(audit.lastSpeechLikeCaptureAt == nil)
        audit.add(chunkBytes: 4800, level: 0.075, at: 2)
        expectClose(audit.alwaysOnSpeechLikeSeconds, 0.1)
        #expect(audit.lastSpeechLikeCaptureAt == 2)
        #expect(audit.bargeInSpeechLikeSeconds == 0)
        audit.add(chunkBytes: 4800, level: 0.22, at: 3)
        expectClose(audit.bargeInSpeechLikeSeconds, 0.1)
        expectClose(audit.capturedSeconds, 0.3)
    }

    @Test func silenceCountsAsCapturedOnly() {
        var audit = TurnAudioAudit()
        audit.add(chunkBytes: 4800, level: 0, at: 1)
        expectClose(audit.capturedSeconds, 0.1)
        #expect(audit.speechLikeSeconds == 0)
        #expect(audit.nonSilentChunkCount == 0)
        #expect(audit.hasAnyAudio)
    }
}

@Suite("Commit gates")
struct CommitGateTests {
    private func audit(_ seconds: Double = 0, peak: Double = 0, level: (TurnAudioAudit) -> TurnAudioAudit = { $0 }) -> TurnAudioAudit {
        var audit = TurnAudioAudit()
        audit.audioBytes = 4800
        audit.peakLevel = peak
        return level(audit)
    }

    @Test func holdHasSpeech() {
        #expect(!VoiceCommitGates.holdHasSpeech(TurnAudioAudit()))
        var a = audit()
        #expect(!VoiceCommitGates.holdHasSpeech(a))
        a.speechLikeSeconds = 0.16
        #expect(VoiceCommitGates.holdHasSpeech(a))
        var b = audit(peak: 0.16)
        #expect(VoiceCommitGates.holdHasSpeech(b))
        b.peakLevel = 0.159
        #expect(!VoiceCommitGates.holdHasSpeech(b))
    }

    @Test func deadAir() {
        #expect(VoiceCommitGates.isDeadAir(TurnAudioAudit()))
        #expect(VoiceCommitGates.isDeadAir(audit(peak: 0)))
        #expect(!VoiceCommitGates.isDeadAir(audit(peak: 0.001)))
    }

    @Test func alwaysOnNormal() {
        #expect(!VoiceCommitGates.alwaysOnNormal(TurnAudioAudit()))
        var a = audit()
        a.alwaysOnSpeechLikeSeconds = 0.28
        #expect(VoiceCommitGates.alwaysOnNormal(a))
        #expect(VoiceCommitGates.alwaysOnNormal(audit(peak: 0.22)))
        #expect(!VoiceCommitGates.alwaysOnNormal(audit(peak: 0.21)))
    }

    @Test func bargeInUsesNormalGateOnlyWithTrustAndNoFreshAudio() {
        var loudEnoughForNormal = audit(peak: 0.3)
        loudEnoughForNormal.bargeInSpeechLikeSeconds = 0.05

        #expect(
            VoiceCommitGates.alwaysOnBargeIn(
                loudEnoughForNormal, echoCancellationTrusted: true, secondsSinceResponseFirstAudio: 2))
        #expect(
            VoiceCommitGates.alwaysOnBargeIn(
                loudEnoughForNormal, echoCancellationTrusted: true, secondsSinceResponseFirstAudio: nil))
        // Fresh audio within 0.7 s takes the strict gate.
        #expect(
            !VoiceCommitGates.alwaysOnBargeIn(
                loudEnoughForNormal, echoCancellationTrusted: true, secondsSinceResponseFirstAudio: 0.5))
        // Untrusted always takes the strict gate.
        #expect(
            !VoiceCommitGates.alwaysOnBargeIn(
                loudEnoughForNormal, echoCancellationTrusted: false, secondsSinceResponseFirstAudio: 2))

        var strict = audit(peak: 0.22)
        strict.bargeInSpeechLikeSeconds = 0.20
        #expect(VoiceCommitGates.alwaysOnBargeIn(strict, echoCancellationTrusted: false, secondsSinceResponseFirstAudio: nil))
        strict.peakLevel = 0.21
        #expect(!VoiceCommitGates.alwaysOnBargeIn(strict, echoCancellationTrusted: false, secondsSinceResponseFirstAudio: nil))
        #expect(!VoiceCommitGates.alwaysOnBargeIn(TurnAudioAudit(), echoCancellationTrusted: true, secondsSinceResponseFirstAudio: 2))
    }

    @Test func trustedEchoCancellationNeedsAllThree() {
        #expect(EchoCancellationState(isActive: true, hasDuplexEngine: true, lastObservedOutputTransport: "built_in").isTrusted)
        #expect(!EchoCancellationState(isActive: false, hasDuplexEngine: true, lastObservedOutputTransport: "built_in").isTrusted)
        #expect(!EchoCancellationState(isActive: true, hasDuplexEngine: false, lastObservedOutputTransport: "built_in").isTrusted)
        #expect(!EchoCancellationState(isActive: true, hasDuplexEngine: true, lastObservedOutputTransport: "bluetooth").isTrusted)
        #expect(EchoCancellationState().snapshotWord == "upgrading")
        #expect(
            EchoCancellationState(isActive: true, hasDuplexEngine: true, lastObservedOutputTransport: "usb").snapshotWord
                == "untrusted_route")
        #expect(
            EchoCancellationState(isActive: true, hasDuplexEngine: true, lastObservedOutputTransport: "built_in").snapshotWord
                == "trusted")
    }
}
