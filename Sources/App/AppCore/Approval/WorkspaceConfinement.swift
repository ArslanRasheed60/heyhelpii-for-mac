import Foundation

/// File tools stay inside selected workspaces. A path counts by where it really lands: `..` and symlinks are resolved
/// in the order the file system resolves them, so a tool cannot write through a link out of the workspace.
public struct WorkspaceConfinement: Sendable, Equatable {
    public enum Violation: LocalizedError, Equatable {
        case outside(path: String)
        case noWorkspace

        public var errorDescription: String? {
            switch self {
            case .outside(let path): return "\(path) is outside the selected workspace."
            case .noWorkspace: return "No workspace is selected."
            }
        }
    }

    public let roots: [URL]

    public init(roots: [URL]) {
        self.roots = roots.map { Self.realLocation(of: $0) }
    }

    /// `path` absolute, or relative to the first root. Returns the real location, or throws.
    public func resolve(_ path: String) throws -> URL {
        guard let first = roots.first else { throw Violation.noWorkspace }
        let expanded = (path as NSString).expandingTildeInPath
        let url = expanded.hasPrefix("/") ? URL(fileURLWithPath: expanded) : first.appendingPathComponent(expanded)
        let real = Self.realLocation(of: url)
        guard roots.contains(where: { Self.contains(root: $0, candidate: real) }) else { throw Violation.outside(path: path) }
        return real
    }

    public func allows(_ path: String) -> Bool {
        (try? resolve(path)) != nil
    }

    private static func contains(root: URL, candidate: URL) -> Bool {
        let rootParts = root.pathComponents
        let parts = candidate.pathComponents
        return parts.count >= rootParts.count && Array(parts.prefix(rootParts.count)) == rootParts
    }

    /// Walks the path the way the file system will, one component at a time: a link is followed before the `..` after it, dangling
    /// links included, and parts that do not exist yet are kept as written. A path that loops resolves to `/`, which no workspace holds.
    private static func realLocation(of url: URL) -> URL {
        let manager = FileManager.default
        var pending = Array(url.path.split(separator: "/", omittingEmptySubsequences: true).map(String.init).reversed())
        var resolved: [String] = []
        var linksFollowed = 0
        while let part = pending.popLast() {
            switch part {
            case ".":
                continue
            case "..":
                _ = resolved.popLast()
            default:
                let here = "/" + (resolved + [part]).joined(separator: "/")
                guard let target = try? manager.destinationOfSymbolicLink(atPath: here) else {
                    resolved.append(part)
                    continue
                }
                linksFollowed += 1
                if linksFollowed > 40 { return URL(fileURLWithPath: "/") }
                if target.hasPrefix("/") { resolved = [] }
                pending += target.split(separator: "/", omittingEmptySubsequences: true).map(String.init).reversed()
            }
        }
        return URL(fileURLWithPath: "/" + resolved.joined(separator: "/"))
    }
}
