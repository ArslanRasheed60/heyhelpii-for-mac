import Foundation

/// Lists the wire values.
public enum SkillReviewStatus: String, Codable, Equatable, Hashable, Sendable, CaseIterable {
    case creating
    case draft
    case inReview = "in_review"
    case published
    case failed
}

public enum SkillStatusBadge: String, Codable, Equatable, Hashable, Sendable, CaseIterable {
    case trending, popular, new
}

/// A library row in its stored JSON shape. Keys absent here (`updated_at`, `visibility`) are ignored on read.
public struct LibrarySkill: Codable, Equatable, Sendable {
    public var slug: String
    public var displayName: String
    public var author: String
    public var authorSlug: String?
    public var avatarURL: String?
    public var logoURL: String?
    public var blurb: String
    public var description: String?
    public var tags: [String]
    public var category: String
    public var featured: Bool
    public var verified: Bool?
    public var badges: [String]?
    public var oneLiner: String?
    public var builtFor: String?
    public var builtForProgram: String?
    public var whatsInside: [String]?
    public var status: String?
    public var teamShared: Bool?
    public var isMine: Bool?
    public var content: String
    public var usersCount: Int
    public var activeUsersCount: Int?
    public var userAvatarURLs: [String]?
    public var createdAt: String?
    /// Declared in metadata.
    public var creationDurationMs: Int?

    enum CodingKeys: String, CodingKey {
        case slug, author, blurb, description, tags, category, featured, verified, badges, status, content
        case displayName = "display_name"
        case authorSlug = "author_slug"
        case avatarURL = "avatar_url"
        case logoURL = "logo_url"
        case oneLiner = "one_liner"
        case builtFor = "built_for"
        case builtForProgram = "built_for_program"
        case whatsInside = "whats_inside"
        case teamShared = "team_shared"
        case isMine = "is_mine"
        case usersCount = "users_count"
        case activeUsersCount = "active_users_count"
        case userAvatarURLs = "user_avatar_urls"
        case createdAt = "created_at"
        case creationDurationMs = "creation_duration_ms"
    }

    public init(
        slug: String, displayName: String, author: String, authorSlug: String? = nil, avatarURL: String? = nil, logoURL: String? = nil,
        blurb: String = "", description: String? = nil, tags: [String] = [], category: String = SkillLibraryConstants.defaultCategory,
        featured: Bool = false, verified: Bool? = nil, badges: [String]? = nil, oneLiner: String? = nil, builtFor: String? = nil,
        builtForProgram: String? = nil, whatsInside: [String]? = nil, status: String? = nil, teamShared: Bool? = nil, isMine: Bool? = nil,
        content: String = "", usersCount: Int = 0, activeUsersCount: Int? = nil, userAvatarURLs: [String]? = nil, createdAt: String? = nil,
        creationDurationMs: Int? = nil
    ) {
        self.slug = slug
        self.displayName = displayName
        self.author = author
        self.authorSlug = authorSlug
        self.avatarURL = avatarURL
        self.logoURL = logoURL
        self.blurb = blurb
        self.description = description
        self.tags = tags
        self.category = category
        self.featured = featured
        self.verified = verified
        self.badges = badges
        self.oneLiner = oneLiner
        self.builtFor = builtFor
        self.builtForProgram = builtForProgram
        self.whatsInside = whatsInside
        self.status = status
        self.teamShared = teamShared
        self.isMine = isMine
        self.content = content
        self.usersCount = usersCount
        self.activeUsersCount = activeUsersCount
        self.userAvatarURLs = userAvatarURLs
        self.createdAt = createdAt
        self.creationDurationMs = creationDurationMs
    }

    public var reviewStatus: SkillReviewStatus? { status.flatMap(SkillReviewStatus.init(rawValue:)) }
}

public struct SkillAuthor: Codable, Equatable, Sendable {
    public var slug: String
    public var name: String
    public var avatarURL: String?
    public var bio: String
    public var verified: Bool?

    enum CodingKeys: String, CodingKey {
        case slug, name, bio, verified
        case avatarURL = "avatar_url"
    }

    public init(slug: String, name: String, avatarURL: String? = nil, bio: String = "", verified: Bool? = nil) {
        self.slug = slug
        self.name = name
        self.avatarURL = avatarURL
        self.bio = bio
        self.verified = verified
    }
}

public struct SkillCategory: Codable, Equatable, Sendable {
    public var name: String
    public var symbol: String?
    public var color: String?

    public init(name: String, symbol: String? = nil, color: String? = nil) {
        self.name = name
        self.symbol = symbol
        self.color = color
    }
}

public struct SkillCallerTeam: Codable, Equatable, Sendable {
    public var id: String
    public var name: String

    public init(id: String, name: String) {
        self.id = id
        self.name = name
    }
}

public struct SkillUsage: Codable, Equatable, Sendable {
    public var slug: String
    public var usersCount: Int
    public var activeUsersCount: Int
    public var userAvatarURLs: [String]

    enum CodingKeys: String, CodingKey {
        case slug
        case usersCount = "users_count"
        case activeUsersCount = "active_users_count"
        case userAvatarURLs = "user_avatar_urls"
    }

    public init(slug: String, usersCount: Int, activeUsersCount: Int, userAvatarURLs: [String] = []) {
        self.slug = slug
        self.usersCount = usersCount
        self.activeUsersCount = activeUsersCount
        self.userAvatarURLs = userAvatarURLs
    }
}

/// An app a skill is built for, matched by bundle id or web host.
public struct SkillProgram: Codable, Equatable, Sendable {
    public var slug: String
    public var name: String
    public var bundleIDs: [String]
    public var hostSuffixes: [String]
    public var logoURL: String?

    enum CodingKeys: String, CodingKey {
        case slug, name
        case bundleIDs = "bundle_ids"
        case hostSuffixes = "host_suffixes"
        case logoURL = "logo_url"
    }

    public init(slug: String, name: String, bundleIDs: [String] = [], hostSuffixes: [String] = [], logoURL: String? = nil) {
        self.slug = slug
        self.name = name
        self.bundleIDs = bundleIDs
        self.hostSuffixes = hostSuffixes
        self.logoURL = logoURL
    }

    public func matches(bundleID: String) -> Bool { bundleIDs.contains(bundleID) }

    public func matches(host: String) -> Bool {
        let lowered = host.lowercased()
        return hostSuffixes.contains { lowered == $0.lowercased() || lowered.hasSuffix("." + $0.lowercased()) }
    }
}

/// The library document: response keys `skills, authors, categories, caller_team`.
public struct SkillLibraryDocument: Codable, Equatable, Sendable {
    public var skills: [LibrarySkill]
    public var authors: [SkillAuthor]
    public var categories: [SkillCategory]
    public var callerTeam: SkillCallerTeam?

    enum CodingKeys: String, CodingKey {
        case skills, authors, categories
        case callerTeam = "caller_team"
    }

    public init(skills: [LibrarySkill] = [], authors: [SkillAuthor] = [], categories: [SkillCategory] = [], callerTeam: SkillCallerTeam? = nil) {
        self.skills = skills
        self.authors = authors
        self.categories = categories
        self.callerTeam = callerTeam
    }
}

public struct PowerUp: Identifiable, Equatable, Sendable {
    public enum Origin: String, Equatable, Sendable {
        case library, imported
    }

    public var id: String
    public var displayName: String
    public var creator: String
    public var authorSlug: String?
    public var blurb: String
    public var routingDescription: String
    public var tags: [String]
    public var category: String
    public var isFeatured: Bool
    public var isVerified: Bool
    public var statusBadges: [SkillStatusBadge]
    public var oneLiner: String
    public var builtForAppName: String?
    public var builtForProgramSlug: String?
    public var reviewStatus: SkillReviewStatus?
    public var isMine: Bool
    public var isTeamShared: Bool
    public var avatarURL: URL?
    public var logoURL: URL?
    public var content: String
    public var origin: Origin
    public var fileURL: URL?
    public var remoteUsersCount: Int?
    public var remoteActiveUsersCount: Int?
    public var userAvatarURLs: [URL]
    public var whatsInside: [String]
    public var createdAt: Date?
    public var creationDurationMs: Int?

    public init(
        id: String, displayName: String, creator: String = "", authorSlug: String? = nil, blurb: String = "", routingDescription: String = "",
        tags: [String] = [], category: String = SkillLibraryConstants.defaultCategory, isFeatured: Bool = false, isVerified: Bool = false,
        statusBadges: [SkillStatusBadge] = [], oneLiner: String = "", builtForAppName: String? = nil, builtForProgramSlug: String? = nil,
        reviewStatus: SkillReviewStatus? = nil, isMine: Bool = false, isTeamShared: Bool = false, avatarURL: URL? = nil, logoURL: URL? = nil,
        content: String = "", origin: Origin = .library, fileURL: URL? = nil, remoteUsersCount: Int? = nil, remoteActiveUsersCount: Int? = nil,
        userAvatarURLs: [URL] = [], whatsInside: [String] = [], createdAt: Date? = nil, creationDurationMs: Int? = nil
    ) {
        self.id = id
        self.displayName = displayName
        self.creator = creator
        self.authorSlug = authorSlug
        self.blurb = blurb
        self.routingDescription = routingDescription
        self.tags = tags
        self.category = category
        self.isFeatured = isFeatured
        self.isVerified = isVerified
        self.statusBadges = statusBadges
        self.oneLiner = oneLiner
        self.builtForAppName = builtForAppName
        self.builtForProgramSlug = builtForProgramSlug
        self.reviewStatus = reviewStatus
        self.isMine = isMine
        self.isTeamShared = isTeamShared
        self.avatarURL = avatarURL
        self.logoURL = logoURL
        self.content = content
        self.origin = origin
        self.fileURL = fileURL
        self.remoteUsersCount = remoteUsersCount
        self.remoteActiveUsersCount = remoteActiveUsersCount
        self.userAvatarURLs = userAvatarURLs
        self.whatsInside = whatsInside
        self.createdAt = createdAt
        self.creationDurationMs = creationDurationMs
    }

    /// Building or failed to build: no content yet, not a usable skill.
    public var isCreating: Bool { reviewStatus == .creating }
    public var isFailed: Bool { reviewStatus == .failed }

    /// Routing text for the catalog: the routing description, else the one-liner and blurb together.
    public var catalogDescription: String {
        let routing = routingDescription.trimmingCharacters(in: .whitespacesAndNewlines)
        if !routing.isEmpty { return routing }
        return [oneLiner, blurb].map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }.joined(separator: " ")
    }
}

extension PowerUp {
    /// From a library row; usage reported later overrides the row's counts.
    public init(row: LibrarySkill, usage: SkillUsage? = nil) {
        self.init(
            id: row.slug,
            displayName: row.displayName,
            creator: row.author,
            authorSlug: row.authorSlug,
            blurb: row.blurb,
            routingDescription: row.description ?? "",
            tags: Array(row.tags.prefix(SkillLibraryConstants.maximumTags)),
            category: row.category,
            isFeatured: row.featured,
            isVerified: row.verified ?? false,
            statusBadges: (row.badges ?? []).compactMap(SkillStatusBadge.init(rawValue:)),
            oneLiner: row.oneLiner ?? "",
            builtForAppName: row.builtFor,
            builtForProgramSlug: row.builtForProgram,
            reviewStatus: row.reviewStatus,
            isMine: row.isMine ?? false,
            isTeamShared: row.teamShared ?? false,
            avatarURL: row.avatarURL.flatMap(URL.init(string:)),
            logoURL: row.logoURL.flatMap(URL.init(string:)),
            content: row.content,
            origin: .library,
            remoteUsersCount: usage?.usersCount ?? row.usersCount,
            remoteActiveUsersCount: usage?.activeUsersCount ?? row.activeUsersCount,
            userAvatarURLs: (usage?.userAvatarURLs ?? row.userAvatarURLs ?? []).compactMap(URL.init(string:)),
            whatsInside: row.whatsInside ?? [],
            createdAt: row.createdAt.flatMap(SkillLibraryDates.parse),
            creationDurationMs: row.creationDurationMs
        )
    }

    /// A reviewed or draft local skill as a library entry. "Ready" means usable on this Mac; nothing here claims hosted publication.
    public init(local skill: LocalSkill, id: String? = nil, author: String = SkillLibraryConstants.localAuthorName) {
        self.init(
            id: id ?? SkillMarkdownImporter.slug(skill.name),
            displayName: skill.name,
            creator: author,
            blurb: skill.summary,
            routingDescription: skill.summary,
            reviewStatus: skill.status == .ready ? .published : .draft,
            isMine: true,
            content: skill.instructions,
            createdAt: skill.createdAt
        )
    }
}

/// Exact limits and defaults.
public enum SkillLibraryConstants {
    public static let activeSkillLimit = 3
    public static let recentlyUsedLimit = 30
    public static let creationPollInterval: TimeInterval = 20
    public static let panelRefreshMinimumAge: TimeInterval = 10
    public static let defaultCategory = "General"
    public static let defaultNewSkillName = "New skill"
    /// Words of the raw text used to name a skill while it is being created.
    public static let optimisticNameWordLimit = 4
    /// Imported files and library rows keep three.
    public static let maximumTags = 3
    public static let logoByteLimit = 2_000_000
    public static let localAuthorName = "You"
}

/// UI copy that belongs to the data layer. Panel labels stay with the panel.
public enum SkillCopy {
    public static let importNotMarkdown = "Skills must be saved as Markdown (.md) files."
    public static let importUnreadable = "We couldn't open that skill file."
    public static let importEmpty = "That skill file is empty."
    public static let exportFailed = "That skill couldn't be saved to a file."
    public static let creationStalled = "This skill is taking a while. It might still show up in your library later \u{2014} or give it another go."
    public static let couldNotCreate = "Couldn't create the skill."
    public static let couldNotStartCreation = "The new skill couldn't get started."
    public static let couldNotUpdate = "Couldn't update the skill."
    public static let couldNotDelete = "Couldn't delete the skill."
    public static let couldNotSubmit = "Couldn't submit for review."
    public static let couldNotUnpublish = "Couldn't unpublish."
    public static let couldNotShare = "Sharing with your team didn't work."
    public static let couldNotUnshare = "Removing it from your team didn't work."

    public static func slotsFull(replacing name: String) -> String {
        "All \(SkillLibraryConstants.activeSkillLimit) skill slots are full. Tap one to swap it out for \"\(name)\""
    }

    public static func swapOut(_ name: String) -> String { "Swap out \(name)" }
}

/// Timestamps in the library: ISO 8601 with or without fractions, and the `YYYY-MM-DD hh:mm:ss.ffffff+00` form stored
/// rows use.
public enum SkillLibraryDates {
    public static func parse(_ text: String) -> Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        if let date = fractional.date(from: text) ?? plain.date(from: text) { return date }
        var normalized = text.replacingOccurrences(of: " ", with: "T")
        if normalized.count > 3, normalized.hasSuffix("+00") || normalized.hasSuffix("-00") { normalized += ":00" }
        return fractional.date(from: normalized) ?? plain.date(from: normalized)
    }

    public static func format(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: date)
    }
}
