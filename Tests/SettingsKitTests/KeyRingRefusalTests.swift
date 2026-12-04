import Foundation
import Testing
@testable import SettingsKit

/// A voice key card whose provider checks a key after it is saved and can refuse it later.
@MainActor
private final class CheckingKeyRing: KeyRingSettingsServices {
    enum Verdict { case accepted, refused, unknown }

    let providers = [
        KeyRingProviderOption(id: "fishAudio", name: "Fish Audio", placeholder: "Fish Audio API key"),
        KeyRingProviderOption(id: "gemini", name: "Google Gemini", placeholder: "Gemini API key"),
    ]
    var selectedProviderID = "fishAudio"
    var keys: [String: KeyRingSavedKey] = [:]
    /// The revision each provider refused, as the app keeps it.
    var refused: [String: String] = [:]
    /// What the next check finds.
    var verdict = Verdict.unknown
    var checks: [String] = []

    func selectProvider(_ id: String) { selectedProviderID = id }
    func savedKey(provider: String) -> KeyRingSavedKey? { keys[provider] }
    func saveKey(_ raw: String, provider: String) throws {
        keys[provider] = KeyRingSavedKey(hint: String(raw.suffix(4)), revision: UUID().uuidString)
    }
    func removeKey(provider: String) throws { keys[provider] = nil }

    func keyProblem(provider: String) -> String? {
        guard let revision = keys[provider]?.revision, refused[provider] == revision else { return nil }
        return KeyRingCopy.keyRefused(providers.first { $0.id == provider }?.name ?? provider)
    }

    func checkSavedKey(provider: String) async {
        checks.append(provider)
        await Task.yield()
        switch verdict {
        case .refused: refused[provider] = keys[provider]?.revision
        case .accepted: refused[provider] = nil
        case .unknown: break
        }
    }
}

@MainActor
@Suite struct KeyRingRefusalTests {
    static let fishLine = "Fish Audio didn't accept this key. Copy it again from your Fish Audio account and paste it here."

    @Test func theCopyNamesTheProvider() {
        #expect(KeyRingCopy.keyRefused("Fish Audio") == Self.fishLine)
    }

    @Test func aRefusalThatArrivesAfterTheSaveShowsOnTheFailureLine() async {
        let services = CheckingKeyRing()
        let card = KeyRingCardModel(title: KeyRingCopy.voiceTitle, detail: KeyRingCopy.voiceDetail, services: services)
        services.verdict = .refused
        #expect(card.saveKey("fish-key-0001"))
        // Saved at once; the check's answer comes after.
        #expect(card.saved != nil && card.failureLine == nil)
        await card.keyChecked()
        #expect(services.checks == ["fishAudio"])
        #expect(card.keyProblem == Self.fishLine && card.failureLine == Self.fishLine && card.saved != nil)

        // A failure of the card's own comes first; once it clears, the refusal shows again.
        card.failure = KeyRingCopy.removeFailed
        #expect(card.failureLine == KeyRingCopy.removeFailed)
        card.failure = nil
        #expect(card.failureLine == Self.fishLine)

        // A working key clears it.
        services.verdict = .accepted
        #expect(card.saveKey("fish-key-0002"))
        #expect(card.failureLine == nil)
        await card.keyChecked()
        #expect(card.failureLine == nil)
    }

    @Test func noAnswerShowsNothing() async {
        let services = CheckingKeyRing()
        let card = KeyRingCardModel(title: KeyRingCopy.voiceTitle, detail: KeyRingCopy.voiceDetail, services: services)
        services.verdict = .unknown
        #expect(card.saveKey("fish-key-0001"))
        await card.keyChecked()
        #expect(card.failureLine == nil && card.keyProblem == nil)
    }

    /// Refused later, by a line or a sample: the card shows it when it is next shown, and not for another provider.
    @Test func aRefusalMarkedElsewhereShowsWhenTheCardRefreshes() async throws {
        let services = CheckingKeyRing()
        let card = KeyRingCardModel(title: KeyRingCopy.voiceTitle, detail: KeyRingCopy.voiceDetail, services: services)
        #expect(card.saveKey("fish-key-0001"))
        await card.keyChecked()
        #expect(card.failureLine == nil)
        services.refused["fishAudio"] = try #require(services.keys["fishAudio"]).revision
        card.refresh()
        #expect(card.failureLine == Self.fishLine)
        card.selectProvider("gemini")
        #expect(card.failureLine == nil)
        card.selectProvider("fishAudio")
        #expect(card.failureLine == Self.fishLine)
        // A fresh card, as on the first-run voice page, shows it from the start.
        #expect(KeyRingCardModel(title: "", detail: "", services: services).failureLine == Self.fishLine)
        card.removeKey()
        #expect(card.failureLine == nil)
    }

    /// Providers without a check keep working as before: nothing is awaited and nothing is shown.
    @Test func otherServicesNeedNothingNew() async {
        let services = FakeKeyRing()
        let card = KeyRingCardModel(title: KeyRingCopy.llmTitle, detail: KeyRingCopy.llmDetail, services: services)
        #expect(card.saveKey("sk-ant-0000000000001234"))
        await card.keyChecked()
        await card.modelsLoaded()
        #expect(card.failureLine == nil && card.keyProblem == nil && card.modelsState == .loaded)
    }
}
