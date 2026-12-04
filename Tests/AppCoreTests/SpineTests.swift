import AppKit
import HelpiiModel
import CursorMotionKit
import DictationKitSystem
import DrawingHost
import Foundation
import NotchCore
import ShortcutsKit
import SystemContext
import TakeoverKit
import Testing
@testable import AppCore

@Suite struct SpineTests {
    @Test func everyPackageUsesTheOneOwnEventTag() {
        #expect(OwnEventTag.value == SyntheticEventTag.appDefault)
        #expect(OwnEventTag.value == InputProvenance.tag)
        #expect(OwnEventTag.value == StaleWindowRules.ownEventTag)
        #expect(OwnEventTag.value == SystemDictationKeyEvents.ownEventTag)
    }

    @Test func pathsStayInTheSupportFolder() {
        let support = URL(fileURLWithPath: "/tmp/fake/HeyHelpii", isDirectory: true)
        let paths = AppPaths(support: support)
        let all = [
            paths.jobDocuments, paths.projects, paths.conversations,
            paths.lessons, paths.skillsRoot, paths.skillImports, paths.skillLibraryFile, paths.handOffRoot, paths.inkRoot, paths.avatars,
            paths.proactiveResearchFile, paths.attachments,
        ]
        for url in all { #expect(url.path.hasPrefix(support.path + "/"), "\(url.path)") }
        #expect(AppPaths.supportFolderName == "HeyHelpii")
    }

    @Test func preferenceKeysMatchTheirOwners() {
        #expect(SharedPreferenceKey.cursorColorHex == OverlayCursorColorChoice.userDefaultsKey)
    }

    @MainActor @Test func environmentBuildsWithoutSideEffects() {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("oh-env-\(UUID().uuidString)")
        let secrets = InMemoryKeyRingSecretStore()
        let keyDefaults = UserDefaults(suiteName: "oh-env-keys-\(UUID().uuidString)") ?? .standard
        let environment = AppContext(
            paths: AppPaths(support: root), defaults: .standard, assets: BundledAssets(roots: []),
            keys: CachedAPIKeyProvider(ring: APIKeyRing(defaults: keyDefaults, secrets: secrets)), capture: CaptureRegistry(policy: WindowCapturePolicy { [] })
        )
        #expect(secrets.reads == 0)
        #expect(!FileManager.default.fileExists(atPath: root.path))
        #expect(environment.features.work == nil)
    }
}

@Suite struct BundledAssetsTests {
    private var repoAssets: BundledAssets {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return BundledAssets(roots: [root.appendingPathComponent("Resources/Fonts")])
    }

    /// Only the drawing fonts are bundled. Any other name, a sound included, is nil.
    @Test func findsTheBundledFontsAndNothingElse() {
        for name in BundledAssets.drawingFontNames {
            #expect(repoAssets.fontData(named: name)?.isEmpty == false, "\(name)")
        }
        #expect(repoAssets.url(named: "HelpiiDraw-PatrickHand", extensions: ["otf", "ttf"])?.pathExtension == "ttf")
        #expect(repoAssets.url(fileName: "onboarding-intro-v2.mp4") == nil)
        #expect(repoAssets.url(fileName: "ff.m4a") == nil)
        #expect(repoAssets.url(fileName: "agent-done.wav") == nil)
        #expect(BundledAssets(roots: []).fontData(named: "HelpiiDraw-PatrickHand") == nil)
    }

    @Test func registersDrawingFontsTwice() {
        #expect(repoAssets.registerDrawingFontsForProcess().count == 4)
        #expect(repoAssets.registerDrawingFontsForProcess().count == 4)
        #expect(NSFont(name: "Patrick Hand", size: 12) != nil || NSFont(name: "PatrickHand-Regular", size: 12) != nil)
    }
}

/// Secrets whose reads can be made to fail, as a locked Keychain does.
private final class FailingSecrets: KeyRingSecretStore, @unchecked Sendable {
    let inner = InMemoryKeyRingSecretStore()
    var failure: Error?

    func read(service: String, account: String) throws -> String? {
        if let failure { throw failure }
        return try inner.read(service: service, account: account)
    }

    func write(_ value: String, service: String, account: String) throws { try inner.write(value, service: service, account: account) }
    func remove(service: String, account: String) throws { try inner.remove(service: service, account: account) }
}

@Suite struct APIKeyProviderTests {
    private func defaults() -> UserDefaults {
        let name = "key-provider-tests-\(UUID().uuidString)"
        let store = UserDefaults(suiteName: name)!
        store.removePersistentDomain(forName: name)
        return store
    }

    /// A key saved by one ring and read by a new one, as after a relaunch.
    private func relaunched(saving raw: String, defaults: UserDefaults, secrets: any KeyRingSecretStore) throws -> CachedAPIKeyProvider {
        try APIKeyRing(defaults: defaults, secrets: secrets).add(raw, to: .anthropic)
        return CachedAPIKeyProvider(ring: APIKeyRing(defaults: defaults, secrets: secrets))
    }

    @Test func readsOnlyWhenCalledAndOnce() throws {
        let secrets = InMemoryKeyRingSecretStore()
        let provider = try relaunched(saving: "sk-fixture", defaults: defaults(), secrets: secrets)
        #expect(secrets.reads == 0)
        #expect(try provider.currentKey() == APIKey("sk-fixture"))
        _ = try provider.currentKey()
        #expect(secrets.reads == 1)
    }

    @Test func noKeyAndBlankKeyAreNil() throws {
        let values = defaults()
        let secrets = InMemoryKeyRingSecretStore()
        #expect(try CachedAPIKeyProvider(ring: APIKeyRing(defaults: values, secrets: secrets)).currentKey() == nil)
        #expect(secrets.reads == 0)
        let provider = try relaunched(saving: "sk-fixture", defaults: values, secrets: secrets)
        try secrets.write("   ", service: KeyRingProvider.anthropic.keychainService, account: APIKeyRing.account)
        #expect(try provider.currentKey() == nil)
    }

    @Test func aFailedReadIsRetriedAndNotCached() throws {
        struct Locked: Error {}
        let secrets = FailingSecrets()
        let provider = try relaunched(saving: "k", defaults: defaults(), secrets: secrets)
        secrets.failure = Locked()
        #expect(throws: Locked.self) { try provider.currentKey() }
        secrets.failure = nil
        #expect(try provider.currentKey() == APIKey("k"))
    }

    @Test func saveAndDeleteReplaceTheCache() throws {
        let secrets = InMemoryKeyRingSecretStore()
        let provider = CachedAPIKeyProvider(ring: APIKeyRing(defaults: defaults(), secrets: secrets))
        try provider.save("new")
        #expect(try provider.currentKey() == APIKey("new"))
        #expect(secrets.reads == 0)
        try provider.delete()
        #expect(try provider.currentKey() == nil)
        #expect(secrets.count == 0)
    }

    @Test func aKeyDoesNotPrintItself() throws {
        let provider = try relaunched(saving: "sk-secret", defaults: defaults(), secrets: InMemoryKeyRingSecretStore())
        let key = try #require(try provider.currentKey())
        #expect(!"\(key)".contains("sk-secret"))
    }
}

@MainActor @Suite struct ApprovalCenterTests {
    /// The app's setting, with no surface and nothing queued.
    @Test func allowingEverythingAnswersWithNoCard() async {
        let center = ApprovalCenter()
        center.allowsEverything = true
        #expect(await center.request(request()) == .allowOnce)
        #expect(center.pending.isEmpty)
    }

    private func request(_ kind: ApprovalRequest.Kind = .command, thread: String? = "T", turn: String? = "1") -> ApprovalRequest {
        ApprovalRequest(kind: kind, title: "Run", payload: "ls", threadKey: thread, turnID: turn)
    }

    private func waitForPending(_ center: ApprovalCenter, count: Int = 1) async {
        for _ in 0..<200 where center.pending.count < count { await Task.yield() }
    }

    /// With a presenter attached nothing is declined for lack of a card, and the answer still decides. Cancellation
    /// still declines.
    @Test func withAPresenterARequestWaitsWithNoSurface() async {
        let center = ApprovalCenter()
        center.attachPresenter()
        let task = Task { await center.request(self.request()) }
        await waitForPending(center)
        #expect(center.pending.count == 1)
        center.surfaceAppeared()
        center.surfaceDisappeared()
        #expect(center.pending.count == 1)
        center.resolve(center.pending[0].id, .allowOnce)
        #expect(await task.value == .allowOnce)

        let cancelled = Task { await center.request(self.request(turn: "2")) }
        await waitForPending(center)
        cancelled.cancel()
        #expect(await cancelled.value == .decline)

        let orphan = Task { await center.request(self.request(turn: "3")) }
        await waitForPending(center)
        center.detachPresenter()
        #expect(await orphan.value == .decline)
    }

    @Test func withNoVisibleSurfaceItIsDeclined() async {
        let center = ApprovalCenter()
        #expect(await center.request(request()) == .decline)
        #expect(center.pending.isEmpty)
    }

    @Test func waitsForTheDecision() async {
        let center = ApprovalCenter()
        center.surfaceAppeared()
        let asked = request()
        let task = Task { await center.request(asked) }
        await waitForPending(center)
        #expect(center.pending.map(\.id) == [asked.id])
        center.resolve(asked.id, .allowOnce)
        #expect(await task.value == .allowOnce)
        #expect(center.pending.isEmpty)
    }

    @Test func cancellingTheTaskDeclines() async {
        let center = ApprovalCenter()
        center.surfaceAppeared()
        let task = Task { await center.request(request()) }
        await waitForPending(center)
        task.cancel()
        #expect(await task.value == .decline)
        for _ in 0..<200 where !center.pending.isEmpty { await Task.yield() }
        #expect(center.pending.isEmpty)
    }

    @Test func alreadyCancelledNeverQueues() async {
        let center = ApprovalCenter()
        center.surfaceAppeared()
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return await center.request(request())
        }
        #expect(await task.value == .decline)
        #expect(center.pending.isEmpty)
    }

    @Test func allowOnceAsksAgain() async {
        let center = ApprovalCenter()
        center.surfaceAppeared()
        let first = request()
        let task = Task { await center.request(first) }
        await waitForPending(center)
        center.resolve(first.id, .allowOnce)
        _ = await task.value
        let second = Task { await center.request(self.request()) }
        await waitForPending(center)
        #expect(center.pending.count == 1)
        center.declineAll()
        #expect(await second.value == .decline)
    }

    @Test func allowForTurnIsScopedToKindThreadAndTurn() async {
        let center = ApprovalCenter()
        center.surfaceAppeared()
        let first = request(.externalTool)
        let task = Task { await center.request(first) }
        await waitForPending(center)
        center.resolve(first.id, .allowForTurn)
        _ = await task.value
        #expect(await center.request(request(.externalTool)) == .allowOnce)

        for other in [request(.command), request(.externalTool, thread: "U"), request(.externalTool, turn: "2")] {
            let pendingTask = Task { await center.request(other) }
            await waitForPending(center)
            #expect(center.pending.count == 1, "\(other.kind) must ask")
            center.resolve(other.id, .decline)
            _ = await pendingTask.value
        }

        center.endTurn(threadKey: "T", turnID: "1")
        let again = request(.externalTool)
        let afterEnd = Task { await center.request(again) }
        await waitForPending(center)
        #expect(center.pending.count == 1)
        center.declineAll()
        _ = await afterEnd.value
    }

    @Test func aTurnEndOrSurfaceLossDeclinesWhatWaits() async {
        let center = ApprovalCenter()
        center.surfaceAppeared()
        let task = Task { await center.request(self.request()) }
        await waitForPending(center)
        center.endTurn(threadKey: "T", turnID: "1")
        #expect(await task.value == .decline)

        let other = Task { await center.request(self.request(turn: "2")) }
        await waitForPending(center)
        center.surfaceDisappeared()
        #expect(await other.value == .decline)
        #expect(!center.hasSurface)
    }
}

@Suite struct WorkspaceConfinementTests {
    private func sandbox() throws -> (URL, URL) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("oh-confine-\(UUID().uuidString)", isDirectory: true)
        let workspace = root.appendingPathComponent("work", isDirectory: true)
        try FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: true)
        return (root, workspace)
    }

    @Test func insideIsAllowedOutsideIsNot() throws {
        let (root, workspace) = try sandbox()
        defer { try? FileManager.default.removeItem(at: root) }
        let confinement = WorkspaceConfinement(roots: [workspace])
        #expect(confinement.allows("notes/new/file.txt"))
        #expect(confinement.allows(workspace.appendingPathComponent("a.txt").path))
        #expect(!confinement.allows("../outside.txt"))
        #expect(!confinement.allows("notes/../../outside.txt"))
        #expect(!confinement.allows("/etc/hosts"))
        #expect(!confinement.allows("~/x"))
        #expect(throws: WorkspaceConfinement.Violation.self) { try WorkspaceConfinement(roots: []).resolve("a") }
    }

    @Test func aSiblingWithTheSamePrefixIsOutside() throws {
        let (root, workspace) = try sandbox()
        defer { try? FileManager.default.removeItem(at: root) }
        let sibling = root.appendingPathComponent("work-other/file.txt").path
        #expect(!WorkspaceConfinement(roots: [workspace]).allows(sibling))
    }

    @Test func symlinksCountByWhereTheyLead() throws {
        let (root, workspace) = try sandbox()
        defer { try? FileManager.default.removeItem(at: root) }
        let outside = root.appendingPathComponent("outside", isDirectory: true)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        let manager = FileManager.default
        try manager.createSymbolicLink(at: workspace.appendingPathComponent("link"), withDestinationURL: outside)
        try manager.createSymbolicLink(at: workspace.appendingPathComponent("dangling"), withDestinationURL: outside.appendingPathComponent("not-yet"))
        try manager.createDirectory(at: workspace.appendingPathComponent("real"), withIntermediateDirectories: true)
        try manager.createSymbolicLink(at: workspace.appendingPathComponent("inner"), withDestinationURL: workspace.appendingPathComponent("real"))
        let confinement = WorkspaceConfinement(roots: [workspace])
        #expect(!confinement.allows("link/secret.txt"))
        #expect(!confinement.allows("link/new/deeper.txt"))
        #expect(!confinement.allows("dangling"))
        #expect(confinement.allows("inner/ok.txt"))
        // `..` after a link goes to the link target's parent, as the file system would: here, out of the workspace.
        #expect(!confinement.allows("link/../escaped.txt"))
        // And a link inside the workspace does not hide a way back in.
        #expect(confinement.allows("inner/../ok.txt"))
        try manager.createSymbolicLink(at: workspace.appendingPathComponent("loop"), withDestinationURL: workspace.appendingPathComponent("loop"))
        #expect(!confinement.allows("loop/x"))
    }

    @Test func aRootReachedThroughASymlinkStillWorks() throws {
        let (root, workspace) = try sandbox()
        defer { try? FileManager.default.removeItem(at: root) }
        let alias = root.appendingPathComponent("alias")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: workspace)
        let confinement = WorkspaceConfinement(roots: [alias])
        #expect(confinement.allows("a.txt"))
        #expect(confinement.allows(workspace.appendingPathComponent("a.txt").path))
    }
}

private final class FakeWindow: CapturePolicyWindow {
    var captureWindowNumber = 7
    var captureSharing: WindowSharing = .readOnly
}

@MainActor @Suite struct CaptureRegistryTests {
    @Test func rolesFollowThePolicy() {
        let registry = CaptureRegistry(policy: WindowCapturePolicy { [] })
        let cursor = FakeWindow()
        let standalone = FakeWindow()
        registry.register(cursor, as: .overlay)
        registry.register(standalone, as: .onboardingTutorial)
        #expect(cursor.captureSharing == .none)
        #expect(standalone.captureSharing == .readOnly)
        #expect(registry.ownCaptureExclusionIDs.contains(7))
    }

    @Test func notchRolesAreTheSameThree() {
        for role in HelpiiWindowCaptureRole.allCases {
            #expect(WindowCapturePolicy.Role(rawValue: role.rawValue) != nil)
        }
        let registry = CaptureRegistry(policy: WindowCapturePolicy { [] })
        let notch = FakeWindow()
        registry.register(notch, notchRole: .cursorChromeHiddenFromOwnCapture)
        #expect(registry.ownCaptureExclusionIDs.contains(7))
    }

    @Test func showInRecordingsReaches() {
        let window = FakeWindow()
        let registry = CaptureRegistry(policy: WindowCapturePolicy { [window] })
        registry.register(window, as: .overlay)
        registry.setShowInRecordings(true)
        #expect(window.captureSharing == .readOnly)
        registry.setShowInRecordings(false)
        #expect(window.captureSharing == .none)
    }
}

@MainActor @Suite struct CompanionStateTests {
    @Test func turnsMoveOn() {
        let state = CompanionState()
        let first = state.beginTurn()
        #expect(state.isCurrent(turn: first))
        state.beginTurn()
        #expect(!state.isCurrent(turn: first))
    }

    @Test func compatibilityIsEitherMode() {
        let state = CompanionState()
        #expect(!state.isCompatibilityModeActive)
        state.isSystemCaptureCompatibilityModeActive = true
        #expect(state.isCompatibilityModeActive)
    }
}

@Suite struct ConversationStoreTests {
    @Test func roundTripsAndLists() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("oh-conv-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ConversationStore(directory: root)
        #expect(store.all().isEmpty)
        var thread = ConversationThread()
        thread.appendUser(text: "hi")
        let older = ConversationRecord(title: "A", updatedAt: Date(timeIntervalSince1970: 1000), messages: [ConversationMessage(role: .user, text: "hi", date: Date(timeIntervalSince1970: 1000))], thread: thread)
        let newer = ConversationRecord(title: "B", updatedAt: Date(timeIntervalSince1970: 2000))
        try store.save(older)
        try store.save(newer)
        try store.setSelectedID(newer.id)
        #expect(store.all().map(\.title) == ["B", "A"])
        #expect(try store.load(threadKey: older.threadKey)?.thread == thread)
        #expect(store.selectedID() == newer.id)
        try Data("junk".utf8).write(to: root.appendingPathComponent(UUID().uuidString + ".json"))
        #expect(store.all().count == 2)
        try store.delete(older.id)
        #expect(try store.load(older.id) == nil)
        #expect(try store.load(threadKey: "not-a-uuid") == nil)
    }
}

