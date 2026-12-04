import Compression
import Foundation

/// Reads only what an xlsx needs: stored and deflate entries.
struct SpreadsheetZipArchive {
    struct Entry {
        var compressionMethod: UInt16
        var compressedSize: Int
        var uncompressedSize: Int
        var localHeaderOffset: Int
    }

    let bytes: Data
    private(set) var entriesByName: [String: Entry] = [:]

    init(url: URL) throws {
        let data: Data
        do {
            data = try Data(contentsOf: url, options: .mappedIfSafe)
        } catch {
            throw SpreadsheetReadError.unreadable
        }
        try self.init(data: data)
    }

    init(data: Data) throws {
        guard data.count <= SpreadsheetLimits.maximumFileBytes else { throw SpreadsheetReadError.tooLarge }
        bytes = data
        let end = try Self.findEndRecord(in: data)
        let count = Int(data.littleEndian16(at: end + 10))
        var offset = Int(data.littleEndian32(at: end + 16))
        for _ in 0..<count {
            guard offset + 46 <= data.count, data.littleEndian32(at: offset) == 0x02014b50 else {
                throw SpreadsheetReadError.notAZipArchive
            }
            let nameLength = Int(data.littleEndian16(at: offset + 28))
            let extraLength = Int(data.littleEndian16(at: offset + 30))
            let commentLength = Int(data.littleEndian16(at: offset + 32))
            guard offset + 46 + nameLength <= data.count else { throw SpreadsheetReadError.notAZipArchive }
            let start = data.startIndex + offset + 46
            let name = String(decoding: data[start..<(start + nameLength)], as: UTF8.self)
            entriesByName[name] = Entry(
                compressionMethod: data.littleEndian16(at: offset + 10),
                compressedSize: Int(data.littleEndian32(at: offset + 20)),
                uncompressedSize: Int(data.littleEndian32(at: offset + 24)),
                localHeaderOffset: Int(data.littleEndian32(at: offset + 42))
            )
            offset += 46 + nameLength + extraLength + commentLength
        }
    }

    private static func findEndRecord(in data: Data) throws -> Int {
        guard data.count >= 22 else { throw SpreadsheetReadError.notAZipArchive }
        var position = data.count - 22
        let floor = max(0, data.count - 22 - 0xFFFF)
        while position >= floor {
            if data.littleEndian32(at: position) == 0x06054b50 { return position }
            position -= 1
        }
        throw SpreadsheetReadError.notAZipArchive
    }

    func contains(_ name: String) -> Bool { entriesByName[name] != nil }

    func read(_ name: String) throws -> Data {
        guard let entry = entriesByName[name] else { throw SpreadsheetReadError.missingPart(name) }
        guard entry.uncompressedSize <= SpreadsheetLimits.maximumEntryBytes else {
            throw SpreadsheetReadError.tooLarge
        }
        let header = entry.localHeaderOffset
        guard header + 30 <= bytes.count, bytes.littleEndian32(at: header) == 0x04034b50 else {
            throw SpreadsheetReadError.notAZipArchive
        }
        let dataStart = header + 30 + Int(bytes.littleEndian16(at: header + 26)) + Int(bytes.littleEndian16(at: header + 28))
        guard dataStart + entry.compressedSize <= bytes.count else { throw SpreadsheetReadError.notAZipArchive }
        let lower = bytes.startIndex + dataStart
        let payload = bytes[lower..<(lower + entry.compressedSize)]
        switch entry.compressionMethod {
        case 0:
            return Data(payload)
        case 8:
            guard entry.uncompressedSize > 0 else { return Data() }
            var output = Data(count: entry.uncompressedSize)
            let written = output.withUnsafeMutableBytes { (target: UnsafeMutableRawBufferPointer) -> Int in
                payload.withUnsafeBytes { (source: UnsafeRawBufferPointer) -> Int in
                    compression_decode_buffer(
                        target.bindMemory(to: UInt8.self).baseAddress!,
                        entry.uncompressedSize,
                        source.bindMemory(to: UInt8.self).baseAddress!,
                        entry.compressedSize,
                        nil,
                        COMPRESSION_ZLIB
                    )
                }
            }
            guard written == entry.uncompressedSize else { throw SpreadsheetReadError.unsupportedEntry(name) }
            return output
        default:
            throw SpreadsheetReadError.unsupportedEntry(name)
        }
    }
}

private extension Data {
    func littleEndian16(at offset: Int) -> UInt16 {
        let base = startIndex + offset
        return UInt16(self[base]) | UInt16(self[base + 1]) << 8
    }

    func littleEndian32(at offset: Int) -> UInt32 {
        let base = startIndex + offset
        return UInt32(self[base]) | UInt32(self[base + 1]) << 8 | UInt32(self[base + 2]) << 16 | UInt32(self[base + 3]) << 24
    }
}
