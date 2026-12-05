import Foundation

/// Runs the app's photo pipeline on a folder of photos, on the Mac with real Vision: what the closet's photo import
/// does on the phone, from the photo to the studio result. See `RunnerOptions.usage` and `make ingestion-run`.
///
/// Photos and everything made from them stay in the output folder, which must be outside the checkout. The report
/// and the console hold measurements only, never image bytes.
@main
enum IngestionRunner {
    /// The FitMe checkout this was built from (this file is `scripts/ingestion-runner/IngestionRunner.swift`).
    private static let checkout = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    private static let photoTypes: Set<String> = ["jpg", "jpeg", "png", "heic"]

    static func main() async {
        do {
            try await run(RunnerOptions.parse(Array(CommandLine.arguments.dropFirst())))
        } catch {
            FileHandle.standardError.write(Data("IngestionRunner: \(error)\n".utf8))
            exit(1)
        }
    }

    private static func run(_ options: RunnerOptions) async throws {
        let out = resolved(options.out)
        let root = resolved(checkout)
        guard !isWithin(out, root) else { throw RunnerError.outInsideCheckout(out.path) }
        // The photos, or an earlier run being replayed, must never be inside the output or hold it.
        let input = switch options.mode {
        case let .live(photos): resolved(photos)
        case let .replay(earlier, _, _): resolved(earlier)
        }
        guard !isWithin(out, input), !isWithin(input, out) else {
            throw RunnerError.usage("--out must be apart from \(input.path): not it, inside it, or holding it")
        }
        try OutputFolder.claim(out)

        var records: [PhotoRecord] = []
        switch options.mode {
        case .live:
            let services = try RunnerServices.live()
            let files = try FileManager.default.contentsOfDirectory(at: input, includingPropertiesForKeys: nil)
                .filter { isPhotoName($0.lastPathComponent) && options.includes($0.lastPathComponent) }
                .sorted { $0.lastPathComponent < $1.lastPathComponent }
            let heading = "Live run through \(RunnerServices.stagingProxy.host() ?? "the staging proxy"), " +
                "\(files.count) photos from \(input.path)."
            for file in files {
                let run = PhotoRun(folder: out.appending(path: file.lastPathComponent))
                let record = try await run.live(file, services: services)
                report(record)
                records.append(record)
                // Written after each photo, so a run stopped half-way keeps what it paid for.
                try RunReport.write(records, heading: heading, to: out)
            }
            try RunReport.write(records, heading: heading, to: out)
        case let .replay(_, stages, rejudges):
            let judge = rejudges ? try RunnerServices.live().judge : nil
            let source = input
            let earlierRecords = try RunReport.read(from: source)
                .filter { isPhotoName($0.photo) && options.includes($0.photo) }
            let heading = "Replay of \(source.path), stages run again: " +
                "\(stages.map(\.rawValue).sorted().joined(separator: ", ")). " +
                (rejudges ? "Each drawing was judged again by the staging proxy; nothing was drawn." :
                    "Nothing was sent.")
            for earlierRecord in earlierRecords {
                let run = PhotoRun(folder: out.appending(path: earlierRecord.photo))
                let record = try await run.replay(
                    earlierRecord,
                    from: source.appending(path: earlierRecord.photo),
                    stages: stages,
                    judge: judge
                )
                report(record)
                records.append(record)
            }
            try RunReport.write(records, heading: heading, to: out)
        }
        try ContactSheet.write(records, from: out)
        say("Wrote \(out.appending(path: RunReport.markdown).path) and \(out.appending(path: ContactSheet.file).path)")
    }

    /// One line per photo: its outcome and why.
    private static func report(_ record: PhotoRecord) {
        say("\(record.photo): \(record.outcome?.rawValue ?? "?") \(record.why)")
    }

    /// A line on the console, unbuffered, so a run sent to a file shows its progress as it goes.
    private static func say(_ line: String) {
        FileHandle.standardOutput.write(Data((line + "\n").utf8))
    }

    /// A photo's file name, with no path in it: its folder in the output is emptied before it's written, so a name
    /// read from an earlier report must never lead out of it.
    private static func isPhotoName(_ name: String) -> Bool {
        !name.contains("/") && photoTypes.contains(URL(fileURLWithPath: name).pathExtension.lowercased())
    }

    /// Whether `path` is `folder` or inside it; both resolved.
    private static func isWithin(_ path: URL, _ folder: URL) -> Bool {
        path.path == folder.path || path.path.hasPrefix(folder.path + "/")
    }

    /// The path with every symbolic link in it resolved (`/tmp` is `/private/tmp`), including for a folder that
    /// doesn't exist yet: its nearest existing parent is resolved.
    private static func resolved(_ url: URL) -> URL {
        var existing = url.standardizedFileURL
        var rest: [String] = []
        while !FileManager.default.fileExists(atPath: existing.path), existing.pathComponents.count > 1 {
            rest.insert(existing.lastPathComponent, at: 0)
            existing.deleteLastPathComponent()
        }
        return rest.reduce(existing.resolvingSymlinksInPath()) { $0.appending(path: $1) }
    }
}

private extension RunnerOptions {
    func includes(_ photo: String) -> Bool {
        only?.contains(photo) ?? true
    }
}
