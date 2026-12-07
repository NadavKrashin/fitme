import FitEngine
import Foundation

/// The fields of a studio request a `--redraw` sends instead of the saved ones: from a JSON object whose keys are
/// `name`, `neckline`, `category` and `background`, a string to send, or null to leave the field out. The background
/// can be changed but not left out: the proxy needs one.
struct StudioFields {
    private var overrides: [String: String?] = [:]

    init() {}

    init(contentsOf file: URL) throws {
        guard let object = try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any] else {
            throw RunnerError.usage("--fields must hold a JSON object")
        }
        for (key, value) in object {
            guard ["name", "neckline", "category", "background"].contains(key) else {
                throw RunnerError.usage("--fields: unknown field \(key)")
            }
            switch value {
            case is NSNull where key == "background":
                throw RunnerError.usage("--fields: the background can be changed, not left out")
            case is NSNull: overrides[key] = .some(nil)
            case let text as String where Self.isSupported(text, for: key): overrides[key] = .some(text)
            case let text as String: throw RunnerError.usage("--fields: \(key) \"\(text)\" isn't one the app sends")
            default: throw RunnerError.usage("--fields: \(key) must be a string or null")
            }
        }
    }

    /// Whether the app could send `value` for `key`: a name as the proxy takes it, or one of the app's own words.
    private static func isSupported(_ value: String, for key: String) -> Bool {
        switch key {
        case "name": ProxyStudio.sendableName(value) == value
        case "neckline": Neckline(rawValue: value) != nil
        case "category": ItemCategory(rawValue: value) != nil
        case "background": StudioBackground(rawValue: value) != nil
        default: false
        }
    }

    /// `saved`, with the overrides put in.
    func applied(to saved: [String: String]) -> [String: String] {
        var fields = saved
        for (key, value) in overrides {
            fields[key] = value
        }
        return fields
    }
}

/// A saved upload drawn again: to compare prompts and fields on the same upload.
extension PhotoRun {
    func redraw(
        _ earlierRecord: PhotoRecord,
        from earlier: URL,
        fields: StudioFields,
        services: RunnerServices
    ) async throws -> PhotoRecord {
        try OutputFolder.prepare(folder)
        var record = earlierRecord
        (record.border, record.palettes, record.fidelity, record.addsColor, record.verdict) = (nil, nil, nil, nil, nil)
        (record.studioColors, record.failedPairing, record.verdictHistory) = (nil, nil, nil)
        (record.outcome, record.detail) = (nil, nil)
        record.durations = PhotoRecord.Durations(process: record.durations.process, read: record.durations.read)
        for name in [File.tagging, File.taggingAnswer, File.phone, File.upload] {
            try copyIfThere(earlier.appending(path: name), into: folder)
        }
        guard let (upload, reference) = try Self.savedUpload(of: earlierRecord, in: earlier) else {
            record.outcome = .noSavedDrawing
            record.detail = "no saved upload to draw from"
            return record
        }
        guard let pass = Self.preparedPass(of: earlierRecord), Self.sha256(upload) == pass.digest else {
            record.outcome = .uploadUnverified
            record.detail = "the saved upload isn't the one its phone pass recorded, or that pass predates " +
                "recorded uploads: replay its phone stage first"
            return record
        }
        // The app sends a raw crop only when it shows no face, and a run from before that check may have saved one
        // nobody looked at. The cutout ("piece") holds only what was lifted, and goes as before.
        if case .crop = reference, await !pipeline.isFaceFree(crop: upload) {
            record.outcome = .ineligible
            record.detail = Self.mayShowFace
            return record
        }
        // A refused record keeps its replay provenance above, so a later --redraw of it is refused too; a verified one
        // is a new drawing of this pass, with nothing of an earlier one.
        (record.earlierStudio, record.backgroundNowChosen) = (nil, nil)
        (record.uploadSHA256, record.uploadFields) = (pass.digest, pass.fields)
        let request = try request(from: upload, fields: fields.applied(to: pass.fields), photo: earlierRecord.photo)
        // What is actually sent, as `ProxyStudio` sends it.
        record.requestFields = Self.sentFields(request)
        record.background = request.background.rawValue
        let start = Date()
        let drawing: StudioDrawing
        do {
            drawing = try await services.studio.render(request)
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
        (record.drawingUploadSHA256, record.drawingSHA256) = (Self.sha256(upload), Self.sha256(drawing.image))
        record.verdict = PhotoRecord.Judgment(drawing.verdict, tokens: timings.judgeTokens)
        try check(
            drawing.image,
            verdict: drawing.verdict,
            against: reference,
            background: request.background,
            into: &record
        )
        return record
    }

    /// The saved upload and its reference. They and the fields all come from the record's last phone pass: the
    /// photo's folder holds that pass's files, whatever drawing a phone replay kept apart in `earlier-studio`. Nil
    /// when there's no upload, or the record doesn't say what its reference was.
    private static func savedUpload(of record: PhotoRecord, in earlier: URL) throws -> (Data, StudioReference)? {
        let uploadFile = earlier.appending(path: File.upload)
        guard FileManager.default.fileExists(atPath: uploadFile.path),
              let reference = try record.reference.map({ kind -> StudioReference in
                  kind == "piece"
                      ? try .piece(Data(contentsOf: earlier.appending(path: File.phone)))
                      : try .crop(Data(contentsOf: uploadFile))
              })
        else { return nil }
        return try (Data(contentsOf: uploadFile), reference)
    }

    /// The digest of the upload the record's last phone pass prepared, and the fields it prepared with it. A record
    /// from before uploads were recorded on their own has only its drawing's pair: its upload is accepted only as the
    /// one that drawing was drawn from, with the fields it was drawn with (rebuilt from the tags for a run from before
    /// those were recorded). Nil when there's no digest to check against, or when that record is a phone replay's:
    /// its upload may match the drawing's byte for byte while the pass chose another background, so the drawing's
    /// fields aren't the pass's. Its phone stage is replayed again first, which records them.
    private static func preparedPass(of record: PhotoRecord) -> (digest: String, fields: [String: String])? {
        if let digest = record.uploadSHA256, let fields = record.uploadFields {
            return (digest, fields)
        }
        guard let digest = record.drawingUploadSHA256, record.backgroundNowChosen == nil, record.earlierStudio == nil
        else { return nil }
        return (digest, record.requestFields ?? [
            "name": record.tagging.flatMap { ProxyStudio.sendableName($0.tags.name) },
            "neckline": record.tagging?.neckline.rawValue,
            "category": record.tagging?.tags.category.rawValue,
            "background": record.background,
        ].compactMapValues(\.self))
    }

    /// The request the app would send with `fields`.
    private func request(from upload: Data, fields: [String: String], photo: String) throws -> StudioRequest {
        guard let background = fields["background"].flatMap(StudioBackground.init(rawValue:)) else {
            throw RunnerError.usage("no background the app knows for \(photo)")
        }
        return StudioRequest(
            sourceJPEG: upload,
            background: background,
            category: fields["category"].flatMap(ItemCategory.init(rawValue:)),
            name: fields["name"],
            neckline: fields["neckline"].flatMap(Neckline.init(rawValue:))
        )
    }
}
