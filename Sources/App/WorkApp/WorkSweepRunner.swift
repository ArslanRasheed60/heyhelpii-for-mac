import HelpiiModel
import Foundation
import ProactiveKit

/// Sweep model calls. No tools are offered: nothing a sweep can do changes anything. ProactiveKit's prompt asks for JSON as the
/// final reply, which `TurnRunner` returns.
public final class WorkSweepRunner: ProactiveSweepModelRunning, @unchecked Sendable {
    public typealias Resolve = @Sendable (LaneConfiguration) async throws -> (key: APIKey, model: ModelInfo)

    private let runner: TurnRunner
    private let resolve: Resolve

    public init(runner: TurnRunner, resolve: @escaping Resolve) {
        self.runner = runner
        self.resolve = resolve
    }

    public func runSweep(systemPrompt: String, requestJSON: String, researchOnly: Bool) async throws -> String {
        var configuration = LaneBuilder.configuration(for: researchOnly ? .research : .sweep)
        configuration.system = systemPrompt
        configuration.tools = []
        let (key, model) = try await resolve(configuration)
        var thread = ConversationThread()
        thread.appendUser(text: requestJSON)
        let hooks = TurnHooks(execute: { call in
            ToolRunResult(content: ToolResults.status("error", message: "\(call.name) isn't a read tool."), isError: true)
        })
        return try await runner.run(configuration: configuration, model: model, key: key, thread: &thread, hooks: hooks).text
    }
}
