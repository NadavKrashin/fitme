import FitEngine
import Foundation

/// Everything measured about one photo on its way through the chain: numbers and words, never image bytes.
struct PhotoRecord: Codable {
    /// How the photo's run ended, as the app would see it.
    enum Outcome: String, Codable {
        /// The photo couldn't be read: the file, or `ImagePipeline.process` (see `detail`).
        case processFailed
        /// Tagging failed: the network, the allowance, or an unreadable answer (see `detail`).
        case taggingFailed
        /// Nothing to draw from (`studioSource` nil): the app marks the piece not eligible. Also a saved upload that
        /// `--redraw` or `--rejudge` didn't send because it may show a face (see `detail`).
        case ineligible
        /// The tagger's box covers nearly the whole photo: nothing sent on its own (see `detail`).
        case tooClose
        /// The studio request failed: the network, the proxy or the allowance (see `detail`).
        case studioRequestFailed
        case backgroundChanged
        case noPiece
        /// Refused by the old palette check: only in runs from before the judge.
        case colorsChanged
        /// The judge said the drawing isn't the same piece (see `verdict`).
        case judgedDifferent
        /// The judge gave no verdict.
        case judgeUnavailable
        /// A phone replay found the original photo changed since the earlier run.
        case photoChanged
        /// `--rejudge` didn't send the drawing: it, or the upload it was drawn from, isn't the recorded pair (see
        /// `detail`). The verdict it had before is kept, so an offline replay goes by that, never by none.
        case drawingUnpaired
        /// The drawing couldn't be decoded (see `detail`).
        case unreadableDrawing
        case accepted
        /// A replay with no saved drawing to check.
        case noSavedDrawing
        /// `--redraw` didn't send the saved upload: it isn't the one recorded when it was prepared (see `detail`).
        case uploadUnverified
        /// A replay that ran the phone stage only: the earlier run's studio result is in `earlierStudio`.
        case notChecked
    }

    /// In a replay that ran the phone stage again: the earlier run's studio result, kept apart from the new phone
    /// result (its drawing and studio photo are in the photo's `earlier-studio` folder).
    struct EarlierStudio: Codable {
        let outcome: Outcome?
        let fidelity: String?
        let detail: String?
        let background: String?
        let border: Border?
        let palettes: Palettes?
        var verdict: Judgment?
        /// The accepted studio photo's colors, kept with the studio photo itself.
        let studioColors: [Color]?

        init(_ record: PhotoRecord) {
            outcome = record.outcome
            fidelity = record.fidelity
            detail = record.detail
            background = record.background
            border = record.border
            palettes = record.palettes
            verdict = record.verdict
            studioColors = record.studioColors
        }
    }

    struct Correction: Codable {
        let red: Double
        let green: Double
        let blue: Double
        /// The exposure multiplied into the gains. Runs from before the light reading derived it from the gains.
        let exposure: Double
        /// How the light was read (`PhotoCorrection.Reading`); nil in runs from before it was kept.
        var referenceLightness: Double?
        var referenceChroma: Double?
        var isNeutral: Bool?
        var isTrusted: Bool?
        var exposureWanted: Double?
        /// Share of sampled pixels each channel (red, green, blue) clips after the correction.
        var clipping: [Double]?
    }

    struct Color: Codable {
        let hex: String
        let share: Double

        init(_ color: ItemColor) {
            hex = color.hex
            share = color.proportion
        }
    }

    struct Border: Codable {
        let median: [Int]
        let agreement: Double
        /// Whether `StudioBackground.isDrawn(on:)` accepts it for the background asked for.
        let isAsAsked: Bool
    }

    struct Palettes: Codable {
        /// Nil when the phone version couldn't be read.
        let phone: [Color]?
        let studio: [Color]
    }

    struct Durations: Codable {
        var process: Double?
        /// Tagging and the crop to its box (`TaggingService.read`).
        var read: Double?
        /// The whole studio request, as the app waits for it.
        var render: Double?
        /// The proxy's own times, in seconds: Google's drawing, and the judge's call.
        var draw: Double?
        var judge: Double?
        var studioCutout: Double?
    }

    /// The judge's verdict on the drawing.
    struct Judgment: Codable {
        /// "same", "different" or "unavailable".
        let verdict: String
        let problems: [String]
        /// The judge's input and output tokens, from the proxy.
        var tokens: Int?

        init(_ verdict: StudioVerdict, tokens: Int?) {
            switch verdict {
            case .same: (self.verdict, problems) = ("same", [])
            case let .different(codes): (self.verdict, problems) = ("different", codes)
            case .unavailable: (self.verdict, problems) = ("unavailable", [])
            }
            self.tokens = tokens
        }

        var studioVerdict: StudioVerdict {
            switch verdict {
            case "same": .same
            case "different": .different(problems)
            default: .unavailable
            }
        }
    }

    let photo: String
    /// The original's path, for a replay and the contact sheet.
    let source: String
    /// The original's SHA-256 (hex): a phone replay refuses a photo that changed since.
    var sourceSHA256: String?
    /// The SHA-256 of the upload the saved drawing was drawn from, recorded when it was drawn and kept with the drawing
    /// through replays: `--rejudge` sends a drawing only with that upload.
    var drawingUploadSHA256: String?
    /// The SHA-256 of the saved drawing itself, recorded with it: both digests must match before a pair is sent.
    var drawingSHA256: String?
    /// The studio request's fields as they were sent for the saved drawing (name, neckline, category, background); a
    /// field left out is absent. `--rejudge` judges under the same category.
    var requestFields: [String: String]?
    /// The SHA-256 of the upload this record's phone pass prepared (`upload.jpg`), drawn or not: `--redraw` sends only
    /// that upload.
    var uploadSHA256: String?
    /// The request fields that same pass prepared with it: what `--redraw` sends, unless overridden. They differ from
    /// `requestFields` after a phone replay, whose new upload may be asked for on another background.
    var uploadFields: [String: String]?
    var tagging: SavedTagging?
    var correction: Correction?
    var instances: Int?
    /// Whether the phone version is a cutout (false: the photo, or the photo cropped to the box).
    var phoneIsCutOut: Bool?
    /// What was lifted in the tagger's box (with its margin): how much of the box it covers, and how much of it lies
    /// outside the box.
    var boxCoverage: Double?
    var boxSpill: Double?
    /// "cutout" or "crop"; nil when there's nothing to draw from.
    var studioSource: String?
    /// "piece" (the phone's cutout) or "crop": what the drawing is checked against.
    var reference: String?
    var colors: [Color] = []
    /// The accepted studio photo's colors, measured as the phone's are: what the app would store if it measured them
    /// there. Nil when there's no studio photo.
    var studioColors: [Color]?
    /// The background asked for (`StudioBackground.choose`).
    var background: String?
    /// In a replay that ran the phone stage again: the background chosen now, which may differ from the one the
    /// saved drawing was asked for.
    var backgroundNowChosen: String?
    var border: Border?
    var palettes: Palettes?
    var verdict: Judgment?
    /// A verdict the drawing had before a `--rejudge` refused it for its pair: kept as history, never acted on.
    var verdictHistory: Judgment?
    /// Why the drawing failed the pair check, when it did: no later replay accepts it, judged or not.
    var failedPairing: String?
    /// `StudioFidelity.addsColor` on the palettes: logged by the app, never acted on.
    var addsColor: Bool?
    /// `StudioFidelity`'s problem, or "accepted".
    var fidelity: String?
    var earlierStudio: EarlierStudio?
    var durations = Durations()
    var outcome: Outcome?
    /// The error behind a failed outcome: a status and the proxy's error type, or an error's kind.
    var detail: String?
}

extension PhotoRecord {
    /// Why the outcome is what it is, in a few words, for the console, the report and the contact sheet.
    var why: String {
        if outcome == .judgedDifferent, let verdict {
            return verdict.problems.isEmpty ? "different" : verdict.problems.joined(separator: ", ")
        }
        return fidelity.flatMap { $0 == "accepted" ? nil : $0 } ?? detail ?? ""
    }
}
