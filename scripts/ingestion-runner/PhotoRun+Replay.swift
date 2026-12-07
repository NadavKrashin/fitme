import FitEngine
import Foundation

/// The local stages again, on what an earlier run saved.
extension PhotoRun {
    /// The local stages again on what an earlier run saved in `earlier` (its folder for this photo).
    ///
    /// With the phone stage, everything about the phone comes from the new pass, and the earlier run's studio result
    /// (its outcome, measurements, drawing, the upload it was drawn from and studio photo) is kept apart, in
    /// `earlierStudio` and the `earlier-studio` folder, whatever the new pass makes of the photo. With the studio
    /// stage, the saved drawing is judged (the saved verdict, or the judge again with `judge`), then cut out, against
    /// the new phone version or the saved one. Only the studio's fields are redone; what came before stays as it was.
    func replay(
        _ earlierRecord: PhotoRecord,
        from earlier: URL,
        stages: Set<RunnerOptions.Stage>,
        judge: StudioJudgeAgain?
    ) async throws -> PhotoRecord {
        try OutputFolder.prepare(folder)
        // A phone-only replay keeps the drawing, and the upload it was drawn from, in `earlier-studio`.
        let kept = earlier.appending(path: File.earlierStudio)
        let drawingFolder = Self.drawing(in: earlier) == nil && Self.drawing(in: kept) != nil ? kept : earlier
        // The studio photo that goes with the saved outcome: this folder's own, or else the one kept with the drawing.
        let studioFile = Self.studioPhoto(in: earlier)?.file
        let saved = Saved(
            record: earlierRecord,
            folder: earlier,
            drawingFolder: drawingFolder,
            studioFile: studioFile,
            drawnOn: earlierRecord.background ?? earlierRecord.earlierStudio?.background
        )
        // A drawing stays next to the upload it was drawn from. A new phone pass makes a new upload, so the drawing and
        // its own upload are kept apart from it, in `earlier-studio`, as they are already when they came from there.
        let isApart = stages.contains(.phone) || drawingFolder.lastPathComponent == File.earlierStudio
        let home = isApart ? folder.appending(path: File.earlierStudio) : folder
        var (record, reference) = stages.contains(.phone)
            ? try await phoneAgain(saved, studioToo: stages.contains(.studio))
            : try phoneAsBefore(saved, studioToo: stages.contains(.studio), home: home)
        // A photo that stopped before the studio keeps its earlier outcome, detail and times.
        guard let reference else { return record }
        guard let drawing = Self.drawing(in: drawingFolder),
              let background = saved.drawnOn.flatMap(StudioBackground.init(rawValue:))
        else {
            record.outcome = .noSavedDrawing
            return record
        }
        record.background = saved.drawnOn
        (record.border, record.palettes, record.fidelity, record.addsColor) = (nil, nil, nil, nil)
        (record.outcome, record.detail, record.durations.studioCutout, record.studioColors) = (nil, nil, nil, nil)
        if !stages.contains(.phone) {
            try keep(saved, into: home)
        }
        let drawn = try Data(contentsOf: drawing)
        let verdict: StudioVerdict?
        do {
            verdict = try await self.verdict(on: drawn, saved: saved, judge: judge, into: &record)
        } catch RunnerError.uploadMayShowFace {
            // Not sent, as the app wouldn't send it. What it had before stays: nothing was judged.
            record.outcome = .ineligible
            record.detail = "not judged again: \(Self.mayShowFace)"
            return record
        } catch let RunnerError.unpairedDrawing(reason) {
            // The verdict it had is kept as history only, and the drawing is marked: no later replay accepts it, so a
            // drawing judged different can't pass as one from before the judge.
            record.verdictHistory = saved.record.verdict ?? saved.record.earlierStudio?.verdict
                ?? saved.record.verdictHistory
            (record.verdict, record.failedPairing, record.outcome) = (nil, reason, .drawingUnpaired)
            record.detail = "not judged again: \(reason)"
            return record
        } catch {
            record.outcome = .judgeUnavailable
            record.detail = "the judge call failed: \(Self.describe(error))"
            return record
        }
        try check(drawn, verdict: verdict, against: reference, background: background, into: &record)
        return record
    }

    /// What the earlier run left for a photo.
    private struct Saved {
        let record: PhotoRecord
        let folder: URL
        /// Where its drawing and the upload it was drawn from are: `folder`, or the `earlier-studio` a phone replay
        /// kept.
        let drawingFolder: URL
        /// Its studio photo, chosen apart from the drawing: a both-stages replay leaves a new one beside the kept one.
        let studioFile: URL?
        /// The background the drawing was asked for.
        let drawnOn: String?
    }

    /// The phone stage again, with the earlier studio result kept apart. A nil reference ends the replay here.
    private func phoneAgain(_ saved: Saved, studioToo: Bool) async throws -> (PhotoRecord, StudioReference?) {
        let earlierRecord = saved.record
        var record = PhotoRecord(photo: earlierRecord.photo, source: earlierRecord.source)
        record.earlierStudio = earlierRecord.outcome == .notChecked
            ? earlierRecord.earlierStudio
            : PhotoRecord.EarlierStudio(earlierRecord)
        let keep = folder.appending(path: File.earlierStudio)
        try FileManager.default.createDirectory(at: keep, withIntermediateDirectories: true)
        try copyIfThere(saved.drawingFolder.appending(path: File.upload), into: keep)
        try Self.drawing(in: saved.drawingFolder).map { try copyIfThere($0, into: keep) }
        try saved.studioFile.map { try copyIfThere($0, into: keep) }
        (record.drawingUploadSHA256, record.drawingSHA256) = (
            earlierRecord.drawingUploadSHA256,
            earlierRecord.drawingSHA256
        )
        // The drawing's history goes with it: its pair check, its earlier verdict, and the fields it was drawn with.
        (record.failedPairing, record.verdictHistory) = (earlierRecord.failedPairing, earlierRecord.verdictHistory)
        record.requestFields = earlierRecord.requestFields
        guard let tagging = earlierRecord.tagging else {
            record.outcome = .taggingFailed
            record.detail = "no saved tagging answer"
            return (record, nil)
        }
        guard let reading = try await readPhoto(
            URL(fileURLWithPath: earlierRecord.source),
            tagger: SavedTagger(saved: tagging),
            into: &record,
            expecting: earlierRecord.sourceSHA256,
            answer: { tagging.tagged }
        ), let prepared = try prepare(reading, into: &record) else { return (record, nil) }
        // The saved drawing was asked for on the earlier background; it's cut out against that one.
        record.backgroundNowChosen = prepared.request.background.rawValue
        record.background = saved.drawnOn
        guard studioToo else {
            record.outcome = .notChecked
            return (record, nil)
        }
        return (record, prepared.reference)
    }

    /// The earlier run's phone result, as it was. Without the studio stage, its studio result too.
    private func phoneAsBefore(
        _ saved: Saved,
        studioToo: Bool,
        home: URL
    ) throws -> (PhotoRecord, StudioReference?) {
        for name in [File.tagging, File.taggingAnswer, File.phone, File.upload] {
            try copyIfThere(saved.folder.appending(path: name), into: folder)
        }
        guard studioToo else {
            try keep(saved, into: home)
            // Where it was: beside the phone's files, or kept with the drawing.
            if let studio = saved.studioFile {
                let isKept = studio.deletingLastPathComponent().lastPathComponent == File.earlierStudio
                try copyIfThere(studio, into: isKept ? home : folder)
            }
            return (saved.record, nil)
        }
        let reference: StudioReference? = try saved.record.reference.map { kind in
            kind == "piece"
                ? try .piece(Data(contentsOf: saved.folder.appending(path: File.phone)))
                : try .crop(Data(contentsOf: saved.folder.appending(path: File.upload)))
        }
        return (saved.record, reference)
    }

    /// The saved drawing, in `home`, with the upload it was drawn from when that isn't the photo's folder (where the
    /// upload is copied with the phone's files).
    private func keep(_ saved: Saved, into home: URL) throws {
        if home != folder {
            try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
            try copyIfThere(saved.drawingFolder.appending(path: File.upload), into: home)
        }
        try Self.drawing(in: saved.drawingFolder).map { try copyIfThere($0, into: home) }
    }

    /// The verdict to go by: the judge's again, with `judge`; otherwise the one saved with the drawing, or none for
    /// a drawing from before the judge. Throws when the judge call itself failed.
    private func verdict(
        on drawn: Data,
        saved: Saved,
        judge: StudioJudgeAgain?,
        into record: inout PhotoRecord
    ) async throws -> StudioVerdict? {
        guard let judge else {
            if let reason = saved.record.failedPairing {
                throw RunnerError.unpairedDrawing(reason)
            }
            record.verdict = saved.record.verdict ?? saved.record.earlierStudio?.verdict
            return record.verdict?.studioVerdict
        }
        // Only the pair the drawing was made from is judged: it and the upload beside it must be the ones recorded.
        guard let pair = saved.record.drawingUploadSHA256, let recorded = saved.record.drawingSHA256 else {
            throw RunnerError.unpairedDrawing("no pair recorded (a run from before pair digests)")
        }
        guard let upload = try? Data(contentsOf: saved.drawingFolder.appending(path: File.upload)) else {
            throw RunnerError.unpairedDrawing("no upload beside the drawing")
        }
        guard Self.sha256(upload) == pair, Self.sha256(drawn) == recorded else {
            throw RunnerError.unpairedDrawing("the drawing or the upload beside it changed since the pair was recorded")
        }
        // The app sends a raw crop only when it shows no face, and a run from before that check may have saved one
        // nobody looked at. Only a cutout ("piece") drawn from this folder's own pass is known not to be a crop: a
        // drawing kept apart in `earlier-studio` may come from a pass with another reference.
        let isCutout = saved.record.reference == "piece" && saved.drawingFolder == saved.folder
        if !isCutout, await !pipeline.isFaceFree(crop: upload) {
            throw RunnerError.uploadMayShowFace
        }
        // Nothing of an earlier judgment stays: if this call fails, the record says it had no verdict.
        record.durations.judge = nil
        record.verdict = PhotoRecord.Judgment(.unavailable, tokens: nil)
        // Judged under the category it was drawn and judged under: none when its request left it out. The tag stands
        // in only for a drawing from before the request's fields were recorded.
        let category: String? = if let fields = saved.record.requestFields {
            fields["category"]
        } else {
            saved.record.tagging?.tags.category.rawValue
        }
        let judged = try await judge.judge(
            upload: upload,
            drawing: drawn,
            category: category.flatMap(ItemCategory.init(rawValue:))
        )
        record.failedPairing = nil
        record.durations.judge = judged.timings.judgeMilliseconds.map { $0 / 1000 }
        record.verdict = PhotoRecord.Judgment(judged.verdict, tokens: judged.timings.judgeTokens)
        return judged.verdict
    }
}
