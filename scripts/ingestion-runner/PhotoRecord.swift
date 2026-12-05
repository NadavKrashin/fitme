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
        /// Nothing to draw from (`studioSource` nil): the app marks the piece not eligible.
        case ineligible
        /// The studio request failed: the network, the proxy or the allowance (see `detail`).
        case studioRequestFailed
        case backgroundChanged
        case noPiece
        case colorsChanged
        /// The drawing couldn't be decoded (see `detail`).
        case unreadableDrawing
        case accepted
        /// A replay with no saved drawing to check.
        case noSavedDrawing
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

        init(_ record: PhotoRecord) {
            outcome = record.outcome
            fidelity = record.fidelity
            detail = record.detail
            background = record.background
            border = record.border
            palettes = record.palettes
        }
    }

    struct Correction: Codable {
        let red: Double
        let green: Double
        let blue: Double
        /// `1 / (0.2126 / red + 0.7152 / green + 0.0722 / blue)`: the exposure factor `PhotoCorrection.estimate`
        /// multiplied in, when it read a white reference and no channel hit its balance limit. Otherwise only an
        /// indication.
        let exposure: Double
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
        let phone: [Color]
        let studio: [Color]
        let phoneIsCutOut: Bool
    }

    struct Durations: Codable {
        var process: Double?
        /// Tagging and the crop to its box (`TaggingService.read`).
        var read: Double?
        var render: Double?
        var studioCutout: Double?
    }

    let photo: String
    /// The original's path, for a replay and the contact sheet.
    let source: String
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
    /// The background asked for (`StudioBackground.choose`).
    var background: String?
    /// In a replay that ran the phone stage again: the background chosen now, which may differ from the one the
    /// saved drawing was asked for.
    var backgroundNowChosen: String?
    var border: Border?
    var palettes: Palettes?
    /// `StudioFidelity`'s problem, or "accepted".
    var fidelity: String?
    var earlierStudio: EarlierStudio?
    var durations = Durations()
    var outcome: Outcome?
    /// The error behind a failed outcome: a status and the proxy's error type, or an error's kind.
    var detail: String?
}
