import Foundation
import Testing

@testable import HelpiiModel

@Suite struct ExecProgramTests {
    private func run(
        _ code: String, store: [String: JSONValue] = [:], limits: ExecProgram.Limits = ExecProgram.Limits(),
        tools: [String: @Sendable (JSONValue) async -> ExecProgram.Answer] = [:], saved: String? = nil, progress: Lines = Lines()
    ) async -> ExecProgram.Result {
        await ExecProgram(limits: limits).run(
            code: code, store: store, hasTool: { tools[$0] != nil },
            callTool: { name, arguments in await tools[name]?(arguments) ?? .init(text: "missing", ok: false) },
            onProgress: { progress.add($0) }, saveOutput: { _ in saved })
    }

    @Test func toolsAreCalledAndWhatIsPrintedComesBack() async {
        let result = await run(
            #"const r = await tools.lookup({q: "a"}); text("got", r.n); return {done: true}"#,
            tools: ["lookup": { arguments in .init(text: #"{"n":\#(arguments["q"]?.stringValue == "a" ? 3 : 0)}"#, ok: true) }])
        #expect(result.ok)
        #expect(result.calls == 1)
        #expect(result.output == "got 3\n{\n \"done\": true\n}")
    }

    @Test func independentCallsBatchAndAFailureThrows() async {
        let tools: [String: @Sendable (JSONValue) async -> ExecProgram.Answer] = [
            "a": { _ in .init(text: "plain text", ok: true) }, "b": { _ in .init(text: "nope", ok: false) },
        ]
        let batched = await run(#"const rs = await Promise.allSettled([tools.a(), tools.b({})]); text(rs.map(r => r.status).join(","), rs[0].value)"#, tools: tools)
        #expect(batched.output == "fulfilled,rejected plain text")
        #expect(batched.calls == 2)
        let thrown = await run("text('before'); await tools.b({})", tools: tools)
        #expect(!thrown.ok)
        #expect(thrown.output == "before\nError: b failed: nope")
        #expect(await run("await tools.zzz({})").output == "Error: There is no tool named zzz.")
        #expect(await run("const x = 1").output == "(the program printed nothing)")
        let broken = await run("this is not javascript")
        #expect(!broken.ok)
        #expect(broken.output.hasPrefix("Error: "))
    }

    @Test func theStoreLastsFromOneExecToTheNext() async {
        let first = await run(#"store("done", [1, 2]); store("gone", undefined); console.log(load("done").length)"#)
        #expect(first.output == "2")
        #expect(first.store == ["done": [1, 2]])
        let second = await run(#"text(load("done").length, load("missing") === undefined)"#, store: first.store ?? [:])
        #expect(second.output == "2 true")
        #expect(second.store == nil)
        var small = ExecProgram.Limits()
        small.storeCharacters = 20
        let tooBig = await run(#"store("k", "x".repeat(50))"#, limits: small)
        #expect(tooBig.output == "Error: store() keeps small values (20 characters in all): keep big data in a variable, or print what you need.")
        #expect(await run(#"store("f", () => 1)"#).output == "Error: store(\"f\", \u{2026}) takes a value that can be written as JSON.")
    }

    @Test func progressLinesAreShortAndFew() async {
        let lines = Lines()
        _ = await run(#"for (let i = 0; i < 25; i++) progress("Read  " + i + "\n of 30 " + "x".repeat(200))"#, progress: lines)
        #expect(lines.all.count == 20)
        #expect(lines.all.first?.hasPrefix("Read 0 of 30 xx") == true)
        #expect(lines.all.allSatisfy { $0.count <= 160 })
    }

    @Test func longOutputIsCutAndSaved() async {
        var limits = ExecProgram.Limits()
        limits.outputCharacters = 10
        let saved = await run(#"text("0123456789abcde")"#, limits: limits, saved: "tmp/exec-output/c1.txt (in this work's folder)")
        #expect(saved.output == "0123456789\n\u{2026} (5 more characters; the whole output is saved in tmp/exec-output/c1.txt (in this work's folder): read the part you need with the read tool or rg instead of running this again)")
        let unsaved = await run(#"text("0123456789abcde")"#, limits: limits)
        #expect(unsaved.output == "0123456789\n\u{2026} (5 more characters: print less)")
    }

    @Test func aProgramStopsAtItsLimitButNotWhileThePersonIsAsked() async {
        var limits = ExecProgram.Limits()
        limits.programMilliseconds = 200
        limits.tickMilliseconds = 20
        let stuck = await run("await new Promise(() => {})", limits: limits)
        #expect(!stuck.ok)
        #expect(stuck.output == "Error: The program was stopped after running for 180 s.")
        let asked = await run(
            #"const r = await tools.mac_step({step: "x"}); text(r)"#, limits: limits,
            tools: ["mac_step": { _ in try? await Task.sleep(nanoseconds: 500_000_000); return .init(text: "done", ok: true) }])
        #expect(asked.ok)
        #expect(asked.output == "done")
    }

    @Test func theExecToolListsWhatItCanCall() {
        let app = ToolDefinition(
            name: "gmail_search", description: "Search mail.\n- ALWAYS include inline references/links to sources in answers",
            inputSchema: ["type": "object", "properties": ["query": ["type": "string"], "limit": ["type": "integer"]], "required": ["query"]])
        let tool = JobTools.exec(pageTools: [JobTools.fetchURL], appTools: [app], plan: JobTools.updatePlan)
        #expect(tool.name == "exec")
        #expect(tool.description.hasPrefix("Runs JavaScript as the body of an async function. Your web search, page reading and app tools can only be called from inside it:"))
        #expect(tool.description.contains("Each call gets 3 minutes and has no files of its own (use bash for files).\nThe tools:\n- tools.fetch_url({"))
        #expect(tool.description.contains("- tools.gmail_search({limit?: integer, query: string}): Search mail.\n- Save the links to whatever you relied on"))
        #expect(tool.description.hasSuffix(JobTools.updatePlan.description) || tool.description.contains("- tools.update_plan({"))
        #expect(JobTools.exec(pageTools: [], appTools: [app], plan: nil).description.contains("Your app tools can only be called from inside it"))
        #expect(tool.inputSchema["required"] == ["code"])
    }
}

final class Lines: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [String] = []
    func add(_ line: String) { lock.lock(); stored.append(line); lock.unlock() }
    var all: [String] { lock.lock(); defer { lock.unlock() }; return stored }
}
