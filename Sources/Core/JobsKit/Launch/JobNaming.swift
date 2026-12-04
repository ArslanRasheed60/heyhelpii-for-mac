import Foundation

/// Callers: the Home sidebar's appear with 12, and once after the update with no limit.
public enum JobNaming {
    public static let sidebarLimit = 12
    public static let allNamedAfterUpdateKey = "helpii.jobNames.allNamedAfterUpdate.v1"

    public static func candidates(_ jobs: [HelpiiJob], naming inFlight: Set<String>, limit: Int?) -> [HelpiiJob] {
        let unnamed = jobs.filter { job in
            JobText.nonEmpty(job.nickname) == nil && job.isArchived != true && !inFlight.contains(job.id)
        }
        let newestFirst = unnamed.sorted { $0.createdAt > $1.createdAt }
        return limit.map { Array(newestFirst.prefix($0)) } ?? newestFirst
    }

    /// The names other jobs already wear, so a new one stays apart. Here every other job's nickname.
    public static func namesInUse(_ jobs: [HelpiiJob], except id: String) -> [String] {
        jobs.filter { $0.id != id }.compactMap { JobText.nonEmpty($0.nickname) }
    }
}
