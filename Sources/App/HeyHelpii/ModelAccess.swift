import HelpiiModel
import Foundation
import AppCore

/// The user's own key and discovered models for the lanes that run outside a voice turn: jobs, sweeps, the starter plan, the morning
/// line. Reads the Keychain only when about to send. Never logs the key.
final class ModelAccess: @unchecked Sendable {
    enum Failure: Error { case noKey }

    let client: ModelClient
    let runner: TurnRunner
    private let keys: any APIKeyProviding
    private let defaults: UserDefaults
    private let lock = NSLock()
    private var discovered: [ModelInfo] = []
    /// Which key the list belongs to: switching provider or key on the API Keys page asks again.
    private var discoveredFor: String?

    init(transport: any ModelTransport, keys: any APIKeyProviding, defaults: UserDefaults) {
        client = ModelClient(transport: transport)
        runner = TurnRunner(client: client)
        self.keys = keys
        self.defaults = defaults
    }

    func key() throws -> APIKey {
        guard let key = try keys.currentKey(), !key.isBlank else { throw Failure.noKey }
        return key
    }

    func models(key: APIKey) async throws -> [ModelInfo] {
        let known = lock.withLock { discoveredFor == key.fingerprint ? discovered : [] }
        if !known.isEmpty { return known }
        let found = try await client.modelsForTurn(key: key)
        lock.withLock {
            discovered = found
            discoveredFor = key.fingerprint
        }
        return found
    }

    /// A list another lane already discovered for this key, so the first job does not list models again.
    func adopt(_ models: [ModelInfo], keyFingerprint: String) {
        guard !models.isEmpty else { return }
        lock.withLock {
            guard discoveredFor != keyFingerprint || discovered.isEmpty else { return }
            discovered = models
            discoveredFor = keyFingerprint
        }
    }

    /// As the voice lane: `applyDefaultWhenNothingChosen`.
    func model(for configuration: LaneConfiguration, key: APIKey) async throws -> ModelInfo {
        let found = try await models(key: key)
        var roster = ModelRoster(discovered: found)
        roster.apply(defaults: defaults, provider: key.provider)
        roster.applyDefaultWhenNothingChosen()
        return try roster.model(for: configuration.lane, preference: configuration.modelPreference)
    }

    /// One request with no client tools. Returns the reply's text.
    func oneShot(_ configuration: LaneConfiguration, user: String) async throws -> String {
        let key = try key()
        let model = try await model(for: configuration, key: key)
        var thread = ConversationThread()
        thread.appendUser(text: user)
        let hooks = TurnHooks(execute: { _ in ToolRunResult(content: ToolResults.neverRan, isError: true) })
        return try await runner.run(configuration: configuration, model: model, key: key, thread: &thread, hooks: hooks).text
    }
}

