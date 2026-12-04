import Combine
import Foundation
import AppCore
import SkillsKit

/// The skill library and what the app does when the active set changes.
@MainActor
public final class SkillsBridge: ObservableObject {
    public let skills: SkillLibraryManager
    public let skillBackend: LocalSkillLibraryBackend

    var appNote: (String) -> Void = { _ in }
    var playSkill: (Bool) -> Void = { _ in }
    /// The shell's feed: the active skill count and direction for the power-up pulse.
    public var onActiveSkillsChanged: (_ count: Int, _ grew: Bool) -> Void = { _, _ in }

    private var lastActive: [String] = []

    public init(paths: AppPaths, defaults: UserDefaults) {
        let backend = LocalSkillLibraryBackend(fileURL: paths.skillLibraryFile)
        skillBackend = backend
        skills = SkillLibraryManager(defaults: defaults, fileStore: SkillFileStore(rootDirectory: paths.skillsRoot), importDirectory: paths.skillImports, backend: backend)
        lastActive = skills.activePowerUpIDs
        skills.onActiveSetChanged = { [weak self] ids in self?.activeSetChanged(ids) }
    }

    private func activeSetChanged(_ ids: [String]) {
        appNote(SkillCatalogPrompt.voiceUpdateNote(skills: skills.activeSkills))
        playSkill(ids.count >= lastActive.count)
        onActiveSkillsChanged(ids.count, ids.count >= lastActive.count)
        lastActive = ids
    }

    /// Until a library load, active library skills have no SKILL.md on disk, so the library loads at launch.
    public func refreshAtLaunch() async {
        await failAbandonedCreations()
        await skills.refreshLibrary()
    }

    /// A research job's link to its skill lives only as long as the app, so nothing can finish a skill still creating at launch.
    private func failAbandonedCreations() async {
        guard let library = try? await skillBackend.fetchLibrary() else { return }
        for skill in library.skills where skill.status == SkillReviewStatus.creating.rawValue {
            try? await skillBackend.failCreation(slug: skill.slug)
        }
    }
}
