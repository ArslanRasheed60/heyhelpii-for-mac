import Testing
@testable import HelpiiModel

@Suite struct ModelFailureDiagnosticTests {
    @Test func namesTheRejectionWithoutReplyText() {
        let rejected = ModelFailureCopy.diagnostic(ModelError.api(APIFailure(status: 400, type: "invalid_request_error", message: "tools.0: bad", requestID: "req_1")))
        #expect(rejected == "api status=400 type=invalid_request_error request=req_1 message=tools.0: bad")
        #expect(ModelFailureCopy.diagnostic(ModelError.streamEnded(partialText: "secret reply")) == "streamEnded partialCharacters=12")
    }
}

@Suite struct StrictToolWireSchemaTests {
    @Test func strictToolsSendNoKeywordTheAPIRejects() {
        for tool in [JobTools.read, JobTools.runCommand] {
            let wire = tool.json(allowStrict: true, allowEager: true)
            let text = String(describing: wire["input_schema"] as Any)
            for keyword in ToolDefinition.keywordsNotAllowedWhenStrict { #expect(!text.contains("\"\(keyword)\"")) }
            #expect(wire["strict"] == true)
        }
    }

    @Test func aParameterNamedLikeAKeywordSurvivesAndTheLocalSchemaKeepsItsLimit() {
        let schema = Schema.object(["minimum": Schema.integer("A count.", minimum: 1)], required: ["minimum"])
        let wire = ToolDefinition.strictWireSchema(schema)
        #expect(wire["properties"]?["minimum"]?["type"] == "integer")
        #expect(wire["properties"]?["minimum"]?["minimum"] == nil)
        #expect(schema["properties"]?["minimum"]?["minimum"] != nil)
    }
}

@Suite struct DrawnFinaleBriefTests {
    @Test func theBriefKeepsTheFadeForTheLastBeat() {
        let body = TourPrompt.welcomeTour(brief: TourPrompt.drawnFinaleBrief).text
        #expect(body.contains("The last beat only: fadeAway()"))
        #expect(body.contains("Tour pieces:"))
        #expect(TourPrompt.drawnFinaleMessage.hasPrefix("[App] Final moment of the welcome tour"))
    }
}


@Suite struct DefaultModelTests {
    private let found = [ModelInfo(id: "claude-haiku-5-5"), ModelInfo(id: "claude-sonnet-5-5")]

    @Test func nothingChosenPrefersSonnetOverTheNewest() throws {
        var roster = ModelRoster(discovered: found)
        roster.applyDefaultWhenNothingChosen()
        #expect(try roster.model(for: .voice).id == "claude-sonnet-5-5")
        #expect(try roster.model(for: .dictationCleanup).id == "claude-sonnet-5-5")
    }

    @Test func aKeyWithoutSonnetUsesTheNewestItReaches() throws {
        var roster = ModelRoster(discovered: [ModelInfo(id: "claude-haiku-5-5")])
        roster.applyDefaultWhenNothingChosen()
        #expect(try roster.model(for: .voice).id == "claude-haiku-5-5")
    }

    @Test func aChosenModelStays() throws {
        var roster = ModelRoster(discovered: found, defaultModelID: "claude-opus-5-5")
        roster.applyDefaultWhenNothingChosen()
        #expect(try roster.model(for: .job).id == "claude-opus-5-5")
    }
}

@Suite struct SafetyFilterRefusalTests {
    @Test func aCyberRefusalGetsThePlainLine() {
        #expect(SafetyFilterRefusal.matches(.refused(category: "cyber", explanation: nil)))
        #expect(!SafetyFilterRefusal.matches(.refused(category: "bio", explanation: nil)))
        #expect(!SafetyFilterRefusal.matches(.finished))
        #expect(TurnLimitCopy.line(for: .refused(category: "cyber", explanation: nil)) == SafetyFilterRefusal.spokenLine)
        #expect(TurnLimitCopy.line(for: .refused(category: nil, explanation: nil)) == "I can't help with that one.")
        #expect(SafetyFilterRefusal.spokenLine.hasSuffix("I'm happy to explain the ideas behind it, though."))
        #expect(SafetyFilterRefusal.appNote.contains("offer to explain the underlying ideas"))
    }

    @Test func aCyberPolicyErrorIsTheSafetyFilter() {
        let failure = APIFailure(status: 400, type: "invalid_request_error", message: "This request was flagged under cyber_policy.")
        #expect(ModelFailureCopy.classify(failure) == .safetyFilter)
        #expect(ModelFailureCopy(kind: .safetyFilter).line == SafetyFilterRefusal.spokenLine)
        #expect(ModelFailureCopy.classify(APIFailure(status: 400, message: "bad request")) == .generic)
    }
}
