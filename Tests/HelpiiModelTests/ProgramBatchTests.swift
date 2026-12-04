import Foundation
import Testing
@testable import HelpiiModel

@MainActor @Suite struct ProgramBatchTests {
    @Test func callsCountAsSearchesOrSitesAndNothingElse() {
        #expect(HelpiiProgramBatchTracker.entry(name: "web_search", input: ["query": "rent prices"]) == .search(query: "rent prices"))
        #expect(HelpiiProgramBatchTracker.entry(name: "fetch_url", input: ["url": "https://www.bbc.co.uk/news"]) == .site(host: "bbc.co.uk"))
        #expect(HelpiiProgramBatchTracker.entry(name: "browser", input: ["action": "read"]) == nil)
        #expect(HelpiiProgramBatchTracker.entry(name: "read_file", input: ["path": "a"]) == nil)
    }

    @Test func theLineNamesWhatTheProgramDid() {
        let tracker = HelpiiProgramBatchTracker(id: "p")
        tracker.started(.search(query: "  best   rent prices in Lisbon this spring 2026 "))
        #expect(tracker.batch.text == "best rent prices in Lisbon this sp…")
        tracker.started(.search(query: "b"))
        #expect(tracker.batch.text == "2 searches")
        tracker.started(.site(host: "a.com"))
        #expect(tracker.batch.text == "2 searches · a.com")
        tracker.started(.site(host: "b.com"))
        tracker.finished(.site(host: "a.com"))
        #expect(tracker.batch.text == "2 searches · 1 of 2 sites")
        tracker.finished(.site(host: "b.com"))
        #expect(tracker.batch.text == "2 searches · 2 sites")
    }

    @Test func sitesStopAt24() {
        let tracker = HelpiiProgramBatchTracker(id: "p")
        for index in 0..<30 { tracker.started(.site(host: "s\(index).com")) }
        #expect(tracker.batch.siteCount == 24)
    }

    @Test func aHeadingOpensAPartInBoldUpTo80Characters() {
        #expect(ThinkingHeading.leading(in: "  **Checking the sources**\nThen…") == "Checking the sources")
        #expect(ThinkingHeading.leading(in: "I think **this** matters") == nil)
        #expect(ThinkingHeading.leading(in: "**" + String(repeating: "a", count: 81) + "**") == nil)
        #expect(ThinkingHeading.leading(in: "**Plann") == nil)
        #expect(ThinkingHeading.currentPart(of: "**One**\nbody\n\n**Two**") == "**Two**")
    }
}

@Suite struct BashOutputTests {
    @Test func theBashToolDefinition() {
        #expect(JobTools.runCommand.name == "bash" && JobTools.runCommand.strict)
        #expect(JobTools.runCommand.description.hasPrefix("Run a bash command in the current working directory and get back its stdout and stderr."))
        #expect(JobTools.runCommand.inputSchema["properties"]?["timeout"]?["anyOf"]?.arrayValue?.last?["type"]?.stringValue == "null")
    }

    @Test func timeoutsFollowTheTimeoutRule() {
        #expect(BashOutput.timeoutSeconds(nil) == 300 && BashOutput.timeoutSeconds(0) == 300 && BashOutput.timeoutSeconds(-5) == 300)
        #expect(BashOutput.timeoutSeconds(0.2) == 1 && BashOutput.timeoutSeconds(45) == 45)
        #expect(BashOutput.timeoutSeconds(9_999) == 1_200 && BashOutput.timeoutSeconds(20_000) == 20)
    }

    @Test func theTailIsKeptWithItsNotice() {
        let many = (1...2_500).map(String.init).joined(separator: "\n") + "\n"
        #expect(BashOutput.text(many, fullOutputPath: "/f.log").hasSuffix("2500\n[Showing lines 501-2500 of 2500. Full output: /f.log]"))
        let wide = (1...100).map { _ in String(repeating: "x", count: 1_000) }.joined(separator: "\n")
        let cut = BashOutput.truncateTail(wide)
        #expect(cut.by == .bytes && cut.outputLines == 51)
        #expect(BashOutput.text(wide, fullOutputPath: "/f.log").hasSuffix("[Showing lines 50-100 of 100 (50.0KB limit). Full output: /f.log]"))
        let one = String(repeating: "é", count: 40_000)
        let partial = BashOutput.truncateTail(one)
        #expect(partial.lastLinePartial && partial.outputBytes <= 51_200)
        #expect(BashOutput.text(one, fullOutputPath: "/f.log").hasSuffix("[Showing last 50.0KB of line 1 (line is 78.1KB). Full output: /f.log]"))
        #expect(BashOutput.formatSize(900) == "900B" && BashOutput.formatSize(1_048_576) == "1.0MB")
        #expect(!BashOutput.needsFile("a\nb") && BashOutput.needsFile(many))
    }

    @Test func endingsReadAsTheLibrarys() {
        #expect(BashOutput.result(output: "", ending: .exited(0), fullOutputPath: nil) == ("(no output)", false))
        #expect(BashOutput.result(output: "oops\n", ending: .exited(2), fullOutputPath: nil) == ("oops\n\nCommand exited with code 2", true))
        #expect(BashOutput.result(output: "", ending: .timedOut(seconds: 300), fullOutputPath: nil) == ("Command timed out after 300 seconds", true))
        #expect(BashOutput.result(output: "x", ending: .timedOut(seconds: 0.5), fullOutputPath: nil) == ("x\nCommand timed out after 0.5 seconds", true))
        let env = BashOutput.environment(
            base: ["PATH": "/bin", "OPENAI_API_KEY": "k", "HELPII_X": "1", "ANTHROPIC_KEY": "a"], workspace: URL(fileURLWithPath: "/w/job"),
            home: "/Users/me", timeZone: "Europe/Lisbon", extra: ["EXTRA_VALUE": "/v"])
        #expect(env == ["PATH": "/bin", "HOME": "/Users/me", "GIT_CEILING_DIRECTORIES": "/w", "TZ": "Europe/Lisbon", "EXTRA_VALUE": "/v"])
    }
}
