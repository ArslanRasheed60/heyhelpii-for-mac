import Foundation
import JobsKit

/// Everything the features share. The shell makes one and hands it to each feature's composer. Building it has no side effect:
/// no window, no Keychain read, no monitor, no folder creation.
@MainActor
public final class AppContext {
    public let paths: AppPaths
    public let defaults: UserDefaults
    public let assets: BundledAssets
    public let keys: any APIKeyProviding
    public let approvals: ApprovalCenter
    public let capture: CaptureRegistry
    public let companionState: CompanionState
    public let conversations: ConversationStore
    public let jobDocuments: JobDocumentStore
    public let telemetry: LocalNoTelemetry
    public let surfaceTelemetry: LocalNoSurfaceTelemetry
    public let features: FeatureRegistry

    public init(
        paths: AppPaths, defaults: UserDefaults, assets: BundledAssets, keys: any APIKeyProviding, capture: CaptureRegistry
    ) {
        self.paths = paths
        self.defaults = defaults
        self.assets = assets
        self.keys = keys
        self.capture = capture
        approvals = ApprovalCenter()
        companionState = CompanionState()
        conversations = ConversationStore(directory: paths.conversations)
        jobDocuments = JobDocumentStore(directory: paths.jobDocuments.path, files: LocalJobFileAccess())
        telemetry = LocalNoTelemetry()
        surfaceTelemetry = LocalNoSurfaceTelemetry()
        features = FeatureRegistry()
    }

    public static func live() -> AppContext {
        AppContext(paths: .live(), defaults: .standard, assets: .live(), keys: CachedAPIKeyProvider.live(), capture: .live())
    }

    /// File tools for one conversation: its workspace folder and nothing else.
    public func confinement(workspace: URL, additional: [URL] = []) -> WorkspaceConfinement {
        WorkspaceConfinement(roots: [workspace] + additional)
    }
}
