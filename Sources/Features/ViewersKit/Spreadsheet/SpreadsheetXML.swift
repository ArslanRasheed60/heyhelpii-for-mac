import Foundation

/// A small DOM for the workbook, styles, theme and relationship parts. Element names drop their namespace prefix.
final class SpreadsheetXMLNode {
    let name: String
    let attributes: [String: String]
    var children: [SpreadsheetXMLNode] = []
    var text = ""

    init(name: String, attributes: [String: String]) {
        self.name = name
        self.attributes = attributes
    }

    func child(_ name: String) -> SpreadsheetXMLNode? { children.first { $0.name == name } }
    func all(_ name: String) -> [SpreadsheetXMLNode] { children.filter { $0.name == name } }

    func attribute(_ name: String) -> String? {
        attributes[name] ?? attributes.first { Self.localName($0.key) == name }?.value
    }

    static func localName(_ qualified: String) -> String {
        qualified.split(separator: ":").last.map(String.init) ?? qualified
    }

    static func parse(_ data: Data) -> SpreadsheetXMLNode? {
        let builder = Builder()
        let parser = XMLParser(data: data)
        parser.delegate = builder
        return parser.parse() ? builder.root : nil
    }

    private final class Builder: NSObject, XMLParserDelegate {
        var root: SpreadsheetXMLNode?
        private var stack: [SpreadsheetXMLNode] = []

        func parser(
            _ parser: XMLParser,
            didStartElement elementName: String,
            namespaceURI: String?,
            qualifiedName: String?,
            attributes: [String: String]
        ) {
            let node = SpreadsheetXMLNode(name: SpreadsheetXMLNode.localName(elementName), attributes: attributes)
            stack.last?.children.append(node)
            if root == nil { root = node }
            stack.append(node)
        }

        func parser(
            _ parser: XMLParser,
            didEndElement elementName: String,
            namespaceURI: String?,
            qualifiedName: String?
        ) {
            stack.removeLast()
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            stack.last?.text += string
        }
    }
}

func spreadsheetXMLIsTrue(_ value: String?) -> Bool {
    value == "1" || value == "true"
}

/// `xl/sharedStrings.xml`: `si` joins its `t` runs, phonetic text is skipped.
final class SpreadsheetSharedStringsParser: NSObject, XMLParserDelegate {
    private(set) var strings: [String] = []
    private var current: String?
    private var inText = false
    private var inPhonetic = false

    static func parse(_ data: Data) -> [String] {
        let handler = SpreadsheetSharedStringsParser()
        let parser = XMLParser(data: data)
        parser.delegate = handler
        parser.parse()
        return handler.strings
    }

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName: String?,
        attributes: [String: String]
    ) {
        switch SpreadsheetXMLNode.localName(elementName) {
        case "si": current = ""
        case "rPh": inPhonetic = true
        case "t": inText = !inPhonetic
        default: break
        }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName: String?) {
        switch SpreadsheetXMLNode.localName(elementName) {
        case "si":
            strings.append(decodeExcelEscapes(current ?? ""))
            current = nil
        case "rPh": inPhonetic = false
        case "t": inText = false
        default: break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if inText { current?.append(string) }
    }
}

private let excelEscapeExpression = try! NSRegularExpression(pattern: "_x([0-9A-Fa-f]{4})_")

/// `_xHHHH_` escapes.
func decodeExcelEscapes(_ text: String) -> String {
    guard text.contains("_x") else { return text }
    let matches = excelEscapeExpression.matches(in: text, range: NSRange(text.startIndex..., in: text))
    var output = text
    for match in matches.reversed() {
        guard let whole = Range(match.range, in: output),
              let hex = Range(match.range(at: 1), in: output),
              let value = UInt32(output[hex], radix: 16),
              let scalar = Unicode.Scalar(value)
        else { continue }
        output.replaceSubrange(whole, with: String(Character(scalar)))
    }
    return output
}
