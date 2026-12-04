import Drawing3DKernel
import DrawingMarks
import DrawingPacing
import Foundation
import JavaScriptCore

/// The limits a program runs under.
public struct ProgramLimits: Sendable, Equatable {
    /// Hard stop for one entry into JavaScript, so `while (true) {}` cannot hang the app.
    public var executionSeconds: Double

    public static let defaultExecutionSeconds = 2.0

    public init(executionSeconds: Double = ProgramLimits.defaultExecutionSeconds) {
        self.executionSeconds = executionSeconds
    }
}

/// `ProgramEvaluator` over JavaScriptCore. Each `makeFresh` is an empty scope in its own context.
public struct JSProgramEvaluator: ProgramEvaluator, @unchecked Sendable {
    public struct Environment: Sendable {
        public var config: CanvasConfig
        public var host: CanvasHost
        public var limits: ProgramLimits
        public var ledger: ProgramLedger?
        /// `Date.now()` for a tick's budget. Injected so tests are deterministic.
        public var nowMilliseconds: @Sendable () -> Int64

        public init(
            config: CanvasConfig, host: CanvasHost = CanvasHost(), limits: ProgramLimits = ProgramLimits(), ledger: ProgramLedger? = nil,
            nowMilliseconds: @escaping @Sendable () -> Int64 = { Int64(Date().timeIntervalSince1970 * 1000) }
        ) {
            self.config = config
            self.host = host
            self.limits = limits
            self.ledger = ledger
            self.nowMilliseconds = nowMilliseconds
        }
    }

    private let environment: Environment
    private let machine: ProgramMachine
    private let scope: ProgramScope

    public init(environment: Environment) {
        self.init(environment: environment, machine: ProgramMachine(limits: environment.limits))
    }

    private init(environment: Environment, machine: ProgramMachine) {
        self.environment = environment
        self.machine = machine
        scope = ProgramScope(environment: environment, machine: machine)
    }

    public func makeFresh() -> any ProgramEvaluator {
        JSProgramEvaluator(environment: environment, machine: machine)
    }

    public mutating func evaluate(_ chunk: String, statementStarts: [Int]) -> ProgramFault? {
        scope.evaluate(chunk, statementStarts: statementStarts)
    }

    public var output: ProgramOutput { scope.output }

    public func parseError(in code: String) -> String? { scope.parseError(in: code) }

    /// The marks exactly as the program made them, in program order.
    public var marks: [Mark] { scope.marks }
    public var directives: [ProgramDirective] { scope.directives }
    public var shapeRequests: [ShapeRequest] { scope.shapeRequests }

    /// `helpiiCanvas.tick3d`, in this scope. 3d
    public func tick3d(stage: String, ticks: [TickEntry], dt: Double?) -> [Float]? {
        scope.tick3d(stage: stage, ticks: ticks, dt: dt)
    }

    public var tickLog: [String] { scope.tickLog }
}

/// One virtual machine for a stream's scopes, with the execution limit set once.
final class ProgramMachine {
    let machine: JSVirtualMachine

    init(limits: ProgramLimits) {
        machine = JSVirtualMachine()
        let context = JSContext(virtualMachine: machine)!
        ProgramMachine.setLimit(limits.executionSeconds, group: JSContextGetGroup(context.jsGlobalContextRef))
    }

    private typealias SetLimit = @convention(c) (JSContextGroupRef?, Double, UnsafeRawPointer?, UnsafeMutableRawPointer?) -> Void

    /// `JSContextGroupSetExecutionTimeLimit` is exported but not in the public headers. A null callback terminates when
    /// the limit passes.
    private static let setLimitFunction: SetLimit? = {
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "JSContextGroupSetExecutionTimeLimit") else { return nil }
        return unsafeBitCast(symbol, to: SetLimit.self)
    }()

    static var isLimitAvailable: Bool { setLimitFunction != nil }

    private static func setLimit(_ seconds: Double, group: JSContextGroupRef?) {
        setLimitFunction?(group, seconds, nil, nil)
    }
}

/// A persistent JavaScript scope. Created lazily: a template evaluator never runs anything.
final class ProgramScope {
    private let environment: JSProgramEvaluator.Environment
    private let machine: ProgramMachine
    private var loaded: (context: JSContext, bridge: ProgramBridge, runTick: JSValue, apiNames: Set<String>)?
    private var pendingException: JSValue?
    private var paced: [PacedMark] = []

    init(environment: JSProgramEvaluator.Environment, machine: ProgramMachine) {
        self.environment = environment
        self.machine = machine
    }

    /// Names a sandbox must not have: anything that reaches past the program, or that could wait.
    private static let removedGlobals = ["WebAssembly", "SharedArrayBuffer", "Atomics", "queueMicrotask", "FinalizationRegistry", "WeakRef", "setTimeout", "setInterval", "fetch", "XMLHttpRequest", "WebSocket", "importScripts", "require"]

    private static let helperNames: Set<String> = ["range", "lerp", "polar", "add", "sub", "mul", "mid", "along", "dist", "angle", "perp", "rotate", "random", "seen", "noted", "plan", "lessonTitle", "task", "waitForUser", "onScreen", "say"]

    private func load() -> (context: JSContext, bridge: ProgramBridge, runTick: JSValue, apiNames: Set<String>) {
        switch tryLoad() {
        case .success(let loaded): return loaded
        // Unreachable once the engine was made: `DrawingEngineLoad.check` ran this same prelude when the canvas first opened.
        case .failure(let failure): preconditionFailure("the program prelude failed to load: \(failure.message ?? "?")")
        }
    }

    /// The engine source; tests swap in a broken one to see the load fail.
    var preludeSource = ProgramPrelude.source

    struct LoadFailure: Error {
        var message: String?
        var stack: String?
    }

    /// Or why that failed.
    func tryLoad() -> Result<(context: JSContext, bridge: ProgramBridge, runTick: JSValue, apiNames: Set<String>), LoadFailure> {
        if let loaded { return .success(loaded) }
        guard let context = JSContext(virtualMachine: machine.machine) else { return .failure(LoadFailure()) }
        context.name = DrawingEngineLoad.contextName
        let bridge = ProgramBridge(config: environment.config, host: environment.host)
        context.exceptionHandler = { [weak self] _, exception in self?.pendingException = exception }
        bridge.takeException = { [weak self] in self?.takeExceptionMessage() }

        for name in Self.removedGlobals { context.globalObject.deleteProperty(name) }
        context.evaluateScript("this.console = { log() {}, warn() {}, error() {}, info() {}, debug() {} };")

        let native: @convention(block) (String, String, JSValue) -> String = { [weak bridge] name, arguments, function in
            guard let bridge else { return "!the drawing has ended" }
            return bridge.answer(name, arguments, function.isObject ? function : nil)
        }
        let vocabulary = MarkCanvas.callableNames.subtracting(Self.helperNames).sorted()
        let installer = context.evaluateScript(preludeSource)
        let installed = installer?.isObject == true
            ? installer?.call(withArguments: [
                context.globalObject as Any, JSValue(object: native, in: context) as Any, environment.config.width, environment.config.height,
                vocabulary, Tones.names, environment.config.palette.ink, environment.config.unitPoints,
            ])
            : nil
        if let exception = pendingException {
            pendingException = nil
            return .failure(LoadFailure(message: Self.message(of: exception), stack: exception.objectForKeyedSubscript("stack")?.toString()))
        }
        guard let installed, installed.isObject, let runTick = installed.objectForKeyedSubscript("runTick"), runTick.isObject else {
            return .failure(LoadFailure())
        }
        let names = Set(installed.objectForKeyedSubscript("names").toArray().compactMap { $0 as? String })
        let result = (context, bridge, runTick, names)
        loaded = result
        return .success(result)
    }

    private func takeExceptionMessage() -> String? {
        guard let exception = pendingException else { return nil }
        pendingException = nil
        return Self.message(of: exception)
    }

    private static func message(of exception: JSValue) -> String {
        let text = exception.objectForKeyedSubscript("message").flatMap { $0.isUndefined ? nil : $0.toString() } ?? exception.toString() ?? "error"
        return text.contains("execution terminated") ? "the program ran too long" : text
    }

    private func rewritten(_ code: String, starts: [Int]) -> String {
        ProgramSource.rewrite(code, starts: starts, apiNames: load().apiNames)
    }

    func parseError(in code: String) -> String? {
        let length = code.utf16.count
        let starts = [0] + StatementScanner.statementEnds(in: code + "\n;").filter { $0 < length }
        return syntaxError(in: rewritten(code, starts: starts))
    }

    private func syntaxError(in source: String) -> String? {
        let context = load().context
        let script = JSStringCreateWithCFString(source as CFString)
        defer { JSStringRelease(script) }
        var exception: JSValueRef?
        if JSCheckScriptSyntax(context.jsGlobalContextRef, script, nil, 1, &exception) { return nil }
        guard let exception, let value = JSValue(jsValueRef: exception, in: context) else { return "syntax error" }
        return Self.message(of: value)
    }

    func evaluate(_ chunk: String, statementStarts: [Int]) -> ProgramFault? {
        let context = load().context
        defer { publish() }
        let source = rewritten(chunk, starts: statementStarts)
        if let error = syntaxError(in: source) { return ProgramFault(kind: .syntax, message: error) }
        pendingException = nil
        context.evaluateScript(source)
        guard let exception = pendingException else { return nil }
        pendingException = nil
        // A global redeclaration is reported at entry, before anything runs, under the name of a parse error.
        let kind: ProgramFault.Kind = exception.objectForKeyedSubscript("name")?.toString() == "SyntaxError" ? .syntax : .runtime
        let line = exception.objectForKeyedSubscript("line").flatMap { $0.isNumber ? Int($0.toInt32()) : nil }
        return ProgramFault(kind: kind, message: Self.message(of: exception), line: line)
    }

    private func publish() {
        environment.ledger?.publish(marks: marks, directives: directives, shapes: shapeRequests, usesCardType: usesCardType, from: self)
    }

    /// `global.__helpiiCardType === true` (engine `usesCardType`, `global` being `globalThis`): only a boolean true counts.
    var usesCardType: Bool {
        guard let value = loaded?.context.globalObject.objectForKeyedSubscript("__helpiiCardType"), value.isBoolean else { return false }
        return value.toBool()
    }

    var marks: [Mark] { loaded?.bridge.canvas.marks ?? [] }
    var directives: [ProgramDirective] { loaded?.bridge.directives ?? [] }
    var shapeRequests: [ShapeRequest] { loaded?.bridge.shapeRequests ?? [] }
    var tickLog: [String] { loaded?.bridge.tickLog ?? [] }

    var output: ProgramOutput {
        guard let bridge = loaded?.bridge else { return ProgramOutput() }
        let marks = bridge.canvas.marks
        if paced.count < marks.count { paced += marks[paced.count...].map(PacedMarkMapping.pacedMark(for:)) }
        return ProgramOutput(marks: paced, says: bridge.canvas.says.map(PacedMarkMapping.say), warnings: bridge.warnings)
    }

    func tick3d(stage: String, ticks: [TickEntry], dt: Double?) -> [Float]? {
        let (_, bridge, runTick, _) = load()
        return bridge.runTicks(stage: stage, entries: ticks, dt: dt, nowMilliseconds: environment.nowMilliseconds) { id, t, step in
            _ = runTick.call(withArguments: [id, t, step])
            if let error = self.takeExceptionMessage() { throw ProgramBridge.Failure(description: error) }
        }
    }
}

public enum DrawingEngineLoad {
    public static let contextName = "Helpii drawing engine"

    public static func check(log: (String) -> Void) -> Bool { check(preludeSource: ProgramPrelude.source, log: log) }

    static func check(preludeSource: String, log: (String) -> Void) -> Bool {
        let scope = ProgramScope(
            environment: JSProgramEvaluator.Environment(config: CanvasConfig(width: 1280, height: 800)),
            machine: ProgramMachine(limits: ProgramLimits()))
        scope.preludeSource = preludeSource
        switch scope.tryLoad() {
        case .success:
            return true
        case .failure(let failure):
            if failure.message != nil || failure.stack != nil {
                log("native engine JavaScript error: \(failure.message ?? "?") \(failure.stack ?? "")")
            }
            log("native engine: failed to load")
            return false
        }
    }
}
