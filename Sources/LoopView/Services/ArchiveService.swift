import CoreFoundation
import Foundation
import zlib

// MARK: - Archive Entry & Errors

public struct ArchiveEntryInfo: Identifiable, Hashable, Sendable {
    public var id: String { path }
    public let path: String
    public let name: String
    public let compressedSize: UInt64
    public let uncompressedSize: UInt64
    public let compressionMethod: UInt16
    public let localHeaderOffset: UInt64
    public let modifiedDate: Date?
    public let isEncrypted: Bool

    public init(
        path: String,
        compressedSize: UInt64,
        uncompressedSize: UInt64,
        compressionMethod: UInt16,
        localHeaderOffset: UInt64,
        modifiedDate: Date? = nil,
        isEncrypted: Bool = false
    ) {
        self.path = path
        self.name = (path as NSString).lastPathComponent
        self.compressedSize = compressedSize
        self.uncompressedSize = uncompressedSize
        self.compressionMethod = compressionMethod
        self.localHeaderOffset = localHeaderOffset
        self.modifiedDate = modifiedDate
        self.isEncrypted = isEncrypted
    }
}

public enum ArchiveError: LocalizedError, Sendable {
    case fileNotReadable(URL)
    case invalidZipFormat
    case entryNotFound(String)
    case encryptedArchiveNotSupported(String)
    case unsupportedCompressionMethod(UInt16)
    case decompressionFailed(Int32)

    public var errorDescription: String? {
        switch self {
        case .fileNotReadable(let url):
            return "Unable to read archive: \(url.lastPathComponent)"
        case .invalidZipFormat:
            return "Invalid or corrupted ZIP/CBZ archive"
        case .entryNotFound(let path):
            return "Archive entry not found: \(path)"
        case .encryptedArchiveNotSupported(let path):
            return "Encrypted archive entry is not supported: \(path)"
        case .unsupportedCompressionMethod(let method):
            return "Unsupported ZIP compression method: \(method)"
        case .decompressionFailed(let code):
            return "Deflate decompression failed (zlib code \(code))"
        }
    }
}

// MARK: - Pure Swift + zlib ZIP/CBZ Reader

/// Reads image listings and extracts image bytes in-memory from ZIP/CBZ archives without unpacking to disk.
public final class ArchiveService: @unchecked Sendable {
    public static let shared = ArchiveService()

    private struct CachedArchiveIndex {
        let mtime: TimeInterval
        let fileSize: Int64
        let entries: [ArchiveEntryInfo]
    }

    private let lock = NSLock()
    private var entryIndexCache: [String: CachedArchiveIndex] = [:]

    public init() {}

    /// List all supported image entries inside a ZIP/CBZ archive, naturally sorted.
    public func listImageEntries(in archiveURL: URL) throws -> [ArchiveEntryInfo] {
        let all = try listAllEntries(in: archiveURL)
        return all
            .filter { entry in
                !entry.path.hasSuffix("/") &&
                !entry.path.contains("__MACOSX/") &&
                !entry.name.hasPrefix("._") &&
                !entry.name.hasPrefix(".") &&
                MediaItem.isSupportedImage(path: entry.path)
            }
            .sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
    }

    /// Extract a single archive entry directly into memory (`Data`) without writing temporary files.
    public func extractEntry(path entryPath: String, from archiveURL: URL) throws -> Data {
        let entries = try listAllEntries(in: archiveURL)
        guard let entry = entries.first(where: { $0.path == entryPath }) else {
            throw ArchiveError.entryNotFound(entryPath)
        }
        if entry.isEncrypted {
            throw ArchiveError.encryptedArchiveNotSupported(entry.name)
        }

        let fileHandle: FileHandle
        do {
            fileHandle = try FileHandle(forReadingFrom: archiveURL)
        } catch {
            throw ArchiveError.fileNotReadable(archiveURL)
        }
        defer { try? fileHandle.close() }

        try fileHandle.seek(toOffset: entry.localHeaderOffset)
        guard let localHeader = try fileHandle.read(upToCount: 30), localHeader.count == 30 else {
            throw ArchiveError.invalidZipFormat
        }
        let signature = readUInt32LE(localHeader, at: 0)
        guard signature == 0x04034B50 else {
            throw ArchiveError.invalidZipFormat
        }
        let localFlags = readUInt16LE(localHeader, at: 6)
        if (localFlags & 0x0001) != 0 {
            throw ArchiveError.encryptedArchiveNotSupported(entry.name)
        }

        let localNameLen = UInt64(readUInt16LE(localHeader, at: 26))
        let localExtraLen = UInt64(readUInt16LE(localHeader, at: 28))
        let dataOffset = entry.localHeaderOffset + 30 + localNameLen + localExtraLen

        try fileHandle.seek(toOffset: dataOffset)
        guard let compressedData = try fileHandle.read(upToCount: Int(entry.compressedSize)),
              UInt64(compressedData.count) == entry.compressedSize else {
            throw ArchiveError.invalidZipFormat
        }

        switch entry.compressionMethod {
        case 0:
            return compressedData
        case 8:
            return try inflateRawDeflate(compressedData, expectedSize: Int(entry.uncompressedSize))
        default:
            throw ArchiveError.unsupportedCompressionMethod(entry.compressionMethod)
        }
    }

    /// Clear cached central-directory index for an archive (or all archives if nil).
    public func invalidateCache(for archiveURL: URL? = nil) {
        lock.lock()
        defer { lock.unlock() }
        if let url = archiveURL {
            entryIndexCache.removeValue(forKey: url.standardizedFileURL.path)
        } else {
            entryIndexCache.removeAll()
        }
    }

    // MARK: - Central Directory Parsing (mtime/size cache invalidation)

    private func fileSignature(for archiveURL: URL) -> (mtime: TimeInterval, size: Int64) {
        if let attrs = try? FileManager.default.attributesOfItem(atPath: archiveURL.path) {
            let mtime = (attrs[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
            let size = (attrs[.size] as? NSNumber)?.int64Value ?? 0
            return (mtime, size)
        }
        return (0, 0)
    }

    private func listAllEntries(in archiveURL: URL) throws -> [ArchiveEntryInfo] {
        let key = archiveURL.standardizedFileURL.path
        let sig = fileSignature(for: archiveURL)

        lock.lock()
        if let cached = entryIndexCache[key],
           cached.mtime == sig.mtime,
           cached.fileSize == sig.size {
            lock.unlock()
            return cached.entries
        }
        lock.unlock()

        let entries = try parseCentralDirectory(archiveURL: archiveURL)

        lock.lock()
        entryIndexCache[key] = CachedArchiveIndex(mtime: sig.mtime, fileSize: sig.size, entries: entries)
        lock.unlock()
        return entries
    }

    private func parseCentralDirectory(archiveURL: URL) throws -> [ArchiveEntryInfo] {
        let handle: FileHandle
        do {
            handle = try FileHandle(forReadingFrom: archiveURL)
        } catch {
            throw ArchiveError.fileNotReadable(archiveURL)
        }
        defer { try? handle.close() }

        let fileSize = try handle.seekToEnd()
        guard fileSize >= 22 else {
            throw ArchiveError.invalidZipFormat
        }

        let searchWindow = min(fileSize, 65_557)
        let searchStart = fileSize - searchWindow
        try handle.seek(toOffset: searchStart)
        guard let tailData = try handle.read(upToCount: Int(searchWindow)), tailData.count >= 22 else {
            throw ArchiveError.invalidZipFormat
        }

        var eocdOffsetInTail: Int? = nil
        var i = tailData.count - 22
        while i >= 0 {
            if tailData[i] == 0x50 &&
                tailData[i + 1] == 0x4B &&
                tailData[i + 2] == 0x05 &&
                tailData[i + 3] == 0x06 {
                let commentLen = Int(readUInt16LE(tailData, at: i + 20))
                if i + 22 + commentLen <= tailData.count {
                    eocdOffsetInTail = i
                    break
                }
            }
            i -= 1
        }

        guard let eocdIdx = eocdOffsetInTail else {
            throw ArchiveError.invalidZipFormat
        }

        let totalEntries = Int(readUInt16LE(tailData, at: eocdIdx + 10))
        let cdSize = UInt64(readUInt32LE(tailData, at: eocdIdx + 12))
        let cdOffset = UInt64(readUInt32LE(tailData, at: eocdIdx + 16))

        guard cdOffset + cdSize <= fileSize else {
            throw ArchiveError.invalidZipFormat
        }

        try handle.seek(toOffset: cdOffset)
        guard let cdData = try handle.read(upToCount: Int(cdSize)), UInt64(cdData.count) == cdSize else {
            throw ArchiveError.invalidZipFormat
        }

        var entries: [ArchiveEntryInfo] = []
        entries.reserveCapacity(totalEntries)

        var cursor = 0
        while cursor + 46 <= cdData.count {
            let sig = readUInt32LE(cdData, at: cursor)
            guard sig == 0x02014B50 else { break }

            let generalFlags = readUInt16LE(cdData, at: cursor + 8)
            let isEncrypted = (generalFlags & 0x0001) != 0
            let isUTF8Flag = (generalFlags & 0x0800) != 0
            let method = readUInt16LE(cdData, at: cursor + 10)
            let dosTime = readUInt16LE(cdData, at: cursor + 12)
            let dosDate = readUInt16LE(cdData, at: cursor + 14)
            var compSize = UInt64(readUInt32LE(cdData, at: cursor + 20))
            var uncompSize = UInt64(readUInt32LE(cdData, at: cursor + 24))
            let nameLen = Int(readUInt16LE(cdData, at: cursor + 28))
            let extraLen = Int(readUInt16LE(cdData, at: cursor + 30))
            let commentLen = Int(readUInt16LE(cdData, at: cursor + 32))
            var localOffset = UInt64(readUInt32LE(cdData, at: cursor + 42))

            let nameStart = cursor + 46
            let nameEnd = nameStart + nameLen
            guard nameEnd + extraLen + commentLen <= cdData.count else { break }

            let nameSlice = cdData.subdata(in: nameStart..<nameEnd)
            let path = Self.decodeEntryFilename(nameSlice, utf8Flag: isUTF8Flag)

            // Parse ZIP64 extended info extra field (0x0001) if needed
            if compSize == 0xFFFF_FFFF || uncompSize == 0xFFFF_FFFF || localOffset == 0xFFFF_FFFF {
                let extraStart = nameEnd
                let extraEnd = nameEnd + extraLen
                var exCursor = extraStart
                while exCursor + 4 <= extraEnd {
                    let headerID = readUInt16LE(cdData, at: exCursor)
                    let fieldSize = Int(readUInt16LE(cdData, at: exCursor + 2))
                    let fieldStart = exCursor + 4
                    if headerID == 0x0001 && fieldStart + fieldSize <= extraEnd {
                        var pos = fieldStart
                        if uncompSize == 0xFFFF_FFFF && pos + 8 <= fieldStart + fieldSize {
                            uncompSize = readUInt64LE(cdData, at: pos)
                            pos += 8
                        }
                        if compSize == 0xFFFF_FFFF && pos + 8 <= fieldStart + fieldSize {
                            compSize = readUInt64LE(cdData, at: pos)
                            pos += 8
                        }
                        if localOffset == 0xFFFF_FFFF && pos + 8 <= fieldStart + fieldSize {
                            localOffset = readUInt64LE(cdData, at: pos)
                        }
                        break
                    }
                    exCursor = fieldStart + fieldSize
                }
            }

            let modDate = parseDosDateTime(date: dosDate, time: dosTime)
            entries.append(
                ArchiveEntryInfo(
                    path: path,
                    compressedSize: compSize,
                    uncompressedSize: uncompSize,
                    compressionMethod: method,
                    localHeaderOffset: localOffset,
                    modifiedDate: modDate,
                    isEncrypted: isEncrypted
                )
            )

            cursor = nameEnd + extraLen + commentLen
        }

        return entries
    }

    /// Decodes ZIP entry names honoring general-purpose bit 11 (UTF-8), with UTF-8 -> GB18030/GBK -> CP437 -> Latin1 fallback.
    public static func decodeEntryFilename(_ data: Data, utf8Flag: Bool) -> String {
        if utf8Flag, let utf8 = String(data: data, encoding: .utf8) {
            return utf8
        }
        if let utf8 = String(data: data, encoding: .utf8) {
            return utf8
        }
        let gb18030 = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(
            CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)
        ))
        if let gb = String(data: data, encoding: gb18030) {
            return gb
        }
        let cp437 = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(
            CFStringEncoding(CFStringEncodings.dosLatinUS.rawValue)
        ))
        if let dos = String(data: data, encoding: cp437) {
            return dos
        }
        return String(data: data, encoding: .isoLatin1) ?? ""
    }

    // MARK: - Raw Deflate Decompression via zlib

    private func inflateRawDeflate(_ compressed: Data, expectedSize: Int) throws -> Data {
        if compressed.isEmpty { return Data() }

        var stream = z_stream()
        let initStatus = inflateInit2_(
            &stream,
            -MAX_WBITS,
            ZLIB_VERSION,
            Int32(MemoryLayout<z_stream>.size)
        )
        guard initStatus == Z_OK else {
            throw ArchiveError.decompressionFailed(initStatus)
        }
        defer { inflateEnd(&stream) }

        var output = Data()
        if expectedSize > 0 && expectedSize < 256 * 1024 * 1024 {
            output.reserveCapacity(expectedSize)
        }

        let chunkSize = 65_536
        var outBuffer = [UInt8](repeating: 0, count: chunkSize)

        let finalStatus: Int32 = compressed.withUnsafeBytes { rawBuf in
            guard let base = rawBuf.bindMemory(to: Bytef.self).baseAddress else {
                return Z_DATA_ERROR
            }
            stream.next_in = UnsafeMutablePointer<Bytef>(mutating: base)
            stream.avail_in = uInt(compressed.count)

            var status: Int32 = Z_OK
            while status == Z_OK {
                status = outBuffer.withUnsafeMutableBytes { outRaw in
                    stream.next_out = outRaw.bindMemory(to: Bytef.self).baseAddress
                    stream.avail_out = uInt(chunkSize)
                    return inflate(&stream, Z_NO_FLUSH)
                }

                let produced = chunkSize - Int(stream.avail_out)
                if produced > 0 {
                    output.append(outBuffer, count: produced)
                }

                if status == Z_STREAM_END {
                    break
                }
                if status == Z_BUF_ERROR && stream.avail_in == 0 {
                    break
                }
            }
            return status
        }

        guard finalStatus == Z_STREAM_END || finalStatus == Z_OK else {
            throw ArchiveError.decompressionFailed(finalStatus)
        }
        return output
    }

    // MARK: - Binary Helpers

    private func readUInt16LE(_ data: Data, at offset: Int) -> UInt16 {
        UInt16(data[offset]) | (UInt16(data[offset + 1]) << 8)
    }

    private func readUInt32LE(_ data: Data, at offset: Int) -> UInt32 {
        UInt32(data[offset])
            | (UInt32(data[offset + 1]) << 8)
            | (UInt32(data[offset + 2]) << 16)
            | (UInt32(data[offset + 3]) << 24)
    }

    private func readUInt64LE(_ data: Data, at offset: Int) -> UInt64 {
        let low = UInt64(readUInt32LE(data, at: offset))
        let high = UInt64(readUInt32LE(data, at: offset + 4))
        return low | (high << 32)
    }

    private func parseDosDateTime(date: UInt16, time: UInt16) -> Date? {
        guard date != 0 else { return nil }
        var comps = DateComponents()
        comps.year = Int((date >> 9) & 0x7F) + 1980
        comps.month = Int((date >> 5) & 0x0F)
        comps.day = Int(date & 0x1F)
        comps.hour = Int((time >> 11) & 0x1F)
        comps.minute = Int((time >> 5) & 0x3F)
        comps.second = Int((time & 0x1F) * 2)
        return Calendar(identifier: .gregorian).date(from: comps)
    }
}
