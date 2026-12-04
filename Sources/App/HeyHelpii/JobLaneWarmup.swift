import HelpiiModel
import CompanionApp
import Foundation

/// The job lane got ready ahead of a likely job.
///
/// What a first job waits for here is the connection to the model provider and the list of models. At launch, with a
/// key saved, the provider's host is reached with a keyless `HEAD` (as the voice warm-up does; nothing reads the
/// Keychain), and the model list a voice turn discovers is handed to the job lane, so a job after it does not list
/// models again.
enum JobLaneWarmup {
    /// Once, when a key is saved. Nil when there is nothing to warm.
    @discardableResult
    static func start(hasKey: Bool, provider: LLMProvider, customEndpoint: URL? = nil, ping: @escaping @Sendable (URL) async -> Bool) -> Task<Bool, Never>? {
        guard hasKey else { return nil }
        let host = CompanionVoiceWarmHosts.modelHost(provider, customEndpoint: customEndpoint)
        return Task { await ping(host) }
    }
}
