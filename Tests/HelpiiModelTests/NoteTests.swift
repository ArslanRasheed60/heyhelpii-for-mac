import Foundation
import Testing
@testable import HelpiiModel

@Suite struct RosterNoteTests {
    private func date(_ seconds: TimeInterval) -> Date { Date(timeIntervalSince1970: seconds) }

    private func job(_ id: String, _ state: JobDigest.State, at seconds: TimeInterval, unopened: Bool = false, routine: String? = nil) -> JobDigest {
        JobDigest(jobID: id, title: "Job \(id)", state: state, lastActivity: date(seconds), isUnopened: unopened, routineID: routine)
    }

    // Attention jobs plus the latest six others, in ascending time.
    @Test func jobsNeedingAttentionPlusSixRecentOthersOldestFirst() {
        var jobs = (1...9).map { job("d\($0)", .done, at: TimeInterval($0 * 10)) }
        jobs.append(job("wait", .waitingOnMacStep, at: 5))
        jobs.append(job("offer", .offered, at: 55))
        let text = RosterNotes.jobs(jobs).text

        #expect(text.hasPrefix("[Your jobs]"))
        // The three oldest done jobs fall away, with no attention need to keep them.
        for gone in ["d1", "d2", "d3"] { #expect(!text.contains("job_id \(gone):")) }
        for kept in ["d4", "d5", "d6", "d7", "d8", "d9", "wait", "offer"] { #expect(text.contains("job_id \(kept):")) }

        let order = ["wait", "d4", "d5", "offer", "d6", "d7", "d8", "d9"].compactMap { text.range(of: "job_id \($0):")?.lowerBound }
        #expect(order == order.sorted())
    }

    @Test func eachJobSaysItsStateAndWhatAnswersIt() {
        let text = RosterNotes.jobs([
            job("a", .working, at: 1), job("c", .waitingOnUserStep("sign in"), at: 3), job("d", .offered, at: 4),
            job("e", .done, at: 5, unopened: true), job("f", .stopped, at: 6, routine: "r1"), job("g", .failed, at: 7), job("h", .starting, at: 8),
        ]).text
        #expect(text.contains("working now"))
        #expect(text.contains("waiting on the user: sign in"))
        #expect(text.contains("offered, not started"))
        #expect(text.contains("never a second job"))
        #expect(text.contains("They have not opened it"))
        #expect(text.contains("routine_id r1"))
        #expect(text.contains("sessions_send"))
        #expect(text.contains("starting"))
        #expect(text.contains("failed"))
    }

    @Test func anUnopenedResultNeedsAttentionEvenWhenOld() {
        var jobs = (1...7).map { job("d\($0)", .done, at: TimeInterval($0 * 10)) }
        jobs.insert(job("old", .done, at: 1, unopened: true), at: 0)
        #expect(RosterNotes.jobs(jobs).text.contains("job_id old:"))
    }

    @Test func noJobsStillSaysWhereEarlierWorkIs() {
        let text = RosterNotes.jobs([]).text
        #expect(text.hasPrefix("[Your jobs]"))
        #expect(text.contains("find_jobs"))
    }

    @Test func helpiisAreAddressedBySlugAndABareYesAnswersTheOneRequest() {
        let text = RosterNotes.helpiis([
            HelpiiDigest(slug: "pdf-buddy", name: "PDF Buddy", role: "Makes PDFs", isWorkingNow: true, pendingRequest: "a step on the Mac", latestReport: "Sent the file."),
            HelpiiDigest(slug: "sales", name: "Sales", role: "Tracks deals"),
        ]).text
        #expect(text.hasPrefix("[Your Helpiis]"))
        #expect(text.contains("helpii_slug pdf-buddy"))
        #expect(text.contains("Working now"))
        #expect(text.contains("Waiting on them: a step on the Mac"))
        #expect(text.contains("Latest report: Sent the file."))
        #expect(text.contains("helpii_memory"))
        #expect(text.contains("A bare yes answers"))
    }

    @Test func aBareYesLineOnlyWithOneWaitingRequest() {
        let two = [
            HelpiiDigest(slug: "a", name: "A", role: "r", pendingRequest: "x"), HelpiiDigest(slug: "b", name: "B", role: "r", pendingRequest: "y"),
        ]
        #expect(!RosterNotes.helpiis(two).text.contains("A bare yes"))
    }

    // Complete routines list.
    @Test func routinesListIsCompleteEvenWhenEmpty() {
        let none = RosterNotes.routines([]).text
        #expect(none.hasPrefix("[Your routines]"))
        #expect(none.contains("complete list"))

        let text = RosterNotes.routines([
            RoutineDigest(routineID: "r1", title: "Inbox", schedule: "every day at 09:00", nextRun: "tomorrow 09:00"),
            RoutineDigest(routineID: "r2", title: "Deals", schedule: "every 60 minutes", isPaused: true, owner: "Sales"),
        ]).text
        #expect(text.contains("complete list"))
        #expect(text.contains("routines tool"))
        #expect(text.contains("routine_id r1"))
        #expect(text.contains("Next run tomorrow 09:00"))
        #expect(text.contains("Paused"))
        #expect(text.contains("Runs in Sales"))
    }

    @Test func languageRule() {
        #expect(RosterNotes.language([]) == nil)
        let one = RosterNotes.language(["Urdu"])?.text ?? ""
        #expect(one.hasPrefix("[Language]"))
        #expect(one.contains("Urdu"))
        #expect(one.contains("no matter which language they talk"))
        #expect(!one.contains("For any other language they use"))
        let many = RosterNotes.language(["Urdu", "English"])?.text ?? ""
        #expect(many.contains("mix them"))
        #expect(many.contains("For any other language they use, reply in Urdu."))
    }

    @Test func inputSurfaceNotesRouteWordsToTheAgent() {
        for surface in [InputSurface.edgeDock, .notch, .appWindow] {
            let text = RosterNotes.inputSurface(surface, agentName: "PDF Buddy").text
            #expect(text.hasPrefix(surface.rawValue))
            #expect(text.contains("PDF Buddy"))
            #expect(text.contains("sessions_send"))
            #expect(text.contains("exact words"))
            #expect(text.contains("helpii_memory"))
        }
    }

    @Test func otherPrefixesAreExact() {
        #expect(RosterNotes.agentProgress(["working"]).text.hasPrefix("[Agent progress]"))
        #expect(RosterNotes.aboutTheUser(answers: ["I bake"]).text.hasPrefix("[About the user]"))
        #expect(RosterNotes.aboutTheUser(answers: ["I bake"]).text.contains("Never recite"))
        #expect(RosterNotes.routineRun(name: "Inbox", runNumber: 3).text == "[Routine \"Inbox\" run #3]")
        #expect(RosterNotes.currentTime(date(0), timeZone: TimeZone(identifier: "Asia/Karachi")!).text.contains("Asia/Karachi"))
        #expect(RosterNotes.currentTimeInterval == 600)
    }
}

@Suite struct TurnFeedbackTests {
    @Test func cutOffKeepsWhatWasHeardAndWhatWasStillToCome() {
        let note = TurnFeedback.cutOff(heard: ["First line."], unheard: ["Second line."])
        #expect(note.text.hasPrefix("[App]"))
        #expect(note.text.contains("First line."))
        #expect(note.text.contains("Second line."))
        #expect(note.text.contains("continue from what is on the screen"))
    }

    @Test func screenChangedSaysNothingWasShown() {
        #expect(TurnFeedback.screenChangedBeforeShowing().text.contains("none of it was drawn or said"))
    }

    @Test func userActedSaysWhatToDoNext() {
        #expect(TurnFeedback.userActed(.clicked(onTarget: true, label: "Save")).text.contains("\"Save\""))
        #expect(TurnFeedback.userActed(.clicked(onTarget: false, label: nil)).text.contains("otherwise help"))
        #expect(TurnFeedback.userActed(.dragged).text.contains("dragged"))
        #expect(TurnFeedback.userActed(.scrolled).text.contains("scrolled"))
        #expect(TurnFeedback.userActed(.saidContinue).text.contains("continue"))
    }

    @Test func aFailedActionAsksForAFewWords() {
        let text = TurnFeedback.actionFailed("typing", reason: "the field vanished").text
        #expect(text.contains("typing"))
        #expect(text.contains("few words"))
    }

    @Test func stopReasonsAreExact() {
        #expect(DrawingStopReason.clicked.rawValue == "the user clicked")
        #expect(DrawingStopReason.scrolled.rawValue == "the user scrolled")
        #expect(DrawingStopReason.switchedApps.rawValue == "the user switched apps")
        #expect(DrawingStopReason.switchedSpaces.rawValue == "the user switched Spaces")
        #expect(DrawingStopReason.windowMoved.rawValue == "the window under it moved")
        #expect(DrawingStopReason.windowClosed.rawValue == "the window under it closed")
        #expect(DrawingStopReason.windowCovered.rawValue == "another window covered it")
        #expect(DrawingStopReason.screenChanged.rawValue == "the screen changed")
    }

    @Test func narrationOutcomesBecomeNotes() {
        #expect(TurnFeedback.narration(.droppedBeforeFirstLine(.clicked))?.text.hasPrefix("[helpii drawing]") == true)
        #expect(TurnFeedback.narration(.droppedBeforeFirstLine(.clicked))?.text.contains("the user clicked") == true)
        let midway = TurnFeedback.narration(.stoppedMidway(.screenChanged, heard: ["a"], unheard: ["b"]))?.text ?? ""
        #expect(midway.contains("\"a\""))
        #expect(midway.contains("\"b\""))
        #expect(TurnFeedback.narration(.targetArmed(label: "Next"))?.text.contains("Next") == true)
        #expect(TurnFeedback.narration(.failed)?.text.contains("Say sorry") == true)
        #expect(TurnFeedback.narration(.completed) == nil)
        #expect(TurnFeedback.narration(.superseded) == nil)
    }

    @Test func aDrawingToolResultTellsTheVoiceToAddNothing() {
        #expect(TurnFeedback.drawingHandled["app_spoken_guidance"] == true)
        #expect(TurnFeedback.drawingHandled["visual_guidance_shown"] == true)
        #expect(TurnFeedback.drawingHandled["answer"] == "")
        #expect(TurnFeedback.drawingHandled["message"]?.stringValue == "HeyHelpii is already drawing this on screen and narrating each line aloud. Add nothing further about it.")
    }

    @Test func momentsCarryTheirPrefixes() {
        #expect(AppMomentNotes.conversationOnly.text.contains("say lines only"))
        #expect(AppMomentNotes.jobRunning.text.contains("Never start it again"))
        #expect(AppMomentNotes.newHelpiiInterviewEnded.text.hasPrefix("[New Helpii interview]"))
        let pill = AppMomentNotes.pill("Plan a trip", plan: "Draw the route.").text
        #expect(pill.hasPrefix("[Pill]"))
        #expect(pill.contains("Draw the route."))
        #expect(AppMomentNotes.takeoverYes(goal: "export it").text.hasPrefix("[Take-over]"))
        #expect(AppMomentNotes.takeoverYes(goal: "export it").text.contains("the escape key"))
        #expect(AppMomentNotes.takeoverYes(goal: "x", jobName: "PDF").text.contains("full path"))
        #expect(AppMomentNotes.takeoverDeclined.text.contains("Keep guiding"))
        #expect(AppMomentNotes.takeoverFinished(summary: "done", then: "more").text.contains("without asking again"))
        #expect(AppMomentNotes.jobReady(title: "T", jobID: "j", report: "R").text.contains("<report>\nR\n</report>"))
        let result = AppMomentNotes.jobResult(asked: "A", answer: "B", reply: nil, made: ["/a.pdf"]).text
        #expect(result.hasPrefix("[Job result]"))
        #expect(result.contains("Asked: A"))
        #expect(result.contains("open_artifact"))
    }

    @Test func attachmentsAndDocuments() {
        #expect(AppMomentNotes.attachedFiles(names: ["a.pdf"], hasMessage: true).text.hasPrefix("[The user attached files]"))
        #expect(AppMomentNotes.attachedFiles(names: ["a.pdf"], hasMessage: false).text.hasPrefix("[No message"))
        #expect(AppMomentNotes.openDocument(name: "a.pdf", fullTextCaptured: true).text.contains("answer from the full text"))
        let block = AppMomentNotes.activeDocument(kind: "pdf", reference: "/tmp/a.pdf", text: "Body", truncated: true, pageCount: 3, accessDenied: false)
        #expect(block.text == #"[active_document] {"kind":"pdf","page_count":3,"reference":"/tmp/a.pdf","text":"Body","truncated":true}"#)
        let refused = AppMomentNotes.activeDocument(kind: "file", reference: "/x/b.docx", text: nil, truncated: false, pageCount: nil, accessDenied: true)
        #expect(refused.text == #"[active_document] {"access_denied":true,"kind":"file","reference":"/x/b.docx"}"#)
        var input = VoiceTurnInput(words: "what does page 3 say", screens: [ScreenAttachment(jpegBase64: "x", widthInPixels: 10, heightInPixels: 10)])
        input.page = OpenPageContext(kind: .document, title: "a.pdf", location: "/tmp/a.pdf", text: "Body", pageCount: 1, documentKind: "pdf")
        #expect(input.page?.fullTextCaptured == true)
        let notes = try! VoiceTurnAssembler.assemble(input).notes.map(\.text)
        #expect(notes.contains(#"[active_document] {"kind":"pdf","page_count":1,"reference":"/tmp/a.pdf","text":"Body","truncated":false}"#))
        // A web page's text goes the same way, kind `web_page`.
        input.page = OpenPageContext(kind: .webPage, title: "News", location: "https://example.com/a", text: "Words", documentKind: "web_page")
        #expect(try! VoiceTurnAssembler.assemble(input).notes.map(\.text).contains(#"[active_document] {"kind":"web_page","reference":"https://example.com/a","text":"Words","truncated":false}"#))
    }

    @Test func walkthroughBudgetNote() {
        #expect(AppMomentNotes.walkthroughStep(remaining: 2).text.contains("2 click-to-advance turns left"))
        #expect(AppMomentNotes.walkthroughStep(remaining: 1).text.contains("1 click-to-advance turn left"))
        let last = AppMomentNotes.walkthroughStep(remaining: 0).text
        #expect(last.contains("no target"))
        #expect(last.contains("one sentence"))
    }
}

@Suite struct VoiceTurnTests {
    private let primary = ScreenAttachment(jpegBase64: "P", widthInPixels: 1280, heightInPixels: 800, displayName: "Main", isPrimary: true)
    private let second = ScreenAttachment(jpegBase64: "S", widthInPixels: 1024, heightInPixels: 768, displayName: "Side", isPrimary: false)

    @Test func aTurnWithNoScreenIsDropped() {
        #expect(throws: VoiceTurnRejection.screenUnavailable) { try VoiceTurnAssembler.assemble(VoiceTurnInput(words: "hi")) }
        #expect(VoiceTurnRejection.screenUnavailable.line.contains("sight of your screen"))
    }

    @Test func aScreenlessTurnIsMarkedInstead() throws {
        let turn = try VoiceTurnAssembler.assemble(VoiceTurnInput(words: "hi", screens: [primary], isScreenless: true))
        #expect(turn.screens.isEmpty)
        #expect(turn.canvasSize == nil)
        #expect(turn.notes.contains { $0.text.contains("No screenshot") })
    }

    @Test func thePrimaryScreenLeadsAndTheCanvasIsItsPixels() throws {
        let turn = try VoiceTurnAssembler.assemble(VoiceTurnInput(words: "hi", screens: [second, primary]))
        #expect(turn.screens.map { $0["source"]?["data"]?.stringValue } == ["P", "S"])
        #expect(turn.canvasSize == CanvasSize(width: 1280, height: 800))
        let screen = turn.notes.first { $0.prefix == "[Screen]" }?.text ?? ""
        #expect(screen.contains("W=1280 H=800"))
        #expect(screen.contains("onScreen(n)"))
    }

    @Test func contextBecomesNotes() throws {
        let turn = try VoiceTurnAssembler.assemble(
            VoiceTurnInput(
                words: "what is this", screens: [primary], frontAppName: "Safari", frontAppBundleID: "com.apple.Safari",
                highlight: HighlightContext(gesture: "circle", text: "this part"), page: OpenPageContext(kind: .webPage, title: "Docs", location: "https://a.example"),
                canvasState: "p1 box", surface: .notch, surfaceAgentName: "Sales", attachedFileNames: ["a.pdf"]
            )
        )
        let notes = turn.notes.map(\.text)
        #expect(notes.contains { $0.contains("Safari") && $0.contains("com.apple.Safari") })
        #expect(notes.contains { $0.contains("circle") && $0.contains("this part") })
        #expect(notes.contains { $0.hasPrefix("[Page open]") && $0.contains("Docs") })
        #expect(notes.contains { $0.hasPrefix("[On screen now]") && $0.contains("p1 box") })
        #expect(notes.contains { $0.hasPrefix("[Notch]") })
        #expect(notes.contains { $0.hasPrefix("[The user attached files]") })
        #expect(turn.blocks.last?["text"] == "what is this")
    }

    @Test func documentContextFollowsAccess() throws {
        // A refusal reaches the model only as `access_denied` in the page object; no text note.
        let denied = try VoiceTurnAssembler.assemble(VoiceTurnInput(words: "x", screens: [primary], page: OpenPageContext(kind: .document, title: "a.pdf", location: "/U/Documents/a.pdf", accessDenied: true, documentKind: "pdf")))
        #expect(!denied.notes.contains { $0.prefix == "[document access]" })
        #expect(denied.notes.contains { $0.text == #"[active_document] {"access_denied":true,"kind":"pdf","reference":"/U/Documents/a.pdf"}"# })
        let open = try VoiceTurnAssembler.assemble(VoiceTurnInput(words: "x", screens: [primary], page: OpenPageContext(kind: .document, title: "a.pdf", fullTextCaptured: true)))
        #expect(open.notes.contains { $0.prefix == "[open document]" })
    }

    // State capped at 12,000 characters.
    @Test func canvasStateIsCapped() throws {
        let turn = try VoiceTurnAssembler.assemble(VoiceTurnInput(words: "x", screens: [primary], canvasState: String(repeating: "a", count: 20_000)))
        let state = turn.notes.first { $0.prefix == "[On screen now]" }?.text ?? ""
        #expect(state.count == "[On screen now] ".count + 12_000)
    }

    @Test func theThreadGetsScreensThenWordsThenNotes() throws {
        var thread = ConversationThread()
        thread.append(try VoiceTurnAssembler.assemble(VoiceTurnInput(words: "hi", screens: [primary], frontAppName: "Safari")))
        let messages = thread.rendered()
        #expect(messages.map { $0["role"]?.stringValue } == ["user", "system"])
        let blocks = messages[0]["content"]?.arrayValue ?? []
        #expect(blocks[0]["type"] == "image")
        #expect(blocks[1]["text"] == "hi")
        #expect(messages[1]["content"]?.stringValue?.contains("Safari") == true)
    }

    @Test func disclosureSaysImagesGoToAnthropic() {
        #expect(ScreenDisclosure.line.contains("Anthropic"))
        #expect(ScreenDisclosure.line.contains("turn this off"))
    }

    @Test func aStandingNoteRepeatsOnlyWhenItChanged() {
        var thread = ConversationThread()
        let first = ContextNote(prefix: "[Your jobs]", body: "one")
        thread.appendNoteIfChanged(first)
        thread.appendUser(text: "hi")
        thread.appendNoteIfChanged(first)
        #expect(thread.items.count == 2)
        thread.appendNoteIfChanged(ContextNote(prefix: "[Your jobs]", body: "two"))
        thread.appendNoteIfChanged(first)
        #expect(thread.items.count == 4)
    }
}

/// Recent voice turns come framed as the user's conversation with HeyHelpii, and a job says what's left instead of
/// queueing more work for itself.
@Suite struct HandOffNoteTests {
    @Test func theBriefCarriesTheAgreedDetailsAndTheEarlierWork() {
        let brief = HandOffNote.brief(task: "Email both", agreed: "both = the two quotes from Acme and Brill", buildsOn: (title: "Quote research", jobID: "j7"))
        #expect(brief.hasPrefix("Email both\n\n"))
        #expect(brief.contains("what you settled with them in the conversation (if the two disagree, their words win): both = the two quotes"))
        #expect(brief.contains("This builds on earlier work: \"Quote research\" (job_id j7). First use read_job to read what it found"))
        #expect(HandOffNote.brief(task: "x", agreed: "  ", buildsOn: nil) == "x")
    }

    /// The open file or page, after the task with a blank line.
    @Test func theOpenFileOrPageFollowsTheTask() {
        #expect(HandOffNote.openContext(.file(path: "/a/b.pdf")) == "Context: this file is open on the user's screen right now: /a/b.pdf — if the task concerns it, open and read the file itself rather than trusting the part visible in the screenshot.")
        #expect(HandOffNote.task("Do it", openContext: .webPage("https://x.y")).hasPrefix("Do it\n\nContext: this page is open in the user's browser right now: https://x.y — "))
        #expect(HandOffNote.task("Do it", openContext: nil) == "Do it")
        #expect(OpenDocumentReference(page: OpenPageContext(kind: .document, title: "b", location: "/a/b.pdf")) == .file(path: "/a/b.pdf"))
        #expect(OpenDocumentReference(page: OpenPageContext(kind: .document, title: "b", location: "b.pdf")) == nil)
        #expect(OpenDocumentReference(page: OpenPageContext(kind: .webPage, title: "x", location: "https://x.y")) == .webPage("https://x.y"))
        #expect(OpenDocumentReference(page: OpenPageContext(kind: .webPage, title: "x")) == nil)
    }

    @Test func spawnAndSendTakeTheAgreedDetails() {
        #expect(VoiceTools.sessionsSpawn.inputSchema["properties"]?["agreed"] != nil)
        #expect(VoiceTools.sessionsSpawn.inputSchema["properties"]?["builds_on"] != nil)
        #expect(VoiceTools.sessionsSend.inputSchema["properties"]?["from"] != nil)
    }

    @Test func aJobReadsRecentTurnsAsTheirsAndReportsWhatIsLeft() {
        let block = HandOffNote.recentContext([(user: "compare  these\ntwo", reply: "Here are the two flats.")])
        let note = JobTurnNote.build(JobTurnContext(run: .newJob, brief: .direct, transcript: "do it", workspacePath: "/w", today: "Monday", attachedFilePaths: ["/f/a.pdf"], recentCompanionContext: block))
        #expect(block == "\nLatest HeyHelpii companion turns, oldest first:\n" + HandOffNote.recentTurnsFraming + "\n<RECENT_COMPANION_CONTEXT>\nTurn 1:\nUser: compare these two\nHeyHelpii: Here are the two flats.\n</RECENT_COMPANION_CONTEXT>")
        #expect(HandOffNote.recentContext([]) == nil)
        let text = note.text
        #expect(text.contains("This is not your own history.") && text.range(of: "primary subject")!.lowerBound < text.range(of: "<RECENT_COMPANION_CONTEXT>")!.lowerBound)
        #expect(note.text.contains("say what's left and ask whether to keep going"))
        #expect(note.text.contains("without asking again"))
    }

    /// Every brief kind carries the rule, and the job's ask tool says the same.
    @Test func aJobNeverAsksAgainForWhatTheyAlreadyAskedFor() {
        for brief in [JobTurnContext.Brief.direct, .appWritten(whereFrom: nil), .appWritten(whereFrom: "their inbox")] {
            let note = JobTurnNote.build(JobTurnContext(brief: brief, transcript: "fix the tests", workspacePath: "/w", today: "Monday"))
            #expect(note.text.contains("Run the tests, checks and fixes they already asked for without asking again."), "\(brief)")
            #expect(note.text.contains("never queue more work for yourself"), "\(brief)")
        }
        #expect(JobTools.askUser.description.contains("Never ask permission for something they already asked you to do."))
    }
}

/// What the voice session is told about its own voice and the dictation keys.
@Suite struct VoiceSessionFactNoteTests {
    @Test func theVoiceAndTheDictationKeys() {
        #expect(RosterNotes.voiceGender("female").text == "[Your voice] You speak to them in a female voice.")
        #expect(RosterNotes.dictationShortcut("fn").text == "[Dictation] They dictate into any app by holding fn.")
    }
}

@Suite struct SendFrameTests {
    @Test func theirWordsGoAsTheyAreWithANoteWhenItSaysMore() {
        #expect(HandOffNote.sendFrame(message: "Use blue!", userWords: "use blue", isTyped: false, fromHeyHelpii: false)
            == "HeyHelpii forwarded the user's message to you exactly as they said it.")
        #expect(HandOffNote.sendFrame(message: "The charts in the report: use blue", userWords: "use blue", isTyped: true, fromHeyHelpii: false)
            == "HeyHelpii forwarded the user's message to you exactly as they typed it. HeyHelpii's note on what this points to and what you settled with them in the conversation (if the two disagree, their words win): The charts in the report: use blue")
    }

    @Test func anOwnInstructionCarriesTheirWordsAsBackground() {
        #expect(HandOffNote.sendFrame(message: "Stop at three", userWords: "how's it going?", isTyped: false, fromHeyHelpii: true)
            == "This message is an instruction from HeyHelpii itself (sessions_send), not something the user wrote. Background only: what the user said to HeyHelpii this turn (meant for HeyHelpii, not you, so keep working and don't answer it): how's it going?")
        #expect(HandOffNote.sendFrame(message: "Stop", userWords: "", isTyped: false, fromHeyHelpii: true)
            == "HeyHelpii is forwarding the user's message to this work (sessions_send).")
        #expect(HandOffNote.buildsOn([(title: "Rent", jobID: "j1"), (title: "Flats", jobID: "j2")])?.hasPrefix("This builds on earlier work: \"Rent\" (job_id j1), \"Flats\" (job_id j2). First use read_job") == true)
        #expect(HandOffNote.buildsOn([]) == nil)
    }
}

