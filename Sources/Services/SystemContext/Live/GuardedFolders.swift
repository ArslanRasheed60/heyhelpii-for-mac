import Foundation

/// It is read when the turn needs it, and once a read finishes without a refusal its folder is remembered. Nothing ever
/// removes an entry.
public enum GuardedFolders {
    public static let readBeforeKey = "helpii.oneBrain.guardedFoldersReadBefore.v1"
    /// In its order.
    public static let homeFolders = ["/Documents/", "/Downloads/", "/Desktop/", "/Library/Mobile Documents/"]

    /// `/Volumes/<disk>/` for an external disk (`/Volumes/` alone with fewer than two parts), else the first protected
    /// home folder the standardized path starts with, else nil.
    public static func root(path: String, home: String = NSHomeDirectory()) -> String? {
        let standardized = URL(fileURLWithPath: path).standardizedFileURL.path
        if standardized.hasPrefix("/Volumes/") {
            let parts = standardized.split(separator: "/", omittingEmptySubsequences: true)
            return parts.count < 2 ? "/Volumes/" : "/" + parts[0] + "/" + parts[1] + "/"
        }
        return homeFolders.map { home + $0 }.first { standardized.hasPrefix($0) }
    }

    /// A web page or a file outside the protected folders always; else only once its folder was read before.
    public static func mayReadAtPress(filePath: String?, defaults: UserDefaults, home: String = NSHomeDirectory()) -> Bool {
        guard let filePath, let root = root(path: filePath, home: home) else { return true }
        return (defaults.stringArray(forKey: readBeforeKey) ?? []).contains(root)
    }

    /// Appended once, never removed, no limit.
    public static func recordRead(filePath: String, defaults: UserDefaults, home: String = NSHomeDirectory()) {
        guard let root = root(path: filePath, home: home) else { return }
        var list = defaults.stringArray(forKey: readBeforeKey) ?? []
        guard !list.contains(root) else { return }
        list.append(root)
        defaults.set(list, forKey: readBeforeKey)
    }
}
