import Foundation

/// A persistent named agent that comes with the app.
public struct HomeSpaceStarterAgent: Equatable, Sendable {
    public var slug: String
    public var name: String
    public var roleText: String
    public var oneLiner: String
    public var greeting: String
    public var suggestedAsks: [String]
    public var baseHue: Double
    public var foundedAt: Date?
    public var introMessages: [String]?
}

/// `StoredRoster`, keys equal the field names.
public struct StoredRoster: Codable, Equatable, Sendable {
    public struct IdentityOverride: Codable, Equatable, Sendable {
        public var name: String?
        public var roleText: String?
        public var oneLiner: String?

        public init(name: String? = nil, roleText: String? = nil, oneLiner: String? = nil) {
            self.name = name
            self.roleText = roleText
            self.oneLiner = oneLiner
        }
    }

    public struct CreatedHelpii: Codable, Equatable, Sendable {
        public var slug: String
        public var name: String
        public var roleText: String
        public var oneLiner: String
        public var baseHue: Double
        public var createdAt: Date?
        public var introMessages: [String]?
        public var suggestedAsks: [String]?
        public var firstAsksGeneratedAfterCreation: Bool?
    }

    public var overridesBySlug: [String: IdentityOverride] = [:]
    public var createdHelpiis: [CreatedHelpii] = []
    public var archivedSlugs: [String]?
    /// Opaque here: portrait appearances belong to PortraitsKit. Kept so a round trip loses nothing.
    public var portraitAppearancesBySlug: [String: RosterJSON]?
    public var userCustomizedPortraitSlugs: [String]?

    public init() {}
}

/// Untyped JSON carried through the roster file unchanged.
public indirect enum RosterJSON: Codable, Equatable, Sendable {
    case null, bool(Bool), number(Double), string(String), array([RosterJSON]), object([String: RosterJSON])

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() { self = .null }
        else if let value = try? container.decode(Bool.self) { self = .bool(value) }
        else if let value = try? container.decode(Double.self) { self = .number(value) }
        else if let value = try? container.decode(String.self) { self = .string(value) }
        else if let value = try? container.decode([String: RosterJSON].self) { self = .object(value) }
        else { self = .array(try container.decode([RosterJSON].self)) }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null: try container.encodeNil()
        case .bool(let value): try container.encode(value)
        case .number(let value): try container.encode(value)
        case .string(let value): try container.encode(value)
        case .array(let value): try container.encode(value)
        case .object(let value): try container.encode(value)
        }
    }
}

/// Roster identity rules.
public enum HelpiiRosterRules {
    /// Djb-style hash with multiplier 31 over unicode scalars, modulo 1000, over 1000.
    public static func baseHue(slug: String) -> Double {
        var hash: UInt64 = 5381
        for scalar in slug.unicodeScalars { hash = hash &* 31 &+ UInt64(scalar.value) }
        return Double(hash % 1000) / 1000
    }

    private static let slugRun = JobText.regex("[^a-z0-9]+")

    /// Lowercased name, runs of other characters become `-`, trimmed; empty becomes `helpii`; collisions gain `-<n>`.
    public static func slug(name: String, taken: Set<String>) -> String {
        let lowered = name.lowercased()
        let dashed = JobText.replacing(slugRun, in: lowered, with: "-").trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        let base = dashed.isEmpty ? "helpii" : dashed
        guard taken.contains(base) else { return base }
        var number = 2
        while taken.contains("\(base)-\(number)") { number += 1 }
        return "\(base)-\(number)"
    }

    /// The starter cast.
    public static let starterCast: [HomeSpaceStarterAgent] = [
        HomeSpaceStarterAgent(
            slug: "research-buddy",
            name: "Research Buddy",
            roleText: "Researcher",
            oneLiner: "Looks into companies, markets and rivals, then gives you a clean report.",
            greeting: "Hey! I'm Research Buddy. Give me a company, a market or a rival to look into and you'll get a clean report back.",
            suggestedAsks: ["Compare my three biggest competitors and their pricing", "Figure out who leads my market and what they do right", "Write a one-page summary of this company"],
            baseHue: baseHue(slug: "research-buddy")
        ),
        HomeSpaceStarterAgent(
            slug: "shippy",
            name: "Shippy",
            roleText: "Web builder",
            oneLiner: "Makes websites and small web apps and puts them online, all from your Mac.",
            greeting: "Hey! I'm Shippy. Describe what you'd like online and I'll make it and launch it, straight from your Mac.",
            suggestedAsks: ["Make a simple landing page for my idea", "Create a one-page site with a waitlist signup", "Launch a tiny web app that does one job well"],
            baseHue: baseHue(slug: "shippy")
        ),
    ]

    public static func greeting(name: String, role: String?, oneLiner: String?) -> String {
        var text = "Hey! I'm \(name)"
        if let role = JobText.nonEmpty(role) { text += ", your \(role)" }
        text += "."
        if let oneLiner = JobText.nonEmpty(oneLiner) {
            text += " \(oneLiner.hasSuffix(".") ? oneLiner : oneLiner + ".")"
        }
        return text + " What do you want to do?"
    }

    public static let chatFallbackLine = "Hand me a task and I'll get going."
    public static let chatInviteLine = "Type below when you're ready, or hold control and option to talk to me instead."

    public static func workspacePath(root: String, slug: String) -> String {
        JobText.join(JobText.join(JobText.join(root, "agents"), slug), "AGENTS.md")
    }

    /// The AGENTS.md a new Helpii starts with.
    public static func agentsFile(name: String, role: String, oneLiner: String) -> String {
        """
        # \(name)

        You are \(name), the user's persistent \(role) agent in HeyHelpii.
        What you do: \(oneLiner)

        This folder is your workspace: your notes live in this file and what you make belongs here. The user comes back to you, so remember what matters.

        ## Identity
        - Name: \(name)
        - Role: \(role)
        - Speak as \(name), in a steady first-person voice.

        ## Standing preferences
        (Lasting instructions from the user, one line each.)

        ## Notes
        (Your working memory. When a turn teaches you something lasting, add it here with a date and remove what went stale. Keep it short; it is read before every turn. Never store secrets, passwords or tokens.)
        """ + "\n"
    }

    /// Slug allow-list of the spawn path.
    public static func sanitizedSpawnSlug(_ text: String) -> String {
        text.lowercased().filter { "abcdefghijklmnopqrstuvwxyz0123456789-".contains($0) }
    }
}

/// `HelpiiRoster`. Starter cast, created Helpiis, overrides, archive.
@MainActor
public final class HelpiiRoster: ObservableObject {
    /// One resolved identity after overrides.
    public struct Identity: Equatable, Sendable {
        public var slug: String
        public var name: String
        public var roleText: String
        public var oneLiner: String
        public var baseHue: Double
        public var suggestedAsks: [String]
        public var isStarter: Bool
    }

    @Published public private(set) var stored: StoredRoster
    @Published public private(set) var isStarterCastUnlocked: Bool

    private let documents: JobDocumentStore
    private let files: any JobFileAccess
    private let root: JobRootResolver
    private let environment: JobEnvironment

    public init(documents: JobDocumentStore, root: JobRootResolver, environment: JobEnvironment = .live) {
        self.documents = documents
        files = documents.files
        self.root = root
        self.environment = environment
        if let data = documents.data(forKey: JobKeys.roster), let decoded = try? JobJSON.decoder().decode(StoredRoster.self, from: data) {
            stored = decoded
        } else {
            stored = StoredRoster()
        }
        isStarterCastUnlocked = documents.bool(forKey: JobKeys.starterCastUnlocked)
    }

    public func unlockStarterCast() {
        isStarterCastUnlocked = true
        try? documents.setBool(true, forKey: JobKeys.starterCastUnlocked)
        for agent in HelpiiRosterRules.starterCast { ensureWorkspace(slug: agent.slug) }
    }

    /// Visible identities: starters once unlocked, then created ones; archived left out.
    public var identities: [Identity] {
        let archived = Set(stored.archivedSlugs ?? [])
        return allIdentities.filter { !archived.contains($0.slug) }.map(applyingOverride)
    }

    /// Starters once unlocked, then created ones, before overrides.
    private var allIdentities: [Identity] {
        let starters = isStarterCastUnlocked ? HelpiiRosterRules.starterCast.map {
            Identity(slug: $0.slug, name: $0.name, roleText: $0.roleText, oneLiner: $0.oneLiner, baseHue: $0.baseHue, suggestedAsks: $0.suggestedAsks, isStarter: true)
        } : []
        let created = stored.createdHelpiis.map {
            Identity(slug: $0.slug, name: $0.name, roleText: $0.roleText, oneLiner: $0.oneLiner, baseHue: $0.baseHue, suggestedAsks: $0.suggestedAsks ?? [], isStarter: false)
        }
        return starters + created
    }

    public func identity(slug: String) -> Identity? {
        identities.first { $0.slug == slug }
    }

    private func applyingOverride(_ identity: Identity) -> Identity {
        guard let override = stored.overridesBySlug[identity.slug] else { return identity }
        var result = identity
        result.name = JobText.nonEmpty(override.name) ?? result.name
        result.roleText = JobText.nonEmpty(override.roleText) ?? result.roleText
        result.oneLiner = JobText.nonEmpty(override.oneLiner) ?? result.oneLiner
        return result
    }

    @discardableResult
    public func createHelpii(name: String, role: String, oneLiner: String, suggestedAsks: [String]? = nil, introMessages: [String]? = nil) -> StoredRoster.CreatedHelpii {
        let taken = Set(HelpiiRosterRules.starterCast.map(\.slug) + stored.createdHelpiis.map(\.slug))
        let slug = HelpiiRosterRules.slug(name: name, taken: taken)
        let helpii = StoredRoster.CreatedHelpii(slug: slug, name: name, roleText: role, oneLiner: oneLiner, baseHue: HelpiiRosterRules.baseHue(slug: slug), createdAt: environment.now(), introMessages: introMessages, suggestedAsks: suggestedAsks)
        stored.createdHelpiis.append(helpii)
        save()
        ensureWorkspace(slug: slug)
        return helpii
    }

    public func setOverride(_ override: StoredRoster.IdentityOverride, slug: String) {
        stored.overridesBySlug[slug] = override
        save()
    }

    public func setArchived(_ archived: Bool, slug: String) {
        if archived { archive(slug: slug) } else { unarchive(slug: slug) }
    }

    /// `archive`: appended once, in archive order, and saved. Nothing else changes.
    public func archive(slug: String) {
        var slugs = stored.archivedSlugs ?? []
        guard !slugs.contains(slug) else { return }
        slugs.append(slug)
        stored.archivedSlugs = slugs
        save()
    }

    /// `unarchive`: removed at its index and saved.
    public func unarchive(slug: String) {
        var slugs = stored.archivedSlugs ?? []
        guard let index = slugs.firstIndex(of: slug) else { return }
        slugs.remove(at: index)
        stored.archivedSlugs = slugs
        save()
    }

    public func isArchived(slug: String) -> Bool {
        (stored.archivedSlugs ?? []).contains(slug)
    }

    /// `archivedAgents`: the archived ones, in roster order (starters, then created), overrides applied.
    public var archivedIdentities: [Identity] {
        let archived = Set(stored.archivedSlugs ?? [])
        guard !archived.isEmpty else { return [] }
        return allIdentities.filter { archived.contains($0.slug) }.map(applyingOverride)
    }

    /// Active first, else archived.
    public func identityIncludingArchived(slug: String) -> Identity? {
        identity(slug: slug) ?? archivedIdentities.first { $0.slug == slug }
    }

    /// Lowercased, everything but letters and digits removed.
    public static func normalizedName(_ name: String) -> String {
        name.lowercased().filter { $0.isLetter || $0.isNumber }
    }

    /// The resolver's new-Helpii step: an active Helpii of that name, else an archived one brought back, else a new one
    /// founded (role `Agent` when none is given).
    public enum Resolution: Equatable, Sendable {
        case existing(String), restored(String), founded(String)

        public var slug: String {
            switch self {
            case .existing(let slug), .restored(let slug), .founded(let slug): slug
            }
        }
    }

    public func resolveNewHelpii(name: String, role: String?, oneLiner: String?) -> Resolution {
        let wanted = Self.normalizedName(name)
        if let active = identities.first(where: { Self.normalizedName($0.name) == wanted }) { return .existing(active.slug) }
        if let archived = archivedIdentities.first(where: { Self.normalizedName($0.name) == wanted }) {
            unarchive(slug: archived.slug)
            return .restored(archived.slug)
        }
        let role = JobText.nonEmpty(role) ?? "Agent"
        return .founded(createHelpii(name: name, role: role, oneLiner: oneLiner ?? "").slug)
    }

    /// The roster's portrait fields had no setter. PortraitsKit asks the app to persist them here.
    public func setPortraitAppearance(_ appearance: RosterJSON?, slug: String, userCustomized: Bool = false) {
        var appearances = stored.portraitAppearancesBySlug ?? [:]
        appearances[slug] = appearance
        stored.portraitAppearancesBySlug = appearances
        if userCustomized {
            stored.userCustomizedPortraitSlugs = Array(Set(stored.userCustomizedPortraitSlugs ?? []).union([slug])).sorted()
        }
        save()
    }

    public func greeting(slug: String) -> String? {
        if let starter = HelpiiRosterRules.starterCast.first(where: { $0.slug == slug }), stored.overridesBySlug[slug] == nil { return starter.greeting }
        guard let identity = identity(slug: slug) else { return nil }
        return HelpiiRosterRules.greeting(name: identity.name, role: identity.roleText, oneLiner: identity.oneLiner)
    }

    /// Writes AGENTS.md only when missing, so an agent's notes are never replaced.
    public func ensureWorkspace(slug: String) {
        let path = HelpiiRosterRules.workspacePath(root: root.root(), slug: slug)
        guard !files.fileExists(atPath: path) else { return }
        let identity = rawIdentity(slug: slug)
        try? files.writeText(HelpiiRosterRules.agentsFile(name: identity.name, role: identity.role, oneLiner: identity.oneLiner), toPath: path)
    }

    private func rawIdentity(slug: String) -> (name: String, role: String, oneLiner: String) {
        if let starter = HelpiiRosterRules.starterCast.first(where: { $0.slug == slug }) {
            return (starter.name, starter.roleText, starter.oneLiner)
        }
        if let created = stored.createdHelpiis.first(where: { $0.slug == slug }) {
            return (created.name, created.roleText, created.oneLiner)
        }
        return (slug, "", "")
    }

    private func save() {
        if let data = try? JobJSON.encoder().encode(stored) {
            try? documents.set(data, forKey: JobKeys.roster)
        }
    }
}
