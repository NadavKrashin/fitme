import FitEngine
import Foundation

/// The fields of a studio request a `--redraw` sends instead of the saved ones: from a JSON object whose keys are
/// `name`, `neckline`, `category` and `background`, a string to send, or null to leave the field out.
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
        (record.outcome, record.detail, record.earlierStudio) = (nil, nil, nil)
        record.durations = PhotoRecord.Durations(process: record.durations.process, read: record.durations.read)
        for name in [File.tagging, File.taggingAnswer, File.phone, File.upload] {
            try copyIfThere(earlier.appending(path: name), into: folder)
        }
        let uploadFile = earlier.appending(path: File.upload)
        guard FileManager.default.fileExists(atPath: uploadFile.path),
              let reference = try earlierRecord.reference.map({ kind -> StudioReference in
                  kind == "piece"
                      ? try .piece(Data(contentsOf: earlier.appending(path: File.phone)))
                      : try .crop(Data(contentsOf: uploadFile))
              })
        else {
            record.outcome = .noSavedDrawing
            record.detail = "no saved upload to draw from"
            return record
        }
        let upload = try Data(contentsOf: uploadFile)
        let request = try request(from: upload, fields: fields, saved: earlierRecord, into: &record)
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

    /// The request the app would send for the saved photo, with `fields` put in.
    private func request(
        from upload: Data,
        fields: StudioFields,
        saved: PhotoRecord,
        into record: inout PhotoRecord
    ) throws -> StudioRequest {
        // The fields the drawing was asked with, a field left out staying out; rebuilt from the tags only for a run
        // from before they were recorded.
        let savedFields = saved.requestFields ?? [
            "name": saved.tagging.flatMap { ProxyStudio.sendableName($0.tags.name) },
            "neckline": saved.tagging?.neckline.rawValue,
            "category": saved.tagging?.tags.category.rawValue,
            "background": saved.background,
        ].compactMapValues(\.self)
        let fields = fields.applied(to: savedFields)
        guard let background = fields["background"].flatMap(StudioBackground.init(rawValue:)) else {
            throw RunnerError.usage("no background the app knows for \(saved.photo)")
        }
        let request = StudioRequest(
            sourceJPEG: upload,
            background: background,
            category: fields["category"].flatMap(ItemCategory.init(rawValue:)),
            name: fields["name"],
            neckline: fields["neckline"].flatMap(Neckline.init(rawValue:))
        )
        // What is actually sent, as `ProxyStudio` sends it.
        record.requestFields = Self.sentFields(request)
        record.background = background.rawValue
        return request
    }
}
