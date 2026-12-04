import Foundation

/// What erase touches. The app lists its own paths; nothing here reaches outside them.
public struct LocalEraseTargets: Sendable {
    /// Moved to the Trash, with removal as the fallback.
    public var workFolders: [URL]
    /// Removed outright: support data, caches, temp hand-off folders.
    public var dataPaths: [URL]
    public var defaultsKeys: [String]

    public init(workFolders: [URL], dataPaths: [URL], defaultsKeys: [String]) {
        self.workFolders = workFolders
        self.dataPaths = dataPaths
        self.defaultsKeys = defaultsKeys
    }
}

public protocol LocalEraseFileSystem: Sendable {
    func exists(_ url: URL) -> Bool
    func trash(_ url: URL) throws
    func remove(_ url: URL) throws
}

public struct SystemLocalEraseFileSystem: LocalEraseFileSystem {
    public init() {}
    public func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }
    public func trash(_ url: URL) throws { try FileManager.default.trashItem(at: url, resultingItemURL: nil) }
    public func remove(_ url: URL) throws { try FileManager.default.removeItem(at: url) }
}

public struct LocalEraseFailure: Error, Equatable {
    public var remainingPaths: [String]

    public init(remainingPaths: [String]) {
        self.remainingPaths = remainingPaths
    }
}

@MainActor
public protocol LocalErasing: AnyObject {
    func eraseEverything() async throws
}

/// Files first, then defaults, then the Keychain key, so a failed run leaves the key in place for a retry. Keeps going
/// past a failed path and reports all of them.
@MainActor
public final class LocalDataEraser: LocalErasing {
    private let targets: LocalEraseTargets
    private let fileSystem: LocalEraseFileSystem
    private let store: SettingsKeyValueStore
    private let removeCredentials: () throws -> Void

    public init(targets: LocalEraseTargets, fileSystem: LocalEraseFileSystem = SystemLocalEraseFileSystem(), store: SettingsKeyValueStore, removeCredentials: @escaping () throws -> Void) {
        self.targets = targets
        self.fileSystem = fileSystem
        self.store = store
        self.removeCredentials = removeCredentials
    }

    public func eraseEverything() async throws {
        var remaining: [String] = []
        for folder in targets.workFolders where fileSystem.exists(folder) {
            do {
                try fileSystem.trash(folder)
            } catch {
                do { try fileSystem.remove(folder) } catch { remaining.append(folder.path) }
            }
        }
        for path in targets.dataPaths where fileSystem.exists(path) {
            do { try fileSystem.remove(path) } catch { remaining.append(path.path) }
        }
        guard remaining.isEmpty else { throw LocalEraseFailure(remainingPaths: remaining) }
        for key in targets.defaultsKeys { store.remove(forKey: key) }
        try removeCredentials()
    }
}

/// Three steps, no reason chips and no upload.
public enum LocalEraseCopy {
    public static let confirmationWord = "DELETE"
    public static let warningTitle = "Erase everything on this Mac?"
    public static let warningBody = "Your chats, agents and everything HeyHelpii remembers about you. This can't be undone."
    public static let neverMind = "Never mind"
    public static let `continue` = "Continue"
    public static let confirmTitle = "Type DELETE to confirm"
    public static let confirmBody = "Everything is erased at once, with no way back."
    public static let confirmNote = "Files your agents made on this Mac are moved to the Trash."
    public static let goBack = "Go back"
    public static let deleteForever = "Delete forever"
    public static let doneTitle = "Erased"
    public static let doneBody = "Everything HeyHelpii kept is gone from this Mac."
    public static let failed = "Couldn't erase everything. Try again."
}

@MainActor
public final class LocalEraseFlowModel: ObservableObject {
    public enum Step: Equatable, Sendable { case warning, confirm, done }

    @Published public private(set) var step = Step.warning
    @Published public var typedConfirmation = ""
    @Published public private(set) var isWorking = false
    @Published public private(set) var errorText: String?

    private let eraser: LocalErasing

    public init(eraser: LocalErasing) {
        self.eraser = eraser
    }

    public var canDelete: Bool { typedConfirmation == LocalEraseCopy.confirmationWord && !isWorking }
    public var canClose: Bool { !isWorking }

    public func advance() {
        if step == .warning { step = .confirm }
    }

    public func goBack() {
        guard step == .confirm, !isWorking else { return }
        typedConfirmation = ""
        errorText = nil
        step = .warning
    }

    /// Nothing is removed before this call.
    public func deleteForever() async {
        guard step == .confirm, canDelete else { return }
        isWorking = true
        errorText = nil
        do {
            try await eraser.eraseEverything()
            step = .done
        } catch {
            errorText = LocalEraseCopy.failed
        }
        isWorking = false
    }
}
