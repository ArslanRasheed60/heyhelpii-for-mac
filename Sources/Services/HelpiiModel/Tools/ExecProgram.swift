import Foundation
import JavaScriptCore

/// The body runs as an async function with `tools`, `text`, `progress`, `store`, `load` and a `console` that prints;
/// `process`, `require`, `Bun` and `globalThis` are shadowed. `await tools.NAME(args)` returns the tool's result,
/// parsed when it is JSON, and throws when the call fails. A program gets 180 s, not counting time a user-waiting tool
/// (`mac_step`) is in flight. What it prints, or returns, comes back, up to 40,000 characters; past that the whole
/// output (its first 20,000,000 characters) is saved to a file and the start comes back with the path. The job's store
/// holds small JSON values (100,000 characters in all) from one exec to the next. Programs run in JavaScriptCore.
public final class ExecProgram: @unchecked Sendable {
    public struct Answer: Sendable, Equatable {
        public var text: String
        public var ok: Bool

        public init(text: String, ok: Bool) {
            self.text = text
            self.ok = ok
        }
    }

    public struct Result: Sendable, Equatable {
        public var output: String
        public var ok: Bool
        public var calls: Int
        /// The store after the program, when it changed.
        public var store: [String: JSONValue]?
    }

    public struct Limits: Sendable {
        /// `180000` ms, counted in ticks while no user-waiting tool runs.
        public var programMilliseconds: Int = 180_000
        public var tickMilliseconds: Int = 1000
        public var outputCharacters = 40_000
        public var savedCharacters = 20_000_000
        public var storeCharacters = 100_000

        public init() {}
    }

    /// Tools whose time is the person's, not the program's.
    public static let userWaitTools: Set<String> = ["mac_step"]

    private let limits: Limits
    private let queue = DispatchQueue(label: "heyhelpii.job.exec")

    public init(limits: Limits = Limits()) {
        self.limits = limits
    }

    /// Runs `code`. `callTool` runs one tool and gives its text and whether it succeeded; `saveOutput` writes the whole output and
    /// gives where (or nil); `onProgress` gets each progress line.
    public func run(
        code: String, store: [String: JSONValue] = [:], hasTool: @escaping @Sendable (String) -> Bool,
        callTool: @escaping @Sendable (String, JSONValue) async -> Answer,
        onProgress: @escaping @Sendable (String) -> Void = { _ in },
        saveOutput: @escaping @Sendable (String) async -> String? = { _ in nil }
    ) async -> Result {
        await withCheckedContinuation { (continuation: CheckedContinuation<Result, Never>) in
            queue.async { [self] in
                start(code: code, store: store, hasTool: hasTool, callTool: callTool, onProgress: onProgress, saveOutput: saveOutput) {
                    continuation.resume(returning: $0)
                }
            }
        }
    }

    // MARK: Runtime (on `queue`)

    private final class Session: @unchecked Sendable {
        var context: JSContext!
        var timeout: JSValue?
        var finished = false
        var ticks = 0
        var timer: DispatchSourceTimer?
    }

    private func start(
        code: String, store: [String: JSONValue], hasTool: @escaping @Sendable (String) -> Bool,
        callTool: @escaping @Sendable (String, JSONValue) async -> Answer, onProgress: @escaping @Sendable (String) -> Void,
        saveOutput: @escaping @Sendable (String) async -> String?, done: @escaping (Result) -> Void
    ) {
        let session = Session()
        let machine = JSVirtualMachine()!
        let context = JSContext(virtualMachine: machine)!
        session.context = context
        // A program that never yields cannot be raced; the engine's own limit stops it at the same 180 s.
        Self.setExecutionLimit(Double(limits.programMilliseconds) / 1000, context: context)
        let queue = self.queue

        let complete: (Result) -> Void = { result in
            guard !session.finished else { return }
            session.finished = true
            session.timer?.cancel()
            done(result)
        }
        // After every entry into the program: an exception here is the engine stopping it (async errors are rejections).
        let entered: () -> Void = {
            guard !session.finished, let exception = context.exception else { return }
            context.exception = nil
            let text = exception.toString() ?? ""
            let message = text.contains("terminated") ? "The program was stopped after running for 180 s." : text
            complete(Result(output: "Error: \(message)", ok: false, calls: 0, store: nil))
        }

        let has: @convention(block) (String) -> Bool = { hasTool($0) }
        let call: @convention(block) (String, String) -> JSValue = { name, argumentsJSON in
            JSValue(newPromiseIn: JSContext.current()) { resolve, _ in
                let arguments = (try? JSONValue.parse(Data(argumentsJSON.utf8))) ?? .object([:])
                Task {
                    let answer = await callTool(name, arguments)
                    queue.async {
                        guard !session.finished else { return }
                        _ = resolve?.call(withArguments: [["text": answer.text, "ok": answer.ok]])
                        entered()
                    }
                }
            }
        }
        let progress: @convention(block) (String) -> Void = { onProgress($0) }
        let save: @convention(block) (String) -> JSValue = { text in
            JSValue(newPromiseIn: JSContext.current()) { resolve, _ in
                Task {
                    let path = await saveOutput(text)
                    queue.async {
                        guard !session.finished else { return }
                        _ = resolve?.call(withArguments: [path.map { $0 as Any } ?? NSNull()])
                        entered()
                    }
                }
            }
        }
        let armTimeout: @convention(block) (JSValue) -> Void = { reject in session.timeout = reject }
        let finish: @convention(block) (JSValue) -> Void = { value in
            let object = value.toDictionary() ?? [:]
            var result = Result(
                output: object["output"] as? String ?? "(the program printed nothing)", ok: object["ok"] as? Bool ?? false,
                calls: (object["calls"] as? NSNumber)?.intValue ?? 0, store: nil)
            if let storeJSON = object["store"] as? String, case .object(let fields)? = try? JSONValue.parse(Data(storeJSON.utf8)) {
                result.store = fields
            }
            complete(result)
        }
        let native = JSValue(newObjectIn: context)!
        native.setObject(has, forKeyedSubscript: "has" as NSString)
        native.setObject(call, forKeyedSubscript: "call" as NSString)
        native.setObject(progress, forKeyedSubscript: "progress" as NSString)
        native.setObject(save, forKeyedSubscript: "save" as NSString)
        native.setObject(armTimeout, forKeyedSubscript: "armTimeout" as NSString)
        native.setObject(finish, forKeyedSubscript: "finish" as NSString)
        native.setObject(Array(Self.userWaitTools), forKeyedSubscript: "userWait" as NSString)
        native.setObject(limits.outputCharacters, forKeyedSubscript: "outputLimit" as NSString)
        native.setObject(limits.savedCharacters, forKeyedSubscript: "savedLimit" as NSString)
        native.setObject(limits.storeCharacters, forKeyedSubscript: "storeLimit" as NSString)

        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + .milliseconds(limits.tickMilliseconds), repeating: .milliseconds(limits.tickMilliseconds))
        let programMs = limits.programMilliseconds, tick = limits.tickMilliseconds
        timer.setEventHandler {
            guard !session.finished else { return }
            if context.objectForKeyedSubscript("__execBusy")?.toBool() == true { return }
            session.ticks += tick
            guard session.ticks >= programMs, let reject = session.timeout else { return }
            session.timeout = nil
            _ = reject.call(withArguments: [context.evaluateScript("new Error('The program was stopped after running for 180 s.')") as Any])
            entered()
        }
        session.timer = timer
        timer.resume()

        let storeJSON = String(decoding: (try? JSONValue.object(store).encodedData()) ?? Data("{}".utf8), as: UTF8.self)
        let runner = context.evaluateScript(Self.runtime)
        _ = runner?.call(withArguments: [native, code, storeJSON])
        entered()
    }

    private static func setExecutionLimit(_ seconds: Double, context: JSContext) {
        typealias SetLimit = @convention(c) (JSContextGroupRef?, Double, UnsafeRawPointer?, UnsafeMutableRawPointer?) -> Void
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "JSContextGroupSetExecutionTimeLimit") else { return }
        unsafeBitCast(symbol, to: SetLimit.self)(JSContextGetGroup(context.jsGlobalContextRef), seconds, nil, nil)
    }

    /// Runs one program. `native` is the app: has, call, progress, save, armTimeout, finish and the limits.
    static let runtime = #"""
    (function (native, code, storeJSON) {
      var ap = function (A) { if (typeof A === "string") return A; try { return JSON.stringify(A, null, 1); } catch (e) { return String(A); } };
      var HI = new Set(native.userWait);
      var i = [], o = 0;
      var a = function () { var y = Array.prototype.slice.call(arguments); var W = y.map(ap).join(" "); if (o < native.savedLimit) i.push(W); o += W.length + 1; };
      var j = Object.assign({}, JSON.parse(storeJSON)), c = false;
      var l = function (y, W) {
        var L = String(y), M = Object.assign({}, j);
        if (W === undefined) delete M[L];
        else {
          var D;
          try { D = JSON.stringify(W); } catch (e) { D = undefined; }
          if (D === undefined) throw Error("store(\"" + L + "\", …) takes a value that can be written as JSON.");
          M[L] = JSON.parse(D);
        }
        if (JSON.stringify(M).length > native.storeLimit) throw Error("store() keeps small values (" + native.storeLimit.toLocaleString("en-US") + " characters in all): keep big data in a variable, or print what you need.");
        j = M; c = true;
      };
      var u = function (y) { var W = String(y); return Object.prototype.hasOwnProperty.call(j, W) ? JSON.parse(JSON.stringify(j[W])) : undefined; };
      var m = 0, f = 0;
      globalThis.__execBusy = false;
      var B = new Proxy({}, { get: function (y, W) {
        if (typeof W !== "string" || W === "then") return undefined;
        if (W === "toString" || W === "valueOf" || W === "toLocaleString") return function () { return "[tools: call await tools.NAME(args)]"; };
        if (W in Object.prototype || W === "toJSON" || W === "inspect" || W === "constructor") return undefined;
        return function (L) {
          if (L === undefined) L = {};
          var M = (async function () {
            if (!native.has(W)) throw Error("There is no tool named " + W + ".");
            m++;
            var D = HI.has(W);
            if (D && f++ === 0) globalThis.__execBusy = true;
            var AA;
            try { AA = await native.call(W, JSON.stringify(L) || "{}"); }
            finally { if (D && --f === 0) globalThis.__execBusy = false; }
            if (!AA.ok) throw Error(W + " failed: " + String(AA.text).slice(0, 2000));
            try { return JSON.parse(AA.text); } catch (e) { return AA.text; }
          })();
          M.catch(function () {});
          return M;
        };
      } });
      var q = (async function () {}).constructor;
      var T, O = null;
      var L2 = 0;
      var progress = function (AA) { var oA = String(AA == null ? "" : AA).replace(/\s+/g, " ").trim().slice(0, 160); if (oA && L2++ < 20) { try { native.progress(oA); } catch (e) {} } };
      var W2 = { log: a, info: a, warn: a, error: a };
      (async function () {
        try {
          var y = new q("tools", "text", "progress", "store", "load", "console", "process", "require", "Bun", "globalThis", "'use strict';\n" + code);
          T = await Promise.race([y(B, a, progress, l, u, W2, undefined, undefined, undefined, undefined), new Promise(function (_, reject) { native.armTimeout(reject); })]);
        } catch (e) { O = (e && e.message) || String(e); }
        var v = i.join("\n");
        if (T !== undefined && !O) v += (v ? "\n" : "") + ap(T);
        if (v.length > native.outputLimit) {
          var saved = null;
          try { saved = await native.save(v.slice(0, native.savedLimit)); } catch (e) { saved = null; }
          var W = v.length - native.outputLimit;
          var L = saved ? "; the whole output" + (o > native.savedLimit ? " (its first " + native.savedLimit.toLocaleString("en-US") + " characters)" : "") + " is saved in " + saved + ": read the part you need with the read tool or rg instead of running this again" : ": print less";
          v = v.slice(0, native.outputLimit) + "\n… (" + W.toLocaleString("en-US") + " more characters" + L + ")";
        }
        if (O) v = (v ? v + "\n" : "") + "Error: " + O;
        var result = { output: v || "(the program printed nothing)", ok: !O, calls: m };
        if (c) result.store = JSON.stringify(j);
        native.finish(result);
      })();
    })
    """#
}

extension JobTools {
    /// The `exec` tool, its description listing every tool the program can call (`tools.NAME({arg: type, optional?: type})`
    /// and the tool's own description), page reading first, then the device tool, then the plan.
    public static func exec(pageTools: [ToolDefinition], appTools: [ToolDefinition], plan: ToolDefinition?) -> ToolDefinition {
        let listed = pageTools + appTools + (plan.map { [$0] } ?? [])
        let lines = listed.map { tool -> String in
            let properties = tool.inputSchema["properties"]?.objectValue ?? [:]
            let required = Set((tool.inputSchema["required"]?.arrayValue ?? []).compactMap(\.stringValue))
            let arguments = properties.keys.sorted { lhs, rhs in
                Self.propertyOrder(tool.inputSchema, lhs) < Self.propertyOrder(tool.inputSchema, rhs)
            }.map { name in
                "\(name)\(required.contains(name) ? "" : "?"): \(properties[name]?["type"]?.stringValue ?? "any")"
            }.joined(separator: ", ")
            return "- tools.\(tool.name)({\(arguments)}): \(execDescriptionRewrite(tool.description))"
        }.joined(separator: "\n")
        let web = pageTools.isEmpty ? "" : "web search, page reading and "
        let description = "Runs JavaScript as the body of an async function. Your \(web)app tools can only be called from inside it: `await tools.NAME(args)` gives back the tool's result (parsed if it's JSON, otherwise text) and throws when the call fails. Put independent searches and reads in a single exec with `await Promise.allSettled` (several queries, pages or emails at once), and run actions whose order matters one after another. You only get back what you print with text(...) or return (roughly 10,000 tokens; beyond that the full output goes to a file and you receive its beginning and the path), so print just what you need for the next decision: the facts and where they came from, not entire pages. store(key, value) saves a small value (ids, a list of finished items, a count) for later execs in this job, and load(key) reads it back; both survive for the whole job, even after the conversation is compacted. progress(\"Read 12 of 30\") shows the user a short status line while it runs. Start another exec when you need to see results before choosing the next step. Each call gets 3 minutes and has no files of its own (use bash for files).\nThe tools:\n\(lines)"
        return ToolDefinition(
            name: execName, description: description,
            inputSchema: [
                "type": "object", "required": ["code"],
                "properties": ["code": ["type": "string", "description": "Code for the body of an async function; call tools.NAME(args) and print with text(...)."]],
            ])
    }

    public static let execName = "exec"

    /// A tool description's line asking for inline source links becomes the report's Sources section.
    static func execDescriptionRewrite(_ text: String) -> String {
        let pattern = #"(?im)^[ \t]*-[ \t]*ALWAYS include inline references/links to sources[^\n]*$"#
        guard let expression = try? NSRegularExpression(pattern: pattern) else { return text }
        let range = NSRange(text.startIndex..., in: text)
        guard let match = expression.firstMatch(in: text, range: range), let found = Range(match.range, in: text) else { return text }
        return text.replacingCharacters(
            in: found,
            with: "- Save the links to whatever you relied on (a thread, a document: its link, never a bare id) for your report; they belong in its Sources section, not inline beside the text.")
    }

    /// JSON object key order is lost in `JSONValue`; the schema's own `x-order`, else alphabetical, keeps the listing stable.
    private static func propertyOrder(_ schema: JSONValue, _ name: String) -> String {
        let order = schema["x-order"]?.arrayValue?.compactMap(\.stringValue) ?? []
        if let index = order.firstIndex(of: name) { return String(format: "%04d", index) }
        return "9999" + name
    }
}
