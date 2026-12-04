import Foundation

/// The folder name of a saved lesson.
public enum LessonFolderName {
    public static let dateFormat = "yyyy-MM-dd HH.mm"
    public static let maximumTitleCharacters = 60
    public static let emptyTitle = "Lesson"

    private static let removedScalars = CharacterSet(charactersIn: "/\\:?%*|\"<>")
        .union(.newlines)
        .union(.controlCharacters)

    /// Forbidden scalars are removed rather than replaced, the title is cut to 60 characters, then trimmed.
    public static func cleanedTitle(_ title: String) -> String {
        var kept = String.UnicodeScalarView()
        kept.append(contentsOf: title.unicodeScalars.filter { !removedScalars.contains($0) })
        let cut = String(String(kept).prefix(maximumTitleCharacters))
        let trimmed = cut.trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty ? emptyTitle : trimmed
    }

    public static func baseName(title: String, createdAt: Date, timeZone: TimeZone = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = dateFormat
        return "\(formatter.string(from: createdAt)) \(cleanedTitle(title))"
    }

    /// `name`, then `name 2`, `name 3`, and so on.
    public static func unique(_ name: String, exists: (String) -> Bool) -> String {
        guard exists(name) else { return name }
        var number = 2
        while exists("\(name) \(number)") {
            number += 1
        }
        return "\(name) \(number)"
    }
}
