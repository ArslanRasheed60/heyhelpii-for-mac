import HelpiiModel
import Foundation
import VoiceKit

/// Which hosts a spoken turn reaches, so the voice session (`VoiceSessionKeeper`) can open them ahead of the first press.
///
/// Those are the hosts warmed here. A warm-up sends no key.
public enum CompanionVoiceWarmHosts {
    public struct SpeechRoute: Sendable, Equatable {
        public var isUsable: Bool
        public var ownsSelectedVoice: Bool
        public var host: URL

        public init(isUsable: Bool, ownsSelectedVoice: Bool, host: URL) {
            self.isUsable = isUsable
            self.ownsSelectedVoice = ownsSelectedVoice
            self.host = host
        }
    }

    public static let fishAudioHost = URL(string: "https://api.fish.audio")!
    public static let deepgramHost = URL(string: "https://api.deepgram.com")!
    public static let elevenLabsHost = URL(string: "https://api.elevenlabs.io")!

    /// A custom endpoint is warmed at its own saved address; without one there is nothing to warm, so OpenAI's host
    /// stands in only for callers that pass none (they check the provider is set up first).
    public static func modelHost(_ provider: LLMProvider, customEndpoint: URL? = nil) -> URL {
        switch provider {
        case .anthropic: RequestComposer.defaultBaseURL
        case .openai: OpenAIWire.defaultBaseURL
        case .gemini: GeminiWire.defaultBaseURL
        case .custom: customEndpoint ?? OpenAIWire.defaultBaseURL
        }
    }

    /// The model's host when it has a key, the speaking route `RoutingLineSynthesizer` would take first (the usable one that owns
    /// the chosen voice, else the first usable one), and Deepgram when it listens. Each host once, in that order.
    public static func hosts(model: URL?, speech: [SpeechRoute], listensThroughDeepgram: Bool) -> [URL] {
        let usable = speech.filter(\.isUsable)
        let speaking = usable.first(where: \.ownsSelectedVoice) ?? usable.first
        var hosts: [URL] = []
        for host in [model, speaking?.host, listensThroughDeepgram ? deepgramHost : nil].compactMap({ $0 }) where !hosts.contains(host) {
            hosts.append(host)
        }
        return hosts
    }

    /// Any HTTP answer means the connection is up.
    public static let livePing: @Sendable (URL) async -> Bool = { url in
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
        request.httpMethod = "HEAD"
        guard let (_, response) = try? await URLSession.shared.data(for: request) else { return false }
        return response is HTTPURLResponse
    }
}

/// Open while those are warm; closing lets them go cold. Requests go through `URLSession.shared`, whose connections a
/// later line reuses.
@MainActor
final class HostWarmVoiceSession: VoiceWarmSession {
    private let hosts: () -> [URL]
    private let ping: @Sendable (URL) async -> Bool
    private let prepareOutput: () -> Void

    private(set) var isOpen = false
    var isMouthSession: Bool { false }

    init(hosts: @escaping () -> [URL], ping: @escaping @Sendable (URL) async -> Bool, prepareOutput: @escaping () -> Void) {
        self.hosts = hosts
        self.ping = ping
        self.prepareOutput = prepareOutput
    }

    func open() async -> Bool {
        let urls = hosts()
        guard !urls.isEmpty else { return false }
        prepareOutput()
        let ready = await reach(urls)
        isOpen = ready
        return ready
    }

    func close() {
        isOpen = false
    }

    func keepAlive() async {
        _ = await reach(hosts())
    }

    /// True when any host answered.
    private func reach(_ urls: [URL]) async -> Bool {
        let ping = ping
        return await withTaskGroup(of: Bool.self) { group in
            for url in urls { group.addTask { await ping(url) } }
            var any = false
            for await answered in group where answered { any = true }
            return any
        }
    }
}

/// The Mac's own recognizer needs none. No socket is held open.
@MainActor
final class DictationNetworkWarmup {
    static let interval: TimeInterval = 55
    static let recency: TimeInterval = 604_800

    private let defaults: UserDefaults
    private let hosts: () -> [URL]
    private let ping: @Sendable (URL) async -> Bool
    private let sleeper: any VoiceSleeper
    private let now: () -> Date
    private var loop: Task<Void, Never>?

    init(defaults: UserDefaults, hosts: @escaping () -> [URL], ping: @escaping @Sendable (URL) async -> Bool, sleeper: any VoiceSleeper = TaskVoiceSleeper(), now: @escaping () -> Date = Date.init) {
        self.defaults = defaults
        self.hosts = hosts
        self.ping = ping
        self.sleeper = sleeper
        self.now = now
    }

    /// The later of the last finished dictation and the last time the voice listened.
    var lastUse: Date? {
        let dictation = defaults.object(forKey: "helpii.dictation.lastCompletedAt.v1") as? Date
        let ears: Date? = switch defaults.object(forKey: VoiceDefaultsKey.lastEarsUsedAt) {
        case let date as Date: date
        case let seconds as Double: Date(timeIntervalSince1970: seconds)
        default: nil
        }
        return [dictation, ears].compactMap { $0 }.max()
    }

    var isRecent: Bool { lastUse.map { now().timeIntervalSince($0) < Self.recency } ?? false }

    func start() {
        loop?.cancel()
        loop = Task { [weak self, sleeper] in
            await self?.tick()
            while !Task.isCancelled {
                await sleeper.sleep(seconds: Self.interval)
                guard !Task.isCancelled, let self else { return }
                await self.tick()
            }
        }
    }

    func systemDidWake() {
        Task { [weak self] in await self?.tick() }
    }

    func stop() {
        loop?.cancel()
        loop = nil
    }

    /// One round: nothing unless used lately; every host once.
    @discardableResult
    func tick() async -> Int {
        guard isRecent else { return 0 }
        let urls = hosts()
        for url in urls { _ = await ping(url) }
        return urls.count
    }
}
