import Foundation
import Testing
@testable import JobsKit

@Suite struct JobFileDiffsTests {
    private func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("diffs-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url.appendingPathComponent("sub"), withIntermediateDirectories: true)
        return url.resolvingSymlinksInPath()
    }

    @Test func aSnapshotIsOneLevelOfVisibleFiles() throws {
        let dir = try folder(); defer { try? FileManager.default.removeItem(at: dir) }
        try Data("ab".utf8).write(to: dir.appendingPathComponent("a.txt"))
        try Data("x".utf8).write(to: dir.appendingPathComponent(".hidden"))
        try Data("y".utf8).write(to: dir.appendingPathComponent("sub/deep.txt"))
        let shot = JobFileDiffs.snapshot(directory: dir)
        #expect(Set(shot.keys) == [dir.appendingPathComponent("a.txt").standardizedFileURL.path])
        #expect(shot.values.first?.fileSize == 2)
    }

    @Test func diffsAreKindedAndSorted() {
        let a = JobFileSnapshot(fileSize: 1, modificationTime: 1), b = JobFileSnapshot(fileSize: 2, modificationTime: 1)
        let items = JobFileDiffs.diff(before: ["/z.txt": a, "/k.txt": a, "/gone.txt": a], after: ["/z.txt": b, "/k.txt": a, "/new.txt": a, "/b.txt": a])
        #expect(items == [
            JobFileDiffItem(path: "/b.txt", kind: .created), JobFileDiffItem(path: "/new.txt", kind: .created),
            JobFileDiffItem(path: "/z.txt", kind: .changed), JobFileDiffItem(path: "/gone.txt", kind: .deleted),
        ])
    }

    @Test func recordingMergesByPathAndCleansIt() {
        #expect(JobFileDiffs.merged(.created, .deleted) == .deleted)
        #expect(JobFileDiffs.merged(.deleted, .changed) == .changed)
        #expect(JobFileDiffs.merged(.changed, .created) == .created)
        #expect(JobFileDiffs.merged(.created, .changed) == .created)
        #expect(JobFileDiffs.merged(.changed, .changed) == .changed)
        #expect(JobFileDiffs.cleanPath("  `old.txt -> ./new.txt` ") == "new.txt")
        #expect(JobFileDiffs.cleanPath("M\t/a/b.md") == "/a/b.md")
        var list: [JobFileDiffItem] = []
        JobFileDiffs.record([.init(path: "/a.md", kind: .created), .init(path: " ", kind: .changed), .init(path: "/b.md", kind: .changed)], into: &list)
        JobFileDiffs.record([.init(path: "\"/a.md\"", kind: .changed), .init(path: "/b.md", kind: .deleted)], into: &list)
        #expect(list == [.init(path: "/a.md", kind: .created), .init(path: "/b.md", kind: .deleted)])
        #expect(JobFileDiffKind.allCases.map(\.label) == ["Created", "Changed", "Deleted"])
    }

    @Test func commandsAndTheTurnEndFindTheirFiles() throws {
        let dir = try folder(); defer { try? FileManager.default.removeItem(at: dir) }
        let kept = dir.appendingPathComponent("kept.csv")
        try Data("1".utf8).write(to: kept)
        let collector = JobFileDiffCollector(turnStartedAt: Date(), home: "/nonexistent-home")
        let made = dir.appendingPathComponent("report.md").path
        let command = "echo hi > \(made) && echo more >> \(kept.path)"
        collector.commandStarted(command)
        try Data("hi".utf8).write(to: URL(fileURLWithPath: made))
        try Data("12".utf8).write(to: kept)
        let found = collector.commandCompleted(command, output: "")
        #expect(found.contains(JobFileDiffItem(path: made, kind: .created)))
        #expect(found.contains(JobFileDiffItem(path: kept.path, kind: .created)))
        let log = dir.appendingPathComponent("build.log").path
        try Data("0".utf8).write(to: URL(fileURLWithPath: log))
        collector.commandStarted("echo x >> \(log)")
        #expect(collector.commandCompleted("echo x >> \(log)", output: "") == [JobFileDiffItem(path: log, kind: .changed)])

        let removed = dir.appendingPathComponent("old.txt").path
        try Data("o".utf8).write(to: URL(fileURLWithPath: removed))
        collector.commandStarted("rm \(removed)")
        try FileManager.default.removeItem(atPath: removed)
        #expect(collector.commandCompleted("rm \(removed)", output: "") == [JobFileDiffItem(path: removed, kind: .deleted)])

        // The folder looked at before the first command is compared at the end of the turn.
        let end = collector.turnCompleted()
        #expect(end.contains(JobFileDiffItem(path: URL(fileURLWithPath: made).standardizedFileURL.path, kind: .created)))
        #expect(end.contains(JobFileDiffItem(path: kept.standardizedFileURL.path, kind: .changed)))

        // A path printed at the start of an output line, touched during the turn, is changed; a showable file mentioned is created.
        let chart = dir.appendingPathComponent("chart.png").path
        try Data([1]).write(to: URL(fileURLWithPath: chart))
        let printed = collector.commandCompleted("python make.py", output: "  \(log) written\nsaved \"\(chart)\"")
        #expect(printed == [JobFileDiffItem(path: log, kind: .changed), JobFileDiffItem(path: chart, kind: .created)])
        #expect(collector.fileWritten(path: made, existedBefore: true) == [JobFileDiffItem(path: made, kind: .changed)])
    }
}
