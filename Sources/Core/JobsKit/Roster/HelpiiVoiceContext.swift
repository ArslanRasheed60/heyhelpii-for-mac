import Foundation

public enum JobNames {
    public static let variedPersonasKey = "helpii.jobNames.variedPersonas.v1"
    public static let allNamedAfterUpdateKey = "helpii.jobNames.allNamedAfterUpdate.v1"
    static let rejectedFirstWords: Set<String> = ["i", "im", "ive", "id", "sorry", "unfortunately", "please", "could", "can", "would", "there", "this", "it", "its", "you", "youre", "here", "heres", "based", "without", "which", "how", "why", "unable", "not"]

    public static func isAcceptableGeneratedTitle(_ title: String) -> Bool {
        guard let first = JobText.trimmed(title).split(whereSeparator: \.isWhitespace).first else { return false }
        let word = first.lowercased().filter { $0.isLetter || $0.isNumber }
        return !rejectedFirstWords.contains(word)
    }
}

/// `[Your Helpiis]` for the voice brain.
public enum HelpiiVoiceContext {
    public struct Item: Sendable {
        public var slug: String
        public var name: String
        public var roleText: String
        public var hasHistory: Bool
        public var isWorking: Bool
        public var latestReport: String?
        public var pendingRequest: String?

        public init(slug: String, name: String, roleText: String, hasHistory: Bool, isWorking: Bool = false, latestReport: String? = nil, pendingRequest: String? = nil) {
            self.slug = slug
            self.name = name
            self.roleText = roleText
            self.hasHistory = hasHistory
            self.isWorking = isWorking
            self.latestReport = latestReport
            self.pendingRequest = pendingRequest
        }
    }

    public static func line(_ item: Item) -> String {
        var line = "- \(item.name) (helpii_slug: \(item.slug), \(item.roleText), \(item.hasHistory ? "has history" : "fresh")"
        if item.isWorking { line += ", WORKING NOW" }
        line += ")"
        if let report = JobText.nonEmpty(item.latestReport) {
            line += " MOST RECENT REPORT: \"\(JobText.collapsed(report, limit: 220))\". A reply that names no Helpii is for this one: sessions_send with its helpii_slug."
        }
        if let request = JobText.nonEmpty(item.pendingRequest) {
            line += " PENDING REQUEST: \(request). A yes answers it: sessions_answer_request with this helpii_slug, decision approve; a no is decision decline."
        }
        return line
    }

    public static func text(items: [Item]) -> String {
        let header = "[Your Helpiis] Lasting named agents, addressed by helpii_slug. What one knows comes from helpii_memory, never a guess. New fitting work goes through sessions_spawn with its slug; a steer goes through sessions_send with its slug. Work that fits none runs as a one-off job. Found a new Helpii with new_helpii only when the user asks or the work is lasting."
        return ([header] + items.map(line)).joined(separator: "\n")
    }
}
