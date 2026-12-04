import Foundation
import Testing
@testable import SettingsKit

/// How a provider's answer to the tiny test request is read.
@Suite struct KeyCheckClassifierTests {
    @Test func statusCodesAndBodiesMapToWhatThePersonSees() {
        let rows: [(status: Int, body: String, expected: KeyCheckStatus)] = [
            (200, "", .working),
            (200, #"{"choices":[{"message":{"content":""}}]}"#, .working),
            (201, "", .working),
            // The key itself.
            (401, #"{"error":{"type":"authentication_error","message":"invalid x-api-key"}}"#, .keyRefused),
            (403, #"{"error":{"type":"permission_error","message":"Your API key does not have permission"}}"#, .keyRefused),
            (400, #"[{"error":{"code":400,"message":"API key not valid. Please pass a valid API key.","status":"INVALID_ARGUMENT"}}]"#, .keyRefused),
            // The model.
            (404, #"{"error":{"type":"not_found_error","message":"model: claude-nope"}}"#, .modelUnavailable),
            (400, #"{"error":{"message":"The model `gpt-x` does not exist or you do not have access to it.","code":"model_not_found"}}"#, .modelUnavailable),
            (403, #"{"error":{"message":"You do not have access to model gpt-x"}}"#, .modelUnavailable),
            // No credit.
            (402, "", .noCredit),
            (402, #"{"message":"Insufficient balance"}"#, .noCredit),
            (429, #"{"error":{"message":"You exceeded your current quota, please check your plan and billing details.","type":"insufficient_quota"}}"#, .noCredit),
            (400, #"{"error":{"type":"invalid_request_error","message":"Your credit balance is too low to access the Anthropic API."}}"#, .noCredit),
            (401, #"{"detail":{"status":"quota_exceeded","message":"This request exceeds your quota."}}"#, .noCredit),
            // Slow down.
            (429, #"{"error":{"type":"rate_limit_error","message":"Number of requests has exceeded your rate limit"}}"#, .rateLimited),
            (429, #"{"error":{"code":429,"message":"You exceeded your current quota, please check your plan and billing details.","status":"RESOURCE_EXHAUSTED"}}"#, .rateLimited),
            (429, "", .rateLimited),
            // No answer worth the name.
            (500, "", .unreachable),
            (503, "Service Unavailable", .unreachable),
            (529, #"{"error":{"type":"overloaded_error"}}"#, .unreachable),
            (408, "", .unreachable),
            // Something else: says nothing about the key.
            (400, #"{"error":{"message":"messages: at least one message is required"}}"#, .unknown),
            (409, "", .unknown),
        ]
        for row in rows {
            #expect(KeyCheckClassifier.status(httpStatus: row.status, body: row.body) == row.expected, "\(row.status) \(row.body)")
        }
    }

    @Test func onlyARefusedKeyOrAnUnreachableModelHoldsSetup() {
        let holding: [KeyCheckStatus] = [.keyRefused, .modelUnavailable]
        for status in [KeyCheckStatus.checking, .working, .keyRefused, .modelUnavailable, .noCredit, .rateLimited, .unreachable, .unknown] {
            #expect(status.blocksSetup == holding.contains(status))
        }
    }

    @Test func theDetailIsTheProvidersShortMessageWithNoSecretInIt() {
        let secret = "abcd-secret-key-1234567890"
        #expect(KeyCheckClassifier.detail(from: #"{"error":{"message":"Incorrect API key provided: sk-proj-abc********************wxyz."}}"#)
                == "Incorrect API key provided: …")
        #expect(KeyCheckClassifier.detail(from: #"{"detail":{"status":"voice_not_found","message":"A voice with that ID was not found."}}"#)
                == "A voice with that ID was not found.")
        #expect(KeyCheckClassifier.detail(from: #"{"err_code":"INVALID_AUTH","err_msg":"Invalid credentials."}"#) == "Invalid credentials.")
        #expect(KeyCheckClassifier.detail(from: #"[{"error":{"message":"API key not valid."}}]"#) == "API key not valid.")
        #expect(KeyCheckClassifier.detail(from: "<html><body>Bad gateway</body></html>") == nil)
        #expect(KeyCheckClassifier.detail(from: "") == nil)
        let echoed = KeyCheckClassifier.detail(from: "key \(secret) refused", secret: secret)
        #expect(echoed == "key … refused")
        // A token-like word is masked even when the secret is not known.
        #expect(KeyCheckClassifier.sanitized("bad token AIzaSyD4f8Gh2kL9mN3pQ7rS1tU5vW") == "bad token …")
        let long = KeyCheckClassifier.sanitized(String(repeating: "word ", count: 100)) ?? ""
        #expect(long.count == KeyCheckClassifier.detailLimit && long.hasSuffix("…"))
        // A working answer carries no detail.
        #expect(KeyCheckClassifier.result(httpStatus: 200, body: #"{"error":{"message":"x"}}"#).detail == nil)
    }

    @Test func theLinesAreShortSentenceCaseWithoutExclamationMarks() {
        let lines: [(KeyCheckStatus, KeyCheckKind, String?)] = [
            (.checking, .model, "Checking…"),
            (.working, .model, "Working"),
            (.keyRefused, .voice, "Key not accepted"),
            (.modelUnavailable, .model, "This key can't use this model"),
            (.modelUnavailable, .voice, "This key can't use this voice"),
            (.noCredit, .model, "No credit left on this key"),
            (.rateLimited, .model, "Working, but rate-limited right now"),
            (.unreachable, .model, "Couldn't reach Anthropic"),
            (.unknown, .model, nil),
        ]
        for (status, kind, expected) in lines {
            let line = KeyCheckCopy.line(status, kind: kind, provider: "Anthropic")
            #expect(line == expected)
            #expect(line?.contains("!") != true)
        }
        #expect(KeyCheckCopy.info(kind: .model, detail: nil) == "A tiny test request, a few tokens.")
        #expect(KeyCheckCopy.info(kind: .voice, detail: "Invalid credentials.") == "A tiny test request, two characters.\n\nInvalid credentials.")
    }
}

/// A provider stand-in for the check model: answers each run in order and records how often it was asked. A run can
/// be held until the test lets it go.
@MainActor
final class CheckProvider {
    var answers: [KeyCheckResult] = []
    /// A fixed answer for a job, returned even when its run was stopped.
    var byID: [String: KeyCheckResult] = [:]
    var asked: [String] = []
    var cancelled = 0
    var holds = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    func job(_ id: String, provider: String = "anthropic", name: String = "Anthropic") -> KeyCheckJob {
        KeyCheckJob(id: id, provider: provider, providerName: name) { [self] in await self.answer(id) }
    }

    func answer(_ id: String) async -> KeyCheckResult {
        asked.append(id)
        if holds {
            await withTaskCancellationHandler {
                await withCheckedContinuation { waiting.append($0) }
            } onCancel: {
                Task { @MainActor in self.cancelled += 1; self.release() }
            }
        }
        if let fixed = byID[id] { return fixed }
        if Task.isCancelled { return KeyCheckResult(status: .unknown) }
        return answers.isEmpty ? KeyCheckResult(status: .working) : answers.removeFirst()
    }

    func release() {
        let all = waiting
        waiting = []
        all.forEach { $0.resume() }
    }
}

@MainActor @Suite struct KeyCheckModelTests {
    private func model(debounce: UInt64 = 0, timeout: Double = 15) -> KeyCheckModel {
        KeyCheckModel(kind: .model, debounceNanoseconds: debounce, timeoutSeconds: timeout)
    }

    @Test func aJobIsCheckedOnceAndItsAnswerKeptForTheSession() async {
        let provider = CheckProvider()
        let check = model()
        #expect(check.status == nil && check.line == nil)
        check.update(provider.job("a"))
        await check.settled()
        #expect(check.status == .working && check.line == "Working" && check.requestCount == 1)
        // The same job again, or the page opened again, spends nothing.
        check.update(provider.job("a"))
        check.update(nil)
        #expect(check.status == nil)
        check.update(provider.job("a"))
        await check.settled()
        #expect(check.status == .working && provider.asked == ["a"] && check.requestCount == 1)
    }

    @Test func noAnswerIsNotKeptAndRetryAsksAgain() async {
        let provider = CheckProvider()
        provider.answers = [KeyCheckResult(status: .unreachable), KeyCheckResult(status: .working)]
        let check = model()
        check.update(provider.job("a", name: "OpenAI"))
        await check.settled()
        #expect(check.line == "Couldn't reach OpenAI" && check.offersRetry)
        check.retry()
        await check.settled()
        #expect(check.status == .working && !check.offersRetry && provider.asked == ["a", "a"])
    }

    @Test func retryAsksAgainEvenForAKeptAnswer() async {
        let provider = CheckProvider()
        provider.answers = [KeyCheckResult(status: .rateLimited), KeyCheckResult(status: .working)]
        let check = model()
        check.update(provider.job("a"))
        await check.settled()
        #expect(check.status == .rateLimited)
        check.retry()
        await check.settled()
        #expect(check.status == .working && check.requestCount == 2)
    }

    /// Choices made in quick succession send one request, for the last one.
    @Test func quickChangesWaitForTheLastAndSendOneRequest() async throws {
        let provider = CheckProvider()
        let check = model(debounce: 300_000_000)
        check.update(provider.job("a"))
        check.update(provider.job("b"))
        check.update(provider.job("c"))
        // "Checking…" shows at once, through the wait too, so Continue never looks settled before the answer.
        #expect(check.status == .checking && check.requestCount == 0)
        await check.settled()
        #expect(provider.asked == ["c"] && check.status == .working && check.requestCount == 1)
    }

    @Test func aChangeStopsTheCheckUnderWayAndItsAnswerIsDropped() async throws {
        let provider = CheckProvider()
        provider.holds = true
        provider.byID = ["a": KeyCheckResult(status: .keyRefused), "b": KeyCheckResult(status: .working)]
        let check = model()
        check.update(provider.job("a"))
        while provider.asked.isEmpty { await Task.yield() }
        #expect(check.status == .checking && check.line == "Checking…")
        check.update(provider.job("b"))
        provider.holds = false
        while provider.cancelled == 0 { await Task.yield() }
        await check.settled()
        #expect(provider.asked == ["a", "b"])
        // The refusal meant for "a" never shows for "b".
        #expect(check.status == .working)
    }

    @Test func aCheckThatTakesTooLongCountsAsUnreachable() async {
        let provider = CheckProvider()
        provider.holds = true
        let check = model(timeout: 0.05)
        check.update(provider.job("slow", name: "Google Gemini"))
        await check.settled()
        #expect(check.status == .unreachable && check.line == "Couldn't reach Google Gemini")
        #expect(provider.cancelled == 1)
    }

    @Test func anUnknownAnswerShowsNoLine() async {
        let provider = CheckProvider()
        provider.answers = [KeyCheckResult(status: .unknown)]
        let check = model()
        check.update(provider.job("a"))
        await check.settled()
        #expect(check.status == .unknown && check.line == nil && !check.blocksSetup)
    }

    @Test func theInfoCarriesTheCostAndTheProvidersWords() async {
        let provider = CheckProvider()
        provider.answers = [KeyCheckResult(status: .keyRefused, detail: "invalid x-api-key")]
        let check = model()
        check.update(provider.job("a"))
        await check.settled()
        #expect(check.line == "Key not accepted" && check.blocksSetup)
        #expect(check.info == "A tiny test request, a few tokens.\n\ninvalid x-api-key")
    }
}

/// The model card's check: run once a key is saved and a model chosen, again when either changes, and never for a
/// card without models.
@MainActor @Suite struct KeyRingModelCheckTests {
    @MainActor private final class CheckingKeyRing: KeyRingSettingsServices {
        let inner = FakeKeyRing()
        var checks: [(provider: String, model: String)] = []
        var answer = KeyCheckResult(status: .working)
        var providers: [KeyRingProviderOption] { inner.providers }
        var selectedProviderID: String { inner.selectedProviderID }
        func selectProvider(_ id: String) { inner.selectProvider(id) }
        func savedKey(provider: String) -> KeyRingSavedKey? { inner.savedKey(provider: provider) }
        func saveKey(_ raw: String, provider: String) throws { try inner.saveKey(raw, provider: provider) }
        func removeKey(provider: String) throws { try inner.removeKey(provider: provider) }
        var offersModels: Bool { inner.offersModels }
        func loadModels(provider: String) async throws -> [DeveloperModelChoice] { try await inner.loadModels(provider: provider) }
        func chosenModelID(provider: String) -> String? { inner.chosenModelID(provider: provider) }
        func chooseModel(_ id: String, provider: String) { inner.chooseModel(id, provider: provider) }
        var checksModels: Bool { true }
        func checkModel(provider: String, model: String) async -> KeyCheckResult {
            checks.append((provider, model))
            return answer
        }
    }

    private func card(_ services: CheckingKeyRing) -> KeyRingCardModel {
        let card = KeyRingCardModel(title: KeyRingCopy.llmTitle, detail: KeyRingCopy.llmDetail, services: services)
        card.modelCheck?.debounceNanoseconds = 0
        return card
    }

    @Test func aSavedKeyAndAChosenModelAreCheckedOnce() async throws {
        let services = CheckingKeyRing()
        services.inner.catalog["anthropic"] = [DeveloperModelChoice(id: "claude-a", label: "A"), DeveloperModelChoice(id: "claude-b", label: "B")]
        let card = card(services)
        let check = try #require(card.modelCheck)
        card.refresh()
        #expect(check.status == nil)  // No key yet.
        #expect(card.saveKey("sk-model-key-000001"))
        await card.modelsLoaded()
        await check.settled()
        #expect(services.checks.isEmpty && check.status == nil)  // No model chosen yet.
        card.chooseModel("claude-a")
        await check.settled()
        #expect(services.checks.map(\.model) == ["claude-a"] && check.status == .working)
        // The page opened again: nothing new is sent.
        card.refresh()
        await check.settled()
        #expect(services.checks.count == 1)
        // Another model is checked; going back to the first spends nothing.
        card.chooseModel("claude-b")
        await check.settled()
        card.chooseModel("claude-a")
        await check.settled()
        #expect(services.checks.map(\.model) == ["claude-a", "claude-b"])
        // A new key is checked again, even with the same model.
        #expect(card.saveKey("sk-model-key-000002"))
        await card.modelsLoaded()
        card.chooseModel("claude-a")
        await check.settled()
        #expect(services.checks.map(\.model) == ["claude-a", "claude-b", "claude-a"])
    }

    @Test func aRefusalShowsUnderTheModelRowAndRemovingTheKeyHidesIt() async throws {
        let services = CheckingKeyRing()
        services.answer = KeyCheckResult(status: .keyRefused, detail: "invalid x-api-key")
        let card = card(services)
        let check = try #require(card.modelCheck)
        #expect(card.saveKey("sk-model-key-000001"))
        await card.modelsLoaded()
        card.chooseModel("claude-a")
        await check.settled()
        #expect(check.line == "Key not accepted" && check.blocksSetup)
        card.removeKey()
        #expect(check.status == nil)
    }

    @Test func aCardWithoutModelsHasNoModelCheck() {
        let services = FakeKeyRing()
        services.offersModels = false
        let card = KeyRingCardModel(title: KeyRingCopy.voiceTitle, detail: KeyRingCopy.voiceDetail, services: services)
        #expect(card.modelCheck == nil)
    }

    /// Services that do not check models start no check, so no line shows and nothing holds.
    @Test func servicesWithoutAChecksShowNothing() async throws {
        let services = FakeKeyRing()
        let card = KeyRingCardModel(title: KeyRingCopy.llmTitle, detail: KeyRingCopy.llmDetail, services: services)
        let check = try #require(card.modelCheck)
        check.debounceNanoseconds = 0
        #expect(card.saveKey("sk-model-key-000001"))
        await card.modelsLoaded()
        card.chooseModel("claude-a")
        await check.settled()
        #expect(check.status == nil && check.line == nil && check.requestCount == 0)
    }
}

/// The voice check follows the speaking voice on the Voice page's model.
@MainActor @Suite struct VoiceCheckSyncTests {
    @MainActor private final class Player: VoiceSettingsServices {
        func previewVoice(id: String, speed: Double) {}
        func setPreviewRate(_ rate: Double) {}
        func stopPreview() {}
        func prefetchPreviews(for voiceIDs: [String]) {}
    }

    @Test func theSpeakingVoiceIsCheckedAndAMacVoiceIsNot() async {
        let player = Player()
        let voices = VoiceTileSection(title: "VOICES", voices: ["fish-a", "fish-b", "mac"].map {
            VoiceTileOption(id: $0, displayName: $0, subtitle: "", iconSystemName: "waveform", iconRed: 1, iconGreen: 1, iconBlue: 1)
        })
        let model = VoiceSettingsModel(store: InMemorySettingsStore(), services: player, languages: [], sections: [voices])
        model.voiceCheck.debounceNanoseconds = 0
        let provider = CheckProvider()
        model.voiceCheckJob = { id in id == "mac" ? nil : provider.job(id, provider: "fishAudio", name: "Fish Audio") }
        // Setting the hook checks nothing yet.
        #expect(provider.asked.isEmpty && model.voiceCheck.status == nil)
        model.pageAppeared()
        await model.voiceCheck.settled()
        #expect(provider.asked == ["fish-a"] && model.voiceCheck.status == .working)
        model.selectVoice("fish-b")
        await model.voiceCheck.settled()
        model.selectVoice("mac")
        #expect(model.voiceCheck.status == nil)
        model.selectVoice("fish-a")
        await model.voiceCheck.settled()
        #expect(provider.asked == ["fish-a", "fish-b"] && model.voiceCheck.line == "Working")
    }
}
