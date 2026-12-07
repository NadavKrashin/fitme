import CryptoKit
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

    /// Why a saved upload isn't sent again (`--redraw`, `--rejudge`).
    static let mayShowFace = "the saved upload shows a face, or couldn't be checked for one: not sent"

    // MARK: Live

    func live(_ photo: URL, services: RunnerServices, tagOnly: Bool = false) async throws -> PhotoRecord {
        var record = PhotoRecord(photo: photo.lastPathComponent, source: photo.path)
        try OutputFolder.prepare(folder)
        let tagger = RecordingTagger(services.tagger)
        guard let reading = try await readPhoto(photo, tagger: tagger, into: &record, answer: { tagger.answer }),
              let prepared = try prepare(
                  reading,
                  into: &record
              ) else { return record }
        guard !tagOnly else {
            record.outcome = .notChecked
            record.detail = "tagged only: nothing drawn"
            return record
        }

        let drawing: StudioDrawing
        let start = Date()
        record.requestFields = record.uploadFields
        do {
            drawing = try await services.studio.render(prepared.request)
            record.durations.render = Date().timeIntervalSince(start)
        } catch {
            record.durations.render = Date().timeIntervalSince(start)
            record.outcome = .studioRequestFailed
            record.detail = Self.describe(error)
            return record
        }
        let timings = services.timings.timings
        record.durations.draw = timings.drawMilliseconds.map { $0 / 1000 }
        record.durations.judge = timings.judgeMilliseconds.map { $0 / 1000 }
        try drawing.image.write(to: folder.appending(path: Self.drawingFile(for: drawing.image)))
        record.drawingUploadSHA256 = Self.sha256(prepared.request.sourceJPEG)
        record.drawingSHA256 = Self.sha256(drawing.image)
        record.verdict = PhotoRecord.Judgment(drawing.verdict, tokens: timings.judgeTokens)
        try check(
            drawing.image,
            verdict: drawing.verdict,
            against: prepared.reference,
            background: prepared.request.background,
            into: &record
        )
        return record
    }

    // MARK: Stages

    /// The file, `process`, then `read` with `tagger`. Nil when any of them failed, with the record saying why: a
    /// photo that can't be read is a failed row, not the end of the batch. Throws only when this run can't save
    /// what it made.
    func readPhoto(
        _ photo: URL,
        tagger: any TaggingService,
        into record: inout PhotoRecord,
        expecting fingerprint: String? = nil,
        answer: () -> TaggedPhoto?
    ) async throws -> TaggedReading? {
        var start = Date()
        let processed: ProcessedPhoto
        do {
            let data = try Data(contentsOf: photo)
            record.sourceSHA256 = Self.sha256(data)
            if let fingerprint, fingerprint != record.sourceSHA256 {
                record.outcome = .photoChanged
                record.detail = "the photo changed since the earlier run"
                return nil
            }
            processed = try await pipeline.process(data)
            record.durations.process = Date().timeIntervalSince(start)
        } catch {
            record.outcome = .processFailed
            record.detail = Self.describe(error)
            return nil
        }
        try processed.taggingJPEG.write(to: folder.appending(path: File.tagging))
        if let reading = processed.reading {
            record.correction = Self.correction(reading)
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

    /// The correction's gains and how the light was read.
    private static func correction(_ reading: PhotoReading) -> PhotoRecord.Correction {
        let (correction, light) = (reading.correction, reading.light)
        return PhotoRecord.Correction(
            red: correction.red,
            green: correction.green,
            blue: correction.blue,
            exposure: light?.exposure ?? 1,
            referenceLightness: light?.referenceLightness,
            referenceChroma: light?.referenceChroma,
            isNeutral: light?.isNeutral,
            isTrusted: light?.isTrusted,
            exposureWanted: light?.exposureWanted,
            clipping: light?.clipping
        )
    }

    private func savePhoneVersion(of photo: ProcessedPhoto, into record: inout PhotoRecord) throws {
        try photo.cutoutPNG.write(to: folder.appending(path: File.phone))
        record.phoneIsCutOut = photo.hasCutout
        record.colors = photo.colors.map(PhotoRecord.Color.init)
    }

    /// The studio request, as `StudioPhotoMaker` prepares it for the draft this reading makes. Nil when there's
    /// nothing to draw from.
    func prepare(
        _ read: TaggedReading,
        into record: inout PhotoRecord
    ) throws -> (request: StudioRequest, reference: StudioReference)? {
        // As the app: a close-up is never sent on its own; the owner may send a whole piece's cutout by hand.
        guard !read.photo.isTooClose else {
            record.outcome = .tooClose
            record.detail = read.photo.studioSource == nil ? "nothing kept to send" : "a cutout kept to send by hand"
            return nil
        }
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
        record.uploadSHA256 = Self.sha256(prepared.request.sourceJPEG)
        record.uploadFields = Self.sentFields(prepared.request)
        record.studioSource = read.photo.studioSourceIsCrop ? "crop" : "cutout"
        record.reference = switch prepared.reference {
        case .piece: "piece"
        case .crop: "crop"
        }
        record.background = prepared.request.background.rawValue
        return prepared
    }

    /// The drawing as the app takes it: the verdict first (`StudioDrawing.accepted`), then `studioCutout`
    /// (`readStudio`, which it is), with what that same pass measured. A drawing from before the judge has no verdict
    /// and goes straight to the cutting out.
    func check(
        _ drawn: Data,
        verdict: StudioVerdict?,
        against reference: StudioReference,
        background: StudioBackground,
        into record: inout PhotoRecord
    ) throws {
        if let verdict {
            do {
                _ = try StudioDrawing(image: drawn, verdict: verdict).accepted()
            } catch StudioPhotoError.judgedDifferent {
                record.outcome = .judgedDifferent
                return
            } catch {
                record.outcome = .judgeUnavailable
                return
            }
        }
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
                phone: palettes.phone?.map(PhotoRecord.Color.init),
                studio: palettes.studio.map(PhotoRecord.Color.init)
            )
        }
        record.addsColor = reading.measured.addsColor
        switch reading.cutout {
        case let .success(cutout):
            try cutout.write(to: folder.appending(path: File.studio))
            // Measured as the phone's colors are (`ImagePipeline.cutOut`): the production extractor on opaque pixels.
            record.studioColors = try ColorExtractor
                .dominantColors(in: ImagePipeline.samplePixels(of: ImagePipeline.decode(cutout), onlyOpaque: true))
                .map(PhotoRecord.Color.init)
            record.outcome = .accepted
            record.fidelity = "accepted"
            if verdict == nil {
                record.detail = "not judged: drawn before the judge"
            }
        case .failure(StudioPhotoError.backgroundChanged):
            record.outcome = .backgroundChanged
        case .failure(StudioPhotoError.noPiece):
            record.outcome = .noPiece
        case let .failure(error):
            record.outcome = .unreadableDrawing
            record.detail = Self.describe(error)
        }
    }

    // MARK: Helpers

    /// The drawing saved in `folder` (`drawing.jpg`, or another image type), if there is one.
    static func drawing(in folder: URL) -> URL? {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return files.first { $0.lastPathComponent.hasPrefix(File.drawingName + ".") }
    }

    /// The studio photo shown for a photo's folder in a run's output: its own, or else the earlier run's a phone replay
    /// kept in `earlier-studio`. The contact sheet and `colors.md` both go by it.
    static func studioPhoto(in folder: URL) -> (file: URL, isEarlier: Bool)? {
        let own = folder.appending(path: File.studio)
        if FileManager.default.fileExists(atPath: own.path) {
            return (own, false)
        }
        let kept = folder.appending(path: File.earlierStudio).appending(path: File.studio)
        return FileManager.default.fileExists(atPath: kept.path) ? (kept, true) : nil
    }

    /// An earlier run's file, copied into `destination` under its name, when that run made it.
    func copyIfThere(_ file: URL, into destination: URL) throws {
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

    /// The request's fields as `ProxyStudio` sends them: the name as the proxy takes it, and a field left out absent.
    static func sentFields(_ request: StudioRequest) -> [String: String] {
        [
            "name": request.name.flatMap(ProxyStudio.sendableName),
            "neckline": request.neckline?.rawValue,
            "category": request.category?.rawValue,
            "background": request.background.rawValue,
        ].compactMapValues(\.self)
    }

    /// SHA-256, in hex.
    static func sha256(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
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
