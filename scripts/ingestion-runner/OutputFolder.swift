import Foundation

/// The runner only ever empties or replaces folders it made itself: each holds a marker file. Anything else in the
/// way (the photos, someone's own folder) is refused, never deleted.
enum OutputFolder {
    static let marker = ".fitme-ingestion-runner"

    /// The output folder, made and marked when new. An existing one is taken only when it's empty or marked.
    static func claim(_ out: URL) throws {
        let manager = FileManager.default
        if manager.fileExists(atPath: out.path) {
            let contents = try manager.contentsOfDirectory(atPath: out.path)
            guard contents.isEmpty || contents.contains(marker) else { throw RunnerError.notRunnerFolder(out.path) }
        } else {
            try manager.createDirectory(at: out, withIntermediateDirectories: true)
        }
        try mark(out)
    }

    /// A photo's folder in the output, empty and marked: one from an earlier run is emptied, but only if it's marked.
    static func prepare(_ folder: URL) throws {
        let manager = FileManager.default
        var isDirectory: ObjCBool = false
        if manager.fileExists(atPath: folder.path, isDirectory: &isDirectory) {
            guard isDirectory.boolValue, manager.fileExists(atPath: folder.appending(path: marker).path) else {
                throw RunnerError.notRunnerFolder(folder.path)
            }
            try manager.removeItem(at: folder)
        }
        try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        try mark(folder)
    }

    private static func mark(_ folder: URL) throws {
        try Data("Made by FitMe's ingestion runner, which may empty it.\n".utf8)
            .write(to: folder.appending(path: marker), options: .atomic)
    }
}
