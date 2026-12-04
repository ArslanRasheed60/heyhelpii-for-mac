import Foundation

/// Settings suites for tests: a few names reused, never one new suite per test.
///
/// 60 uses of 4 names, 4). A test run that made hundreds of UUID suites ran the agent out of files, and every app on
/// the Mac lost its settings until the agent was restarted. A name here is wiped when handed out and when given back,
/// so each test still starts clean. Names carry the module, because each test target keeps its own copy of this file
/// and several share one test process.
enum TestSuites {
    private final class Pool: @unchecked Sendable {
        let lock = NSLock()
        var free: [String] = []
        var made = 0
    }

    private static let pool = Pool()
    private static let module = String(#fileID.split(separator: "/").first ?? "tests")
    /// `scripts/clean-test-defaults.sh` removes leftover files with this prefix.
    static let prefix = "heyhelpii.tests.pool."

    /// A suite name no running test is using, with an empty domain.
    static func take() -> String {
        pool.lock.lock()
        let name: String
        if let reused = pool.free.popLast() {
            name = reused
        } else {
            pool.made += 1
            name = "\(prefix)\(module).\(getpid()).\(pool.made)"
        }
        pool.lock.unlock()
        UserDefaults(suiteName: name)?.removePersistentDomain(forName: name)
        return name
    }

    /// Wipes the suite and lets the next test have it.
    static func giveBack(_ name: String) {
        UserDefaults(suiteName: name)?.removePersistentDomain(forName: name)
        pool.lock.lock()
        if !pool.free.contains(name) { pool.free.append(name) }
        pool.lock.unlock()
    }
}
