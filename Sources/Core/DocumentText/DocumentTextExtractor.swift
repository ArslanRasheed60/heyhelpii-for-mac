import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif
import Darwin

public struct DocumentExtraction:Sendable {
    public var format:String
    public var text:String
    public var warnings:[String]
    public var partsRead:[String]
    public var isTruncated:Bool
    public var formattedText:String {
        "Extracted \(format) document text\nLimitations: \(warnings.joined(separator:" "))\n\n"+text+(isTruncated ? "\n[Extraction stopped at the text limit; remaining content was not included.]":"")
    }
}
public enum DocumentExtractionError:LocalizedError {
    case invalidArchive(String),invalidXML(String),unsupported(String),tooLarge(String),command(String)
    public var errorDescription:String? {
        switch self {case .invalidArchive(let s):return "Invalid Office archive: "+s;case .invalidXML(let s):return "Invalid Office XML: "+s;case .unsupported(let s),.tooLarge(let s),.command(let s):return s}
    }
}

/// Extracts stored document text without loading Office, running macros, or fetching links.
public enum DocumentTextExtractor {
    public static let wordMIME="application/vnd.openxmlformats-officedocument.wordprocessingml.document"
    public static let excelMIME="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet"
    public static let powerpointMIME="application/vnd.openxmlformats-officedocument.presentationml.presentation"
    public static func supports(_ url:URL)->Bool {["docx","xlsx","pptx"].contains(url.pathExtension.lowercased())}
    public static func extract(from url:URL,maxCharacters:Int=200_000) async throws->DocumentExtraction {
        try Task.checkCancellation()
        guard supports(url) else{throw DocumentExtractionError.unsupported("Only DOCX, XLSX and PPTX use Office text extraction.")}
        let inventory=try ZIPInventory.read(url)
        var reader=OfficePartReader(url:url,inventory:inventory)
        var text=DocumentTextBudget(limit:max(1,maxCharacters))
        var warnings=["Text is extracted from stored XML. Images, visual layout, embedded objects and macros are not rendered or executed. External links are not fetched."]
        let format:String
        switch url.pathExtension.lowercased() {
        case "docx":
            format="Word (DOCX)"
            let document=try await reader.xml("word/document.xml")
            guard let body=document.firstDescendant("body") else{throw DocumentExtractionError.invalidXML("Word document has no body.")}
            appendWordBody(body,to:&text)
            for path in ["word/footnotes.xml","word/endnotes.xml"] where inventory.members[path] != nil && !text.truncated {
                let notes=try await reader.xml(path);text.append("\n## \(path.contains("footnotes") ? "Footnotes":"Endnotes")\n")
                for note in notes.children where note.localName=="footnote" || note.localName=="endnote" {
                    if let id=note.attribute("id"),let n=Int(id),n<0{continue}
                    text.append("[Note \(note.attribute("id") ?? "unknown")]\n");appendWordBody(note,to:&text)
                }
            }
            warnings.append("Paragraph and table order is preserved. Style, list numbering, tracked-change acceptance, headers/footers and comments are not reconstructed.")
        case "pptx":
            format="PowerPoint (PPTX)"
            let presentation=try await reader.xml("ppt/presentation.xml")
            let relationships=try await reader.relationships(for:"ppt/presentation.xml")
            let slideIDs=presentation.firstDescendant("sldIdLst")?.children.filter{$0.localName=="sldId"} ?? []
            for (offset,slideID) in slideIDs.enumerated() where !text.truncated {
                try Task.checkCancellation()
                guard let id=slideID.attributes["r:id"] ?? slideID.attribute("id"),let relation=relationships[id],!relation.external else{throw DocumentExtractionError.invalidXML("Slide relationship is missing or external.")}
                let path=try OfficePartReader.resolve(relation.target,relativeTo:"ppt/presentation.xml")
                let slide=try await reader.xml(path);text.append("\n## Slide \(offset+1)\n")
                appendDrawingParagraphs(slide,to:&text)
                let slideRelationships=try await reader.relationships(for:path,optional:true)
                for relation in slideRelationships.values.sorted(by:{$0.target<$1.target}) where relation.type.hasSuffix("/notesSlide") && !relation.external && !text.truncated {
                    let notesPath=try OfficePartReader.resolve(relation.target,relativeTo:path);let notes=try await reader.xml(notesPath)
                    text.append("\nSpeaker notes:\n")
                    let shapes=notes.descendants("sp")
                    for shape in shapes {
                        let placeholder=shape.firstDescendant("ph")?.attribute("type")
                        if ["sldNum","dt","ftr","hdr"].contains(placeholder ?? ""){continue}
                        appendDrawingParagraphs(shape,to:&text)
                    }
                }
            }
            warnings.append("Slide order follows presentation relationships. Text follows XML drawing order; geometric reading order, animations and visual arrangement are not reconstructed. Available speaker-note text is included.")
        default:
            format="Excel (XLSX)"
            let workbook=try await reader.xml("xl/workbook.xml")
            let relationships=try await reader.relationships(for:"xl/workbook.xml")
            // Build this lookup once per workbook, then reuse it across every sheet.
            let sharedPath=try relationships.values.first(where:{$0.type.hasSuffix("/sharedStrings") && !$0.external}).map{try OfficePartReader.resolve($0.target,relativeTo:"xl/workbook.xml")} ?? (inventory.members["xl/sharedStrings.xml"] != nil ? "xl/sharedStrings.xml":nil)
            var sharedStrings:[String]=[]
            if let sharedPath {let shared=try await reader.xml(sharedPath);sharedStrings=shared.children.filter{$0.localName=="si"}.map{node in node.descendants("t").map(\.text).joined()}}
            let sheets=workbook.firstDescendant("sheets")?.children.filter{$0.localName=="sheet"} ?? []
            for sheet in sheets where !text.truncated {
                try Task.checkCancellation()
                let name=sheet.attribute("name") ?? "Unnamed sheet";text.append("\n## Sheet: \(name)\n")
                guard let id=sheet.attributes["r:id"] ?? sheet.attribute("id"),let relation=relationships[id],!relation.external else{throw DocumentExtractionError.invalidXML("Sheet relationship is missing or external.")}
                guard relation.type.hasSuffix("/worksheet") else{text.append("[Non-worksheet sheet omitted.]\n");continue}
                let path=try OfficePartReader.resolve(relation.target,relativeTo:"xl/workbook.xml");let worksheet=try await reader.xml(path)
                for row in worksheet.firstDescendant("sheetData")?.children.filter({$0.localName=="row"}) ?? [] where !text.truncated {
                    for cell in row.children where cell.localName=="c" && !text.truncated {
                        let reference=cell.attribute("r") ?? "(reference not supplied)"
                        let raw=cell.children.first{$0.localName=="v"}?.text ?? ""
                        let kind=cell.attribute("t") ?? "n"
                        var value=raw
                        switch kind {
                        case "s":
                            guard let index=Int(raw),sharedStrings.indices.contains(index)else{throw DocumentExtractionError.invalidXML("Shared-string reference \(raw) at \(reference) is invalid.")};value=sharedStrings[index]
                        case "inlineStr":value=cell.children.first{$0.localName=="is"}?.descendants("t").map(\.text).joined() ?? ""
                        case "b":value=raw=="1" ? "TRUE":(raw=="0" ? "FALSE":raw)
                        case "e":value="[Excel error: \(raw)]"
                        default:break
                        }
                        if let formula=cell.children.first(where:{$0.localName=="f"}) {
                            let expression=formula.text.isEmpty ? "[\(formula.attribute("t") ?? "formula") definition \(formula.attribute("si") ?? "not supplied")]":formula.text
                            text.append("\(reference): =\(expression) [cached value: \(value.isEmpty ? "not supplied":value)]\n")
                        }else{text.append("\(reference): \(value)\n")}
                    }
                }
            }
            warnings.append("Sheet order, cell references, shared/inline strings, stored formulas and cached values are included. Formulas are not recalculated; cached results may be stale. Numeric date/currency/percentage formatting, charts, merged-cell layout and macros are not interpreted.")
        }
        return DocumentExtraction(format:format,text:text.value,warnings:warnings,partsRead:reader.partsRead,isTruncated:text.truncated)
    }
    private static func appendWordBody(_ node:OfficeXMLNode,to text:inout DocumentTextBudget) {
        for child in node.children where !text.truncated {
            if child.localName=="p"{text.append(wordParagraph(child)+"\n\n")}
            else if child.localName=="tbl" {
                text.append("[Table]\n")
                for row in child.children where row.localName=="tr" && !text.truncated {
                    let cells=row.children.filter{$0.localName=="tc"}.map{cell in cell.descendants("p").map(wordParagraph).joined(separator:" / ")}
                    text.append(cells.joined(separator:" | ")+"\n")
                };text.append("[/Table]\n\n")
            }else{appendWordBody(child,to:&text)}
        }
    }
    private static func wordParagraph(_ node:OfficeXMLNode)->String {
        if node.localName=="t"{return node.text}
        if node.localName=="tab"{return "\t"}
        if node.localName=="br" || node.localName=="cr"{return "\n"}
        return node.children.map(wordParagraph).joined()
    }
    private static func appendDrawingParagraphs(_ node:OfficeXMLNode,to text:inout DocumentTextBudget) {
        for paragraph in node.descendants("p") where !text.truncated {
            let content=paragraph.children.map{child -> String in
                if child.localName=="br"{return "\n"}
                return child.descendants("t").map(\.text).joined()
            }.joined()
            if !content.isEmpty{text.append(content+"\n")}
        }
    }
}

private struct DocumentTextBudget {
    var value="";var remaining:Int;var truncated=false
    init(limit:Int){remaining=limit}
    mutating func append(_ text:String) {
        guard !text.isEmpty else{return}
        let count=text.count
        if count<=remaining{value += text;remaining -= count}
        else{value += String(text.prefix(remaining));remaining=0;truncated=true}
    }
}
private final class OfficeXMLNode {
    let name:String;let attributes:[String:String];var children:[OfficeXMLNode]=[];var text=""
    var localName:String {name.split(separator:":").last.map(String.init) ?? name}
    init(name:String,attributes:[String:String]){self.name=name;self.attributes=attributes}
    func attribute(_ name:String)->String?{attributes[name] ?? attributes.first{($0.key.split(separator:":").last.map(String.init) ?? $0.key)==name}?.value}
    func descendants(_ name:String)->[OfficeXMLNode] {var result:[OfficeXMLNode]=[];for child in children{if child.localName==name{result.append(child)};result += child.descendants(name)};return result}
    func firstDescendant(_ name:String)->OfficeXMLNode? {for child in children{if child.localName==name{return child};if let found=child.firstDescendant(name){return found}};return nil}
}
private final class OfficeXMLTree:NSObject,XMLParserDelegate {
    var root:OfficeXMLNode?;var stack:[OfficeXMLNode]=[];var nodeCount=0;var textBytes=0;var failure:Error?;var wasCancelled=false
    func parser(_ parser:XMLParser,didStartElement elementName:String,namespaceURI:String?,qualifiedName qName:String?,attributes attributeDict:[String:String]) {
        if Task.isCancelled{wasCancelled=true;parser.abortParsing();return}
        nodeCount += 1
        guard stack.count<128,nodeCount<=300_000 else{failure=DocumentExtractionError.tooLarge("Office XML exceeds the supported node/depth limit.");parser.abortParsing();return}
        let node=OfficeXMLNode(name:elementName,attributes:attributeDict)
        if let parent=stack.last{parent.children.append(node)}else{root=node};stack.append(node)
    }
    func parser(_ parser:XMLParser,foundCharacters string:String) {
        if Task.isCancelled{wasCancelled=true;parser.abortParsing();return}
        textBytes += string.utf8.count;guard textBytes<=16_777_216 else{failure=DocumentExtractionError.tooLarge("Office XML text exceeds the 16 MB parse limit.");parser.abortParsing();return};stack.last?.text += string
    }
    func parser(_ parser:XMLParser,didEndElement elementName:String,namespaceURI:String?,qualifiedName qName:String?){if !stack.isEmpty{stack.removeLast()}}
    func parser(_ parser:XMLParser,resolveExternalEntityName name:String,systemID:String?)->Data?{failure=DocumentExtractionError.invalidXML("External entities are not allowed.");parser.abortParsing();return nil}
    static func parse(_ data:Data,part:String)throws->OfficeXMLNode {
        guard let source=String(data:data,encoding:.utf8) else{throw DocumentExtractionError.invalidXML("\(part) is not supported UTF-8 XML.")}
        guard source.range(of:"<!DOCTYPE",options:.caseInsensitive)==nil,source.range(of:"<!ENTITY",options:.caseInsensitive)==nil else{throw DocumentExtractionError.invalidXML("DTD and entity declarations are not allowed in \(part).")}
        let delegate=OfficeXMLTree(),parser=XMLParser(data:data);parser.shouldResolveExternalEntities=false;parser.externalEntityResolvingPolicy = .never;parser.delegate=delegate
        let success=parser.parse();if delegate.wasCancelled || Task.isCancelled{throw CancellationError()};if let failure=delegate.failure{throw failure}
        guard success,let root=delegate.root else{throw DocumentExtractionError.invalidXML("\(part): \(parser.parserError?.localizedDescription ?? "parse failed")")};return root
    }
}
private struct OfficeRelationship {var target:String;var type:String;var external:Bool}
private struct OfficePartReader {
    let url:URL;let inventory:ZIPInventory;var partsRead:[String]=[]
    mutating func xml(_ member:String) async throws->OfficeXMLNode {
        try Task.checkCancellation()
        guard let entry=inventory.members[member] else{throw DocumentExtractionError.invalidArchive("Missing part: \(member)")}
        guard !entry.encrypted else{throw DocumentExtractionError.unsupported("Encrypted Office files are not supported.")}
        guard entry.uncompressedBytes<=16_777_216 else{throw DocumentExtractionError.tooLarge("Office XML part \(member) exceeds 16 MB.")}
        guard member.rangeOfCharacter(from:CharacterSet(charactersIn:"*?[]"))==nil else{throw DocumentExtractionError.unsupported("Office part names containing wildcard characters are not supported.")}
        let data=try await OfficeUnzipReader.read(url:url,member:member,limit:16_777_216)
        partsRead.append(member);return try OfficeXMLTree.parse(data,part:member)
    }
    mutating func relationships(for member:String,optional:Bool=false) async throws->[String:OfficeRelationship] {
        let pieces=member.split(separator:"/");let file=String(pieces.last ?? "");let parent=pieces.dropLast().joined(separator:"/")
        let path=(parent.isEmpty ? "":parent+"/")+"_rels/"+file+".rels"
        if optional && inventory.members[path]==nil{return [:]}
        let root=try await xml(path);var result:[String:OfficeRelationship]=[:]
        for relation in root.children where relation.localName=="Relationship" {
            guard let id=relation.attribute("Id"),let target=relation.attribute("Target"),let type=relation.attribute("Type") else{throw DocumentExtractionError.invalidXML("Incomplete relationship in \(path).")}
            guard result[id]==nil else{throw DocumentExtractionError.invalidXML("Duplicate relationship ID in \(path).")}
            result[id]=OfficeRelationship(target:target,type:type,external:relation.attribute("TargetMode")=="External")
        };return result
    }
    static func resolve(_ target:String,relativeTo member:String)throws->String {
        guard !target.contains(":"),!target.contains("\\"),!target.contains("\0") else{throw DocumentExtractionError.invalidArchive("Unsupported relationship target.")}
        var parts=target.hasPrefix("/") ? []:member.split(separator:"/").dropLast().map(String.init)
        for part in target.split(separator:"/").map(String.init) {
            if part=="."{continue};if part==".."{guard !parts.isEmpty else{throw DocumentExtractionError.invalidArchive("Relationship escapes the package.")};parts.removeLast()}else{parts.append(part)}
        };return parts.joined(separator:"/")
    }
}

/// Reads authoritative central-directory member names; no ZIP content is extracted to disk.
private struct ZIPInventory {
    struct Member {var uncompressedBytes:UInt32;var encrypted:Bool}
    var members:[String:Member]
    static func read(_ url:URL)throws->ZIPInventory {
        try Task.checkCancellation()
        let handle=try FileHandle(forReadingFrom:url);defer{try? handle.close()};let size=try handle.seekToEnd()
        guard size>=22 else{throw DocumentExtractionError.invalidArchive("ZIP end record is missing.")}
        let tailSize=min(size,65_557);try handle.seek(toOffset:size-tailSize);let tail=try handle.read(upToCount:Int(tailSize)) ?? Data()
        var end:Int?
        if tail.count>=22 {for offset in stride(from:tail.count-22,through:0,by:-1) where u32(tail,offset)==0x06054b50 {
            if offset+22+Int(u16(tail,offset+20))==tail.count{end=offset;break}
        }}
        guard let end else{throw DocumentExtractionError.invalidArchive("ZIP end record is missing or ambiguous.")}
        let count=Int(u16(tail,end+10)),centralSize=Int(u32(tail,end+12)),centralOffset=UInt64(u32(tail,end+16))
        guard u16(tail,end+4)==0,u16(tail,end+6)==0,Int(u16(tail,end+8))==count else{throw DocumentExtractionError.unsupported("Multi-disk Office ZIP files are not supported.")}
        guard count<65_535,centralSize<=8_388_608,centralOffset+UInt64(centralSize)<=size-tailSize+UInt64(end) else{throw DocumentExtractionError.tooLarge("Office ZIP central directory is too large or uses unsupported ZIP64 metadata.")}
        try handle.seek(toOffset:centralOffset);let directory=try handle.read(upToCount:centralSize) ?? Data();guard directory.count==centralSize else{throw DocumentExtractionError.invalidArchive("Truncated ZIP directory.")}
        var offset=0,members:[String:Member]=[:]
        for _ in 0..<count {
            try Task.checkCancellation()
            guard offset+46<=directory.count,u32(directory,offset)==0x02014b50 else{throw DocumentExtractionError.invalidArchive("Malformed ZIP member record.")}
            let nameLength=Int(u16(directory,offset+28)),extraLength=Int(u16(directory,offset+30)),commentLength=Int(u16(directory,offset+32));let next=offset+46+nameLength+extraLength+commentLength
            guard next<=directory.count,let name=String(data:directory.subdata(in:(offset+46)..<(offset+46+nameLength)),encoding:.utf8),!name.isEmpty,!name.contains("\0"),!name.contains("\n"),!name.contains("\r"),!name.contains("\\"),!name.hasPrefix("/"),!name.split(separator:"/").contains("..") else{throw DocumentExtractionError.invalidArchive("Unsafe or unsupported ZIP member name.")}
            guard members[name]==nil else{throw DocumentExtractionError.invalidArchive("Duplicate ZIP member: \(name)")}
            let uncompressed=u32(directory,offset+24);guard uncompressed != UInt32.max else{throw DocumentExtractionError.unsupported("ZIP64 Office parts are not supported.")}
            members[name]=Member(uncompressedBytes:uncompressed,encrypted:(u16(directory,offset+8)&1) != 0);offset=next
        }
        guard offset==directory.count else{throw DocumentExtractionError.invalidArchive("Unexpected ZIP directory trailer.")}
        return ZIPInventory(members:members)
    }
    private static func u16(_ data:Data,_ offset:Int)->UInt16 {guard offset>=0,offset+2<=data.count else{return 0};return UInt16(data[offset]) | UInt16(data[offset+1])<<8}
    private static func u32(_ data:Data,_ offset:Int)->UInt32 {guard offset>=0,offset+4<=data.count else{return 0};return UInt32(data[offset]) | UInt32(data[offset+1])<<8 | UInt32(data[offset+2])<<16 | UInt32(data[offset+3])<<24}
}

private final class OfficeUnzipReader:@unchecked Sendable {
    private let lock=NSLock();private var process:Process?;private var stopped=false;private var timedOut=false
    static func read(url:URL,member:String,limit:Int) async throws->Data {
        let reader=OfficeUnzipReader()
        return try await withTaskCancellationHandler(operation:{
            try Task.checkCancellation()
            return try await withCheckedThrowingContinuation {continuation in DispatchQueue.global(qos:.userInitiated).async {
                do{continuation.resume(returning:try reader.run(url:url,member:member,limit:limit))}catch{continuation.resume(throwing:error)}
            }}
        },onCancel:{reader.stop()})
    }
    private func stop(timeout:Bool=false) {
        lock.lock();stopped=true;timedOut = timedOut || timeout;let active=process;lock.unlock()
        if let active,active.isRunning {active.terminate();DispatchQueue.global().asyncAfter(deadline:.now()+1){if active.isRunning{kill(active.processIdentifier,SIGKILL)}}}
    }
    private func run(url:URL,member:String,limit:Int)throws->Data {
        lock.lock();let cancelled=stopped;lock.unlock();if cancelled{throw CancellationError()}
        let task=Process(),pipe=Pipe();task.executableURL=URL(fileURLWithPath:"/usr/bin/unzip");task.arguments=["-p",url.path,member];task.standardOutput=pipe;task.standardError=pipe
        lock.lock();process=task;lock.unlock();try task.run();try? pipe.fileHandleForWriting.close()
        lock.lock();let cancelledAfterStart=stopped;lock.unlock();if cancelledAfterStart{stop()}
        let deadline=DispatchWorkItem{[weak self] in self?.stop(timeout:true)};DispatchQueue.global().asyncAfter(deadline:.now()+15,execute:deadline);defer{deadline.cancel();try? pipe.fileHandleForReading.close();lock.lock();process=nil;lock.unlock()}
        var output=Data()
        while let chunk=try pipe.fileHandleForReading.read(upToCount:32_768),!chunk.isEmpty {
            guard output.count+chunk.count<=limit else{stop();task.waitUntilExit();throw DocumentExtractionError.tooLarge("Office part \(member) exceeded the decompression output limit.")};output.append(chunk)
        }
        task.waitUntilExit();lock.lock();let wasStopped=stopped,wasTimedOut=timedOut;lock.unlock()
        if wasTimedOut{throw DocumentExtractionError.command("Timed out reading Office part \(member).")};if wasStopped{throw CancellationError()}
        guard task.terminationStatus==0 else{throw DocumentExtractionError.command("Could not read Office part \(member) (unzip exit \(task.terminationStatus)).")};return output
    }
}
