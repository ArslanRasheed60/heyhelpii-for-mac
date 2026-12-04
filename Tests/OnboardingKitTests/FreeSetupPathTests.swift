import AppKit
import Foundation
import SettingsKit
import SwiftUI
import Testing
@testable import OnboardingKit

/// Someone with no key and no money can get going: the setup pages point to a free key, and the Mac's own voice
/// points to a better free voice.
@MainActor
@Suite struct FreeSetupPathTests {
    @Test func geminiIsTheFreeWayToStartOnTheModelPage() {
        #expect(SetupCopy.modelProviderTag(id: "gemini") == "Free tier")
        for id in ["anthropic", "openai", "custom", "someone-new"] { #expect(SetupCopy.modelProviderTag(id: id) == nil, "\(id)") }
    }

    @Test func fishAudioIsTheFreeVoice() {
        #expect(SetupCopy.voiceProviderTag(id: "fishAudio") == "Free model")
        for id in ["gemini", "openai", "deepgram", "elevenLabs", "someone-new"] { #expect(SetupCopy.voiceProviderTag(id: id) == nil, "\(id)") }
    }

    @Test func everyProviderLinksToWhereItsKeyIsMade() {
        let expected: [String: (String, String)] = [
            "gemini": ("Get a free key", "https://aistudio.google.com/apikey"),
            "anthropic": ("Get a key", "https://console.anthropic.com/settings/keys"),
            "openai": ("Get a key", "https://platform.openai.com/api-keys"),
            "custom": ("Run models locally with Ollama", "https://ollama.com"),
            "fishAudio": ("Get a free key", "https://fish.audio/app/api-keys/"),
            "elevenLabs": ("Get a key", "https://elevenlabs.io/app/settings/api-keys"),
            "deepgram": ("Get a key", "https://console.deepgram.com"),
        ]
        for (id, (title, address)) in expected {
            let link = SetupCopy.keyLink(provider: id)
            #expect(link?.title == title, "\(id)")
            #expect(link?.url.absoluteString == address, "\(id)")
            #expect(link?.url.scheme == "https", "\(id)")
        }
        #expect(SetupCopy.keyLink(provider: "someone-new") == nil)
    }

    /// Only Gemini's link has more behind an info button: what its free tier costs in limits and privacy.
    @Test func geminisFreeTierIsExplainedBehindTheInfoButton() {
        #expect(SetupCopy.keyLink(provider: "gemini")?.info == "Google's free tier has rate limits, and Google may use free-tier prompts to improve its products.")
        for id in ["anthropic", "openai", "custom", "fishAudio", "elevenLabs", "deepgram"] {
            #expect(SetupCopy.keyLink(provider: id)?.info == nil, "\(id)")
        }
    }

    @Test func theLinkShowsOnlyUntilTheProviderIsConnected() {
        #expect(SetupKeyLink.isShown(isConnected: false))
        #expect(!SetupKeyLink.isShown(isConnected: true))
    }

    /// The tip shows on the way to the Mac's own voice, and only while that voice is a plain one.
    @Test func theMacVoiceTipShowsOnlyForAPlainMacVoice() {
        #expect(SetupReadiness.showsMacVoiceTip(skip: .macVoice, hasNaturalVoice: false))
        #expect(!SetupReadiness.showsMacVoiceTip(skip: .macVoice, hasNaturalVoice: true))
        #expect(!SetupReadiness.showsMacVoiceTip(skip: .savedVoice, hasNaturalVoice: false))
        #expect(!SetupReadiness.showsMacVoiceTip(skip: nil, hasNaturalVoice: false))
    }

    /// Short, sentence case, and calm.
    @Test func theNewWordsAreShortAndCalm() {
        let links = ["gemini", "anthropic", "openai", "custom", "fishAudio", "elevenLabs", "deepgram"].compactMap { SetupCopy.keyLink(provider: $0) }
        let words = links.map(\.title) + links.compactMap(\.info) + [SetupCopy.freeTier, SetupCopy.freeModel, MacVoiceTip.title, MacVoiceTip.openTitle, MacVoiceTip.text]
        for text in words {
            #expect(!text.contains("!"), "\(text)")
            #expect(text.first?.isUppercase == true, "\(text)")
        }
        for text in links.map(\.title) + [SetupCopy.freeTier, SetupCopy.freeModel, MacVoiceTip.openTitle] {
            #expect(text.split(separator: " ").count <= 5, "\(text)")
        }
    }

    /// The tag sits beside the name without making the card taller or cutting the name, and VoiceOver hears it.
    @Test func aTaggedCardKeepsItsHeight() {
        func card(_ tag: String?) -> NSSize {
            let view = NSHostingView(rootView: OnboardingChoiceCard(title: "Google Gemini", detail: "Gemini models · voices", isSelected: false, accent: .blue, tag: tag) {}.frame(width: 197))
            return view.fittingSize
        }
        #expect(card("Free tier").height == card(nil).height)
        #expect(OnboardingChoiceCard.spokenTitle(title: "Google Gemini", tag: "Free tier") == "Google Gemini, Free tier")
        #expect(OnboardingChoiceCard.spokenTitle(title: "Deepgram", tag: nil) == "Deepgram")
        // The name and tag fit the card's room for them: 197 less 10 of padding each side, the 15-point mark, the
        // 8-point gap and the 5-point gap before the tag.
        let name = NSHostingView(rootView: Text("Google Gemini").font(.system(size: 12.5, weight: .semibold)).fixedSize()).fittingSize.width
        let tag = NSHostingView(rootView: OnboardingTag(text: "Free tier", accent: .blue)).fittingSize.width
        #expect(name + 5 + tag <= 197 - 20 - 15 - 8)
    }
}
