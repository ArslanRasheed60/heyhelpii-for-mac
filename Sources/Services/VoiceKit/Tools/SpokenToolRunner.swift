import Foundation

/// `OneBrainToolRunner`: reads run concurrently, actions run in arrival order behind one another, and the model gets
/// results in call order whatever order they finished.
@MainActor
public final class SpokenToolRunner {
    public typealias Execute = @MainActor (SpokenToolCall) async -> String

    public struct Output: Sendable, Equatable {
        public var callID: String
        public var name: String
        public var output: String
    }

    private let policy: SpokenToolPolicy
    private let turnGeneration: Int
    private let currentGeneration: @MainActor () -> Int
    private let execute: Execute
    private let telemetry: VoiceTelemetry

    private var tasks: [String: Task<String, Never>] = [:]
    private var calls: [String: SpokenToolCall] = [:]
    private var lastOrderedTask: Task<String, Never>?

    public private(set) var startOrder: [String] = []
    public private(set) var finishedOutputs: [String: String] = [:]

    public init(
        policy: SpokenToolPolicy, turnGeneration: Int, currentGeneration: @escaping @MainActor () -> Int,
        telemetry: VoiceTelemetry = .system, execute: @escaping Execute
    ) {
        self.policy = policy
        self.turnGeneration = turnGeneration
        self.currentGeneration = currentGeneration
        self.telemetry = telemetry
        self.execute = execute
    }

    /// As the stream reveals a call. `true` when it started now.
    @discardableResult
    public func startEagerly(_ call: SpokenToolCall, latestAnswerPointsAtScreen: Bool) -> Bool {
        guard policy.startsEagerly(call, latestAnswerPointsAtScreen: latestAnswerPointsAtScreen) else { return false }
        start(call)
        return true
    }

    /// Idempotent by call id.
    public func start(_ call: SpokenToolCall) {
        guard tasks[call.callID] == nil else { return }
        calls[call.callID] = call
        startOrder.append(call.callID)
        if policy.isReadOnly(call.name) {
            tasks[call.callID] = Task { @MainActor [weak self] in
                await self?.run(call) ?? SpokenToolResult.neverRan
            }
        } else {
            let previous = lastOrderedTask
            let task = Task { @MainActor [weak self] () -> String in
                _ = await previous?.value
                return await self?.run(call) ?? SpokenToolResult.neverRan
            }
            tasks[call.callID] = task
            lastOrderedTask = task
        }
    }

    /// A call whose turn has moved on returns `cancelled`, except a result-showing tool.
    private func run(_ call: SpokenToolCall) async -> String {
        if turnGeneration != currentGeneration(), !policy.exemptFromMovedOn.contains(call.name) {
            finishedOutputs[call.callID] = SpokenToolResult.cancelled
            return SpokenToolResult.cancelled
        }
        telemetry.log("tool:\(call.name)")
        let output = await execute(call)
        finishedOutputs[call.callID] = output
        return output
    }

    /// Starts any not yet started, then walks `startOrder`. A call with no task returns the error result.
    public func collect(_ wanted: [SpokenToolCall]) async -> [Output] {
        for call in wanted { start(call) }
        var outputs: [Output] = []
        let wantedIDs = Set(wanted.map(\.callID))
        for id in startOrder where wantedIDs.contains(id) {
            let name = calls[id]?.name ?? ""
            if let task = tasks[id] {
                outputs.append(Output(callID: id, name: name, output: await task.value))
            } else {
                outputs.append(Output(callID: id, name: name, output: SpokenToolResult.neverRan))
            }
        }
        return outputs
    }
}
