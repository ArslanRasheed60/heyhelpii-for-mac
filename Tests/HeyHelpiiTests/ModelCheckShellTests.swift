import AppCore
import Foundation
import HelpiiModel
import SettingsKit
import Testing

@testable import WorkApp

/// The model card's check as Settings runs it: the saved key read only when the request goes, the answer read for
/// the status line, no answer at all unreachable. The request itself is a stand-in; no network.
@MainActor @Suite struct ModelCheckShellTests {
    @MainActor private final class Asked {
        var calls: [(fingerprint: String, provider: LLMProvider, endpoint: URL?, model: String)] = []
    }

    private func services(_ suite: String) throws -> (ModelKeyRingServices, APIKeyRing) {
        let defaults = try #require(UserDefaults(suiteName: suite))
        let ring = APIKeyRing(defaults: defaults, secrets: InMemoryKeyRingSecretStore())
        return (ModelKeyRingServices(ring: ring, defaults: defaults), ring)
    }

    @Test func theSavedKeyAndChosenModelAreAskedAndTheAnswerRead() async throws {
        let suite = TestSuites.take()
        defer { TestSuites.giveBack(suite) }
        let (services, ring) = try services(suite)
        let asked = Asked()
        var reply = ModelCheckReply(status: 200, body: "{}")
        services.modelCheck = { key, model in
            await MainActor.run { asked.calls.append((key.fingerprint, key.provider, key.endpoint, model)) }
            return reply
        }
        // No key: nothing is asked.
        #expect(await services.checkModel(provider: "anthropic", model: "claude-a") == KeyCheckResult(status: .unknown))
        #expect(asked.calls.isEmpty)

        let secret = "sk-ant-shell-check-0001"
        try ring.add(secret, to: .anthropic)
        #expect(await services.checkModel(provider: "anthropic", model: "claude-a") == KeyCheckResult(status: .working))
        #expect(asked.calls.count == 1 && asked.calls[0].model == "claude-a" && asked.calls[0].provider == .anthropic)
        #expect(asked.calls[0].fingerprint == APIKey(secret, provider: .anthropic).fingerprint)

        reply = ModelCheckReply(status: 404, body: #"{"error":{"type":"not_found_error","message":"model: claude-a"}}"#)
        #expect(await services.checkModel(provider: "anthropic", model: "claude-a") == KeyCheckResult(status: .modelUnavailable, detail: "model: claude-a"))
        reply = ModelCheckReply(status: 401, body: #"{"error":{"message":"invalid x-api-key"}}"#)
        #expect(await services.checkModel(provider: "anthropic", model: "claude-a").status == .keyRefused)
        #expect(await services.checkModel(provider: "nonsense", model: "claude-a").status == .unknown)
    }

    @Test func noAnswerIsUnreachable() async throws {
        let suite = TestSuites.take()
        defer { TestSuites.giveBack(suite) }
        let (services, ring) = try services(suite)
        try ring.add("sk-openai-shell-check-0001", to: .openai)
        services.modelCheck = { _, _ in throw URLError(.notConnectedToInternet) }
        let offline = await services.checkModel(provider: "openai", model: "gpt-x")
        #expect(offline.status == .unreachable && offline.detail != nil)
        services.modelCheck = { _, _ in throw ModelError.network("The request timed out.", code: URLError.timedOut.rawValue) }
        #expect(await services.checkModel(provider: "openai", model: "gpt-x") == KeyCheckResult(status: .unreachable, detail: "The request timed out."))
        services.modelCheck = { _, _ in throw CancellationError() }
        #expect(await services.checkModel(provider: "openai", model: "gpt-x").status == .unknown)
    }

    /// A custom endpoint is asked at its address, with its optional key.
    @Test func aCustomEndpointIsAskedAtItsAddress() async throws {
        let suite = TestSuites.take()
        defer { TestSuites.giveBack(suite) }
        let (services, ring) = try services(suite)
        let asked = Asked()
        services.modelCheck = { key, model in
            await MainActor.run { asked.calls.append((key.fingerprint, key.provider, key.endpoint, model)) }
            return ModelCheckReply(status: 200, body: "")
        }
        #expect(await services.checkModel(provider: "custom", model: "llama").status == .unknown)
        try services.saveEndpoint("http://localhost:11434/v1", provider: "custom")
        _ = ring
        #expect(await services.checkModel(provider: "custom", model: "llama").status == .working)
        #expect(asked.calls.first?.endpoint?.absoluteString == "http://localhost:11434/v1" && asked.calls.first?.provider == .custom)
    }

    /// The real model card in the app's own wiring: the moment a model is chosen "Checking…" shows and the setup page's
    /// Continue stays off, and it turns on only with the green tick.
    @Test func theRealCardChecksAndHoldsUntilTheGreenTick() async throws {
        let suite = TestSuites.take()
        defer { TestSuites.giveBack(suite) }
        let (services, ring) = try services(suite)
        try ring.add("sk-ant-shell-check-0002", to: .anthropic)
        services.discoverModels = { _ in [ModelInfo(id: "claude-a", displayName: "Claude A")] }
        let gate = Gate()
        services.modelCheck = { _, _ in
            await gate.wait()
            return ModelCheckReply(status: 200, body: "{}")
        }
        #expect(services.checksModels)
        let card = KeyRingCardModel(title: KeyRingCopy.llmTitle, detail: KeyRingCopy.llmDetail, services: services)
        let check = try #require(card.modelCheck)
        check.debounceNanoseconds = 0
        card.refresh()
        await card.modelsLoaded()
        card.chooseModel("claude-a")
        #expect(check.status == .checking)
        await gate.open()
        await check.settled()
        #expect(check.status == .working)
    }

    private actor Gate {
        private var isOpen = false
        private var waiters: [CheckedContinuation<Void, Never>] = []
        func wait() async {
            if isOpen { return }
            await withCheckedContinuation { waiters.append($0) }
        }
        func open() {
            isOpen = true
            waiters.forEach { $0.resume() }
            waiters = []
        }
    }
}

