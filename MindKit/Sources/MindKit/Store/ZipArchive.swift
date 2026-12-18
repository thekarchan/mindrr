import Foundation
import zlib

/// Provides self-contained ZIP archive creation and extraction.
///
/// MindKit documents (`.mindx`) and XMind files (`.xmind`) are packaged as standard
/// ZIP archives. Relying on system shell commands (`/usr/bin/zip`) is forbidden inside
/// macOS App Sandboxes, and third-party libraries violate our zero-dependency constraint.
/// This module implements the PKZIP format using Apple's built-in `zlib` for DEFLATE compression.
public enum ZipArchive {
    /// Supported compression methods in ZIP archives.
    public enum CompressionMethod: UInt16, Sendable {
        case store = 0
        case deflate = 8
    }

    /// An item to be stored in or read from a ZIP archive.
    public struct Entry: Sendable {
        public var path: String
        public var data: Data
        public var compressionMethod: CompressionMethod

        public init(path: String, data: Data, compressionMethod: CompressionMethod = .deflate) {
            self.path = path
            self.data = data
            self.compressionMethod = compressionMethod
        }
    }

    /// Errors encountered while packing or unpacking ZIP data.
    public enum Error: Swift.Error, LocalizedError, CustomStringConvertible, Sendable {
        case invalidArchive(String)
        case entryNotFound(String)
        case compressionFailed(String)
        case decompressionFailed(String)
        case checksumMismatch(expected: UInt32, actual: UInt32, path: String)

        public var description: String {
            switch self {
            case .invalidArchive(let message):
                return "Corrupt or invalid ZIP archive: \(message)"
            case .entryNotFound(let path):
                return "Archive entry not found: \(path)"
            case .compressionFailed(let message):
                return "Failed to compress entry: \(message)"
            case .decompressionFailed(let message):
                return "Failed to decompress entry: \(message)"
            case .checksumMismatch(let expected, let actual, let path):
                return "CRC-32 checksum mismatch for '\(path)' (expected \(expected), got \(actual))"
            }
        }

        public var errorDescription: String? { description }
    }

    // MARK: - Packing

    /// Creates a standard ZIP archive from the given entries.
    ///
    /// Preserves file paths and produces output fully compatible with macOS Archive Utility,
    /// `unzip(1)`, and third-party mind mapping applications.
    public static func create(entries: [Entry]) throws -> Data {
        var archive = Data()
        let estimatedPayload = entries.reduce(0) { $0 + $1.data.count + $1.path.utf8.count + 64 }
        archive.reserveCapacity(estimatedPayload)
        var centralDirectory = Data()
        centralDirectory.reserveCapacity(entries.count * 64)

        for entry in entries {
            let localHeaderOffset = UInt32(archive.count)
            let pathData = Data(entry.path.utf8)
            let uncompressedSize = UInt32(entry.data.count)
            let crc = computeCRC32(for: entry.data)

            let (compressedData, actualMethod): (Data, CompressionMethod)
            if entry.compressionMethod == .deflate && uncompressedSize > 0 {
                if let deflated = deflateData(entry.data), deflated.count < entry.data.count {
                    compressedData = deflated
                    actualMethod = .deflate
                } else {
                    compressedData = entry.data
                    actualMethod = .store
                }
            } else {
                compressedData = entry.data
                actualMethod = .store
            }

            let compressedSize = UInt32(compressedData.count)

            // Local file header (30 bytes + path)
            var localHeader = Data()
            localHeader.appendUInt32(0x0403_4B50) // Local header signature
            localHeader.appendUInt16(20)          // Version needed (2.0)
            localHeader.appendUInt16(0x0800)      // Flags (bit 11 = UTF-8)
            localHeader.appendUInt16(actualMethod.rawValue)
            localHeader.appendUInt16(0)           // Mod time
            localHeader.appendUInt16(0x0021)      // Mod date (1980-01-01)
            localHeader.appendUInt32(crc)
            localHeader.appendUInt32(compressedSize)
            localHeader.appendUInt32(uncompressedSize)
            localHeader.appendUInt16(UInt16(pathData.count))
            localHeader.appendUInt16(0)           // Extra length
            localHeader.append(pathData)

            archive.append(localHeader)
            archive.append(compressedData)

            // Central directory header (46 bytes + path)
            centralDirectory.appendUInt32(0x0201_4B50) // Central directory signature
            centralDirectory.appendUInt16(0x0314)      // Version made by (UNIX 2.0)
            centralDirectory.appendUInt16(20)          // Version needed
            centralDirectory.appendUInt16(0x0800)      // Flags (UTF-8)
            centralDirectory.appendUInt16(actualMethod.rawValue)
            centralDirectory.appendUInt16(0)           // Mod time
            centralDirectory.appendUInt16(0x0021)      // Mod date
            centralDirectory.appendUInt32(crc)
            centralDirectory.appendUInt32(compressedSize)
            centralDirectory.appendUInt32(uncompressedSize)
            centralDirectory.appendUInt16(UInt16(pathData.count))
            centralDirectory.appendUInt16(0)           // Extra length
            centralDirectory.appendUInt16(0)           // Comment length
            centralDirectory.appendUInt16(0)           // Disk number start
            centralDirectory.appendUInt16(0)           // Internal attributes
            centralDirectory.appendUInt32(0x81A4_0000) // External attributes (regular file 0644)
            centralDirectory.appendUInt32(localHeaderOffset)
            centralDirectory.append(pathData)
        }

        let centralDirectoryOffset = UInt32(archive.count)
        let centralDirectorySize = UInt32(centralDirectory.count)
        let entryCount = UInt16(min(entries.count, 0xFFFF))

        archive.append(centralDirectory)

        // End of central directory record (22 bytes)
        var eocd = Data()
        eocd.appendUInt32(0x0605_4B50)
        eocd.appendUInt16(0)                     // Disk number
        eocd.appendUInt16(0)                     // Disk where CD starts
        eocd.appendUInt16(entryCount)            // Records on this disk
        eocd.appendUInt16(entryCount)            // Total records
        eocd.appendUInt32(centralDirectorySize)
        eocd.appendUInt32(centralDirectoryOffset)
        eocd.appendUInt16(0)                     // Comment length

        archive.append(eocd)
        return archive
    }

    // MARK: - Unpacking

    /// Filters entries before decompression so icon packs and other mixed archives can bound memory use.
    public static func readEntries(
        from data: Data,
        maximumEntryBytes: Int = .max,
        maximumTotalBytes: Int = .max,
        matching: (String) -> Bool = { _ in true }
    ) throws -> [String: Data] {
        guard data.count >= 22 else {
            throw Error.invalidArchive("Data too small to be a valid ZIP archive (\(data.count) bytes)")
        }

        let base = data.startIndex
        let count = data.count

        // Locate End of Central Directory record by scanning backwards from EOF
        var eocdOffset: Int?
        let maxSearchLength = min(count, 65535 + 22)
        let searchStart = count - maxSearchLength
        for i in stride(from: count - 22, through: searchStart, by: -1) {
            if data[base + i] == 0x50 && data[base + i + 1] == 0x4B && data[base + i + 2] == 0x05 && data[base + i + 3] == 0x06 {
                eocdOffset = i
                break
            }
        }

        guard let eocdPos = eocdOffset else {
            throw Error.invalidArchive("End of Central Directory record not found")
        }

        let totalEntries = Int(data.readUInt16(at: eocdPos + 10))
        let cdSize = Int(data.readUInt32(at: eocdPos + 12))
        let cdOffset = Int(data.readUInt32(at: eocdPos + 16))

        guard cdOffset + cdSize <= data.count else {
            throw Error.invalidArchive("Central directory extends beyond archive bounds")
        }

        var results: [String: Data] = [:]
        var remainingBytes = maximumTotalBytes
        var cursor = cdOffset

        for _ in 0..<totalEntries {
            guard cursor + 46 <= data.count else {
                throw Error.invalidArchive("Unexpected EOF in central directory")
            }

            let sig = data.readUInt32(at: cursor)
            guard sig == 0x0201_4B50 else {
                throw Error.invalidArchive("Invalid central directory entry signature: 0x\(String(sig, radix: 16))")
            }

            let methodRaw = data.readUInt16(at: cursor + 10)
            let crc = data.readUInt32(at: cursor + 16)
            let compressedSize = Int(data.readUInt32(at: cursor + 20))
            let uncompressedSize = Int(data.readUInt32(at: cursor + 24))
            let fileNameLength = Int(data.readUInt16(at: cursor + 28))
            let extraLength = Int(data.readUInt16(at: cursor + 30))
            let commentLength = Int(data.readUInt16(at: cursor + 32))
            let localHeaderOffset = Int(data.readUInt32(at: cursor + 42))

            let fileNameStart = cursor + 46
            guard fileNameStart + fileNameLength <= data.count else {
                throw Error.invalidArchive("Unexpected EOF reading file name")
            }

            let nameData = data[(base + fileNameStart)..<(base + fileNameStart + fileNameLength)]
            let path = String(decoding: nameData, as: UTF8.self)

            cursor += 46 + fileNameLength + extraLength + commentLength

            // Skip directory placeholders
            if path.hasSuffix("/") || !matching(path) {
                continue
            }
            guard uncompressedSize <= maximumEntryBytes, uncompressedSize <= remainingBytes else {
                throw Error.invalidArchive("Entry exceeds the import size limits")
            }

            // Read from local header
            guard localHeaderOffset + 30 <= data.count else {
                throw Error.invalidArchive("Local header offset out of range for '\(path)'")
            }

            let localSig = data.readUInt32(at: localHeaderOffset)
            guard localSig == 0x0403_4B50 else {
                throw Error.invalidArchive("Invalid local header signature for '\(path)'")
            }

            let localNameLen = Int(data.readUInt16(at: localHeaderOffset + 26))
            let localExtraLen = Int(data.readUInt16(at: localHeaderOffset + 28))
            let dataStart = localHeaderOffset + 30 + localNameLen + localExtraLen

            guard dataStart + compressedSize <= data.count else {
                throw Error.invalidArchive("Compressed data out of range for '\(path)'")
            }

            let rawData = data[(base + dataStart)..<(base + dataStart + compressedSize)]
            let unpackedData: Data

            switch methodRaw {
            case CompressionMethod.store.rawValue:
                guard compressedSize == uncompressedSize else { throw Error.invalidArchive("Invalid stored size") }
                // Detach from the backing archive buffer so retaining one stored entry doesn't pin the whole ZIP in RAM.
                unpackedData = Data(rawData)
            case CompressionMethod.deflate.rawValue:
                guard let inflated = inflateData(rawData, expectedSize: uncompressedSize) else {
                    throw Error.decompressionFailed("Failed to decompress entry '\(path)'")
                }
                unpackedData = inflated
            default:
                throw Error.invalidArchive("Unsupported compression method \(methodRaw) for '\(path)'")
            }

            let actualCRC = computeCRC32(for: unpackedData)
            guard actualCRC == crc else {
                throw Error.checksumMismatch(expected: crc, actual: actualCRC, path: path)
            }

            remainingBytes -= unpackedData.count
            results[path] = unpackedData
        }

        return results
    }

    // MARK: - Helpers

    private static func computeCRC32(for data: Data) -> UInt32 {
        var crc = UInt32(crc32(0, nil, 0))
        data.withUnsafeBytes { raw in
            if let ptr = raw.bindMemory(to: Bytef.self).baseAddress {
                crc = UInt32(crc32(uLong(crc), ptr, uInt(raw.count)))
            }
        }
        return crc
    }

    private static func deflateData(_ data: Data) -> Data? {
        guard !data.isEmpty else { return Data() }

        var stream = z_stream()
        let initStatus = deflateInit2_(
            &stream,
            Z_DEFAULT_COMPRESSION,
            Z_DEFLATED,
            -MAX_WBITS, // Raw DEFLATE without zlib wrapper
            8,
            Z_DEFAULT_STRATEGY,
            ZLIB_VERSION,
            Int32(MemoryLayout<z_stream>.size)
        )
        guard initStatus == Z_OK else { return nil }
        defer { deflateEnd(&stream) }

        var output = Data(count: max(64, data.count + 64))
        var totalWritten = 0

        data.withUnsafeBytes { inBytes in
            stream.next_in = UnsafeMutablePointer(mutating: inBytes.bindMemory(to: Bytef.self).baseAddress)
            stream.avail_in = uInt(inBytes.count)

            while stream.avail_in > 0 {
                let chunkStart = totalWritten
                let remainingBuffer = output.count - chunkStart
                if remainingBuffer < 1024 {
                    output.count += max(1024, output.count)
                }

                output.withUnsafeMutableBytes { outBytes in
                    let ptr = outBytes.bindMemory(to: Bytef.self).baseAddress!.advanced(by: chunkStart)
                    stream.next_out = ptr
                    stream.avail_out = uInt(outBytes.count - chunkStart)

                    deflate(&stream, Z_NO_FLUSH)
                    totalWritten = chunkStart + Int(uInt(outBytes.count - chunkStart) - stream.avail_out)
                }
            }

            var status = Z_OK
            while status != Z_STREAM_END {
                let chunkStart = totalWritten
                if output.count - chunkStart < 1024 {
                    output.count += max(1024, output.count)
                }

                output.withUnsafeMutableBytes { outBytes in
                    let ptr = outBytes.bindMemory(to: Bytef.self).baseAddress!.advanced(by: chunkStart)
                    stream.next_out = ptr
                    stream.avail_out = uInt(outBytes.count - chunkStart)

                    status = deflate(&stream, Z_FINISH)
                    totalWritten = chunkStart + Int(uInt(outBytes.count - chunkStart) - stream.avail_out)
                }
            }
        }

        output.count = totalWritten
        return output
    }

    private static func inflateData(_ data: Data, expectedSize: Int) -> Data? {
        var stream = z_stream()
        let initStatus = inflateInit2_(
            &stream,
            -MAX_WBITS, // Raw DEFLATE without zlib wrapper
            ZLIB_VERSION,
            Int32(MemoryLayout<z_stream>.size)
        )
        guard initStatus == Z_OK else { return nil }
        defer { inflateEnd(&stream) }

        guard data.count <= Int(UInt32.max) else { return nil }
        var output = Data()
        output.reserveCapacity(min(expectedSize, 4 * 1024 * 1024))
        var buffer = Data(count: 64 * 1024)
        let status = data.withUnsafeBytes { input in
            stream.next_in = UnsafeMutablePointer(mutating: input.bindMemory(to: Bytef.self).baseAddress)
            stream.avail_in = uInt(input.count)
            var status = Z_OK
            repeat {
                let written = buffer.withUnsafeMutableBytes { bytes in
                    stream.next_out = bytes.bindMemory(to: Bytef.self).baseAddress
                    stream.avail_out = uInt(bytes.count)
                    status = inflate(&stream, Z_NO_FLUSH)
                    return bytes.count - Int(stream.avail_out)
                }
                guard written <= expectedSize - output.count else { return Z_DATA_ERROR }
                output.append(buffer.prefix(written))
            } while status == Z_OK
            return status
        }
        guard status == Z_STREAM_END, output.count == expectedSize else { return nil }
        return output
    }
}

// MARK: - Binary encoding helpers

private extension Data {
    mutating func appendUInt16(_ value: UInt16) {
        var le = value.littleEndian
        Swift.withUnsafeBytes(of: &le) { append(contentsOf: $0) }
    }

    mutating func appendUInt32(_ value: UInt32) {
        var le = value.littleEndian
        Swift.withUnsafeBytes(of: &le) { append(contentsOf: $0) }
    }

    func readUInt16(at offset: Int) -> UInt16 {
        withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            let b0 = UInt16(raw[offset])
            let b1 = UInt16(raw[offset + 1]) << 8
            return b0 | b1
        }
    }

    func readUInt32(at offset: Int) -> UInt32 {
        withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            let b0 = UInt32(raw[offset])
            let b1 = UInt32(raw[offset + 1]) << 8
            let b2 = UInt32(raw[offset + 2]) << 16
            let b3 = UInt32(raw[offset + 3]) << 24
            return b0 | b1 | b2 | b3
        }
    }
}
