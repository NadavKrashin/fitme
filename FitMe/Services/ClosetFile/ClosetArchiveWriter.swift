import AppleArchive
import Foundation
import System

/// Packs a store's snapshot folder into a closet file, a piece of a file at a time: a closet can be several hundred
/// megabytes of photos, and none of it is held in memory whole.
enum ClosetArchiveWriter {
    enum WriteError: Error {
        case couldNotOpen
        /// Something in the snapshot that isn't a plain file or folder (Core Data doesn't make one).
        case unexpectedEntry(String)
    }

    static let chunkSize = 1 << 20

    /// Writes `manifest` with the file list of `snapshot` filled in, then every file and folder in it (hidden ones
    /// included: the photos live in a hidden folder whose name Core Data chooses). `progress` gets 0...1 by bytes, in
    /// steps of a percent.
    static func write(
        snapshot: URL,
        manifest: ClosetFileManifest,
        to file: URL,
        progress: (Double) -> Void
    ) throws {
        let entries = try contents(of: snapshot)
        var manifest = manifest
        manifest.files = entries.compactMap { entry in entry.size.map { .init(path: entry.path, size: $0) } }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let manifestData = try encoder.encode(manifest)
        let total = max(1, manifest.files.reduce(0) { $0 + $1.size })

        guard let fileStream = ArchiveByteStream.fileStream(
            path: FilePath(file.path),
            mode: .writeOnly,
            options: [.create, .truncate],
            permissions: FilePermissions(rawValue: 0o644)
        ) else { throw WriteError.couldNotOpen }
        defer { try? fileStream.close() }
        guard let compressed = ArchiveByteStream.compressionStream(using: .lzfse, writingTo: fileStream) else {
            throw WriteError.couldNotOpen
        }
        defer { try? compressed.close() }
        guard let archive = ArchiveStream.encodeStream(writingTo: compressed) else { throw WriteError.couldNotOpen }
        defer { try? archive.close() }

        try archive.writeHeader(header(path: ClosetFile.manifestName, fileSize: manifestData.count))
        try manifestData.withUnsafeBytes { try archive.writeBlob(key: dataKey, from: $0) }
        try archive.writeHeader(header(path: ClosetFile.storeFolder, fileSize: nil))
        var written: Int64 = 0
        var reported = -1
        for entry in entries {
            let path = ClosetFile.storeFolder + "/" + entry.path
            guard let size = entry.size else {
                try archive.writeHeader(header(path: path, fileSize: nil))
                continue
            }
            try archive.writeHeader(header(path: path, fileSize: Int(size)))
            let handle = try FileHandle(forReadingFrom: snapshot.appending(path: entry.path))
            defer { try? handle.close() }
            var left = size
            while left > 0 {
                let chunk = try handle.read(upToCount: Int(min(left, Int64(chunkSize)))) ?? Data()
                // The file shrank after it was listed: the snapshot is private, so this would be a bug, not a race.
                guard !chunk.isEmpty else { throw WriteError.unexpectedEntry(entry.path) }
                try chunk.withUnsafeBytes { try archive.writeBlob(key: dataKey, from: $0) }
                left -= Int64(chunk.count)
                written += Int64(chunk.count)
                // Whole percents only: a big closet has hundreds of chunks, and each report crosses to the screen.
                let percent = Int(written * 100 / total)
                if percent != reported {
                    reported = percent
                    progress(Double(percent) / 100)
                }
            }
        }
        // Closed here, in order, so an error finishing the file is thrown rather than left to the `defer`s.
        try archive.close()
        try compressed.close()
        try fileStream.close()
    }

    /// Every folder (size nil) and file under `root`, as paths relative to it, folders before what's in them.
    private static func contents(of root: URL) throws -> [(path: String, size: Int64?)] {
        let keys: [URLResourceKey] = [.isRegularFileKey, .isDirectoryKey, .fileSizeKey]
        guard let walk = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys) else {
            throw WriteError.couldNotOpen
        }
        let rootPath = root.standardizedFileURL.path + "/"
        var found: [(path: String, size: Int64?)] = []
        for case let url as URL in walk {
            let values = try url.resourceValues(forKeys: Set(keys))
            let path = String(url.standardizedFileURL.path.dropFirst(rootPath.count))
            if values.isDirectory == true {
                found.append((path, nil))
            } else if values.isRegularFile == true {
                found.append((path, Int64(values.fileSize ?? 0)))
            } else {
                throw WriteError.unexpectedEntry(path)
            }
        }
        return found.sorted { $0.path < $1.path }
    }

    static var dataKey: ArchiveHeader.FieldKey {
        ArchiveHeader.FieldKey("DAT")
    }

    /// A file (with its size) or a folder (nil). Only the type, path, mode and data: nothing about the phone it came
    /// from (owner, times, extended attributes).
    static func header(path: String, fileSize: Int?) -> ArchiveHeader {
        let header = ArchiveHeader()
        let type: ArchiveHeader.EntryType = fileSize == nil ? .directory : .regularFile
        header.append(.uint(key: ArchiveHeader.FieldKey("TYP"), value: UInt64(type.rawValue)))
        header.append(.string(key: ArchiveHeader.FieldKey("PAT"), value: path))
        header.append(.uint(key: ArchiveHeader.FieldKey("MOD"), value: fileSize == nil ? 0o755 : 0o644))
        if let fileSize {
            header.append(.blob(key: dataKey, size: UInt64(fileSize)))
        }
        return header
    }
}
