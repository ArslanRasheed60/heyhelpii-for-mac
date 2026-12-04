import CoreGraphics
import Foundation
import Testing
@testable import TakeoverKit

/// The three tools and the consent card.
@MainActor
@Suite("Take-over tools and consent")
struct ControllerToolTests {
    private func offer(_ h: Harness, goal: String? = "make a list", then: String? = nil, say: String? = nil) -> TakeoverJSONObject {
        var arguments: TakeoverJSONObject = [:]
        if let goal { arguments["goal"] = .string(goal) }
        if let then { arguments["then"] = .string(then) }
        if let say { arguments["say"] = .string(say) }
        return h.controller.handleTool(name: TakeOverController.offerToolName, arguments: arguments)
    }

    private func start(_ h: Harness, goal: String? = nil, then: String? = nil) -> TakeoverJSONObject {
        var arguments: TakeoverJSONObject = [:]
        if let goal { arguments["goal"] = .string(goal) }
        if let then { arguments["then"] = .string(then) }
        return h.controller.handleTool(name: TakeOverController.startToolName, arguments: arguments)
    }

    @Test func offerShowsCardChimesAndAsksModelToStop() {
        let h = Harness()
        let result = offer(h, say: "  Want me to?  ")
        #expect(result["status"] == "offered")
        #expect(result["message"]?.stringValue == TakeOverCopy.offerShown)
        #expect(h.controller.phase == .offered(goal: "make a list"))
        #expect(h.notch.consent?.goal == "make a list")
        #expect(h.notch.consent?.line == "Want me to?")
        #expect(h.chimes.plays.count == 1)
        #expect(h.chimes.plays[0].chime == .agentNeedsYou)
        #expect(h.chimes.plays[0].volume == 0.5)
        #expect(h.analytics.last("offered")?.properties["has_then"] == false)
    }

    @Test func offerDefaultsGoalAndCutsSayTo200AndCardTo140() {
        let h = Harness()
        let say = String(repeating: "x", count: 300)
        _ = offer(h, goal: "   ", say: say)
        #expect(h.controller.phase == .offered(goal: "do these steps for you"))
        #expect(h.host.spoken == [String(repeating: "x", count: 200)])
        #expect(h.notch.consent?.line == "X" + String(repeating: "x", count: 139) + ".")
    }

    @Test func offerDoesNotSpeakWhenTheProgramAlreadySpoke() {
        let h = Harness()
        h.controller.noteProgramSpoke()
        _ = offer(h, say: "hello")
        #expect(h.host.spoken.isEmpty)
        #expect(h.notch.consent?.line == "Hello.")
    }

    @Test func offerRefusedWhileDriving() async {
        let h = Harness()
        await h.startDriving()
        let result = offer(h)
        #expect(result["status"] == "error")
        #expect(result["message"]?.stringValue == "You are already driving.")
        #expect(h.analytics.last("offer_refused")?.properties["reason"] == "already_driving")
    }

    @Test func secondOfferRecordsReplaced() {
        let h = Harness()
        _ = offer(h)
        _ = offer(h, goal: "other")
        #expect(h.analytics.answers() == ["replaced"])
        #expect(h.controller.phase == .offered(goal: "other"))
    }

    @Test func startRuleASpokenYesWhileOffered() async {
        let h = Harness()
        h.host.holdsTurnOpen = true
        _ = offer(h)
        #expect(start(h)["status"] == "started")
        #expect(h.controller.phase == .driving(goal: "make a list", step: 0))
        #expect(h.analytics.answers() == ["yes_spoken"])
        #expect(h.analytics.last("started")?.properties["origin"] == "offer_spoken")
        #expect(h.notch.consent == nil)
    }

    @Test func startRuleAPrefersTheGoalArgument() {
        let h = Harness()
        _ = offer(h)
        _ = start(h, goal: "better goal")
        #expect(h.controller.phase == .driving(goal: "better goal", step: 0))
    }

    @Test func startRuleBWithin30SecondsOfAVoiceAnswer() async {
        let h = Harness()
        _ = offer(h)
        h.controller.userStartedSpeaking()
        #expect(h.controller.isIdle)
        #expect(h.notch.consent == nil)
        #expect(h.analytics.answers() == ["dismissed_by_voice"])
        await h.clock.advance(by: 29.9)
        #expect(start(h)["status"] == "started")
        #expect(h.controller.phase == .driving(goal: "make a list", step: 0))
    }

    @Test func startRuleBExpiresAt30SecondsAndBecomesAnOffer() async {
        let h = Harness()
        _ = offer(h)
        h.controller.userStartedSpeaking()
        await h.clock.advance(by: 30)
        let result = start(h)
        #expect(result["status"] == "offered")
        #expect(result["message"]?.stringValue == TakeOverCopy.offerWithoutYes)
        #expect(h.controller.phase == .offered(goal: "do these steps for you"))
    }

    @Test func startRuleCRecentYesSkipsTheCardFor30Minutes() async {
        #expect(TakeOverConstants.recentYesWindow == 1_800)
        let h = Harness()
        await h.startDriving()
        h.controller.takeBack(.key)
        await h.clock.advance(by: 1_799)
        #expect(start(h, goal: "again")["status"] == "started")
        #expect(h.analytics.last("consent_skipped")?.properties["reason"] == "recent_yes")
        #expect(h.analytics.last("started")?.properties["origin"] == "recent_yes")
    }

    @Test func startRuleCNeedsAGoalAndExpires() async {
        let h = Harness()
        await h.startDriving()
        h.controller.takeBack(.key)
        await h.clock.advance(by: 1)
        #expect(start(h)["status"] == "offered")  // no goal: rule e
        h.notch.answerConsent(accepted: false)
        await h.clock.advance(by: 1_800)
        #expect(start(h, goal: "again")["status"] == "offered")
    }

    // MARK: "Ask before driving" off

    @Test func askingOffStartsWithNoYesAtOnceAndShowsNoCard() async {
        let h = Harness()
        h.host.asksBeforeDriving = false
        h.host.holdsTurnOpen = true
        let result = start(h, goal: "open Settings", then: "write it up")
        #expect(result["status"] == "started")
        #expect(h.controller.phase == .driving(goal: "open Settings", step: 0))
        #expect(h.notch.consent == nil)
        #expect(!h.chimes.plays.contains { $0.chime == .agentNeedsYou })
        #expect(h.analytics.last("offered") == nil)
        #expect(h.analytics.last("consent_skipped")?.properties["reason"] == "asking_off")
        #expect(h.analytics.last("started")?.properties["origin"] == "asking_off")
        #expect(h.analytics.last("started")?.properties["has_then"] == true)
        await h.clock.advance(by: 0.31)
        #expect(h.host.instructions.count == 1)
    }

    @Test func askingOffTurnsAnOfferIntoAStartAndSaysNothing() async {
        let h = Harness()
        h.host.asksBeforeDriving = false
        h.host.holdsTurnOpen = true
        let result = offer(h, goal: "make a list", then: "email it", say: "Want me to just do it?")
        #expect(result["status"] == "started")
        #expect(result["message"]?.stringValue == TakeOverCopy.startedWithoutAsking)
        #expect(h.controller.isDriving)
        #expect(h.notch.consent == nil)
        #expect(h.host.spoken.isEmpty)
        h.controller.silentTurnFallback(toolName: TakeOverController.offerToolName, arguments: [:])
        #expect(h.host.spoken.isEmpty)
        #expect(h.analytics.last("started")?.properties["has_then"] == true)
    }

    @Test func askingOnKeepsTheConsentCard() {
        let h = Harness()
        #expect(h.host.asksBeforeDriving)
        #expect(start(h, goal: "open Settings")["status"] == "offered")
        #expect(h.notch.consent?.goal == "open Settings")
    }

    @Test func startRuleDAdoptsAnApprovedJobStep() {
        let h = Harness()
        var outcomes: [AgentDriveOutcome] = []
        h.host.adoption = JobDriveAdoption(jobName: "Reports", threadID: "t1") { outcomes.append($0) }
        h.host.holdsTurnOpen = true
        #expect(start(h, goal: "save the report")["status"] == "started")
        #expect(h.analytics.last("consent_skipped")?.properties["reason"] == "job_card_was_the_ask")
        let started = h.analytics.last("started")
        #expect(started?.properties["origin"] == "job_step_spoken")
        #expect(started?.properties["billing"] == "job")
        #expect(started?.properties["is_job_step"] == true)
        #expect(h.controller.driveThreadID == "t1")
        h.controller.takeBack(.escape)
        #expect(outcomes.map(\.ending) == [.userTookOver])
    }

    @Test func startRuleFRefusedWhileDriving() async {
        let h = Harness()
        await h.startDriving()
        let result = start(h)
        #expect(result["status"] == "error")
        #expect(h.analytics.last("start_refused")?.properties["reason"] == "already_driving")
        #expect(result["message"]?.stringValue == TakeOverCopy.startWhileDriving)
        #expect(h.controller.isDriving)
        #expect(h.notch.consent == nil)
    }

    @Test func driveInstructionSaysTheEscapeKey() {
        let text = TakeOverCopy.driveInstruction(goal: "g", jobName: nil)
        #expect(text.contains("the escape key stops you; call it \"the escape key\", never \"esc\""))
        #expect(!text.contains("(Esc stops you)"))
    }

    @Test func startSchemaRequiresTheGoal() {
        // Rules c and d (recent yes, approved job step) need a goal: a start without one after a drive would raise the card again.
        #expect(TakeOverToolDefinitions.start.inputSchema.objectValue?["required"]?.arrayValue?.compactMap(\.stringValue) == ["goal"])
    }

    @Test func driveProseIsWhatIsLeftOutsideTheFences() {
        #expect(DriveNarration.spokenProse(from: "I'll open the File menu now.  Hands off the mouse, please.\n") == "I'll open the File menu now. Hands off the mouse, please.")
        #expect(DriveNarration.spokenProse(from: "```js\nstep(1); say(\"Opening it.\");\n```\n") == nil)
        #expect(DriveNarration.spokenProse(from: "Opening it.\n```js\nstep(1);\n```\nThen the menu.") == "Opening it. Then the menu.")
        #expect(DriveNarration.spokenProse(from: "say(\"Opening it.\")") == nil)
        #expect(DriveNarration.spokenProse(from: "   \n") == nil)
        #expect(DriveNarration.spokenProse(from: "Done.\n```js\nstep(2") == "Done.")
    }

    @Test func endStoresSummaryAndDoesNotTearDown() async {
        let h = Harness()
        await h.startDriving()
        #expect(h.controller.handleTool(name: TakeOverController.endToolName, arguments: [:])["status"] == "ended")
        #expect(h.controller.endSummary == "done")
        #expect(h.controller.isDriving)
        _ = h.controller.handleTool(name: TakeOverController.endToolName, arguments: ["summary": " saved it "])
        #expect(h.controller.endSummary == "saved it")
    }

    @Test func unknownToolIsAnError() {
        let h = Harness()
        #expect(h.controller.handleTool(name: "nope", arguments: [:])["message"]?.stringValue == "Unknown take-over tool.")
    }

    @Test func silentFallbackForOfferSpeaksOnlyWhenNothingWasSaid() {
        let h = Harness()
        h.controller.silentTurnFallback(toolName: TakeOverController.offerToolName, arguments: [:])
        #expect(h.host.spoken == ["Want me to just do it? I'll drive, you watch."])
        h.host.spoken = []
        _ = offer(h, say: "hi")
        h.host.spoken = []
        h.controller.silentTurnFallback(toolName: TakeOverController.offerToolName, arguments: [:])
        #expect(h.host.spoken.isEmpty)
    }

    @Test func silentFallbackForEndSpeaksFirstSentenceCappedAt160() {
        let h = Harness()
        h.controller.silentTurnFallback(toolName: TakeOverController.endToolName, arguments: ["summary": "Saved it. Then more."])
        #expect(h.host.spoken == ["Saved it."])
        h.host.spoken = []
        h.controller.silentTurnFallback(toolName: TakeOverController.endToolName, arguments: ["summary": .string(String(repeating: "a", count: 200))])
        #expect(h.host.spoken[0].count == 160)
        h.host.spoken = []
        h.controller.silentTurnFallback(toolName: TakeOverController.endToolName, arguments: ["summary": "  "])
        h.controller.silentTurnFallback(toolName: TakeOverController.startToolName, arguments: ["summary": "x"])
        #expect(h.host.spoken.isEmpty)
    }

    // MARK: Consent answers. The visible card is the approval: nothing drives without one of these paths.

    @Test func nothingDrivesBeforeTheCardIsAnswered() async {
        let h = Harness()
        _ = offer(h)
        await h.clock.advance(by: 44)
        #expect(!h.controller.isDriving)
        #expect(h.host.instructions.isEmpty)
        #expect(h.poster.events.isEmpty)
    }

    @Test func goAheadStartsTheDrive() async {
        let h = Harness()
        await h.startDriving()
        #expect(h.analytics.answers() == ["yes_card"])
        #expect(h.analytics.last("started")?.properties["origin"] == "offer_card")
        #expect(h.controller.isDriving)
        #expect(h.notch.consent == nil)
    }

    @Test func notNowDeclinesAndTellsTheBrain() {
        let h = Harness()
        _ = offer(h, then: "the rest")
        h.notch.answerConsent(accepted: false)
        #expect(h.analytics.answers() == ["no_card"])
        #expect(h.controller.isIdle)
        #expect(h.host.appMessages == ["[App] The user turned down the take-over and will do it on their own. Keep guiding them."])
        #expect(h.controller.offeredThen == nil)
    }

    @Test func cardTimesOutAt45Seconds() async {
        let h = Harness()
        _ = offer(h)
        await h.clock.advance(by: 44.9)
        #expect(h.controller.isOffered)
        await h.clock.advance(by: 0.2)
        #expect(h.controller.isIdle)
        #expect(h.analytics.answers() == ["timed_out"])
        #expect(h.notch.consent == nil)
    }

    @Test func replacedCardCancelsTheOldTimeout() async {
        let h = Harness()
        _ = offer(h)
        await h.clock.advance(by: 30)
        _ = offer(h, goal: "second")
        await h.clock.advance(by: 30)
        #expect(h.controller.phase == .offered(goal: "second"))
        await h.clock.advance(by: 16)
        #expect(h.controller.isIdle)
    }

    @Test func escapeDeclinesAnOfferAndIsConsumed() {
        let h = Harness()
        #expect(h.controller.handleEscape() == false)
        _ = offer(h)
        #expect(h.controller.handleEscape() == true)
        #expect(h.analytics.answers() == ["no_escape"])
        #expect(h.controller.isIdle)
        #expect(h.notch.consent == nil)
    }

    @Test func voiceDismissalKeepsThenForTheSpokenStart() async {
        let h = Harness()
        h.host.holdsTurnOpen = true
        _ = offer(h, then: "write it up")
        h.controller.userStartedSpeaking()
        _ = start(h)
        #expect(h.analytics.last("started")?.properties["has_then"] == true)
    }

    @Test func toolDefinitionsCarryTheirVocabulary() throws {
        let names = TakeOverToolDefinitions.all.map(\.name)
        #expect(names == ["offer_screen_takeover", "start_screen_takeover", "end_screen_takeover", "computer"])
        #expect(TakeOverController.takeOverToolNames.count == 3)
        #expect(ComputerActionKind.allCases.count == 15)
    }
}
