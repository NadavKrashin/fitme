import CoreGraphics
import FitEngine
import Foundation
import os

/// What a studio photo is checked against.
enum StudioReference: Sendable, Equatable {
    /// The phone's cutout (PNG): the piece's own pixels, so every color of it must be kept.
    case piece(Data)
    /// The photo cropped around the piece (JPEG), with what it lies on: only "nothing was added" can be checked.
    case crop(Data)

    /// The phone's cutout holds only the piece's pixels; a crop is an opaque photo, the sheet included.
    var isCutOut: Bool {
        switch self {
        case .piece: true
        case .crop: false
        }
    }
}

/// A studio drawing read back: what its check measured on the way, and the piece cut out of it or why there is
/// none. `studioCutout` is this; the ingestion runner reports the measurements of the same pass.
struct StudioReading {
    /// What the check had measured when it finished or stopped.
    struct Measured {
        /// The drawing's border, when it could be measured.
        var border: SubjectMask.Border?
        /// The colors `StudioFidelity` compared (the phone's version's and the drawn piece's), when a piece was
        /// cut out.
        var palettes: (phone: [ItemColor], studio: [ItemColor])?
    }

    let measured: Measured
    /// The piece, squared like any cutout (PNG); or why there's none: a `StudioPhotoError`, or an unreadable image.
    let cutout: Result<Data, any Error>
}

/// Reading a studio photo back: the piece cut out of what was drawn, and checked against what it was drawn from.
extension ImagePipeline {
    /// The studio check looks for small clusters (a logo), so it samples more finely than color measuring does.
    private static let fidelitySampleSide = 96

    @concurrent
    func studioCutout(
        from image: Data,
        against reference: StudioReference,
        background: StudioBackground
    ) async throws -> Data {
        try Self.readStudio(image, against: reference, background: background).cutout.get()
    }

    static func readStudio(
        _ image: Data,
        against reference: StudioReference,
        background: StudioBackground
    ) -> StudioReading {
        var measured = StudioReading.Measured()
        let cutout = Result { try cutOut(image, against: reference, background: background, measuring: &measured) }
        return StudioReading(measured: measured, cutout: cutout)
    }

    /// The piece cut out of the drawing and checked, with what's measured put in `measured` as it goes.
    private static func cutOut(
        _ image: Data,
        against reference: StudioReference,
        background: StudioBackground,
        measuring measured: inout StudioReading.Measured
    ) throws -> Data {
        let drawn = try orientedImage(from: image, maxPixels: studioSide)
        guard let bitmap = SubjectMask.Bitmap(drawn) else { throw ImagePipelineError.unreadableImage }
        // Checked before anything is cut out, on either path (Vision or the plain-background keying): a piece drawn on
        // another background than the one chosen for it loses its light or dark parts to that background. Fails
        // closed; the phone's version stays.
        let border = SubjectMask.border(of: bitmap, tolerance: StudioBackground.borderSpread)
        measured.border = border
        log(border, reference: reference, background: background)
        guard let border, background.isDrawn(on: border) else { throw StudioPhotoError.backgroundChanged }
        // A studio photo shows only the piece, so everything on it is the piece: both shoes of a pair. Its background
        // is keyed against the color measured on its border, not the one asked for.
        // Without Vision, the standalone keying closes the light piece's thin cracks as it finds it (`.studio`).
        // Vision's masks aren't closed: Vision doesn't cut creases out by color, and repair only adds, so a narrow
        // opening it left out (a buckle's slit) is real.
        let instances = lift(from: drawn, bitmap: bitmap, fallback: .studio)
        guard !instances.isEmpty, let piece = SubjectMask.cutout(bitmap, alpha: instances.union) else {
            throw StudioPhotoError.noPiece
        }
        let palettes = try fidelityPalettes(of: piece.image, against: reference)
        measured.palettes = palettes
        if let problem = StudioFidelity.problem(
            phone: palettes.phone,
            studio: palettes.studio,
            phoneIsCutOut: reference.isCutOut
        ) {
            throw StudioPhotoError.colorsChanged(problem)
        }
        return try encode(squared(piece.image, side: cutoutSide, background: nil), as: .png)
    }

    /// The colors `StudioFidelity` compares: the phone's version's and the drawn piece's.
    private static func fidelityPalettes(
        of piece: CGImage,
        against reference: StudioReference
    ) throws -> (phone: [ItemColor], studio: [ItemColor]) {
        let side = fidelitySampleSide
        let phone = switch reference {
        case let .piece(cutout): try decode(cutout)
        case let .crop(photo): try decode(photo)
        }
        return (
            StudioFidelity.palette(of: samplePixels(of: phone, onlyOpaque: true, side: side)),
            StudioFidelity.palette(of: samplePixels(of: piece, onlyOpaque: true, side: side))
        )
    }

    /// What the drawing's border is, against what was asked for: numbers only, never the picture.
    private static func log(
        _ border: SubjectMask.Border?,
        reference: StudioReference,
        background: StudioBackground
    ) {
        guard let border else { return }
        let source = switch reference {
        case .piece: "cutout"
        case .crop: "crop"
        }
        let median = "\(border.red),\(border.green),\(border.blue)"
        let agreement = Int((border.agreement * 100).rounded())
        let line = "source \(source), asked \(background.rawValue), border median \(median), " +
            "\(agreement)% within \(StudioBackground.borderSpread)"
        Logger.studio.notice("Studio drawing: \(line, privacy: .public)")
    }
}
