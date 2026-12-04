import DrawingPacing
import Foundation

/// The source rewrite every program goes through before it runs, so a whole run and a statement-by-statement run draw
/// the same thing.
enum ProgramSource {
    private static let partStatement = try! NSRegularExpression(
        pattern: "^(?:const|let|var)\\s+([A-Za-z_$][\\w$]*)\\s*=\\s*[A-Za-z_$][\\w$]*\\s*\\.\\s*(?:\(FigureMethods.autoNamed))\\s*\\(")
    private static let functionStatement = try! NSRegularExpression(pattern: "^function\\s+([A-Za-z_$][\\w$]*)")

    private enum FigureMethods {
        static let autoNamed = "box|cyl|cylinder|cone|tube|lathe|sphere|torus|capsule|pipe|spring|gear|extrude|blob|poly|surface|group"
    }

    /// Top-level `const` and `let` become `var`, so they survive between chunks and a later turn may declare a name again.
    /// A helper named like a drawing call shadows it from its statement on rather than from the top of the chunk. A figure
    /// part assigned to a variable takes the variable's name. `starts` are UTF-16 offsets of statements in `source`.
    static func rewrite(_ source: String, starts: [Int], apiNames: Set<String>) -> String {
        let units = Array(source.utf16)
        var out: [UInt16] = []
        out.reserveCapacity(units.count + 16)
        var last = 0

        for start in starts {
            let index = skipBlanksAndComments(units, from: start)
            if index < last || index >= units.count { continue }  // two starts can skip to the same statement

            let head = String(decoding: units[index..<min(index + 160, units.count)], as: UTF16.self)
            if let name = capture(partStatement, in: head) {
                out += units[last..<index]
                out += Array("__name3d(\(quoted(name)));".utf16)
                last = index
            }
            if head.hasPrefix("const"), head.dropFirst(5).first?.isWhitespace == true {
                out += units[last..<index]
                out += Array("var  ".utf16)  // the same width as `const`, so columns hold
                last = index + 5
            } else if head.hasPrefix("let"), head.dropFirst(3).first?.isWhitespace == true {
                out += units[last..<index]
                out += Array("var".utf16)
                last = index + 3
            } else if let name = capture(functionStatement, in: head), apiNames.contains(name) {
                out += units[last..<index]
                out += Array("var \(name) = ".utf16)
                last = index
            }
        }
        out += units[last...]
        return String(decoding: out, as: UTF16.self)
    }

    private static func quoted(_ name: String) -> String {
        "\"" + name.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    private static func capture(_ expression: NSRegularExpression, in text: String) -> String? {
        let range = NSRange(location: 0, length: (text as NSString).length)
        guard let match = expression.firstMatch(in: text, range: range) else { return nil }
        return (text as NSString).substring(with: match.range(at: 1))
    }

    private static func skipBlanksAndComments(_ units: [UInt16], from start: Int) -> Int {
        var index = start
        let slash = UInt16(UInt8(ascii: "/")), star = UInt16(UInt8(ascii: "*")), newline = UInt16(0x0A)
        while true {
            while index < units.count, isSpace(units[index]) { index += 1 }
            guard index + 1 < units.count, units[index] == slash else { return index }
            if units[index + 1] == slash {
                index = units[index...].firstIndex(of: newline) ?? units.count
            } else if units[index + 1] == star {
                var cursor = index + 2
                while cursor + 1 < units.count, !(units[cursor] == star && units[cursor + 1] == slash) { cursor += 1 }
                index = cursor + 1 < units.count ? cursor + 2 : units.count
            } else {
                return index
            }
        }
    }

    private static func isSpace(_ unit: UInt16) -> Bool {
        guard let scalar = Unicode.Scalar(unit) else { return false }
        return scalar.properties.isWhitespace || unit == 0xFEFF
    }
}
