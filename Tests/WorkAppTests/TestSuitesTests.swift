import Foundation
import Testing

/// The suite pool behind every harness (`TestSuites.swift`): a given-back name is handed out again, empty, so a test
/// process touches only as many suites as run at once.
@Suite(.serialized) struct TestSuitesTests {
    @Test func aGivenBackSuiteIsReusedAndEmpty() throws {
        let first = TestSuites.take()
        let defaults = try #require(UserDefaults(suiteName: first))
        defaults.set("left over", forKey: "k")
        TestSuites.giveBack(first)
        let second = TestSuites.take()
        defer { TestSuites.giveBack(second) }
        #expect(second == first)
        #expect(UserDefaults(suiteName: second)?.object(forKey: "k") == nil)
        #expect(second.hasPrefix(TestSuites.prefix + "WorkAppTests."))
    }

    @Test func twoAtOnceAreDifferent() {
        let a = TestSuites.take(), b = TestSuites.take()
        defer { TestSuites.giveBack(a); TestSuites.giveBack(b) }
        #expect(a != b)
    }
}
