import Foundation
import Testing
@testable import DocumentText

struct OfficeDocumentTests {
    @Test func wordParagraphsUnicodeAndTables() async throws {
        let fixture=try OfficeFixture.make(extension:"docx",parts:["word/document.xml":Self.word("<w:p><w:r><w:t>Hello Wörld 👋</w:t></w:r></w:p><w:p><w:r><w:t>Second paragraph</w:t></w:r><w:r><w:tab/><w:t>tabbed</w:t></w:r></w:p><w:tbl><w:tr><w:tc><w:p><w:r><w:t>Name</w:t></w:r></w:p></w:tc><w:tc><w:p><w:r><w:t>Value</w:t></w:r></w:p></w:tc></w:tr><w:tr><w:tc><w:p><w:r><w:t>東京</w:t></w:r></w:p></w:tc><w:tc><w:p><w:r><w:t>42</w:t></w:r></w:p></w:tc></w:tr></w:tbl>")])
        defer{fixture.remove()}
        let result=try await DocumentTextExtractor.extract(from:fixture.url)
        #expect(result.text.contains("Hello Wörld 👋\n\nSecond paragraph\ttabbed"))
        #expect(result.text.contains("Name | Value\n東京 | 42"))
        #expect(result.partsRead==["word/document.xml"])
        #expect(result.formattedText.contains("macros are not rendered or executed"))
    }
    @Test func powerpointFollowsPresentationOrderAndIncludesNotes() async throws {
        let fixture=try OfficeFixture.make(extension:"pptx",parts:[
            "ppt/presentation.xml":"<p:presentation xmlns:p='urn:p' xmlns:r='urn:r'><p:sldIdLst><p:sldId id='22' r:id='second'/><p:sldId id='11' r:id='first'/></p:sldIdLst></p:presentation>",
            "ppt/_rels/presentation.xml.rels":Self.relationships([("first","slides/slide1.xml","slide"),("second","slides/slide2.xml","slide")]),
            "ppt/slides/slide1.xml":Self.slide("First-file slide"),
            "ppt/slides/slide2.xml":Self.slide("Actually first — 世界"),
            "ppt/slides/_rels/slide2.xml.rels":Self.relationships([("notes","../notesSlides/notesSlide2.xml","notesSlide")]),
            "ppt/notesSlides/notesSlide2.xml":"<p:notes xmlns:p='urn:p' xmlns:a='urn:a'><p:cSld><p:spTree><p:sp><p:nvSpPr><p:nvPr><p:ph type='body'/></p:nvPr></p:nvSpPr><p:txBody><a:p><a:r><a:t>Speaker café notes</a:t></a:r></a:p></p:txBody></p:sp></p:spTree></p:cSld></p:notes>"
        ])
        defer{fixture.remove()}
        let result=try await DocumentTextExtractor.extract(from:fixture.url)
        #expect(result.text.range(of:"Actually first")!.lowerBound<result.text.range(of:"First-file slide")!.lowerBound)
        #expect(result.text.contains("Speaker café notes"))
        #expect(result.partsRead.contains("ppt/notesSlides/notesSlide2.xml"))
    }
    @Test func excelCachesSharedStringsAndPreservesCellsFormulasAndCachedValues() async throws {
        let fixture=try OfficeFixture.make(extension:"xlsx",parts:[
            "xl/workbook.xml":"<workbook xmlns:r='urn:r'><sheets><sheet name='Budget 世界' sheetId='1' r:id='one'/><sheet name='Second' sheetId='2' r:id='two'/></sheets></workbook>",
            "xl/_rels/workbook.xml.rels":Self.relationships([("one","worksheets/sheet1.xml","worksheet"),("two","worksheets/sheet2.xml","worksheet"),("shared","sharedStrings.xml","sharedStrings")]),
            "xl/sharedStrings.xml":"<sst><si><t>Hello</t></si><si><r><t>héllo </t></r><r><t>世界</t></r></si></sst>",
            "xl/worksheets/sheet1.xml":"<worksheet><sheetData><row r='1'><c r='A1' t='s'><v>1</v></c><c r='B1'><v>2.5</v></c><c r='C1'><f>SUM(B1:B2)</f><v>4.5</v></c></row><row r='2'><c r='A2' t='inlineStr'><is><t>inline ✅</t></is></c><c r='B2' t='b'><v>1</v></c></row></sheetData></worksheet>",
            "xl/worksheets/sheet2.xml":"<worksheet><sheetData><row r='1'><c r='A1' t='s'><v>1</v></c><c r='B1' t='e'><v>#DIV/0!</v></c><c r='C1'><f t='shared' si='3'/><v>5</v></c></row></sheetData></worksheet>"
        ])
        defer{fixture.remove()}
        let result=try await DocumentTextExtractor.extract(from:fixture.url)
        #expect(result.text.contains("Sheet: Budget 世界"));#expect(result.text.contains("A1: héllo 世界"));#expect(result.text.contains("A2: inline ✅"))
        #expect(result.text.contains("C1: =SUM(B1:B2) [cached value: 4.5]"));#expect(result.text.contains("B2: TRUE"));#expect(result.text.contains("[Excel error: #DIV/0!]"))
        #expect(result.text.contains("[shared definition 3] [cached value: 5]"))
        #expect(result.partsRead.filter{$0=="xl/sharedStrings.xml"}.count==1)
        #expect(result.formattedText.contains("Formulas are not recalculated"))
    }
    @Test func rejectsExternalEntitiesAndUnsafeZIPMemberNames() async throws {
        let malicious="<?xml version='1.0'?><!DOCTYPE w:document [<!ENTITY injected SYSTEM 'file:///must-not-be-read'>]><w:document xmlns:w='urn:w'><w:body><w:p><w:r><w:t>&injected;</w:t></w:r></w:p></w:body></w:document>"
        let fixture=try OfficeFixture.make(extension:"docx",parts:["word/document.xml":malicious]);defer{fixture.remove()}
        do{_ = try await DocumentTextExtractor.extract(from:fixture.url);Issue.record("External entities must be rejected")}catch{#expect(error.localizedDescription.contains("entity declarations"))}
        var bytes=try Data(contentsOf:fixture.url);let old=Data("word/document.xml".utf8),replacement=Data("../x/document.xml".utf8)
        while let range=bytes.range(of:old){bytes.replaceSubrange(range,with:replacement)}
        try bytes.write(to:fixture.url)
        do{_ = try await DocumentTextExtractor.extract(from:fixture.url);Issue.record("Traversal member must be rejected")}catch{#expect(error.localizedDescription.contains("member name"))}
    }
    @Test func extractionTextLimitIsExplicitAndCancellationStopsWork() async throws {
        let fixture=try OfficeFixture.make(extension:"docx",parts:["word/document.xml":Self.word(String(repeating:"<w:p><w:r><w:t>Unicode 世界 paragraph</w:t></w:r></w:p>",count:50_000))]);defer{fixture.remove()}
        let limited=try await DocumentTextExtractor.extract(from:fixture.url,maxCharacters:40)
        #expect(limited.isTruncated);#expect(limited.text.count==40);#expect(limited.formattedText.contains("remaining content was not included"))
        let operation=Task{try await DocumentTextExtractor.extract(from:fixture.url)}
        try await Task.sleep(nanoseconds:1_000_000);operation.cancel()
        do{_ = try await operation.value;Issue.record("Expected cancellation")}catch{#expect(error is CancellationError)}
    }
    private static func word(_ body:String)->String {"<?xml version='1.0' encoding='UTF-8'?><w:document xmlns:w='urn:w'><w:body>"+body+"</w:body></w:document>"}
    private static func slide(_ text:String)->String {"<p:sld xmlns:p='urn:p' xmlns:a='urn:a'><p:cSld><p:spTree><p:sp><p:txBody><a:p><a:r><a:t>"+text+"</a:t></a:r></a:p></p:txBody></p:sp></p:spTree></p:cSld></p:sld>"}
    private static func relationships(_ rows:[(String,String,String)])->String {"<Relationships>"+rows.map{"<Relationship Id='\($0.0)' Target='\($0.1)' Type='http://schemas.openxmlformats.org/officeDocument/2006/relationships/\($0.2)'/>"}.joined()+"</Relationships>"}
}
private struct OfficeFixture {
    let directory:URL;let url:URL
    static func make(extension ext:String,parts:[String:String])throws->Self {
        let directory=FileManager.default.temporaryDirectory.appendingPathComponent("office-fixture-"+UUID().uuidString);let source=directory.appendingPathComponent("source")
        try FileManager.default.createDirectory(at:source,withIntermediateDirectories:true)
        for (path,text) in parts{let file=source.appendingPathComponent(path);try FileManager.default.createDirectory(at:file.deletingLastPathComponent(),withIntermediateDirectories:true);try Data(text.utf8).write(to:file)}
        let url=directory.appendingPathComponent("fixture."+ext),zip=Process();zip.executableURL=URL(fileURLWithPath:"/usr/bin/zip");zip.arguments=["-q","-r",url.path,"."];zip.currentDirectoryURL=source;zip.standardOutput=FileHandle.nullDevice;zip.standardError=FileHandle.nullDevice;try zip.run();zip.waitUntilExit()
        guard zip.terminationStatus==0 else{throw FixtureError.zipFailed};return Self(directory:directory,url:url)
    }
    func remove(){try? FileManager.default.removeItem(at:directory)}
}
private enum FixtureError:Error{case zipFailed}
