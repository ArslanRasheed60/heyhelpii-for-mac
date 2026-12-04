import Foundation

/// A skill's editable fields.
public struct SkillWrite: Equatable, Sendable {
    public var displayName: String
    public var oneLiner: String
    public var blurb: String
    public var content: String
    public var category: String
    public var tags: [String]
    public var logoBase64: String?
    public var logoContentType: String?

    public init(
        displayName: String, oneLiner: String = "", blurb: String = "", content: String, category: String = SkillLibraryConstants.defaultCategory,
        tags: [String] = [], logoBase64: String? = nil, logoContentType: String? = nil
    ) {
        self.displayName = displayName
        self.oneLiner = oneLiner
        self.blurb = blurb
        self.content = content
        self.category = category
        self.tags = tags
        self.logoBase64 = logoBase64
        self.logoContentType = logoContentType
    }
}

public enum SkillLibraryError: LocalizedError, Equatable, Sendable {
    /// Never reported as success.
    case hostedActionUnavailable(String)
    case notFound(String)
    case failed(String)

    public var errorDescription: String? {
        switch self {
        case .hostedActionUnavailable(let message), .failed(let message): return message
        case .notFound(let slug): return "No skill named \(slug)."
        }
    }
}

/// The eleven library operations.
public protocol SkillLibraryBackend: Sendable {
    func fetchLibrary() async throws -> SkillLibraryDocument
    /// Queues creation from the user's raw notes and returns the new skill's slug.
    func startCreation(rawText: String, displayName: String?) async throws -> String
    func create(_ write: SkillWrite) async throws -> LibrarySkill
    func update(slug: String, _ write: SkillWrite) async throws -> LibrarySkill
    func delete(slug: String) async throws
    func publish(slug: String) async throws
    func unpublish(slug: String) async throws
    func share(slug: String) async throws
    func unshare(slug: String) async throws
    func programs() async throws -> [SkillProgram]
    func syncActivations(activeSlugs: [String]) async throws -> [SkillUsage]
}

/// Publishing and team sharing throw, because there is nothing to publish to. A research job fills a queued skill
/// through `finishCreation`.
public actor LocalSkillLibraryBackend: SkillLibraryBackend {
    public static let fileName = "SkillLibrary.json"

    private let fileURL: URL
    private let now: @Sendable () -> Date
    private var document: SkillLibraryDocument

    public init(fileURL: URL, now: @escaping @Sendable () -> Date = { Date() }) {
        self.fileURL = fileURL
        self.now = now
        if let data = try? Data(contentsOf: fileURL), let stored = try? JSONDecoder().decode(SkillLibraryDocument.self, from: data) {
            document = stored
        } else {
            document = SkillLibraryDocument()
        }
    }

    private func persist() throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try encoder.encode(document).write(to: fileURL, options: .atomic)
    }

    private func uniqueSlug(for name: String) -> String {
        let base = SkillMarkdownImporter.slug(name)
        let root = base.isEmpty ? "skill" : base
        var candidate = root
        var suffix = 2
        while document.skills.contains(where: { $0.slug == candidate }) {
            candidate = "\(root)-\(suffix)"
            suffix += 1
        }
        return candidate
    }

    private func index(of slug: String) throws -> Int {
        guard let index = document.skills.firstIndex(where: { $0.slug == slug }) else { throw SkillLibraryError.notFound(slug) }
        return index
    }

    public func fetchLibrary() async throws -> SkillLibraryDocument { document }

    public func startCreation(rawText: String, displayName: String?) async throws -> String {
        let name = SkillLibraryManager.optimisticName(rawText: rawText, displayName: displayName)
        let slug = uniqueSlug(for: name)
        document.skills.insert(
            LibrarySkill(
                slug: slug, displayName: name, author: SkillLibraryConstants.localAuthorName, status: SkillReviewStatus.creating.rawValue,
                isMine: true, createdAt: SkillLibraryDates.format(now())
            ),
            at: 0
        )
        try persist()
        return slug
    }

    /// The research job produced its draft. The skill lands as a draft to review. `durationMs` is measured by the caller.
    public func finishCreation(slug: String, skill: LocalSkill, durationMs: Int? = nil) throws {
        let validated = try skill.validated()
        let index = try index(of: slug)
        document.skills[index].displayName = validated.name
        document.skills[index].blurb = validated.summary
        document.skills[index].description = validated.summary
        document.skills[index].content = SkillDocument.instructionsWithSources(validated)
        document.skills[index].status = SkillReviewStatus.draft.rawValue
        document.skills[index].creationDurationMs = durationMs
        try persist()
    }

    public func failCreation(slug: String) throws {
        let index = try index(of: slug)
        document.skills[index].status = SkillReviewStatus.failed.rawValue
        try persist()
    }

    public func create(_ write: SkillWrite) async throws -> LibrarySkill {
        var row = LibrarySkill(
            slug: uniqueSlug(for: write.displayName), displayName: write.displayName, author: SkillLibraryConstants.localAuthorName,
            status: SkillReviewStatus.draft.rawValue, isMine: true, createdAt: SkillLibraryDates.format(now())
        )
        apply(write, to: &row)
        document.skills.insert(row, at: 0)
        try persist()
        return row
    }

    public func update(slug: String, _ write: SkillWrite) async throws -> LibrarySkill {
        let index = try index(of: slug)
        apply(write, to: &document.skills[index])
        try persist()
        return document.skills[index]
    }

    private func apply(_ write: SkillWrite, to row: inout LibrarySkill) {
        row.displayName = write.displayName
        row.oneLiner = write.oneLiner
        row.blurb = write.blurb
        row.content = write.content
        row.category = write.category
        row.tags = write.tags
        applyLogo(write, to: &row)
    }

    /// A logo is a file beside the library. Empty base64 removes it; nil leaves it. The hosted routes take the same two fields (`POST /skills/create`).
    private func applyLogo(_ write: SkillWrite, to row: inout LibrarySkill) {
        guard let base64 = write.logoBase64 else { return }
        let folder = fileURL.deletingLastPathComponent().appendingPathComponent("skill-logos", isDirectory: true)
        if let old = row.logoURL.flatMap(URL.init(string:)), old.isFileURL { try? FileManager.default.removeItem(at: old) }
        row.logoURL = nil
        guard !base64.isEmpty, let data = Data(base64Encoded: base64) else { return }
        let kind = write.logoContentType?.split(separator: "/").last.map(String.init) ?? "png"
        // A new name each time, so an image view holding the old URL reloads.
        let url = folder.appendingPathComponent("\(row.slug)-\(UUID().uuidString).\(kind)")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if (try? data.write(to: url, options: .atomic)) != nil { row.logoURL = url.absoluteString }
    }

    public func delete(slug: String) async throws {
        let index = try index(of: slug)
        if let logo = document.skills[index].logoURL.flatMap(URL.init(string:)), logo.isFileURL { try? FileManager.default.removeItem(at: logo) }
        document.skills.remove(at: index)
        try persist()
    }

    public func publish(slug: String) async throws { throw SkillLibraryError.hostedActionUnavailable(SkillCopy.couldNotSubmit) }
    public func unpublish(slug: String) async throws { throw SkillLibraryError.hostedActionUnavailable(SkillCopy.couldNotUnpublish) }
    public func share(slug: String) async throws { throw SkillLibraryError.hostedActionUnavailable(SkillCopy.couldNotShare) }
    public func unshare(slug: String) async throws { throw SkillLibraryError.hostedActionUnavailable(SkillCopy.couldNotUnshare) }
    public func programs() async throws -> [SkillProgram] { [] }
    /// Here the only person is the one on this Mac, so a skill they turn on counts them once ("1 person used this") and
    /// stays counted. Active users are the ones on now.
    public func syncActivations(activeSlugs: [String]) async throws -> [SkillUsage] {
        let active = Set(activeSlugs)
        var changed = false
        for index in document.skills.indices {
            let isActive = active.contains(document.skills[index].slug)
            let users = max(document.skills[index].usersCount, isActive ? 1 : 0)
            let activeUsers = isActive ? 1 : 0
            if users != document.skills[index].usersCount || activeUsers != (document.skills[index].activeUsersCount ?? 0) {
                document.skills[index].usersCount = users
                document.skills[index].activeUsersCount = activeUsers
                changed = true
            }
        }
        if changed { try? persist() }
        return document.skills.filter { $0.usersCount > 0 }.map {
            SkillUsage(slug: $0.slug, usersCount: $0.usersCount, activeUsersCount: $0.activeUsersCount ?? 0, userAvatarURLs: [])
        }
    }
}
