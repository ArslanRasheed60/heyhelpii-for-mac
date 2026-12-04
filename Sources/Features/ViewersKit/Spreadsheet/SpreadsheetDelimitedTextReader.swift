import Foundation

/// CSV and TSV.
public enum SpreadsheetDelimitedTextReader {
    static let widthSampleRows = 200
    static let minimumWidth = 64.0
    static let maximumWidth = 320.0
    static let widthPerCharacter = 7.2
    static let widthPadding = 16.0

    public static func read(url: URL, isTab: Bool) throws -> SpreadsheetWorkbook {
        let data: Data
        do {
            data = try Data(contentsOf: url, options: .mappedIfSafe)
        } catch {
            throw SpreadsheetReadError.unreadable
        }
        let name = url.deletingPathExtension().lastPathComponent
        return try read(data: data, name: name, isTab: isTab)
    }

    public static func read(data: Data, name: String, isTab: Bool) throws -> SpreadsheetWorkbook {
        guard data.count <= SpreadsheetLimits.maximumFileBytes else { throw SpreadsheetReadError.tooLarge }
        guard let text = String(data: data, encoding: .utf8)
            ?? String(data: data, encoding: .utf16)
            ?? String(data: data, encoding: .windowsCP1252)
        else { throw SpreadsheetReadError.unreadable }

        let delimiter: Unicode.Scalar = isTab ? "\t" : detectDelimiter(text)
        var sheet = SpreadsheetSheet(name: name)
        var widths: [Int: Double] = [:]
        var cellCount = 0
        var row = 0
        parseRecords(text, delimiter: delimiter) { fields in
            for (column, field) in fields.enumerated() where !field.isEmpty {
                let trimmed = field.trimmingCharacters(in: .whitespaces)  // Spaces and tabs only, so a quoted `12\n` stays text.
                let numeric = numericValue(trimmed)
                sheet.setCell(
                    SpreadsheetCell(
                        displayText: field,
                        kind: numeric == nil ? .text : .number,
                        numericValue: numeric
                    ),
                    row: row,
                    column: column
                )
                cellCount += 1
                if row < widthSampleRows {
                    let longest = field.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
                        .map(\.count).max() ?? 0
                    let width = min(maximumWidth, max(minimumWidth, Double(longest) * widthPerCharacter + widthPadding))
                    widths[column] = max(widths[column] ?? 0, width)
                }
                if cellCount >= SpreadsheetLimits.maximumCells { return false }
            }
            row += 1
            return true
        }
        sheet.customColumnWidths = widths
        return SpreadsheetWorkbook(sheets: [sheet])
    }

    /// Tab if most common, else `;` if more than commas, else `,`.
    static func detectDelimiter(_ text: String) -> Unicode.Scalar {
        var commas = 0
        var semicolons = 0
        var tabs = 0
        for scalar in text.unicodeScalars {
            if scalar == "\n" || scalar == "\r" { break }
            switch scalar {
            case ",": commas += 1
            case ";": semicolons += 1
            case "\t": tabs += 1
            default: break
            }
        }
        if tabs > commas, tabs > semicolons { return "\t" }
        return semicolons > commas ? ";" : ","
    }

    /// Quote-aware record split. `onRecord` returns false to stop.
    static func parseRecords(_ text: String, delimiter: Unicode.Scalar, onRecord: ([String]) -> Bool) {
        var fields: [String] = []
        var field = String.UnicodeScalarView()
        var inQuotes = false
        var sawAny = false
        var iterator = text.unicodeScalars.makeIterator()
        var pending = iterator.next()

        func endField() {
            fields.append(String(field))
            field = String.UnicodeScalarView()
        }

        while let scalar = pending {
            pending = iterator.next()
            sawAny = true
            if inQuotes {
                if scalar == "\"" {
                    if pending == "\"" {
                        field.append("\"")
                        pending = iterator.next()
                    } else {
                        inQuotes = false
                    }
                } else {
                    field.append(scalar)
                }
            } else if scalar == "\"" {
                inQuotes = true
            } else if scalar == delimiter {
                endField()
            } else if scalar == "\n" || scalar == "\r" {
                if scalar == "\r", pending == "\n" { pending = iterator.next() }
                endField()
                if !onRecord(fields) { return }
                fields = []
                sawAny = false
            } else {
                field.append(scalar)
            }
        }
        if sawAny {
            endField()
            _ = onRecord(fields)
        }
    }

    public static func numericValue(_ text: String) -> Double? {
        guard !text.isEmpty else { return nil }
        if let plain = Double(text), plain.isFinite { return plain }
        var working = text.replacingOccurrences(of: ",", with: "")
        var multiplier = 1.0
        if working.hasSuffix("%") {
            working.removeLast()
            multiplier = 0.01
        }
        let currencies: Set<Character> = ["$", "€", "£", "¥", "₹"]
        if let first = working.first, currencies.contains(first) {
            working.removeFirst()
        } else if working.first == "-", let second = working.dropFirst().first, currencies.contains(second) {
            working = "-" + working.dropFirst(2)
        }
        guard let value = Double(working), value.isFinite else { return nil }
        return value * multiplier
    }
}
