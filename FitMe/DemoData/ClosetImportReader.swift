#if STAGING
import AppleArchive
import Foundation
import System

/// Unpacks a closet file into an empty folder, checking every entry before it's written and the whole against the
/// manifest after. A file that fails any check throws, and the caller removes the folder. Staging and Debug only.
enum ClosetImportReader {
    enum ReadError: Error, Equatable {
        /// Not an Apple Archive, or cut short.
        case unreadable
        case noManifest
        case unknownFormat(Int)
        /// A link, a path outside the folder, a duplicate, an extra blob: nothing FitMe writes.
        case unexpectedEntry(String)
        /// What arrived differs from what the manifest lists (a missing photo, a wrong size, a file it doesn't name).
        case doesNotMatchManifest
        case noStore
        case tooLarge
    }

    /// Far more than any closet: a phone's photos of a few hundred pieces are a few hundred megabytes.
    static let maximumTotalBytes: Int64 = 8 << 30
    /// Far more files and folders than any closet has (a few per piece).
    static let maximumEntries = 100_000
    private static let maximumManifestBytes = 4 << 20

    /// Unpacks `file` into `folder` (which must not exist yet) and returns its manifest.
    static func unpack(_ file: URL, into folder: URL) throws -> ClosetFileManifest {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        guard let fileStream = ArchiveByteStream.fileStream(
            path: FilePath(file.path),
            mode: .readOnly,
            options: [],
            permissions: FilePermissions(rawValue: 0o644)
        ) else { throw ReadError.unreadable }
        defer { try? fileStream.close() }
        guard let decompressed = ArchiveByteStream.decompressionStream(readingFrom: fileStream) else {
            throw ReadError.unreadable
        }
        defer { try? decompressed.close() }
        guard let archive = ArchiveStream.decodeStream(readingFrom: decompressed) else { throw ReadError.unreadable }
        defer { try? archive.close() }

        var manifest: ClosetFileManifest?
        var seen: Set<String> = []
        var files: [String: Int64] = [:]
        var budget = Budget()
        while let header = try readHeader(archive) {
            try budget.countEntry()
            let entry = try Entry(header)
            guard seen.insert(entry.path).inserted else { throw ReadError.unexpectedEntry(entry.path) }
            if entry.path == ClosetFile.manifestName {
                manifest = try readManifest(entry, from: archive)
                continue
            }
            guard entry.path == ClosetFile.storeFolder || entry.path.hasPrefix(ClosetFile.storeFolder + "/") else {
                throw ReadError.unexpectedEntry(entry.path)
            }
            let destination = folder.appending(path: entry.path)
            guard let size = entry.size else {
                try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
                continue
            }
            try budget.count(bytes: size)
            try copyBlob(of: size, from: archive, to: destination)
            files[String(entry.path.dropFirst(ClosetFile.storeFolder.count + 1))] = size
        }
        guard let manifest else { throw ReadError.noManifest }
        let listed = Dictionary(manifest.files.map { ($0.path, $0.size) }, uniquingKeysWith: { first, _ in first })
        guard listed.count == manifest.files.count, listed == files else { throw ReadError.doesNotMatchManifest }
        guard (files[ClosetFile.storeName] ?? 0) > 0 else { throw ReadError.noStore }
        return manifest
    }

    /// A damaged or truncated stream throws here, whatever Apple Archive's own error.
    private static func readHeader(_ archive: ArchiveStream) throws -> ArchiveHeader? {
        do {
            return try archive.readHeader()
        } catch {
            throw ReadError.unreadable
        }
    }

    private static func readManifest(_ entry: Entry, from archive: ArchiveStream) throws -> ClosetFileManifest {
        guard let size = entry.size, size <= maximumManifestBytes else { throw ReadError.unexpectedEntry(entry.path) }
        var data = Data(count: Int(size))
        do {
            try data.withUnsafeMutableBytes { try archive.readBlob(key: ClosetArchiveWriter.dataKey, into: $0) }
        } catch {
            throw ReadError.unreadable
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        // The version is read on its own first: a newer file's manifest may not decode as this build's.
        struct Version: Decodable {
            var formatVersion: Int
        }
        guard let version = try? decoder.decode(Version.self, from: data) else { throw ReadError.noManifest }
        guard version.formatVersion == ClosetFile.formatVersion else {
            throw ReadError.unknownFormat(version.formatVersion)
        }
        guard let manifest = try? decoder.decode(ClosetFileManifest.self, from: data) else {
            throw ReadError.noManifest
        }
        return manifest
    }

    /// A piece at a time, so a big photo is never held whole.
    private static func copyBlob(of size: Int64, from archive: ArchiveStream, to destination: URL) throws {
        guard FileManager.default.createFile(atPath: destination.path, contents: nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        let handle = try FileHandle(forWritingTo: destination)
        defer { try? handle.close() }
        var buffer = Data(count: ClosetArchiveWriter.chunkSize)
        var left = size
        while left > 0 {
            let count = Int(min(left, Int64(buffer.count)))
            do {
                try buffer.withUnsafeMutableBytes {
                    try archive.readBlob(
                        key: ClosetArchiveWriter.dataKey,
                        into: UnsafeMutableRawBufferPointer(rebasing: $0[..<count])
                    )
                }
            } catch {
                throw ReadError.unreadable
            }
            try handle.write(contentsOf: buffer.prefix(count))
            left -= Int64(count)
        }
    }

    /// What a file may hold before it's refused as no closet: so many entries or bytes would fill the iPhone first.
    private struct Budget {
        private var entries = 0
        private var bytes: Int64 = 0

        mutating func countEntry() throws {
            entries += 1
            guard entries <= maximumEntries else { throw ReadError.tooLarge }
        }

        mutating func count(bytes size: Int64) throws {
            // Compared with what's left rather than added first: a size the file claims can be near Int64.max.
            guard size <= maximumTotalBytes - bytes else { throw ReadError.tooLarge }
            bytes += size
        }
    }

    /// One entry's header, if it's one FitMe writes: a plain file or folder, a relative path that stays inside the
    /// folder, and no data but the file's own.
    private struct Entry {
        let path: String
        /// Nil for a folder.
        let size: Int64?

        init(_ header: ArchiveHeader) throws {
            var type: UInt64?
            var path: String?
            var size: Int64?
            for field in header {
                switch field {
                case let .uint(key, value) where key == ArchiveHeader.FieldKey("TYP"):
                    type = value
                case let .string(key, value) where key == ArchiveHeader.FieldKey("PAT"):
                    path = value
                case let .blob(key, blobSize, _) where key == ClosetArchiveWriter.dataKey && size == nil:
                    size = Int64(clamping: blobSize)
                case .blob:
                    throw ReadError.unexpectedEntry(path ?? "?")
                default:
                    continue
                }
            }
            guard let path, ClosetImportReader.staysInside(path) else { throw ReadError.unexpectedEntry(path ?? "?") }
            switch type {
            case UInt64(ArchiveHeader.EntryType.regularFile.rawValue):
                self.size = size ?? 0
            case UInt64(ArchiveHeader.EntryType.directory.rawValue) where size == nil:
                self.size = nil
            default:
                throw ReadError.unexpectedEntry(path)
            }
            self.path = path
        }
    }

    /// No leading "/", no "." or ".." and no empty part: nothing written can land outside the folder. Apple
    /// Archive's decoder turns such paths down too; this doesn't rely on it.
    static func staysInside(_ path: String) -> Bool {
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        return !parts.isEmpty && parts.allSatisfy { !$0.isEmpty && $0 != "." && $0 != ".." }
    }
}
#endif
