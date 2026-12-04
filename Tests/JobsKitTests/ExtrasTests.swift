import Foundation
import Testing
@testable import JobsKit

@Suite("Artifact discovery")
struct ArtifactDiscoveryTests {
    let home = "/Users/me"

    @Test func redirectsTouchMkdirMoveCopy() {
        #expect(ArtifactDiscovery.writtenPaths(command: "echo hi > /tmp/a.txt", home: home) == ["/tmp/a.txt"])
        #expect(ArtifactDiscovery.writtenPaths(command: "echo hi >> /tmp/a.txt && ls", home: home) == ["/tmp/a.txt"])
        #expect(ArtifactDiscovery.writtenPaths(command: "touch -c /tmp/b", home: home) == ["/tmp/b"])
        #expect(ArtifactDiscovery.writtenPaths(command: "mkdir -p /tmp/dir", home: home) == ["/tmp/dir"])
        #expect(ArtifactDiscovery.writtenPaths(command: "cp -r src /tmp/dst", home: home) == ["/tmp/dst"])
        #expect(ArtifactDiscovery.writtenPaths(command: "mv a.txt /tmp/c.txt; ls", home: home) == ["/tmp/c.txt"])
        #expect(ArtifactDiscovery.writtenPaths(command: "ls -la", home: home).isEmpty)
    }

    @Test func homeExpansion() {
        #expect(ArtifactDiscovery.writtenPaths(command: "touch $HOME/x.md", home: home) == ["/Users/me/x.md"])
        #expect(ArtifactDiscovery.writtenPaths(command: "touch ~/y.md", home: home) == ["/Users/me/y.md"])
    }

    @Test func simpleForLoopExpansion() {
        let paths = ArtifactDiscovery.writtenPaths(command: "for x in a b; do touch /tmp/$x.txt; done", home: home)
        #expect(paths == ["/tmp/a.txt", "/tmp/b.txt", "/tmp/$x.txt"])
        #expect(ArtifactDiscovery.writtenPaths(command: "for f in one two; do\n  cp src /tmp/${f}.md;\ndone", home: home).prefix(2) == ["/tmp/one.md", "/tmp/two.md"])
    }

    @Test func removedTargets() {
        #expect(ArtifactDiscovery.removedPaths(command: "rm -rf /tmp/a \"/tmp/b\" rel && echo ok", home: home) == ["/tmp/a", "/tmp/b"])
        #expect(ArtifactDiscovery.removedPaths(command: "ls; trash /tmp/c", home: home) == ["/tmp/c"])
        #expect(ArtifactDiscovery.removedPaths(command: "rm /tmp/with\\ space", home: home) == ["/tmp/with"])
        #expect(ArtifactDiscovery.removedPaths(command: "rm /tmp/{a,b}.log", home: home) == ["/tmp/a.log", "/tmp/b.log"])
        #expect(ArtifactDiscovery.writtenPaths(command: "touch /tmp/{x,y}.md,", home: home) == ["/tmp/x.md", "/tmp/y.md"])
        #expect(ArtifactDiscovery.removedPaths(command: "echo a\nrm ~/old.txt", home: home) == ["/Users/me/old.txt"])
        #expect(ArtifactDiscovery.normalize("cat ~/a \\\"q\\\" 'x' $HOME", home: home) == "cat /Users/me/a q x /Users/me")
    }

    @Test func mentionedPathsNeedExtensionAndHonorQuotes() {
        let text = #"Saved "/tmp/My File.pdf" and '/tmp/b.csv', also /tmp/c.png; not /tmp/noext"#
        #expect(ArtifactDiscovery.mentionedPaths(in: text) == ["/tmp/My File.pdf", "/tmp/b.csv", "/tmp/c.png"])
    }

    @Test func displayList() {
        #expect(ArtifactDiscovery.isDisplayable(path: "/a/b.PDF"))
        #expect(ArtifactDiscovery.isDisplayable(path: "/a/b.markdown"))
        #expect(!ArtifactDiscovery.isDisplayable(path: "/a/b.swift"))
        #expect(!ArtifactDiscovery.isDisplayable(path: "/a/b"))
        #expect(ArtifactDiscovery.displayExtensions.count == 34)
    }
}

@Suite("Names and voice context")
struct NameAndVoiceTests {
    @Test func generatedTitleFilter() {
        #expect(JobNames.isAcceptableGeneratedTitle("Competitor Pricing Report"))
        #expect(!JobNames.isAcceptableGeneratedTitle("Sorry, I can't"))
        #expect(!JobNames.isAcceptableGeneratedTitle("I'm unable"))
        #expect(!JobNames.isAcceptableGeneratedTitle("Here's your title"))
        #expect(!JobNames.isAcceptableGeneratedTitle("  "))
        #expect(JobNames.rejectedFirstWords.count == 25)
    }

    @Test func helpiiVoiceLineMarks() {
        let line = HelpiiVoiceContext.line(.init(slug: "s", name: "Ada", roleText: "Analyst", hasHistory: true, isWorking: true, latestReport: "Found it", pendingRequest: "Click send"))
        for piece in ["helpii_slug: s", "has history", "WORKING NOW", "MOST RECENT REPORT: \"Found it\"", "PENDING REQUEST: Click send", "sessions_answer_request"] {
            #expect(line.contains(piece))
        }
        #expect(HelpiiVoiceContext.line(.init(slug: "s", name: "Ada", roleText: "A", hasHistory: false)).hasSuffix("fresh)"))
        #expect(HelpiiVoiceContext.text(items: []).hasPrefix("[Your Helpiis]"))
    }
}

@Suite("Report wiring")
struct ReportWiringTests {
    @Test func finalReplyFillsTaskAndJob() throws {
        let reply = FinalReplyParser.parse(#"Body text<DONE_TITLE>Nice Title</DONE_TITLE><NEXT_ACTIONS>Do more</NEXT_ACTIONS><ARTIFACTS>/f/output/a.pdf</ARTIFACTS><LEARNED>T: W</LEARNED><WAIT_FOR>Log in</WAIT_FOR><ANSWER>{"outcome":"The line"}</ANSWER>"#, now: referenceDate)
        var task = JobTaskSnapshot(lifecycle: .completed)
        task.apply(reply)
        #expect(task.finalResponseMarkdown == "Body text")
        #expect(task.finalSummary == "The line")
        #expect(task.completedThreadName == "Nice Title")
        #expect(task.suggestedNextActions == ["Do more"])
        var job = sampleJob()
        job.applyTurnEnd(JobTurnEnd(outcome: .done, task: task), now: referenceDate)
        #expect(job.summary == "The line")
        #expect(job.replyText == "Body text")
        #expect(job.answer?.line == "The line")
        #expect(job.waitingStep?.step == "Log in")
        #expect(job.artifactEntries == ["/f/output/a.pdf"])
        #expect(job.title == "Sample")
    }

    @Test func computerUseRequestPausesTask() {
        var task = JobTaskSnapshot(lifecycle: .completed)
        task.apply(FinalReplyParser.parse("x<COMPUTER_USE_REQUEST>Click</COMPUTER_USE_REQUEST>", now: referenceDate))
        #expect(task.pendingComputerUseRequest == "Click")
        #expect(JobRail.phase(job: sampleJob(), task: task) == .needsYou)
    }

    @Test func stepContinuationTexts() throws {
        var job = sampleJob()
        #expect(UserStepContinuation(job: job, via: .button) == nil)
        job.waitingStep = HelpiiJobUserStep(step: "Log in", askedAt: referenceDate)
        let button = try #require(UserStepContinuation(job: job, via: .button))
        #expect(button.visibleAsk == "Done: Log in")
        let browser = try #require(UserStepContinuation(job: job, via: .browser(url: "https://a")))
        #expect(browser.modelNote.contains("https://a"))
    }

    @Test func newRunAfterStepCarriesVisibleAsk() {
        var job = sampleJob()
        job.outcome = .done
        job.waitingStep = HelpiiJobUserStep(step: "Log in", askedAt: referenceDate)
        let continuation = UserStepContinuation(job: job, via: .button)!
        job.appendRun(thread: "t", ask: continuation.visibleAsk, now: referenceDate)
        #expect(job.runs?.last?.ask == "Done: Log in")
        #expect(job.waitingStep == nil)
    }
}
