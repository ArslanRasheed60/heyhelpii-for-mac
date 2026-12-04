import Testing

@testable import DrawingPacing

@Suite("Statement ends")
struct StatementScannerTests {
    @Test(arguments: [
        ("step(1); say('a')\n", [8]),
        ("step(1); say('a')\nx", [8, 18]),
        ("line([[1,2],\n[3,4]])\ndot(1,2,3)\n;", [21, 32]),
        ("// note\ndot(1,2,3)\nz", [8, 19]),
        ("for (const a of range(2)) {\n dot(a,1,2)\n}\nz", [41]),
        ("if (a) {\n b()\n} else {\n c()\n}\nz", [29]),
        ("if (a) { b() } e", [14]),
        ("if (a) { b() } else { c() } z", [27]),
        ("const x = 1 +\n 2\nz", [17]),
        ("const y = foo\n  .bar()\nz", [23]),
        ("say('a;b\nc')\nz", [13]),
        ("say('open", []),
        ("`t\n`\nz", [5]),
        ("a()   \nb()", [7]),
        ("a();   b();   ", [4]),
        ("/* c;\n */ a()\nb", [14]),
        ("\n\n", []),
        ("a()\n\n\nb()\n", [4]),
        ("a()\n// c\nb", [9]),
        ("a() // c\nb", [9]),
        ("a()\n\n// c\n\nb()\nz", [4, 10, 15]),
        ("foo(\n)\n.bar()\nz", [14]),
        ("a()\n+b\nz", [7]),
        ("x = [1,\n2]\ny", [11]),
        ("const t = `a\nb`;\nz", [16]),
    ] as [(String, [Int])])
    func vectors(input: String, ends: [Int]) {
        #expect(StatementScanner.statementEnds(in: input) == ends)
    }

    @Test func scannerSequenceRetractsTheBoundary() {
        var scanner = StatementScanner()
        #expect(scanner.scan("if (a) { b() } e") == [14])
        #expect(scanner.scan("if (a) { b() } el") == [14])
        #expect(scanner.scan("if (a) { b() } else") == [])
        #expect(scanner.scan("if (a) { b() } else { c() }") == [])
        #expect(scanner.scan("if (a) { b() } else { c() }\nz") == [27])
    }

    @Test func aNewPrefixRescansFromTheStart() {
        var scanner = StatementScanner()
        #expect(scanner.scan("a()\nb()\nc") == [4, 8])
        #expect(scanner.scan("x()\ny") == [4])
    }

    @Test func offsetsAreUTF16Units() {
        // The emoji is two UTF-16 units, so the statement ends one later than its character count.
        #expect(StatementScanner.statementEnds(in: "say('😀')\nz") == [10])
    }

    /// The incremental scanner must equal a full rescan over every prefix.
    @Test func incrementalEqualsFullRescan() {
        let pieces = ["a()", ";", "\n", " ", "\t", "}", "{", "(", ")", "[", "]", "'", "\"", "`", "\\", "//c", "/*", "*/", " else ", "e", "+", ".", ",", "x = 1", "b"]
        var random = SplitMix64(seed: 7)
        for _ in 0..<1500 {
            var scanner = StatementScanner()
            var code = ""
            for _ in 0..<Int.random(in: 1...30, using: &random) {
                code += pieces[Int.random(in: 0..<pieces.count, using: &random)]
                let scanned = scanner.scan(code)
                #expect(scanned == StatementScanner.statementEnds(in: code), "\(code)")
            }
        }
    }
}
