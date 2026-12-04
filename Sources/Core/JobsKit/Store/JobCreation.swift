import Foundation

/// Pure creation rules.
public enum JobCreation {
    /// `UUID` text without dashes, first 10 characters, lowercased.
    public static func makeID(_ uuid: UUID) -> String {
        String(uuid.uuidString.replacingOccurrences(of: "-", with: "").prefix(JobLimits.idLength)).lowercased()
    }

    /// First non-empty line, trimmed; 48/46 rule; `Job` when empty.
    public static func fallbackTitle(prompt: String) -> String {
        let first = prompt.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        let line = JobText.trimmed(first)
        if line.count <= JobLimits.fallbackTitleLimit { return line.isEmpty ? "Job" : line }
        return JobText.trimmed(String(line.prefix(JobLimits.fallbackTitleCut))) + "…"
    }

    public static func title(explicit: String?, prompt: String) -> String {
        JobText.nonEmpty(explicit) ?? fallbackTitle(prompt: prompt)
    }

    /// ASCII letters and digits form words; joining stops once past 40 characters, so the slug can run a word past 40.
    public static func slug(_ title: String) -> String {
        let folded = title.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX")).lowercased()
        var words: [String] = []
        var word = ""
        for character in folded {
            if character.isASCII && (character.isLetter || character.isNumber) {
                word.append(character)
            } else if !word.isEmpty {
                words.append(word)
                word = ""
            }
        }
        if !word.isEmpty { words.append(word) }
        var slug = ""
        for word in words {
            slug = slug.isEmpty ? word : slug + "-" + word
            if slug.count > JobLimits.slugStopLength { break }
        }
        return slug
    }

    public static func folderPath(root: String, title: String, id: String) -> String {
        let slug = slug(title)
        return JobText.join(JobText.join(root, "jobs"), slug.isEmpty ? id : "\(slug)-\(id)")
    }

    /// Random pick among the least-used colors; blue when nothing can be picked.
    public static func leastUsedColor(inUse: [String], randomIndex: (Int) -> Int) -> HelpiiCloudColor {
        let counts = HelpiiCloudColor.allCases.map { color in (color, inUse.filter { $0 == color.rawValue }.count) }
        guard let minimum = counts.map(\.1).min() else { return .fallback }
        let candidates = counts.filter { $0.1 == minimum }.map(\.0)
        guard !candidates.isEmpty else { return .fallback }
        return candidates[randomIndex(candidates.count)]
    }

    /// The job value of steps 1-7. Folder creation and saving belong to the store.
    public static func makeJob(prompt: String, title explicitTitle: String?, root: String, startsNow: Bool, colorsInUse: [String], environment: JobEnvironment) -> HelpiiJob {
        let id = makeID(environment.makeUUID())
        let title = title(explicit: explicitTitle, prompt: prompt)
        let capped = JobText.capped(prompt, JobLimits.promptCap)
        let now = environment.now()
        let color = leastUsedColor(inUse: colorsInUse, randomIndex: environment.randomIndex)
        return HelpiiJob(
            id: id,
            title: title,
            prompt: capped,
            folderPath: folderPath(root: root, title: title, id: id),
            createdAt: now,
            finishedAt: startsNow ? nil : now,
            outcome: startsNow ? .working : .done,
            isSeen: !startsNow,
            isDismissed: !startsNow,
            cloudColorName: color.rawValue,
            runs: startsNow ? [HelpiiJob.Run(startedAt: now, ask: capped)] : []
        )
    }
}
