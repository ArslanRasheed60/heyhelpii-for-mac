import Testing
@testable import VoiceKit

@Suite struct EarsLanguageTests {
    @Test func strayScriptAtTheEdgesIsDropped() {
        let heard = EarsLanguage.filter("안녕 open settings 你好", languages: ["en-US"])
        #expect(heard.text == "open settings")
        #expect(heard.dropped == .edges)
        #expect(EarsLanguage.logLine(.edges) == "ears: removed words written in a script the user doesn't read (the edges)")
    }

    @Test func aPressInAnotherScriptEntirelyIsNothingHeard() {
        let heard = EarsLanguage.filter("ご視聴ありがとう", languages: ["en"])
        #expect(heard.text.isEmpty)
        #expect(heard.dropped == .wholePress)
        // 14 kana and Han letters weigh 7, over the limit of 6: kept as heard.
        #expect(EarsLanguage.filter("ご視聴ありがとうございました", languages: ["en"]).dropped == nil)
    }

    @Test func theirOwnScriptsAndLatinStay() {
        #expect(EarsLanguage.filter("سیٹنگز کھولو", languages: ["ur"]).dropped == nil)
        #expect(EarsLanguage.filter("Settings کھولو", languages: ["ur"]).dropped == nil)
        #expect(EarsLanguage.filter("設定を開いて", languages: ["ja"]).dropped == nil)
        #expect(EarsLanguage.filter("open 설정 now", languages: ["en"]).dropped == nil)  // a word between kept ones stays
        #expect(EarsLanguage.filter("123 open it", languages: ["en"]).dropped == nil)
        #expect(EarsLanguage.filter("ご視聴 open it", languages: []).dropped == nil)  // nothing to judge by
    }

    @Test func languagesMapToTheirScripts() {
        #expect(EarsLanguage.scripts(forLanguage: "en-US") == [.latin])
        #expect(EarsLanguage.scripts(forLanguage: "zh-Hans") == [.han])
        #expect(EarsLanguage.scripts(forLanguage: "ja") == [.han, .kana])
        #expect(EarsLanguage.scripts(forLanguage: "hi") == [.devanagari])
        #expect(EarsLanguage.scripts(forLanguage: "sr") == [.cyrillic, .latin])
    }
}

@Suite struct EdgeFilterRuleTests {
    private let english: Set<EarsScript> = []

    @Test func aWordWithAnyAllowedLetterIsKept() {
        // Mixed Latin and Hangul: not stray, so nothing is dropped.
        #expect(EarsLanguage.filter("open Safari안", allowed: english) == ("open Safari안", nil))
        #expect(EarsLanguage.isStray("안녕", allowed: [.latin]))
        #expect(!EarsLanguage.isStray("42!", allowed: [.latin]))
    }

    @Test func latinIsAllowedInsideTheFilter() {
        #expect(EarsLanguage.filter("hello there", allowed: [.cyrillic]) == ("hello there", nil))
    }

    @Test func atMostTwoEdgeWordsAreTrimmedAndOnlyWhenNoStrayIsLeftInside() {
        #expect(EarsLanguage.filter("안녕 open the notes 감사", allowed: english) == ("open the notes", .edges))
        // Three stray words at the edges: kept as heard.
        #expect(EarsLanguage.filter("안녕 하세요 open the notes 감사", allowed: english) == ("안녕 하세요 open the notes 감사", nil))
        // A stray word in the middle: kept as heard.
        #expect(EarsLanguage.filter("안녕 open 하세요 notes", allowed: english) == ("안녕 open 하세요 notes", nil))
    }

    @Test func aNeutralWordStopsTheTrim() {
        #expect(EarsLanguage.filter("42 안녕 open notes", allowed: english) == ("42 안녕 open notes", nil))
    }

    @Test func aWholePressGoesOnlyWhileItsWeightIsSixOrLess() {
        #expect(EarsLanguage.filter("안녕 하세요 42", allowed: english) == ("", .wholePress))
        // Dense scripts weigh half their letters: 14 Han letters weigh 7, so the press is kept.
        let long = "我们今天下午去公园散步吧好吗"
        #expect(EarsLanguage.strayWeight(Substring(long)) == 7)
        #expect(EarsLanguage.filter(long, allowed: english) == (long, nil))
        #expect(EarsLanguage.strayWeight("我们") == 1)
        #expect(EarsLanguage.strayWeight("안녕") == 1)
    }
}
