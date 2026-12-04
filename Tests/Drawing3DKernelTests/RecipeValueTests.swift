import Foundation
import Testing
@testable import Drawing3DKernel

@Suite struct RecipeValueTests {
    @Test func canonicalSortsKeysAndRoundsToFourDecimals() {
        let value: RecipeValue = ["b": 1.23456, "a": [1, 2.00004], "c": ["z": true, "y": "x"]]
        #expect(value.canonicalJSON == #"{"a":[1,2],"b":1.2346,"c":{"y":"x","z":true}}"#)
    }

    @Test func nonFiniteAndNullVanishFromObjectsAndBecomeNullInArrays() {
        let value: RecipeValue = ["gone": .number(.nan), "also": .number(.infinity), "null": nil,
                                  "list": [1, .number(.nan), nil, "s"]]
        #expect(value.canonicalJSON == #"{"list":[1,null,null,"s"]}"#)
    }

    @Test func numbersPrintAsJavaScriptDoes() {
        #expect(jsNumberString(1) == "1")
        #expect(jsNumberString(0.5) == "0.5")
        #expect(jsNumberString(-0.0) == "0")
        #expect(jsNumberString(100) == "100")
        #expect(jsNumberString(1e21) == "1e+21")
        #expect(jsNumberString(1e20) == "100000000000000000000")
        #expect(jsNumberString(1.5e-7) == "1.5e-7")
        #expect(jsNumberString(0.000001) == "0.000001")
        #expect(jsNumberString(123456.789) == "123456.789")
        #expect(jsNumberString(-2.25) == "-2.25")
        #expect(jsNumberString(.nan) == "NaN")
        #expect(jsNumberString(.infinity) == "Infinity")
    }

    @Test func roundingIsMathRound() {
        #expect(jsRound(2.5) == 3)
        #expect(jsRound(-2.5) == -2)
        #expect(jsRound(2.4) == 2)
        #expect(jsRound(0.49999999999999994) == 0)
        #expect(round3(1.23456) == 1.235)
        #expect(round3(-1.2345) == -1.234)
    }

    @Test func numericKeysEnumerateFirstAsInJavaScript() {
        let value: RecipeValue = ["b": 1, "10": 2, "9": 3, "a": 4]
        #expect(value.canonicalJSON == #"{"9":3,"10":2,"a":4,"b":1}"#)
    }

    @Test func stringsEscapeAsJSONStringifyDoes() {
        let value: RecipeValue = ["q": "a\"b\\c\n\t\u{01}é"]
        #expect(value.canonicalJSON == "{\"q\":\"a\\\"b\\\\c\\n\\t\\u0001é\"}")
    }

    @Test func jsonRoundTrips() throws {
        let text = #"{"a":[1,2.5,-3e2,true,false,null,"s\né"],"b":{"c":[]}}"#
        let value = try RecipeValue(parsingJSON: text)
        #expect(value["b"]?["c"] == .array([]))
        #expect(value["a"]?.arrayValue?[2] == -300)
        #expect(value["a"]?.arrayValue?[6] == "s\né")
    }

    @Test func jsonRejectsMalformedText() {
        for text in ["", "{", "[1,]", "{\"a\":}", "01", "1.", "tru", "\"\u{01}\"", "[1] x"] {
            #expect(throws: RecipeJSONError.self) { _ = try RecipeValue(parsingJSON: text) }
        }
    }

    @Test func jsonSurrogatePairsDecode() throws {
        #expect(try RecipeValue(parsingJSON: #""😀""#) == "😀")
    }

    @Test func vector3TakesTheFirstThreeFiniteNumbers() {
        // engine v3: only the first three entries are looked at.
        let longer: RecipeValue = [1, 2, 3, "x"]
        #expect(longer.vector3 == SIMD3(1, 2, 3))
        let string: RecipeValue = [1, "2", 3]
        #expect(string.vector3 == nil)
        let short: RecipeValue = [1, 2]
        #expect(short.vector3 == nil)
        #expect(RecipeValue.number(.nan).vector3 == nil)
    }

    @Test func kernelVectorsHaveTheirOwnRules() {
        // Kernel vec3: every element must be a finite number.
        let longer: RecipeValue = [1, 2, 3, "x"]
        #expect(strictVector3(longer) == nil)
        #expect(strictVector3([1, 2, 3, 4]) == SIMD3(1, 2, 3))
        // Kernel vec2: the first two pass global isFinite, so strings and null coerce.
        #expect(coercedVector2(["1.5", "2"]) == SIMD2(1.5, 2))
        #expect(coercedVector2([nil, true]) == SIMD2(0, 1))
        #expect(coercedVector2(["x", 1]) == nil)
        #expect(coercedVector2([1]) == nil)
    }

    @Test func numAndPosDoNotCoerceStrings() {
        let recipe = PartRecipe(fields: ["a": "3", "b": 3, "c": 0])
        #expect(recipe.number("a", 7) == 7)
        #expect(recipe.number("b", 7) == 3)
        #expect(recipe.positive("c", 7) == 1e-4)
        #expect(recipe.positive("missing", 7) == 7)
    }

    @Test func axisNames() {
        #expect(namedAxis("x") == SIMD3(1, 0, 0))
        #expect(namedAxis(" - Z ") == SIMD3(0, 0, -1))
        #expect(namedAxis("+y") == SIMD3(0, 1, 0))
        #expect(namedAxis("xy") == nil)
        #expect(namedAxis("") == nil)
        #expect(namedAxis("--x") == nil)
    }

    @Test func javaScriptConversions() {
        #expect(RecipeValue.string(" 12 ").jsNumber == 12)
        #expect(RecipeValue.string("").jsNumber == 0)
        #expect(RecipeValue.string("0x10").jsNumber == 16)
        #expect(RecipeValue.string("1e3").jsNumber == 1000)
        #expect(RecipeValue.string("1e").jsNumber.isNaN)
        #expect(RecipeValue.string("abc").jsNumber.isNaN)
        #expect(RecipeValue.bool(true).jsNumber == 1)
        #expect(RecipeValue.null.jsNumber == 0)
        #expect(([5] as RecipeValue).jsNumber == 5)
        #expect(([1, 2] as RecipeValue).jsNumber.isNaN)
        #expect(RecipeValue.number(1.5).jsString == "1.5")
        #expect(RecipeValue.bool(false).jsString == "false")
        #expect(([1, nil, "x"] as RecipeValue).jsString == "1,,x")
    }

    @Test func truthiness() {
        #expect(!RecipeValue.string("").isTruthy)
        #expect(RecipeValue.string("0").isTruthy)
        #expect(!RecipeValue.number(0).isTruthy)
        #expect(!RecipeValue.number(.nan).isTruthy)
        #expect(RecipeValue.array([]).isTruthy)
        #expect(!RecipeValue.null.isTruthy)
    }

    @Test func trimAndSliceFollowJavaScript() {
        #expect(jsTrimmed("\u{FEFF} \t a b\u{00A0}\n") == "a b")
        #expect(jsPrefix("abcdef", 3) == "abc")
        #expect(jsPrefix("ab", 3) == "ab")
        #expect(jsPrefix("😀😀", 2) == "😀")
    }
}
