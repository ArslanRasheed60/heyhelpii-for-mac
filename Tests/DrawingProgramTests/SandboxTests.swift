import DrawingMarks
import DrawingPacing
import Foundation
import Testing
@testable import DrawingProgram

@Suite struct Sandbox {
    @Test func nothingReachesOutOrWaits() {
        let names = ["fetch", "XMLHttpRequest", "WebSocket", "setTimeout", "setInterval", "requestAnimationFrame", "importScripts", "require", "process", "WebAssembly",
                     "SharedArrayBuffer", "Atomics", "queueMicrotask", "document", "window", "navigator", "localStorage", "__native", "native", "ask"]
        let list = names.map { "'\($0)'" }.joined(separator: ",")
        #expect(value("", "[\(list)].filter(n => typeof globalThis[n] !== 'undefined')") == [])
    }

    @Test func dynamicImportCannotLoadAFile() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let module = directory.appendingPathComponent("m.js")
        try "globalThis.imported = true".write(to: module, atomically: true, encoding: .utf8)
        let r = run("try { import('\(module.absoluteString)').then(() => dot(1,1,1), () => {}) } catch (e) {}\n")
        #expect(!r.marks.contains { $0.kind == .dot })
        #expect(value("try { import('\(module.absoluteString)') } catch (e) {}", "typeof imported") == "undefined")
    }

    @Test func consoleIsAQuietNoOp() {
        #expect(run("console.log('x'); dot(1,1,1)\n").marks.count == 1)
    }

    @Test func theMarkBudgetStopsTheProgramAtTheLimit() {
        let r = run("for (let i = 0; i < 2500; i++) dot(i, 0, 1)\nsay('never')\n")
        #expect(r.marks.count == 2000)
        #expect(r.error?.contains("too many marks (the limit is 2000)") == true)
        #expect(r.error?.hasSuffix("(kept the 2000 marks before it)") == true)
        #expect(r.paced.says.isEmpty)
    }

    @Test func warningsAreDistinctAndLimitedTo40() {
        var code = ""
        for i in 0..<50 { code += "const g\(i) = graph(1,1,9,9); g\(i).plot(3);\n" }
        code += "erase(''); erase('');\n"
        let r = run(code)
        #expect(r.paced.warnings.filter { $0.contains("plot()") }.count == 1)
        #expect(r.paced.warnings.count <= 40)
    }

    @Test func aRunawayLoopIsStoppedAndCannotCatchIt() throws {
        try #require(ProgramMachine.isLimitAvailable)
        let limits = ProgramLimits(executionSeconds: 0.2)
        let started = Date()
        let r = run("dot(1,1,1)\ntry { while (true) {} } catch (e) { dot(2,2,2) }\ndot(3,3,3)\n", limits: limits)
        #expect(Date().timeIntervalSince(started) < 5)
        #expect(r.marks.count == 1)
        #expect(r.error?.contains("the program ran too long") == true)
    }

    @Test func aRunawayCallbackIsStopped() throws {
        try #require(ProgramMachine.isLimitAvailable)
        let limits = ProgramLimits(executionSeconds: 0.2)
        let r = run("const f = figure(10,10,100,100)\nf.group(() => { while (true) {} })\n", limits: limits)
        #expect(r.error?.contains("ran too long") == true)
        let microtasks = run("(function again() { Promise.resolve().then(again) })()\ndot(1,1,1)\n", limits: limits)
        #expect(microtasks.marks.count <= 1)
    }

    @Test func eachScopeStartsEmpty() {
        let environment = JSProgramEvaluator.Environment(config: canvas)
        var first = JSProgramEvaluator(environment: environment).makeFresh()
        let a = first.evaluate("var kept = 1; dot(1,1,1)", statementStarts: [0])
        #expect(a == nil)
        var second = first.makeFresh()
        let b = second.evaluate("dot(typeof kept === 'undefined' ? 7 : 0, 0, 1)", statementStarts: [0])
        #expect(b == nil)
        #expect(second.output.marks.count == 1)
        #expect(second.output.marks[0].at == CanvasPoint(7, 0))
    }
}

@Suite struct SourceRewrite {
    @Test func topLevelDeclarationsBecomeVarAndAHelperCanShadow() {
        let r = run("""
        const a = 1
        let b = 2
        const a2 = a + b
        const a = 5
        function label(x, y) { dot(x, y, a) }
        label(1, 2)

        """)
        #expect(r.error == nil)
        #expect(r.marks.count == 1)
        #expect(r.marks[0].r == 5)
    }

    @Test func aHelperLikeACallDoesNotHoistOverEarlierUses() {
        let r = run("label(100, 100, 'real')\nfunction label(x, y) { dot(x, y, 1) }\nlabel(1, 2)\n")
        #expect(r.error == nil)
        #expect(r.marks.last?.kind == .dot)
        #expect(r.marks.first?.kind != .dot)
    }

    @Test func commentsBeforeAStatementDoNotDoubleRewrite() {
        let starts = [0, 5, 10]
        let out = ProgramSource.rewrite("/*a*/\n/*b*/\nconst x = 1", starts: starts, apiNames: [])
        #expect(out == "/*a*/\n/*b*/\nvar   x = 1")
    }

    @Test func nestedDeclarationsAreLeftAlone() {
        let out = ProgramSource.rewrite("for (let i = 0; i < 1; i++) { let j = i }", starts: [0], apiNames: [])
        #expect(out == "for (let i = 0; i < 1; i++) { let j = i }")
    }

    @Test func aPartAssignedToAVariableIsNamedButAnArrowIsNot() {
        let out = ProgramSource.rewrite("const piston = f.cyl({})", starts: [0], apiNames: [])
        #expect(out == "__name3d(\"piston\");var   piston = f.cyl({})")
        #expect(ProgramSource.rewrite("const a = f.arrow([])", starts: [0], apiNames: []) == "var   a = f.arrow([])")
    }

    @Test func theRewriteCountsUTF16() {
        let out = ProgramSource.rewrite("say('😀');\nconst x = 1", starts: [0, 10], apiNames: [])
        #expect(out == "say('😀');\nvar   x = 1")
    }
}

@Suite struct Wire {
    @Test func parsesKeepingOrderAndNonFiniteNumbers() throws {
        let v = try ProgramWire.parse(#"{"z":1,"a":[NaN,Infinity,-Infinity,null,true,false,"x\né😀"],"m":-1.5e2}"#)
        let o = try #require(v.asObject)
        #expect(o.fields.map(\.key) == ["z", "a", "m"])
        let a = try #require(o["a"]?.asArray)
        #expect(a[0].asNumber?.isNaN == true)
        #expect(a[1] == .number(.infinity))
        #expect(a[2] == .number(-.infinity))
        #expect(a[6] == "x\né😀")
        #expect(o["m"] == -150)
    }

    @Test func rejectsTrash() {
        #expect(throws: (any Error).self) { try ProgramWire.parse("[1,") }
        #expect(throws: (any Error).self) { try ProgramWire.parse("{1:2}") }
        #expect(throws: (any Error).self) { try ProgramWire.parse("1 2") }
    }
}
