import FitEngine
import Foundation

/// One photo through the app's chain: `ImagePipeline.process`, `TaggingService.read` (tagging, then the crop to its
/// box), the studio request as `StudioPhotoMaker` prepares it, `ProxyStudio.render`, and
/// `ImagePipeline.studioCutout`. What each stage made is saved in the photo's folder; what was measured, in its record.
struct PhotoRun {
    /// The files kept in each photo's folder.
    enum File {
        static let tagging = "tagging.jpg"
        static let taggingAnswer = "tagging.json"
        static let phone = "phone.png"
        static let upload = "upload.jpg"
        static let studio = "studio.png"
        static let drawingName = "drawing"
        /// Where a replay that runs the phone stage again keeps the earlier run's drawing and studio photo.
        static let earlierStudio = "earlier-studio"
    }

    let pipeline = ImagePipeline()
    let folder: URL

    // MARK: Live

    func live(_ photo: URL, services: RunnerServices) async throws -> PhotoRecord {
        var record = PhotoRecord(photo: photo.lastPathComponent, source: photo.path)
        try OutputFolder.prepare(folder)
        let tagger = RecordingTagger(services.tagger)
        guard let reading = try await readPhoto(photo, tagger: tagger, into: &record, answer: { tagger.answer }),
              let prepared = try prepare(
                  reading,
                  into: &record
              ) else { return record }

        let drawn: Data
        let start = Date()
        do {
            drawn = try await services.studio.render(prepared.request)
            record.durations.render = Date().timeIntervalSince(start)
        } catch {
            record.durations.render = Date().timeIntervalSince(start)
            record.outcome = .studioRequestFailed
            record.detail = Self.describe(error)
            return record
        }
        try drawn.write(to: folder.appending(path: Self.drawingFile(for: drawn)))
        try check(drawn, against: prepared.reference, background: prepared.request.background, into: &record)
        return record
    }

    // MARK: Replay

    /// The local stages again on what an earlier run saved in `earlier` (its folder for this photo).
    ///
    /// With the phone stage, everything about the phone comes from the new pass, and the earlier run's studio result
    /// (its outcome, measurements, drawing and studio photo) is kept apart, in `earlierStudio`, whatever the new pass
    /// makes of the photo. With the studio stage, the saved drawing is cut out and checked again, against the new
    /// phone version or the saved one.
    func replay(
        _ earlierRecord: PhotoRecord,
        from earlier: URL,
        stages: Set<RunnerOptions.Stage>
    ) async throws -> PhotoRecord {
        try OutputFolder.prepare(folder)
        let drawing = try FileManager.default.contentsOfDirectory(at: earlier, includingPropertiesForKeys: nil)
            .first { $0.lastPathComponent.hasPrefix(File.drawingName + ".") }
        var record: PhotoRecord
        let reference: StudioReference?
        if stages.contains(.phone) {
            record = PhotoRecord(photo: earlierRecord.photo, source: earlierRecord.source)
            record.earlierStudio = PhotoRecord.EarlierStudio(earlierRecord)
            let kept = folder.appending(path: File.earlierStudio)
            try FileManager.default.createDirectory(at: kept, withIntermediateDirectories: true)
            for file in [drawing, earlier.appending(path: File.studio)].compactMap(\.self) {
                try copyIfThere(file, into: kept)
            }
            guard let saved = earlierRecord.tagging else {
                record.outcome = .taggingFailed
                record.detail = "no saved tagging answer"
                return record
            }
            guard let reading = try await readPhoto(
                URL(fileURLWithPath: earlierRecord.source),
                tagger: SavedTagger(saved: saved),
                into: &record,
                answer: { saved.tagged }
            ), let prepared = try prepare(reading, into: &record) else { return record }
            reference = prepared.reference
            // The saved drawing was asked for on the earlier background; it's checked against that one.
            record.backgroundNowChosen = prepared.request.background.rawValue
            record.background = earlierRecord.background
            guard stages.contains(.studio) else {
                record.outcome = .notChecked
                return record
            }
        } else {
            record = earlierRecord
            for name in [File.tagging, File.taggingAnswer, File.phone, File.upload] {
                try copyIfThere(earlier.appending(path: name), into: folder)
            }
            guard stages.contains(.studio) else {
                try drawing.map { try copyIfThere($0, into: folder) }
                try copyIfThere(earlier.appending(path: File.studio), into: folder)
                return record
            }
            record.durations = PhotoRecord.Durations()
            (record.border, record.palettes, record.fidelity, record.detail) = (nil, nil, nil, nil)
            reference = try earlierRecord.reference.map { kind in
                kind == "piece"
                    ? try .piece(Data(contentsOf: earlier.appending(path: File.phone)))
                    : try .crop(Data(contentsOf: earlier.appending(path: File.upload)))
            }
        }
        guard let reference else { return record }
        guard let drawing, let background = record.background.flatMap(StudioBackground.init(rawValue:)) else {
            record.outcome = .noSavedDrawing
            return record
        }
        try copyIfThere(drawing, into: folder)
        try check(Data(contentsOf: drawing), against: reference, background: background, into: &record)
        return record
    }

    // MARK: Stages

    /// The file, `process`, then `read` with `tagger`. Nil when any of them failed, with the record saying why: a
    /// photo that can't be read is a failed row, not the end of the batch. Throws only when this run can't save
    /// what it made.
    private func readPhoto(
        _ photo: URL,
        tagger: any TaggingService,
        into record: inout PhotoRecord,
        answer: () -> TaggedPhoto?
    ) async throws -> TaggedReading? {
        var start = Date()
        let processed: ProcessedPhoto
        do {
            processed = try await pipeline.process(Data(contentsOf: photo))
            record.durations.process = Date().timeIntervalSince(start)
        } catch {
            record.outcome = .processFailed
            record.detail = Self.describe(error)
            return nil
        }
        try processed.taggingJPEG.write(to: folder.appending(path: File.tagging))
        if let reading = processed.reading {
            let correction = reading.correction
            record.correction = PhotoRecord.Correction(
                red: correction.red,
                green: correction.green,
                blue: correction.blue,
                exposure: 1 / (0.2126 / correction.red + 0.7152 / correction.green + 0.0722 / correction.blue)
            )
            record.instances = reading.instances.masks.count
        }

        start = Date()
        let read: TaggedReading
        do {
            read = try await tagger.read(processed, listing: nil, processor: pipeline)
            record.durations.read = Date().timeIntervalSince(start)
        } catch {
            record.durations.read = Date().timeIntervalSince(start)
            record.outcome = .taggingFailed
            record.detail = Self.describe(error)
            // The app keeps the untagged photo's phone version on the draft.
            try savePhoneVersion(of: processed, into: &record)
            return nil
        }
        let tagged = answer().map(SavedTagging.init)
        record.tagging = tagged
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(tagged).write(to: folder.appending(path: File.taggingAnswer))

        try savePhoneVersion(of: read.photo, into: &record)
        if let reading = read.photo.reading, let box = tagged?.itemBox, !reading.instances.isEmpty,
           let lift = ImagePipeline.BoxLift(
               in: reading.photoRect(for: box, margin: ImagePipeline.boxMargin),
               of: reading.instances
           ) {
            record.boxCoverage = lift.coverage
            record.boxSpill = lift.spill
        }
        return read
    }

    private func savePhoneVersion(of photo: ProcessedPhoto, into record: inout PhotoRecord) throws {
        try photo.cutoutPNG.write(to: folder.appending(path: File.phone))
        record.phoneIsCutOut = photo.hasCutout
        record.colors = photo.colors.map(PhotoRecord.Color.init)
    }

    /// The studio request, as `StudioPhotoMaker` prepares it for the draft this reading makes. Nil when there's
    /// nothing to draw from.
    private func prepare(
        _ read: TaggedReading,
        into record: inout PhotoRecord
    ) throws -> (request: StudioRequest, reference: StudioReference)? {
        guard let source = read.photo.studioSource else {
            record.outcome = .ineligible
            return nil
        }
        // As `CaptureModel` hands a tagged photo to its draft (`startStudio`), and the draft to `StudioPhotoMaker`.
        let prepared = StudioRequest.prepared(
            from: StudioSource(
                image: source,
                isCrop: read.photo.studioSourceIsCrop,
                phoneCutout: read.photo.cutoutPNG,
                neckline: read.neckline
            ),
            category: read.tags.category,
            name: read.tags.name,
            colors: read.photo.colors
        )
        try prepared.request.sourceJPEG.write(to: folder.appending(path: File.upload))
        record.studioSource = read.photo.studioSourceIsCrop ? "crop" : "cutout"
        record.reference = switch prepared.reference {
        case .piece: "piece"
        case .crop: "crop"
        }
        record.background = prepared.request.background.rawValue
        return prepared
    }

    /// `studioCutout` on the drawing (`readStudio`, which it is), with what that same pass measured.
    private func check(
        _ drawn: Data,
        against reference: StudioReference,
        background: StudioBackground,
        into record: inout PhotoRecord
    ) throws {
        let start = Date()
        let reading = ImagePipeline.readStudio(drawn, against: reference, background: background)
        record.durations.studioCutout = Date().timeIntervalSince(start)
        record.border = reading.measured.border.map { border in
            PhotoRecord.Border(
                median: [border.red, border.green, border.blue],
                agreement: border.agreement,
                isAsAsked: background.isDrawn(on: border)
            )
        }
        record.palettes = reading.measured.palettes.map { palettes in
            PhotoRecord.Palettes(
                phone: palettes.phone.map(PhotoRecord.Color.init),
                studio: palettes.studio.map(PhotoRecord.Color.init),
                phoneIsCutOut: reference.isCutOut
            )
        }
        switch reading.cutout {
        case let .success(cutout):
            try cutout.write(to: folder.appending(path: File.studio))
            record.outcome = .accepted
            record.fidelity = "accepted"
        case .failure(StudioPhotoError.backgroundChanged):
            record.outcome = .backgroundChanged
        case .failure(StudioPhotoError.noPiece):
            record.outcome = .noPiece
        case let .failure(StudioPhotoError.colorsChanged(problem)):
            record.outcome = .colorsChanged
            record.fidelity = problem
        case let .failure(error):
            record.outcome = .unreadableDrawing
            record.detail = Self.describe(error)
        }
    }

    // MARK: Helpers

    /// An earlier run's file, copied into `destination` under its name, when that run made it.
    private func copyIfThere(_ file: URL, into destination: URL) throws {
        guard FileManager.default.fileExists(atPath: file.path) else { return }
        try FileManager.default.copyItem(at: file, to: destination.appending(path: file.lastPathComponent))
    }

    /// The kind of failure: a status and the proxy's error type, or the error's kind. Never what the proxy said.
    static func describe(_ error: Error) -> String {
        switch error {
        case let ClaudeError.api(status, type, _): "status \(status) \(type ?? "")"
        case let error as ClaudeError: "\(error)"
        case let error as StudioPhotoError: "\(error)"
        case let error as URLError: "URLError \(error.code.rawValue)"
        case let error as TaggingError: "\(error)"
        default: "\(type(of: error))"
        }
    }

    static func drawingFile(for data: Data) -> String {
        let ext = switch Array(data.prefix(4)) {
        case [0x89, 0x50, 0x4E, 0x47]: "png"
        case let bytes where bytes.starts(with: [0xFF, 0xD8]): "jpg"
        default: "img"
        }
        return "\(File.drawingName).\(ext)"
    }
}
