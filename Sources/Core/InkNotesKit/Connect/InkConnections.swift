import Combine
import Foundation

/// The on-page connect flow. Hosted accounts are out of scope, so the app supplies a provider (its MCP integrations).
@MainActor
public final class InkConnections: ObservableObject {
    public struct App: Sendable, Equatable {
        public var slug: String
        public var displayName: String
        public var logoURL: URL?
        public var isConnected: Bool
        public var needsReconnect: Bool

        public init(slug: String, displayName: String, logoURL: URL? = nil, isConnected: Bool = false, needsReconnect: Bool = false) {
            self.slug = slug
            self.displayName = displayName
            self.logoURL = logoURL
            self.isConnected = isConnected
            self.needsReconnect = needsReconnect
        }
    }

    /// Raw names are the `stage` on `connect_failed`.
    public enum Phase: Sendable, Equatable {
        case opening, waitingForSignIn, checking, connected
        case failed(String)

        public var stage: String {
            switch self {
            case .opening: "opening"
            case .waitingForSignIn: "waiting_for_sign_in"
            case .checking: "checking"
            case .connected: "connected"
            case .failed: "failed"
            }
        }
    }

    public enum Message {
        public static let cantConnect = "Connecting this app isn't supported yet."
        public static let couldntOpen = "The sign-in page didn't open. Try again."
        public static let notFinished = "Sign-in wasn't completed. Try again."
        public static let stillSyncing = "Still syncing. Give it a moment and try again."
        public static let opening = "Opening the sign-in page"
        public static let checking = "Checking the connection"
        public static let accessNeeded = "access needed"
        public static let accessGranted = "access granted"
        public static let carryingOn = "Done. The job is continuing with it."
        public static let openAgain = "Open the sign-in page again"
        public static func connect(_ app: String) -> String { "Connect \(app)" }
        public static func reconnect(_ app: String) -> String { "Reconnect \(app)" }
        public static func connected(_ app: String) -> String { "\(app) is connected" }
        public static func signIn(_ app: String) -> String { "Finish signing in to \(app) in your browser, then return here." }
    }

    /// What the app implements on its integrations. All steps report by throwing or returning false.
    public protocol Provider: AnyObject, Sendable {
        /// Current apps, refreshed from the integration store.
        func apps() async -> [App]
        /// Opens the provider's sign-in. Throws when the page can't open.
        func beginSignIn(slug: String, source: String) async throws
        /// Waits for the user to come back. False means they didn't finish.
        func waitForSignIn(slug: String) async -> Bool
        /// Confirms the connection took. False means it is still syncing.
        func confirmConnection(slug: String) async -> Bool
    }

    public static let analyticsSource = "ink_note"

    @Published public private(set) var apps: [String: App] = [:]
    @Published public private(set) var phases: [String: Phase] = [:]
    private var completions: [String: [() -> Void]] = [:]
    public weak var provider: (any Provider)?
    public var track: (_ event: String, _ properties: [String: String]) -> Void = { _, _ in }

    public init(provider: (any Provider)? = nil) {
        self.provider = provider
    }

    public func refresh() async {
        guard let provider else { return }
        let fresh = await provider.apps()
        apps = Dictionary(fresh.map { ($0.slug, $0) }, uniquingKeysWith: { _, last in last })
    }

    /// `completions[slug]` runs once on success.
    public func connect(slug: String, isRetry: Bool = false, onConnected: (() -> Void)? = nil) async {
        if let onConnected { completions[slug, default: []].append(onConnected) }
        let wasReconnect = apps[slug]?.needsReconnect ?? false
        track("connect_started", ["is_retry": String(isRetry), "is_reconnect": String(wasReconnect)])
        guard let provider, apps[slug] != nil else {
            fail(slug: slug, stage: "opening", message: Message.cantConnect)
            return
        }
        if apps[slug]?.isConnected == true, !wasReconnect {
            finish(slug: slug, afterSignIn: false, alreadyConnected: true)
            return
        }
        phases[slug] = .opening
        do {
            try await provider.beginSignIn(slug: slug, source: Self.analyticsSource)
        } catch {
            fail(slug: slug, stage: "opening", message: Message.couldntOpen)
            return
        }
        phases[slug] = .waitingForSignIn
        guard await provider.waitForSignIn(slug: slug) else {
            fail(slug: slug, stage: "waiting_for_sign_in", message: Message.notFinished)
            return
        }
        phases[slug] = .checking
        guard await provider.confirmConnection(slug: slug) else {
            fail(slug: slug, stage: "checking", message: Message.stillSyncing)
            return
        }
        apps[slug]?.isConnected = true
        apps[slug]?.needsReconnect = false
        finish(slug: slug, afterSignIn: true, alreadyConnected: false)
    }

    private func fail(slug: String, stage: String, message: String) {
        phases[slug] = .failed(message)
        track("connect_failed", ["stage": stage])
    }

    private func finish(slug: String, afterSignIn: Bool, alreadyConnected: Bool) {
        phases[slug] = .connected
        track("connect_confirmed", ["after_sign_in": String(afterSignIn), "already_connected": String(alreadyConnected)])
        let pending = completions.removeValue(forKey: slug) ?? []
        pending.forEach { $0() }
    }

    /// The slug a `::connect[Name]` means: its `app`/`slug` attribute, or the lowered name.
    public static func slug(for block: InkDocument.Block) -> String {
        if let explicit = block.attribute("slug", "app", "toolkit") { return explicit.lowercased() }
        return InkInlineMarker.strip(block.text).lowercased().replacingOccurrences(of: " ", with: "_")
    }
}
