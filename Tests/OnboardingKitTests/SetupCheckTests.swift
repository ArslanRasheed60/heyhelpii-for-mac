import Foundation
import SettingsKit
import Testing
@testable import OnboardingKit

/// Continue on the setup pages and the tiny test request: held only when the key is refused or the model (or voice)
/// Continue waits for a green tick: only working or rate-limited (or no check at all) let the person on.
@Suite struct SetupCheckReadinessTests {
    private let all: [KeyCheckStatus?] = [nil, .checking, .working, .keyRefused, .modelUnavailable, .noCredit, .rateLimited, .unreachable, .unknown]

    @Test func theModelPageWaitsForAGreenTick() {
        for check in all {
            let held = !(check == nil || check == .working || check == .rateLimited)
            #expect(
                SetupReadiness.model(isConnected: true, modelsState: .loaded, chosenModelID: "claude-a", usesEndpoint: false, check: check) == !held,
                "\(String(describing: check))")
            // The other rules stay as they were: nothing connected is never ready, whatever the check says.
            #expect(!SetupReadiness.model(isConnected: false, modelsState: .loaded, chosenModelID: "claude-a", usesEndpoint: false, check: check))
            #expect(!SetupReadiness.model(isConnected: true, modelsState: .loaded, chosenModelID: nil, usesEndpoint: false, check: check))
        }
    }

    @Test func theVoicePageWaitsForAGreenTick() {
        for check in all {
            let held = !(check == nil || check == .working || check == .rateLimited)
            #expect(SetupReadiness.voiceContinue(skip: nil, check: check) == !held, "\(String(describing: check))")
            // While the chosen provider has no key, the skip stays the way on and Continue stays off.
            #expect(!SetupReadiness.voiceContinue(skip: .macVoice, check: check))
            #expect(!SetupReadiness.voiceContinue(skip: .savedVoice, check: check))
        }
    }
}

/// The model page's Continue reads the card's check.
@MainActor @Suite struct SetupModelCheckTests {
    @MainActor private final class Keys: KeyRingSettingsServices {
        var providers = [KeyRingProviderOption(id: "anthropic", name: "Anthropic", placeholder: "Anthropic API key")]
        var selectedProviderID = "anthropic"
        var key: KeyRingSavedKey?
        var chosen: String?
        var answer = KeyCheckResult(status: .working)
        var checked: [String] = []
        func selectProvider(_ id: String) {}
        func savedKey(provider: String) -> KeyRingSavedKey? { key }
        func saveKey(_ raw: String, provider: String) throws { key = KeyRingSavedKey(hint: String(raw.suffix(4)), revision: "r-\(raw.count)") }
        func removeKey(provider: String) throws { key = nil }
        var offersModels: Bool { true }
        func loadModels(provider: String) async throws -> [DeveloperModelChoice] { [DeveloperModelChoice(id: "claude-a", label: "Claude A")] }
        func chosenModelID(provider: String) -> String? { chosen }
        func chooseModel(_ id: String, provider: String) { chosen = id }
        var checksModels: Bool { true }
        func checkModel(provider: String, model: String) async -> KeyCheckResult {
            checked.append(model)
            return answer
        }
    }

    @Test func onlyAGreenTickLetsContinueGo() async throws {
        for (answer, ready) in [(KeyCheckStatus.keyRefused, false), (.modelUnavailable, false), (.working, true), (.rateLimited, true), (.unreachable, false), (.noCredit, false), (.unknown, false)] {
            let keys = Keys()
            keys.answer = KeyCheckResult(status: answer)
            let card = KeyRingCardModel(title: KeyRingCopy.llmTitle, detail: KeyRingCopy.llmDetail, services: keys)
            let check = try #require(card.modelCheck)
            check.debounceNanoseconds = 0
            #expect(card.saveKey("sk-setup-key-0001"))
            await card.modelsLoaded()
            card.chooseModel("claude-a")
            // While the check runs the page is held.
            #expect(!SetupReadiness.model(card))
            await check.settled()
            #expect(keys.checked == ["claude-a"])
            #expect(SetupReadiness.model(card) == ready, "\(answer)")
        }
    }
}
