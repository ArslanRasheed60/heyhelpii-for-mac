import Combine
import Foundation

/// What the library reports happened. Nothing here leaves the Mac.
public enum SkillLibraryEvent: Equatable, Sendable {
    case activated(slug: String, activeCount: Int)
    case deactivated(slug: String, activeCount: Int)
    case removedAll(count: Int)
    case creationStarted(slug: String, rawMaterialLength: Int)
    case creationSucceeded(slug: String, durationMs: Int?)
    case creationFailed(slug: String)

    public var name: String {
        switch self {
        case .activated: return "activated"
        case .deactivated: return "deactivated"
        case .removedAll: return "removed-all"
        case .creationStarted: return "creation-started"
        case .creationSucceeded: return "creation-succeeded"
        case .creationFailed: return "creation-failed"
        }
    }
}

/// The skill library: three global slots, recent use, imports, creation, and the on-disk `SKILL.md` set.
@MainActor
public final class SkillLibraryManager: ObservableObject {
    public static let activeSkillsKey = "HelpiiActivePowerUpIDs"
    public static let recentSkillsKey = "HelpiiRecentlyUsedPowerUpIDs"
    public static let locallyUsedImportsKey = "HeyHelpiiLocallyUsedImportedSkillIDs"

    @Published public private(set) var powerUps: [PowerUp] = []
    @Published public private(set) var activePowerUpIDs: [String] = []
    @Published public private(set) var recentlyUsedPowerUpIDs: [String] = []
    @Published public private(set) var callerTeam: SkillCallerTeam?
    @Published public private(set) var categories: [SkillCategory] = []
    @Published public private(set) var authorsBySlug: [String: SkillAuthor] = [:]
    @Published public private(set) var programs: [SkillProgram] = []
    @Published public private(set) var isRefreshingFromBackend = false

    /// Runs after the active set changed and its files were rewritten. The `[Skill update]` note for a live voice session hangs here.
    public var onActiveSetChanged: (([String]) -> Void)?
    public var onOwnSkillCreationFinished: ((PowerUp, Bool) -> Void)?
    public var onEvent: ((SkillLibraryEvent) -> Void)?

    private let defaults: SkillKeyValueStore
    private let fileStore: SkillFileStore
    private let importDirectory: URL
    private let backend: SkillLibraryBackend
    private let cacheURL: URL?
    private let now: @Sendable () -> Date
    private let sleep: @Sendable (TimeInterval) async throws -> Void

    private var rowsBySlug: [String: LibrarySkill] = [:]
    private var rowOrderBySlug: [String: Int] = [:]
    private var optimisticCreatingBySlug: [String: PowerUp] = [:]
    private var latestUsageBySlug: [String: SkillUsage] = [:]
    private var lastSuccessfulLibraryFetchAt: Date?
    private var creationPollTask: Task<Void, Never>?
    private var skillFiles: [String: URL] = [:]

    /// `cacheURL` holds the last fetched document. A local backend already persists, so the app passes nil with it.
    public init(
        defaults: SkillKeyValueStore, fileStore: SkillFileStore, importDirectory: URL, backend: SkillLibraryBackend, cacheURL: URL? = nil,
        now: @escaping @Sendable () -> Date = { Date() },
        sleep: @escaping @Sendable (TimeInterval) async throws -> Void = { try await Task.sleep(nanoseconds: UInt64($0 * 1_000_000_000)) }
    ) {
        self.defaults = defaults
        self.fileStore = fileStore
        self.importDirectory = importDirectory
        self.backend = backend
        self.cacheURL = cacheURL
        self.now = now
        self.sleep = sleep
        activePowerUpIDs = defaults.stringArray(forKey: Self.activeSkillsKey) ?? []
        recentlyUsedPowerUpIDs = defaults.stringArray(forKey: Self.recentSkillsKey) ?? []
        if let cacheURL, let data = try? Data(contentsOf: cacheURL), let cached = try? JSONDecoder().decode(SkillLibraryDocument.self, from: data) {
            apply(cached)
        }
        reload()
    }

    deinit {
        creationPollTask?.cancel()
    }

    /// Active skills in slot order.
    public var activeSkills: [PowerUp] {
        activePowerUpIDs.compactMap { id in powerUps.first { $0.id == id } }
    }

    public var canActivateMore: Bool {
        activePowerUpIDs.count < SkillLibraryConstants.activeSkillLimit
    }

    public func isActive(_ id: String) -> Bool {
        activePowerUpIDs.contains(id)
    }

    /// Files of the active set, for the agent's catalog.
    public var activeSkillFiles: [String: URL] { skillFiles }

    public var agentCatalog: String? {
        SkillCatalogPrompt.agentCatalog(skills: activeSkills, files: skillFiles)
    }

    public func program(forBundleID bundleID: String) -> SkillProgram? {
        programs.first { $0.matches(bundleID: bundleID) }
    }

    public func program(forHost host: String) -> SkillProgram? {
        programs.first { $0.matches(host: host) }
    }

    // MARK: Active set

    /// False when the skill has no text or all slots are full; the panel then offers a swap.
    @discardableResult
    public func activate(_ skill: PowerUp) -> Bool {
        guard !skill.content.isEmpty else { return false }
        if activePowerUpIDs.contains(skill.id) { return true }
        guard canActivateMore else { return false }
        if skill.origin == .imported {
            let used = defaults.stringArray(forKey: Self.locallyUsedImportsKey) ?? []
            if !used.contains(skill.id) { defaults.set(used + [skill.id], forKey: Self.locallyUsedImportsKey) }
        }
        setActive(activePowerUpIDs + [skill.id])
        markRecentlyUsed(skill.id)
        if skill.origin == .imported { reload() }
        onEvent?(.activated(slug: skill.id, activeCount: activePowerUpIDs.count))
        return true
    }

    public func deactivate(_ id: String) {
        let wasActive = activePowerUpIDs.contains(id)
        setActive(activePowerUpIDs.filter { $0 != id })
        if wasActive { onEvent?(.deactivated(slug: id, activeCount: activePowerUpIDs.count)) }
    }

    public func removeAll() {
        guard !activePowerUpIDs.isEmpty else { return }
        onEvent?(.removedAll(count: activePowerUpIDs.count))
        setActive([])
    }

    /// The swap prompt's choice.
    @discardableResult
    public func swap(out id: String, for skill: PowerUp) -> Bool {
        guard !skill.content.isEmpty else { return false }
        deactivate(id)
        return activate(skill)
    }

    /// Persist, rewrite files, notify: only on a real change.
    private func setActive(_ ids: [String]) {
        guard ids != activePowerUpIDs else { return }
        activePowerUpIDs = ids
        defaults.set(ids, forKey: Self.activeSkillsKey)
        writeSkillFiles()
        onActiveSetChanged?(ids)
        // The active set goes to the library, which hands back the usage counts the detail column shows.
        Task { await syncActivations() }
    }

    /// Newest first, no repeats, thirty at most.
    private func markRecentlyUsed(_ id: String) {
        var recent = recentlyUsedPowerUpIDs.filter { $0 != id }
        recent.insert(id, at: 0)
        if recent.count > SkillLibraryConstants.recentlyUsedLimit { recent = Array(recent.prefix(SkillLibraryConstants.recentlyUsedLimit)) }
        recentlyUsedPowerUpIDs = recent
        defaults.set(recent, forKey: Self.recentSkillsKey)
    }

    private func writeSkillFiles() {
        skillFiles = fileStore.synchronize(active: activeSkills)
    }

    /// Reports the active set to the backend and takes back fresh usage counts. The local backend has none to give.
    public func syncActivations() async {
        guard let usage = try? await backend.syncActivations(activeSlugs: activePowerUpIDs), !usage.isEmpty else { return }
        for entry in usage { latestUsageBySlug[entry.slug] = entry }
        reload()
    }

    // MARK: Library

    /// Skipped when the last good fetch is younger than `minimumAge`. A failed fetch keeps the copy on hand.
    public func refreshLibrary(minimumAge: TimeInterval = 0) async {
        if let last = lastSuccessfulLibraryFetchAt, now().timeIntervalSince(last) < minimumAge { return }
        isRefreshingFromBackend = true
        defer { isRefreshingFromBackend = false }
        guard let document = try? await backend.fetchLibrary() else { return }
        lastSuccessfulLibraryFetchAt = now()
        apply(document)
        if let cacheURL, let data = try? JSONEncoder().encode(document) {
            try? FileManager.default.createDirectory(at: cacheURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: cacheURL, options: .atomic)
        }
        reload()
    }

    /// What the panel calls when it opens.
    public func refreshForPanelOpen() async {
        await refreshLibrary(minimumAge: SkillLibraryConstants.panelRefreshMinimumAge)
    }

    public func refreshPrograms() async {
        if let programs = try? await backend.programs() { self.programs = programs }
    }

    private func apply(_ document: SkillLibraryDocument) {
        rowsBySlug = Dictionary(document.skills.map { ($0.slug, $0) }, uniquingKeysWith: { first, _ in first })
        rowOrderBySlug = [:]
        for (index, row) in document.skills.enumerated() where rowOrderBySlug[row.slug] == nil { rowOrderBySlug[row.slug] = index }
        authorsBySlug = Dictionary(document.authors.map { ($0.slug, $0) }, uniquingKeysWith: { first, _ in first })
        categories = document.categories
        callerTeam = document.callerTeam
    }

    /// Builds the list: skills being created, then library skills, then imported files.
    private func reload() {
        let previousOwnCreating = powerUps.filter { $0.isCreating && $0.isMine }

        optimisticCreatingBySlug = optimisticCreatingBySlug.filter { rowsBySlug[$0.key] == nil }
        let visibleRows = rowsBySlug.values.filter { row in
            !row.content.isEmpty || row.reviewStatus == .creating || row.reviewStatus == .failed
        }
        let library = visibleRows.map { PowerUp(row: $0, usage: latestUsageBySlug[$0.slug]) }.sorted(by: libraryOrder)
        let optimistic = optimisticCreatingBySlug.values.sorted { ($0.createdAt ?? .distantPast) > ($1.createdAt ?? .distantPast) }

        let taken = Set(library.map(\.id) + optimistic.map(\.id))
        let usedImports = Set(defaults.stringArray(forKey: Self.locallyUsedImportsKey) ?? [])
        let imported = importedSkills().filter { !taken.contains($0.id) }.map { skill -> PowerUp in
            guard usedImports.contains(skill.id) else { return skill }
            var counted = skill
            counted.remoteUsersCount = 1
            counted.remoteActiveUsersCount = activePowerUpIDs.contains(skill.id) ? 1 : 0
            return counted
        }.sorted {
            $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending
        }

        powerUps = optimistic + library + imported
        updateCreationPolling()
        writeSkillFiles()
        if !rowsBySlug.isEmpty {
            let known = Set(powerUps.map(\.id))
            let kept = activePowerUpIDs.filter(known.contains)
            setActive(kept)
        }
        reportFinishedCreations(previouslyCreating: previousOwnCreating)
    }

    /// Creating skills first, newest first; then the library's own order, then name.
    private func libraryOrder(_ left: PowerUp, _ right: PowerUp) -> Bool {
        if left.isCreating != right.isCreating { return left.isCreating }
        if left.isCreating { return (left.createdAt ?? .distantPast) > (right.createdAt ?? .distantPast) }
        let leftOrder = rowOrderBySlug[left.id] ?? Int.max, rightOrder = rowOrderBySlug[right.id] ?? Int.max
        if leftOrder != rightOrder { return leftOrder < rightOrder }
        return left.displayName.localizedCaseInsensitiveCompare(right.displayName) == .orderedAscending
    }

    private func importedSkills() -> [PowerUp] {
        let files = (try? FileManager.default.contentsOfDirectory(at: importDirectory, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension.lowercased() == "md" }.compactMap { file in
            guard let text = try? String(contentsOf: file, encoding: .utf8) else { return nil }
            return SkillMarkdownImporter.parse(text: text, fileURL: file, origin: .imported)
        }
    }

    // MARK: Importing

    /// Copies a `.md` file into the imported folder. No code runs and nothing activates.
    @discardableResult
    public func importSkill(from url: URL) throws -> PowerUp {
        let (text, skill) = try SkillMarkdownImporter.read(fileURL: url)
        try FileManager.default.createDirectory(at: importDirectory, withIntermediateDirectories: true)
        let destination = importDirectory.appendingPathComponent("\(skill.id).md")
        if FileManager.default.fileExists(atPath: destination.path) { try FileManager.default.removeItem(at: destination) }
        try text.write(to: destination, atomically: true, encoding: .utf8)
        reload()
        return powerUps.first { $0.id == skill.id } ?? skill
    }

    // MARK: Editing and removal

    @discardableResult
    public func createSkill(_ write: SkillWrite) async throws -> PowerUp {
        let row = try await backend.create(write)
        rowsBySlug[row.slug] = row
        reload()
        return PowerUp(row: row)
    }

    @discardableResult
    public func updateSkill(slug: String, _ write: SkillWrite) async throws -> PowerUp {
        let row = try await backend.update(slug: slug, write)
        rowsBySlug[row.slug] = row
        reload()
        return PowerUp(row: row)
    }

    /// Removes a skill wherever it lives and frees its slot.
    public func delete(_ skill: PowerUp) async throws {
        switch skill.origin {
        case .imported:
            if let file = skill.fileURL { try FileManager.default.removeItem(at: file) }
        case .library:
            if rowsBySlug[skill.id] != nil { try await backend.delete(slug: skill.id) }
            rowsBySlug[skill.id] = nil
            optimisticCreatingBySlug[skill.id] = nil
        }
        deactivate(skill.id)
        reload()
    }

    /// The local backend throws, and the error's copy goes to the panel. These never report false success.
    public func publish(slug: String) async throws { try await backend.publish(slug: slug) }
    public func unpublish(slug: String) async throws { try await backend.unpublish(slug: slug) }
    public func shareWithTeam(slug: String) async throws { try await backend.share(slug: slug) }
    public func unshareFromTeam(slug: String) async throws { try await backend.unshare(slug: slug) }

    // MARK: Creation

    /// The name shown while a skill builds: the one given, else the first words of the notes, else `New skill`.
    public nonisolated static func optimisticName(rawText: String, displayName: String?) -> String {
        if let displayName, !displayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let words = rawText.split(whereSeparator: \.isWhitespace).prefix(SkillLibraryConstants.optimisticNameWordLimit)
        let name = words.joined(separator: " ")
        return name.isEmpty ? SkillLibraryConstants.defaultNewSkillName : name
    }

    /// Queues creation, shows a placeholder at once, and starts polling. Returns the new slug.
    @discardableResult
    public func startCreation(rawText: String, displayName: String? = nil) async throws -> String {
        let slug = try await backend.startCreation(rawText: rawText, displayName: displayName)
        optimisticCreatingBySlug[slug] = PowerUp(
            id: slug,
            displayName: Self.optimisticName(rawText: rawText, displayName: displayName),
            reviewStatus: .creating,
            isMine: true,
            createdAt: now()
        )
        onEvent?(.creationStarted(slug: slug, rawMaterialLength: rawText.count))
        reload()
        return slug
    }

    /// Polls while anything is building and stops when nothing is.
    private func updateCreationPolling() {
        guard powerUps.contains(where: \.isCreating) else {
            creationPollTask?.cancel()
            creationPollTask = nil
            return
        }
        guard creationPollTask == nil else { return }
        let sleep = self.sleep
        creationPollTask = Task { [weak self] in
            while !Task.isCancelled {
                do {
                    try await sleep(SkillLibraryConstants.creationPollInterval)
                } catch {
                    return
                }
                guard let self, !Task.isCancelled else { return }
                await self.refreshLibrary()
            }
        }
    }

    /// Own skills that were building and no longer are.
    private func reportFinishedCreations(previouslyCreating: [PowerUp]) {
        for previous in previouslyCreating {
            guard let current = powerUps.first(where: { $0.id == previous.id }), !current.isCreating else { continue }
            if current.isFailed {
                onEvent?(.creationFailed(slug: current.id))
                onOwnSkillCreationFinished?(current, false)
            } else {
                onEvent?(.creationSucceeded(slug: current.id, durationMs: current.creationDurationMs))
                onOwnSkillCreationFinished?(current, true)
            }
        }
    }
}
