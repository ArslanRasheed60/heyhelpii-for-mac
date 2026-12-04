import Foundation
import JobsKit

/// Nothing here is created until something writes to it.
public struct AppPaths: Sendable, Equatable {
    public static let supportFolderName = "HeyHelpii"

    public let support: URL

    public init(support: URL) {
        self.support = support
    }

    /// `~/Library/Application Support/HeyHelpii`. Only the shell calls this; tests pass a temporary folder.
    public static func live(fileManager: FileManager = .default) -> AppPaths {
        let base = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return AppPaths(support: base.appendingPathComponent(supportFolderName, isDirectory: true))
    }

    private func folder(_ name: String) -> URL { support.appendingPathComponent(name, isDirectory: true) }
    private func file(_ name: String) -> URL { support.appendingPathComponent(name, isDirectory: false) }

    // JobsKit, by its own layout.
    public var jobPaths: JobPaths { JobPaths(support: support.path) }
    public var jobDocuments: URL { URL(fileURLWithPath: jobPaths.defaults, isDirectory: true) }
    public var projects: URL { URL(fileURLWithPath: jobPaths.defaultProjectsRoot, isDirectory: true) }
    public var helpiiApps: URL { URL(fileURLWithPath: jobPaths.helpiiApps, isDirectory: true) }

    // Shared stores.
    public var conversations: URL { folder("Conversations") }

    // One package each, kept here so no feature computes its own support path.
    public var lessons: URL { folder("Lessons") }
    /// `SkillFileStore(rootDirectory:)` adds `power-up-skills`.
    public var skillsRoot: URL { folder("Skills") }
    public var skillImports: URL { skillsRoot.appendingPathComponent("imports", isDirectory: true) }
    public var skillLibraryFile: URL { skillsRoot.appendingPathComponent("SkillLibrary.json", isDirectory: false) }
    /// `DictationSystem(applicationSupport:)` adds its own folder under this.
    public var dictationSupport: URL { support }
    public var handOffRoot: URL { folder("HandOff") }
    /// `InkNotesKit` store root.
    public var inkRoot: URL { folder("Ink") }
    public var avatars: URL { folder("Avatars") }
    /// ProactiveKit `researchFileURL`.
    public var proactiveResearchFile: URL { file("proactive-research.json") }
    /// `HelpiiSound` and others keep their own names; this is for files a feature adds later.
    public var attachments: URL { folder("Attachments") }
}
