import JavaScriptCore
import Testing
import DrawingMarks
@testable import DrawingProgram

@Suite struct EngineLoadTests {
    @Test func theEngineLoadsQuietly() {
        var logs: [String] = []
        #expect(DrawingEngineLoad.check { logs.append($0) })
        #expect(logs.isEmpty)
    }

    @Test func theContextCarriesTheEngineName() throws {
        let scope = ProgramScope(
            environment: JSProgramEvaluator.Environment(config: CanvasConfig(width: 400, height: 300)),
            machine: ProgramMachine(limits: ProgramLimits()))
        guard case .success(let loaded) = scope.tryLoad() else { Issue.record("the engine did not load"); return }
        #expect(loaded.context.name == "Helpii drawing engine")
        #expect(DrawingEngineLoad.contextName == "Helpii drawing engine")
    }

    @Test func aThrowingEngineLogsItsErrorAndDrawsNothing() {
        var logs: [String] = []
        #expect(!DrawingEngineLoad.check(preludeSource: "throw new Error('boom')") { logs.append($0) })
        #expect(logs.count == 2)
        #expect(logs.first?.hasPrefix("native engine JavaScript error: boom ") == true)
        #expect(logs.last == "native engine: failed to load")
    }

    @Test func anEngineThatIsNotAnObjectDidNotLoad() {
        var logs: [String] = []
        #expect(!DrawingEngineLoad.check(preludeSource: "(function () { return 1; })") { logs.append($0) })
        #expect(logs == ["native engine: failed to load"])
        logs = []
        #expect(!DrawingEngineLoad.check(preludeSource: "42") { logs.append($0) })
        #expect(logs == ["native engine: failed to load"])
    }
}
